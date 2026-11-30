// LogCatalogueTests.swift
// AttndTests
//
// Logging v2 (API-032, attnd-web docs/shared/logging.md): the generated catalogue against its JSON
// (AttndTests/Resources/log_catalogue.json, copied by attnd-web scripts/logging/gen.py), the record
// envelope, the production error upload's breadcrumbs and budget, the monthly anon_id, redaction
// keys, and two lints over the app's sources: no silent `catch`, and every call site with literal
// fields gives its event's required fields. Pure: runs in Xcode and in scripts/linux_harness.sh.

import XCTest
@testable import Attnd

final class LogCatalogueTests: XCTestCase {

    // MARK: - Files

    private static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    private func catalogue() throws -> [String: Any] {
        let url = Self.here.appendingPathComponent("Resources/log_catalogue.json")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("log_catalogue.json not reachable from the test bundle (\(url.path))")
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    /// The app's Swift sources: `Attnd/` next to `AttndTests/` (Xcode), or the harness's copy.
    private func appSources() throws -> [(name: String, text: String)] {
        let candidates = [
            Self.here.deletingLastPathComponent().appendingPathComponent("Attnd"),
            Self.here.appendingPathComponent("AppSources"),
        ]
        guard let directory = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("The app's sources aren't reachable from the test bundle")
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".swift") && !$0.hasSuffix(".generated.swift") }
            .sorted()
        XCTAssertGreaterThan(names.count, 20)
        return try names.map { ($0, try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8)) }
    }

    // MARK: - The generated catalogue

    func testGeneratedCatalogueMatchesJSON() throws {
        let json = try catalogue()
        XCTAssertEqual(json["version"] as? Int, LogCatalogue.recordVersion)
        let events = try XCTUnwrap(json["events"] as? [String: [String: Any]])
        let appEvents = events.filter { _, spec in
            let sources = spec["sources"] as? [String] ?? []
            return sources.contains("ios") || sources.contains("android")
        }
        XCTAssertEqual(Set(LogEvent.allCases.map(\.rawValue)), Set(appEvents.keys))
        for (name, spec) in appEvents {
            let event = try XCTUnwrap(LogEvent(rawValue: name), name)
            XCTAssertEqual(event.category.rawValue, spec["category"] as? String, name)
            XCTAssertEqual(event.defaultLevel.name, spec["level"] as? String, name)
            let required = spec["required"] as? [String] ?? []
            let optional = spec["optional"] as? [String] ?? []
            XCTAssertEqual(event.requiredFields, required, name)
            XCTAssertEqual(event.allowedFields, Set(required + optional), name)
        }
        let upload = try XCTUnwrap(json["production_upload"] as? [String: Any])
        XCTAssertEqual(upload["breadcrumbs"] as? Int, LogCatalogue.breadcrumbs)
        XCTAssertEqual(upload["min_level"] as? String, LogPolicy.errorUploadLevel.name)
        let redaction = try XCTUnwrap(json["redaction"] as? [String: Any])
        XCTAssertEqual(redaction["sensitive_keys"] as? [String], LogCatalogue.sensitiveKeys)
        XCTAssertEqual(redaction["text_keys"] as? [String], LogCatalogue.textKeys)
        let levels = try XCTUnwrap(json["levels"] as? [String: Int])
        for level in LogLevel.allCases { XCTAssertEqual(levels[level.name], level.rawValue) }
        // Every category the app's events use is a catalogue category.
        let categories = try XCTUnwrap(json["categories"] as? [String: Any])
        for category in LogCategory.allCases { XCTAssertNotNil(categories[category.rawValue], category.rawValue) }
    }

    // MARK: - Record v2

    private func record(seq: Int, level: LogLevel = .debug, cat: LogCategory = .net, event: LogEvent = .netRequestFinished) -> LogRecord {
        LogRecord(
            ts: "2026-11-29T19:04:12.381Z", monoMs: 523_101, seq: seq, level: level, cat: cat, event: event.rawValue,
            msg: "GET events/{id}/bundle/ 304", f: ["status": 304], env: "prod",
            app: "2.0.194", build: "194", os: "iOS 27.2", model: "iPhone18,1", state: "fg", net: "wifi",
            eventId: 5, reqId: "0123456789abcdef0123456789abcdef", sessionId: "1b7e4c2d9a0f3e56",
            anonId: "9f2c41d07a3b5e68", screen: "schedule"
        )
    }

    func testRecordUsesOnlyEnvelopeKeysAndHasTheRequiredOnes() throws {
        let envelope = try XCTUnwrap(try catalogue()["envelope"] as? [[String: Any]])
        let allowed = Set(envelope.compactMap { $0["key"] as? String })
        let required = Set(envelope.filter { $0["required"] as? Bool == true }.compactMap { $0["key"] as? String })
        var line = record(seq: 7)
        line.crumb = true
        line.error = LogErrorInfo(type: "URLError", code: -1001, domain: "NSURLErrorDomain", where: "bundle")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(line)) as? [String: Any])
        XCTAssertTrue(Set(json.keys).isSubset(of: allowed), "\(Set(json.keys).subtracting(allowed))")
        XCTAssertTrue(required.isSubset(of: Set(json.keys)), "\(required.subtracting(Set(json.keys)))")
        XCTAssertEqual(json["v"] as? Int, 2)
        XCTAssertEqual(json["source"] as? String, "ios")
        XCTAssertEqual(json["crumb"] as? Bool, true)
        let error = try XCTUnwrap(json["error"] as? [String: Any])
        XCTAssertEqual(error["where"] as? String, "bundle")
        // Optional context is left out, not sent as null.
        let bare = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(
            LogRecord(ts: "t", monoMs: 0, seq: 1, level: .info, cat: .ui, event: "ui.screen", msg: "",
                      app: "a", build: "b", os: "o", model: "m", state: "fg", net: "none"))) as? [String: Any])
        XCTAssertNil(bare["crumb"])
        XCTAssertNil(bare["req_id"])
        XCTAssertNil(bare["anon_id"])
    }

    func testOlderLinesUpgrade() throws {
        let v1 = try JSONDecoder().decode(LogRecord.self, from: Data(#"{"v":1,"seq":3,"level":"error","cat":"net","event":"net.request.failed","ts":"x"}"#.utf8))
        XCTAssertEqual(v1.v, 1)
        let upgraded = v1.upgraded(source: "ios", env: "prod")
        XCTAssertEqual(upgraded.v, 2)
        XCTAssertEqual(upgraded.env, "prod")
        XCTAssertEqual(upgraded.seq, 3)
        XCTAssertEqual(upgraded.catalogueEvent, .netRequestFailed)
    }

    // MARK: - Production error uploads

    func testBreadcrumbs_ErrorCarriesTheFiftyBeforeIt() {
        var buffer = ErrorReportBuffer()
        for seq in 1...80 { XCTAssertFalse(buffer.note(record(seq: seq))) }
        XCTAssertEqual(buffer.crumbs.count, 50)
        XCTAssertTrue(buffer.note(record(seq: 81, level: .error, event: .netRequestFailed)))
        let sent = buffer.takePending()
        XCTAssertEqual(sent.count, 51)
        XCTAssertEqual(sent.first?.seq, 31)
        XCTAssertTrue(sent.dropLast().allSatisfy { $0.crumb == true })
        XCTAssertNil(sent.last?.crumb)
        XCTAssertEqual(sent.last?.seq, 81)
        XCTAssertTrue(buffer.takePending().isEmpty)
        XCTAssertTrue(buffer.crumbs.isEmpty)
    }

    func testBreadcrumbs_BurstIsOneUploadWithoutDuplicates() {
        var buffer = ErrorReportBuffer()
        for seq in 1...3 { buffer.note(record(seq: seq)) }
        XCTAssertTrue(buffer.note(record(seq: 4, level: .warning)))
        buffer.note(record(seq: 5))
        XCTAssertTrue(buffer.note(record(seq: 6, level: .fault)))
        XCTAssertEqual(buffer.takePending().map(\.seq), [1, 2, 3, 4, 5, 6])
    }

    func testBreadcrumbs_LoggingAndTraceNeverTrigger() {
        var buffer = ErrorReportBuffer()
        XCTAssertFalse(buffer.note(record(seq: 1, level: .warning, cat: .logging, event: .loggingUploadFailed)))
        XCTAssertFalse(buffer.note(record(seq: 2, level: .trace, event: .netRequestStarted)))
        XCTAssertFalse(buffer.note(record(seq: 3, level: .notice)))
        var crumb = record(seq: 4, level: .error)
        crumb.crumb = true
        XCTAssertFalse(buffer.note(crumb))
        // Trace isn't kept as a breadcrumb; the logging line and the marked one (an upload's own) are.
        XCTAssertEqual(buffer.crumbs.map(\.seq), [1, 3, 4])
        XCTAssertTrue(buffer.pending.isEmpty)
    }

    func testErrorUploads_BusyBurstSplitsIntoUploadsTheServerTakes() {
        var buffer = ErrorReportBuffer()
        var seq = 0
        // Six errors, each after 50 lines: 306 lines kept (300), never one upload over 51.
        for _ in 0..<6 {
            for _ in 0..<50 { seq += 1; buffer.note(record(seq: seq)) }
            seq += 1
            XCTAssertTrue(buffer.note(record(seq: seq, level: .error, event: .netRequestFailed)))
        }
        let lines = buffer.takePending()
        XCTAssertEqual(lines.count, 300)
        let uploads = ErrorReportBuffer.uploads(lines)
        XCTAssertEqual(ErrorReportBuffer.maxUploadEntries, 51)
        XCTAssertEqual(uploads.count, 6)
        XCTAssertTrue(uploads.allSatisfy { $0.count <= 51 })
        // Each upload ends with its error, everything before it is a crumb.
        for upload in uploads {
            XCTAssertNil(upload.last?.crumb)
            XCTAssertTrue(upload.dropLast().allSatisfy { $0.crumb == true })
        }
        XCTAssertEqual(uploads.last?.count, 51)
        XCTAssertEqual(uploads.first?.count, 45)  // the oldest 6 lines were cut from the burst
        XCTAssertEqual(uploads.flatMap { $0 }.map(\.seq), lines.map(\.seq))
    }

    func testErrorUploads_SmallErrorsShareAnUploadWhileItFits() {
        var buffer = ErrorReportBuffer()
        var seq = 0
        // Errors with 20 lines before each: two fit in 51 (21 + 21), the third starts a new upload.
        for _ in 0..<3 {
            for _ in 0..<20 { seq += 1; buffer.note(record(seq: seq)) }
            seq += 1
            buffer.note(record(seq: seq, level: .warning))
        }
        let uploads = ErrorReportBuffer.uploads(buffer.takePending())
        XCTAssertEqual(uploads.map(\.count), [42, 21])
        XCTAssertEqual(uploads[0].filter { $0.crumb != true }.map(\.seq), [21, 42])
    }

    func testErrorUploads_OversizedGroupKeepsTheNewestCrumbs() {
        var lines: [LogRecord] = (1...60).map { seq in
            var line = record(seq: seq)
            line.crumb = true
            return line
        }
        lines.append(record(seq: 61, level: .error))
        var trailing = record(seq: 62)
        trailing.crumb = true
        lines.append(trailing)
        let uploads = ErrorReportBuffer.uploads(lines)
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual(uploads[0].count, 51)
        XCTAssertEqual(uploads[0].first?.seq, 11)
        XCTAssertEqual(uploads[0].last?.seq, 61)
        XCTAssertTrue(ErrorReportBuffer.uploads([trailing]).isEmpty)
    }

    func testErrorUploadBudget_TwentyAnHour() {
        var budget = ErrorUploadBudget()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for minute in 0..<20 { XCTAssertTrue(budget.spend(now: start.addingTimeInterval(Double(minute) * 60))) }
        XCTAssertFalse(budget.spend(now: start.addingTimeInterval(30 * 60)))
        XCTAssertTrue(budget.spend(now: start.addingTimeInterval(3_600 + 1)))
        XCTAssertEqual(budget.sent.count, 20)
    }

    // MARK: - Ids

    func testAnonymousID_ChangesWithTheMonth() {
        let november = Date(timeIntervalSince1970: 1_795_000_000)  // 2026-11-18 UTC
        XCTAssertEqual(AnonymousID.month(of: november), "2026-11")
        let kept = AnonymousID.resolve(storedId: "9f2c41d07a3b5e68", storedMonth: "2026-11", now: november) { "aaaaaaaaaaaaaaaa" }
        XCTAssertEqual(kept.id, "9f2c41d07a3b5e68")
        XCTAssertFalse(kept.changed)
        let renewed = AnonymousID.resolve(storedId: "9f2c41d07a3b5e68", storedMonth: "2026-10", now: november) { "aaaaaaaaaaaaaaaa" }
        XCTAssertEqual(renewed.id, "aaaaaaaaaaaaaaaa")
        XCTAssertTrue(renewed.changed)
        XCTAssertEqual(AnonymousID.resolve(storedId: "not hex", storedMonth: "2026-11", now: november) { "bbbbbbbbbbbbbbbb" }.id,
                       "bbbbbbbbbbbbbbbb")
        XCTAssertEqual(AnonymousID.monthEnd(after: november), Date(timeIntervalSince1970: 1_796_083_200))  // 2026-12-01 UTC
        // UTC, whatever the device's zone (the same instants as Android's LoggingTest.envAndAnonId).
        XCTAssertEqual(AnonymousID.month(of: Date(timeIntervalSince1970: 1_796_083_199)), "2026-11")
        XCTAssertEqual(AnonymousID.month(of: Date(timeIntervalSince1970: 1_796_099_400)), "2026-12")  // Nov 30, 22:30 Chicago
        for _ in 0..<50 { XCTAssertTrue(LogContext.isHex16(LogContext.randomHex16())) }
        XCTAssertNotEqual(LogContext.randomHex16(), LogContext.randomHex16())
    }

    func testRequestIdIsTaskLocal() {
        XCTAssertNil(LogContext.requestId)
        let inside = LogContext.$requestId.withValue("abc") { LogContext.requestId }
        XCTAssertEqual(inside, "abc")
        XCTAssertNil(LogContext.requestId)
    }

    // MARK: - Redaction keys (as the server's records._sensitive)

    func testSensitiveKeys() {
        for key in ["push_token", "pushToken", "device_id", "deviceId", "support_code", "email", "api_key", "jwt", "authorization"] {
            XCTAssertTrue(LogRedaction.isSensitiveKey(key, allowText: true), key)
        }
        XCTAssertTrue(LogRedaction.isSensitiveKey("query", allowText: false))
        XCTAssertTrue(LogRedaction.isSensitiveKey("text", allowText: false))
        XCTAssertFalse(LogRedaction.isSensitiveKey("query", allowText: true))
        for key in ["query_len", "token_count", "tokens_in", "status", "req_id", "path", "has_push_token", "has_live_activity_token"] {
            XCTAssertFalse(LogRedaction.isSensitiveKey(key, allowText: false), key)
        }
        let clean = LogRedaction.clean([
            "push_token": "abc", "lat": .double(30.267153), "path": "events/lookup/?q=tacos",
            "query": "tacos", "query_len": 5, "msg": "mail jane.doe@example.com",
        ], allowText: false)
        XCTAssertEqual(clean, ["lat": .double(30.27), "path": "events/lookup/", "query_len": 5, "msg": "mail <email>"])
    }

    // MARK: - Lints over the app's sources

    /// A `catch` that neither logs nor rethrows, outside these (file, text in the block) pairs.
    private static let silentCatchAllowlist: [(file: String, snippet: String, reason: String)] = [
        ("APIClient.swift", "return .failed(", "postDiagnostics: an upload never logs itself (its failure would be uploaded again)"),
        ("Diagnostics.swift", "self.handle = nil", "LogStore.append: the log's own file write can't log into itself"),
    ]

    func testNoSilentCatches() throws {
        var silent: [String] = []
        for (name, text) in try appSources() {
            let code = SwiftSource.strippingComments(text)
            for block in SwiftSource.catchBlocks(code) {
                let clause = block.clause.trimmingCharacters(in: .whitespaces)
                // `catch is CancellationError`, `catch APIError.notFound`: an expected, named outcome.
                let named = !clause.isEmpty && !clause.hasPrefix("let ") && !clause.hasPrefix("var ")
                if named || block.body.contains("AppLog.") || block.body.contains("throw") { continue }
                if Self.silentCatchAllowlist.contains(where: { $0.file == name && block.body.contains($0.snippet) }) { continue }
                silent.append("\(name):\(block.line) catch \(clause)")
            }
        }
        XCTAssertEqual(silent, [], "Log these with AppLog.caught (level: .warning when expected), or allowlist them with a reason")
    }

    /// Call sites whose fields can't satisfy the catalogue yet (reported to attnd-web).
    private static let requiredFieldsAllowlist: Set<String> = [
    ]

    func testCallSitesGiveRequiredFields() throws {
        var problems: [String] = []
        var checked = 0
        for (name, text) in try appSources() {
            let code = SwiftSource.strippingComments(text)
            for call in SwiftSource.logCalls(code) {
                guard let event = call.event else { continue }
                // Fields built elsewhere (a helper, a variable) can't be read here.
                if call.text.contains("Fields(") && !call.text.contains("textFields(") { continue }
                var keys = call.literalKeys
                if call.text.contains("textFields(") { keys.insert("query_len") }
                guard !keys.isEmpty else { continue }
                checked += 1
                let missing = event.requiredFields.filter { !keys.contains($0) }
                if !missing.isEmpty, !Self.requiredFieldsAllowlist.contains("\(name):\(event.rawValue)") {
                    problems.append("\(name):\(call.line) \(event.rawValue) misses \(missing)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 40)
        XCTAssertEqual(problems, [])
    }
}

// MARK: - A small Swift source reader for the lints

enum SwiftSource {
    struct CatchBlock { var line: Int; var clause: String; var body: String }
    struct LogCall { var line: Int; var text: String; var event: LogEvent?; var literalKeys: Set<String> }

    /// The text without `//` and `/* */` comments (string literals kept).
    static func strippingComments(_ text: String) -> String {
        var out = ""
        let chars = Array(text)
        var i = 0
        var inString = false
        while i < chars.count {
            let c = chars[i]
            if inString {
                out.append(c)
                if c == "\\", i + 1 < chars.count { out.append(chars[i + 1]); i += 2; continue }
                if c == "\"" || c == "\n" { inString = false }
                i += 1
                continue
            }
            if c == "\"" { inString = true; out.append(c); i += 1; continue }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
                while i < chars.count, chars[i] != "\n" { i += 1 }
                continue
            }
            if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
                i += 2
                while i + 1 < chars.count, !(chars[i] == "*" && chars[i + 1] == "/") {
                    if chars[i] == "\n" { out.append("\n") }
                    i += 1
                }
                i += 2
                continue
            }
            out.append(c)
            i += 1
        }
        return out
    }

    /// Index just past the bracket that closes the one at `open` (`(` or `{`), skipping strings
    /// and their interpolations.
    static func matching(_ chars: [Character], from open: Int) -> Int {
        let opener = chars[open]
        let closer: Character = opener == "(" ? ")" : "}"
        var depth = 0
        var i = open
        // Each level: true = inside a string literal, false = code (with its own bracket depth).
        var modes: [(string: Bool, depth: Int)] = [(false, 0)]
        while i < chars.count {
            let c = chars[i]
            if modes[modes.count - 1].string {
                if c == "\\", i + 1 < chars.count, chars[i + 1] == "(" {
                    modes.append((false, 1)); i += 2; continue
                }
                if c == "\\" { i += 2; continue }
                if c == "\"" { modes.removeLast() }
                i += 1
                continue
            }
            if c == "\"" { modes.append((true, 0)); i += 1; continue }
            if modes.count > 1 {
                // Inside an interpolation: only parentheses matter.
                if c == "(" { modes[modes.count - 1].depth += 1 }
                if c == ")" {
                    modes[modes.count - 1].depth -= 1
                    if modes[modes.count - 1].depth == 0 { modes.removeLast() }
                }
                i += 1
                continue
            }
            if c == opener { depth += 1 }
            if c == closer {
                depth -= 1
                if depth == 0 { return i + 1 }
            }
            i += 1
        }
        return chars.count
    }

    private static func line(of index: Int, in chars: [Character]) -> Int {
        chars[..<index].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    static func catchBlocks(_ code: String) -> [CatchBlock] {
        let chars = Array(code)
        var blocks: [CatchBlock] = []
        var i = 0
        while i + 5 <= chars.count {
            let isWord = String(chars[i..<i + 5]) == "catch"
                && (i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber || chars[i - 1] == "_" || chars[i - 1] == "."))
                && (i + 5 == chars.count || !(chars[i + 5].isLetter || chars[i + 5].isNumber || chars[i + 5] == "_"))
            guard isWord else { i += 1; continue }
            var j = i + 5
            while j < chars.count, chars[j] != "{", chars[j] != "\n" { j += 1 }
            guard j < chars.count, chars[j] == "{" else { i += 5; continue }
            let end = matching(chars, from: j)
            blocks.append(CatchBlock(line: line(of: i, in: chars), clause: String(chars[(i + 5)..<j]),
                                     body: String(chars[j..<min(end, chars.count)])))
            i = j + 1
        }
        return blocks
    }

    /// `AppLog.<level>(…)` / `AppLog.log(…)` calls with their event and the literal keys in them
    /// (`"key": value`, `fields["key"] =`).
    static func logCalls(_ code: String) -> [LogCall] {
        let chars = Array(code)
        let text = code
        var calls: [LogCall] = []
        let pattern = try! NSRegularExpression(pattern: #"AppLog\.(trace|debug|info|notice|warning|error|fault|log)\("#)
        let keyPattern = try! NSRegularExpression(pattern: #"[\[,]\s*"([a-z_0-9]+)"\s*:|fields\["([a-z_0-9]+)"\]"#)
        let casePattern = try! NSRegularExpression(pattern: #"(?<![\w)\]])\.([a-z][A-Za-z0-9]*)"#)
        // Character offsets: build an index from UTF-16 offsets to Character offsets.
        var utf16ToChar: [Int: Int] = [:]
        var offset = 0
        for (index, character) in chars.enumerated() {
            utf16ToChar[offset] = index
            offset += character.utf16.count
        }
        utf16ToChar[offset] = chars.count
        let full = NSRange(text.startIndex..., in: text)
        for match in pattern.matches(in: text, range: full) {
            guard let open = utf16ToChar[match.range.location + match.range.length - 1] else { continue }
            let start = utf16ToChar[match.range.location] ?? open
            let end = matching(chars, from: open)
            let call = String(chars[start..<end])
            let range = NSRange(call.startIndex..., in: call)
            // The event: the first catalogue case named in the call (`.netRequestFailed`, or a ternary's).
            let event = casePattern.matches(in: call, range: range).lazy.compactMap { m -> LogEvent? in
                guard let r = Range(m.range(at: 1), in: call) else { return nil }
                return LogEvent.allCases.first { "\($0)" == String(call[r]) }
            }.first
            var keys: Set<String> = []
            for m in keyPattern.matches(in: call, range: range) {
                for group in [1, 2] {
                    if let r = Range(m.range(at: group), in: call) { keys.insert(String(call[r])) }
                }
            }
            calls.append(LogCall(line: line(of: start, in: chars), text: call, event: event, literalKeys: keys))
        }
        return calls
    }
}
