// LogModel.swift
// Attnd (app + App Clip)
//
// The pure half of logging (record format v2, API-032; attnd-web docs/shared/logging.md): levels,
// categories, field values, the record, redaction, the request-id context, the monthly anonymous
// id, the production error upload's breadcrumbs and hourly budget, and the upload body.
// Foundation only, so the Linux harness (scripts/linux_harness.sh) compiles and tests it.
// The runtime (os.Logger, the ring buffer on disk, uploads) is in AppLog.swift / Diagnostics.swift.
// The event names, categories, default levels and fields come from LogCatalogue.generated.swift
// (generated from attnd-web diagnostics/log_catalogue.json; never edit it by hand).

import Foundation

// MARK: - Levels, categories, values

enum LogLevel: Int, Sendable, Hashable, Comparable, CaseIterable, Codable {
    case trace = 0, debug, info, notice, warning, error, fault

    var name: String {
        switch self {
        case .trace:   return "trace"
        case .debug:   return "debug"
        case .info:    return "info"
        case .notice:  return "notice"
        case .warning: return "warning"
        case .error:   return "error"
        case .fault:   return "fault"
        }
    }

    init?(name: String) {
        guard let level = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = level
    }

    static func < (a: LogLevel, b: LogLevel) -> Bool { a.rawValue < b.rawValue }

    /// The wire form is the name ("debug"); a number 0–6 is accepted when reading.
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let name = try? container.decode(String.self), let level = LogLevel(name: name) {
            self = level
        } else if let number = try? container.decode(Int.self), let level = LogLevel(rawValue: number) {
            self = level
        } else {
            self = .info
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(name)
    }
}

/// The catalogue's app categories (`categories` in log_catalogue.json; the server-only ones are left out).
enum LogCategory: String, Sendable, Hashable, CaseIterable, Codable {
    case net, push, background, live, location, map, planner, assistant, search, storage, ui, perf, auth, lifecycle, logging, tickets
}

/// One field value. Literals work directly (`["status": 304, "ok": true]`); variables use the cases.
enum LogValue: Sendable, Hashable, Codable, CustomStringConvertible,
    ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(floatLiteral value: Double) { self = .double(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else {
            self = .string((try? container.decode(String.self)) ?? "")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .int(let value):    try container.encode(value)
        case .double(let value): try container.encode(value)
        case .bool(let value):   try container.encode(value)
        }
    }

    var description: String {
        switch self {
        case .string(let value): return value
        case .int(let value):    return String(value)
        case .double(let value): return String(value)
        case .bool(let value):   return value ? "true" : "false"
        }
    }
}

typealias LogFields = [String: LogValue]

// MARK: - Record (v = 2)

/// A record's `error` object: `{type, code, domain, where}` (no stack from the apps; the server
/// fingerprints by source + event + domain + code).
struct LogErrorInfo: Codable, Sendable, Hashable {
    var type: String
    var code: Int?
    var domain: String?
    var `where`: String?
}

/// One line of the ring buffer and of an upload (attnd-web diagnostics/log_catalogue.json →
/// `envelope`): `{"v":2,"ts":"2026-11-29T19:04:12.381Z","mono_ms":523101,"seq":4182,"level":"debug",
/// "cat":"net","event":"net.request.finished","msg":"…","f":{…},"source":"ios","env":"prod",
/// "app":"2.0.194","build":"194","os":"iOS 27.2","model":"iPhone18,1","state":"fg","net":"wifi",
/// "event_id":5,"req_id":"…","session_id":"…","anon_id":"…","screen":"schedule","crumb":true}`.
/// Never a device id, support code, token, email or typed text (production).
struct LogRecord: Codable, Sendable, Hashable, Identifiable {
    var v = LogCatalogue.recordVersion
    /// UTC, milliseconds, `Z`.
    var ts: String
    /// Monotonic milliseconds since launch (`ContinuousClock`; orders lines when the wall clock jumps).
    var monoMs: Int64
    /// Increasing per install (continues across launches).
    var seq: Int
    var level: LogLevel
    var cat: LogCategory
    /// A catalogue name (`LogEvent.rawValue`); kept as text so older or newer lines still read.
    var event: String
    var msg: String
    var f: LogFields?
    var error: LogErrorInfo?
    var source = "ios"
    /// "prod" (Release builds on the production server) or "dev".
    var env = "dev"
    var app: String
    var build: String
    var os: String
    var model: String
    /// "fg" or "bg".
    var state: String
    /// "wifi", "cell", "none" or "other".
    var net: String
    var eventId: Int?
    /// The API call this line belongs to (`X-Request-Id`), while one runs.
    var reqId: String?
    /// Random per launch (16 hex).
    var sessionId: String?
    /// Random per install and calendar month (16 hex); never the device id.
    var anonId: String?
    /// The debug code while logs are uploaded (Dev builds, debug mode).
    var diag: String?
    /// The screen shown (`ui.screen`'s name: "map", "schedule", "search", …).
    var screen: String?
    /// Production: sent only as context before an error.
    var crumb: Bool?

    var id: Int { seq }

    enum CodingKeys: String, CodingKey {
        case v, ts, seq, level, cat, event, msg, f, error, source, env, app, build, os, model, state, net, diag, screen, crumb
        case monoMs = "mono_ms"
        case eventId = "event_id"
        case reqId = "req_id"
        case sessionId = "session_id"
        case anonId = "anon_id"
    }

    init(
        ts: String, monoMs: Int64, seq: Int, level: LogLevel, cat: LogCategory, event: String, msg: String,
        f: LogFields? = nil, error: LogErrorInfo? = nil, source: String = "ios", env: String = "dev",
        app: String, build: String, os: String, model: String, state: String, net: String,
        eventId: Int? = nil, reqId: String? = nil, sessionId: String? = nil, anonId: String? = nil,
        diag: String? = nil, screen: String? = nil, crumb: Bool? = nil
    ) {
        self.ts = ts
        self.monoMs = monoMs
        self.seq = seq
        self.level = level
        self.cat = cat
        self.event = event
        self.msg = msg
        self.f = f
        self.error = error
        self.source = source
        self.env = env
        self.app = app
        self.build = build
        self.os = os
        self.model = model
        self.state = state
        self.net = net
        self.eventId = eventId
        self.reqId = reqId
        self.sessionId = sessionId
        self.anonId = anonId
        self.diag = diag
        self.screen = screen
        self.crumb = crumb
    }

    /// Lenient: older (v1) or foreign lines with missing keys still read.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = (try? c.decode(Int.self, forKey: .v)) ?? 1
        ts = (try? c.decode(String.self, forKey: .ts)) ?? ""
        monoMs = (try? c.decode(Int64.self, forKey: .monoMs)) ?? 0
        seq = (try? c.decode(Int.self, forKey: .seq)) ?? 0
        level = (try? c.decode(LogLevel.self, forKey: .level)) ?? .info
        cat = (try? c.decode(LogCategory.self, forKey: .cat)) ?? .lifecycle
        event = (try? c.decode(String.self, forKey: .event)) ?? ""
        msg = (try? c.decode(String.self, forKey: .msg)) ?? ""
        f = try? c.decode(LogFields.self, forKey: .f)
        error = try? c.decode(LogErrorInfo.self, forKey: .error)
        source = (try? c.decode(String.self, forKey: .source)) ?? "ios"
        env = (try? c.decode(String.self, forKey: .env)) ?? "dev"
        app = (try? c.decode(String.self, forKey: .app)) ?? ""
        build = (try? c.decode(String.self, forKey: .build)) ?? ""
        os = (try? c.decode(String.self, forKey: .os)) ?? ""
        model = (try? c.decode(String.self, forKey: .model)) ?? ""
        state = (try? c.decode(String.self, forKey: .state)) ?? ""
        net = (try? c.decode(String.self, forKey: .net)) ?? ""
        eventId = try? c.decode(Int.self, forKey: .eventId)
        reqId = try? c.decode(String.self, forKey: .reqId)
        sessionId = try? c.decode(String.self, forKey: .sessionId)
        anonId = try? c.decode(String.self, forKey: .anonId)
        diag = try? c.decode(String.self, forKey: .diag)
        screen = try? c.decode(String.self, forKey: .screen)
        crumb = try? c.decode(Bool.self, forKey: .crumb)
    }

    /// The catalogue event, when the name is one this build knows.
    var catalogueEvent: LogEvent? { LogEvent(rawValue: event) }

    /// "status=304 ms=182" (sorted), for the viewer and the system log.
    var compactFields: String {
        guard let f, !f.isEmpty else { return "" }
        return f.keys.sorted().map { "\($0)=\(f[$0]!.description)" }.joined(separator: " ")
    }

    /// An older line (v1) brought to v2 before it is uploaded: the envelope keys it lacked.
    func upgraded(source: String, env: String) -> LogRecord {
        guard v < LogCatalogue.recordVersion else { return self }
        var copy = self
        copy.v = LogCatalogue.recordVersion
        copy.source = source
        copy.env = env
        return copy
    }
}

// MARK: - Policy

enum LogPolicy {
    #if DEV
    /// The `Dev` build configuration (develop → TestFlight): debug level, uploads always.
    static let isDevBuild = true
    #else
    static let isDevBuild = false
    #endif

    #if DEBUG || DEV
    /// Debug or Dev builds: debug level by default, the "Logs" viewer, user text in logs.
    static let isDeveloperBuild = true
    #else
    static let isDeveloperBuild = false
    #endif

    /// Search, Ask and plan text may be logged (Debug and Dev builds only; production logs lengths).
    static var logsUserText: Bool { isDeveloperBuild }

    /// The level kept on disk (the ring buffer files, the viewer) without debug mode: `debug` in
    /// Debug and Dev builds, errors only (`error`, `fault`) in production.
    static func captureLevel(developerBuild: Bool) -> LogLevel {
        developerBuild ? .debug : .error
    }

    static var baseLevel: LogLevel { captureLevel(developerBuild: isDeveloperBuild) }

    /// Production also keeps the last records at this level and above in memory, as breadcrumbs
    /// for an error upload (spec §4). Trace never.
    static let breadcrumbLevel: LogLevel = .debug

    /// Production uploads a record at this level or above with its breadcrumbs.
    static let errorUploadLevel: LogLevel = .warning

    /// Debug mode lasts this long. It captures from the moment it is turned on (no pre-roll).
    static let debugModeDuration: TimeInterval = 10 * 60

    /// `env` of every record: "prod" only for Release builds talking to the production server.
    static func env(developerBuild: Bool, serverHost: String) -> String {
        !developerBuild && serverHost == "attnd.app" ? "prod" : "dev"
    }
}

// MARK: - Context

/// The context of the current task: the API call that runs (`APIClient.perform` sets it), so
/// every line logged meanwhile carries its `req_id`, as the server's lines do.
enum LogContext {
    @TaskLocal static var requestId: String?
    /// True inside a log upload: what it logs (its token, its request) never starts an error upload.
    @TaskLocal static var isUploading = false

    /// 16 random lower-case hex characters (`session_id`, `anon_id`).
    static func randomHex16() -> String {
        var generator = SystemRandomNumberGenerator()
        return randomHex16(using: &generator)
    }

    static func randomHex16<G: RandomNumberGenerator>(using generator: inout G) -> String {
        let value = generator.next() as UInt64
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }

    static func isHex16(_ text: String) -> Bool {
        text.count == 16 && text.allSatisfy { $0.isHexDigit && !$0.isUppercase }
    }
}

/// `anon_id`: 16 random hex made on the first launch of each calendar month (UTC) and kept until
/// the month ends. Never derived from the device id; never in support info or usage counts.
enum AnonymousID {
    /// "2026-11" for a date (UTC).
    static func month(of date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 1970, parts.month ?? 1)
    }

    /// The first instant of the next month (UTC): when the id changes.
    static func monthEnd(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
        return calendar.date(byAdding: .month, value: 1, to: start) ?? date.addingTimeInterval(31 * 86_400)
    }

    /// The stored id when it was made this month, else a new one (`changed` = store it).
    static func resolve(storedId: String?, storedMonth: String?, now: Date,
                        make: () -> String = LogContext.randomHex16) -> (id: String, month: String, changed: Bool) {
        let current = month(of: now)
        if let storedId, LogContext.isHex16(storedId), storedMonth == current {
            return (storedId, current, false)
        }
        return (make(), current, true)
    }
}

// MARK: - Production error uploads (spec §4)

/// The last records (breadcrumbs) and the lines waiting for the next error upload. Records at
/// warning or above (not the logging system's own) start an upload of themselves plus up to 50
/// records before them, each marked `crumb: true`; more within the debounce join the same burst,
/// which `uploads(_:)` splits into requests the server takes (≤ 51 entries each).
struct ErrorReportBuffer: Sendable {
    /// Most entries the server takes in one error upload: one error and the 50 crumbs before it
    /// (attnd-web `diagnostics/ingest.py` `ERROR_UPLOAD_MAX`; more is a 413).
    static let maxUploadEntries = LogCatalogue.breadcrumbs + 1

    var capacity = LogCatalogue.breadcrumbs
    /// Most lines one burst keeps (the newest), so a long burst costs a few uploads at most.
    var maxPending = 300
    private(set) var crumbs: [LogRecord] = []
    private(set) var pending: [LogRecord] = []

    init(capacity: Int = LogCatalogue.breadcrumbs) {
        self.capacity = capacity
    }

    /// Whether a record of this event at this level starts (or joins) an error upload.
    static func triggers(level: LogLevel, category: LogCategory, crumb: Bool? = nil) -> Bool {
        level >= LogPolicy.errorUploadLevel && category != .logging && crumb != true
    }

    /// Notes one record; true when it triggered (the caller schedules the debounced upload).
    @discardableResult
    mutating func note(_ record: LogRecord) -> Bool {
        let trigger = Self.triggers(level: record.level, category: record.cat, crumb: record.crumb)
        if trigger {
            let after = pending.last?.seq ?? Int.min
            for crumb in crumbs where crumb.seq > after {
                var line = crumb
                line.crumb = true
                pending.append(line)
            }
            pending.append(record)
            if pending.count > maxPending { pending.removeFirst(pending.count - maxPending) }
            crumbs.removeAll()
        } else if record.level >= LogPolicy.breadcrumbLevel {
            crumbs.append(record)
            if crumbs.count > capacity { crumbs.removeFirst(crumbs.count - capacity) }
        }
        return trigger
    }

    /// The lines of the next upload (they leave the buffer).
    mutating func takePending() -> [LogRecord] {
        defer { pending.removeAll() }
        return pending
    }

    /// A burst's lines (oldest first) as the uploads the server takes (spec §4): each error with
    /// the crumbs before it (the oldest cut past `maxEntries - 1`), consecutive errors packed into
    /// one upload while it stays at `maxEntries` or fewer. Crumbs after the last error are dropped.
    static func uploads(_ lines: [LogRecord], maxEntries: Int = maxUploadEntries) -> [[LogRecord]] {
        let limit = max(1, maxEntries)
        var uploads: [[LogRecord]] = []
        var group: [LogRecord] = []
        for line in lines {
            group.append(line)
            guard line.crumb != true else { continue }
            if group.count > limit { group.removeFirst(group.count - limit) }
            if let last = uploads.last, last.count + group.count <= limit {
                uploads[uploads.count - 1].append(contentsOf: group)
            } else {
                uploads.append(group)
            }
            group = []
        }
        return uploads
    }
}

/// At most 20 error uploads per hour (persisted, so a crash loop can't flood the server).
struct ErrorUploadBudget: Sendable, Hashable {
    static let perHour = 20
    /// Times (seconds since 1970) of the uploads of the last hour.
    var sent: [Double] = []

    /// Spends one upload now when the hour allows it.
    mutating func spend(now: Date, limit: Int = ErrorUploadBudget.perHour) -> Bool {
        let cutoff = now.timeIntervalSince1970 - 3600
        sent.removeAll { $0 <= cutoff || $0 > now.timeIntervalSince1970 + 60 }
        guard sent.count < limit else { return false }
        sent.append(now.timeIntervalSince1970)
        return true
    }
}

// MARK: - Upload body (v2)

/// Body of `POST /api/v2/diagnostics/logs/` (gzip): the header fields, then `entries` spliced in
/// from the stored lines unchanged. `reason` "dev" / "debug_mode" carry the debug code as
/// `session`; "error" (production) carries none, only `anon_id` and `session_id`.
struct LogUploadHeader: Encodable, Sendable {
    var v = LogCatalogue.recordVersion
    var source = "ios"
    var env: String
    var reason: String
    var anonId: String?
    var sessionId: String?
    var app: String
    var build: String
    var os: String
    var model: String
    var session: String?

    enum CodingKeys: String, CodingKey {
        case v, source, env, reason, app, build, os, model, session
        case anonId = "anon_id"
        case sessionId = "session_id"
    }

    /// `{"v":2,…,"entries":[<line>,<line>]}`
    func body(lines: [Data]) -> Data? {
        guard var head = try? JSONEncoder().encode(self), head.last == UInt8(ascii: "}") else { return nil }
        head.removeLast()
        head.append(contentsOf: Array(#","entries":["#.utf8))
        for (index, line) in lines.enumerated() {
            if index > 0 { head.append(UInt8(ascii: ",")) }
            head.append(line)
        }
        head.append(contentsOf: Array("]}".utf8))
        return head
    }
}

// MARK: - Redaction (unit-tested: AttndTests/LoggingTests.swift, LogCatalogueTests.swift)

enum LogRedaction {

    /// A URL or API path as a template: no scheme/host, no query or fragment, ids → `{id}`.
    /// "https://attnd.app/api/v2/events/5/bundle/?x=1" → "/api/v2/events/{id}/bundle/";
    /// "events/nearby/?lat=30.2&lng=-97.7" → "events/nearby/".
    static func pathTemplate(_ raw: String) -> String {
        var path = Substring(raw)
        if let scheme = path.range(of: "://") {
            let rest = path[scheme.upperBound...]
            path = rest.firstIndex(of: "/").map { rest[$0...] } ?? "/"
        }
        if let cut = path.firstIndex(where: { $0 == "?" || $0 == "#" }) {
            path = path[..<cut]
        }
        return path.split(separator: "/", omittingEmptySubsequences: false)
            .map { isIdentifier($0) ? "{id}" : String($0) }
            .joined(separator: "/")
    }

    /// A path segment that names one thing: digits, a UUID, a long hex string, an email or a
    /// `D-XXXXX` debug code. API names ("v2", "events", "bundle") stay.
    static func isIdentifier(_ segment: Substring) -> Bool {
        guard !segment.isEmpty else { return false }
        if segment.allSatisfy({ $0.isASCII && $0.isNumber }) { return true }
        if segment.contains("@") { return true }
        if UUID(uuidString: String(segment)) != nil { return true }
        if segment.count >= 16, segment.allSatisfy({ $0.isHexDigit }) { return true }
        return false
    }

    /// Fields for text the user typed (search, Ask, plan requests): its length, and the text
    /// itself only when `includeText` (Debug and Dev builds).
    static func textFields(_ text: String, key: String = "query", includeText: Bool = LogPolicy.logsUserText) -> LogFields {
        var fields: LogFields = ["\(key)_len": .int(text.count)]
        if includeText { fields[key] = .string(text) }
        return fields
    }

    /// A latitude or longitude rounded to 0.01° (about 1 km).
    static func coordinate(_ degrees: Double) -> Double {
        (degrees * 100).rounded() / 100
    }

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Constant patterns (LoggingTests exercises every one).
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    // NSRegularExpression is immutable and thread-safe once made (Sendable).
    private static let rules: [(NSRegularExpression, String)] = [
        // URL queries can carry anything (q=, tokens): keep scheme, host and path.
        (regex(#"(https?://[^\s?#]+)[?#][^\s]*"#), "$1"),
        (regex(#"\bbearer\s+[A-Za-z0-9._~+/=-]+"#), "Bearer <redacted>"),
        // JWTs (attestation tokens).
        (regex(#"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*"#), "<token>"),
        (regex(#"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#), "<email>"),
        // Device ids are UUIDs.
        (regex(#"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#), "<uuid>"),
        // APNs / Live Activity push tokens and other long hex secrets.
        (regex(#"\b[0-9a-f]{32,}\b"#), "<hex>"),
        // API keys handed around as "key=…" / "token: …".
        (regex(#"\b(api[_-]?key|token|secret|password)(["']?\s*[:=]\s*["']?)[^\s"',&]+"#), "$1$2<redacted>"),
    ]

    /// Removes secrets and identifiers from free text: URL queries, bearer tokens, JWTs,
    /// emails, UUIDs (device ids), long hex strings (push tokens) and `key=value` secrets.
    static func scrub(_ text: String) -> String {
        guard text.count >= 6 else { return text }
        var result = text
        for (expression, template) in rules {
            let range = NSRange(result.startIndex..., in: result)
            guard expression.firstMatch(in: result, range: range) != nil else { continue }
            result = expression.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    private static let lengthWords: Set<String> = ["len", "length", "count", "chars", "words"]
    private static let urlKeys: Set<String> = ["url", "path", "href", "uri", "link"]
    private static let coordinateKeys: Set<String> = ["lat", "lng", "lon", "latitude", "longitude"]

    /// "pushToken" / "push_token" / "push-token" → ["push", "token"] (the server's `_words`).
    static func words(_ key: String) -> [String] {
        var spaced = ""
        var previous: Character?
        for character in key {
            if character.isUppercase, let previous, previous.isLowercase || previous.isNumber { spaced.append("_") }
            spaced.append(character)
            previous = character
        }
        return spaced.lowercased().split(whereSeparator: { "_-. ".contains($0) }).map(String.init)
    }

    /// A field key that must never be sent (the catalogue's `sensitive_keys`, and its `text_keys`
    /// unless typed text may be logged); lengths ("query_len") always may. As the server's
    /// `records._sensitive`, so both drop the same keys.
    static func isSensitiveKey(_ key: String, allowText: Bool) -> Bool {
        // `has_*` keys are true/false flags (has_push_token), never the value itself (catalogue flag_prefixes).
        if LogCatalogue.flagPrefixes.contains(where: { key.lowercased().hasPrefix($0) }) { return false }
        let parts = words(key)
        if parts.contains(where: { lengthWords.contains($0) }) { return false }
        let joined = parts.joined(separator: "_")
        let keys = allowText ? LogCatalogue.sensitiveKeys : LogCatalogue.sensitiveKeys + LogCatalogue.textKeys
        return keys.contains { parts.contains($0) || joined == $0 || joined.hasSuffix("_" + $0) }
    }

    /// The fields as they may be recorded: sensitive keys dropped, strings scrubbed, URL keys
    /// without a query, coordinates rounded to 0.01°.
    static func clean(_ fields: LogFields, allowText: Bool = LogPolicy.logsUserText) -> LogFields {
        var out: LogFields = [:]
        for (key, value) in fields where !isSensitiveKey(key, allowText: allowText) {
            let lower = key.lowercased()
            switch value {
            case .string(let text) where urlKeys.contains(lower):
                let cut = text.firstIndex(where: { $0 == "?" || $0 == "#" }).map { String(text[..<$0]) } ?? text
                out[key] = .string(scrub(cut))
            case .string(let text):
                out[key] = .string(scrub(String(text.prefix(500))))
            case .double(let number) where coordinateKeys.contains(lower):
                out[key] = .double(coordinate(number))
            default:
                out[key] = value
            }
        }
        return out
    }
}
