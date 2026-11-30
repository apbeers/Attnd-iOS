// AppLog.swift
// Attnd (app + App Clip)
//
// Structured logging, record format v2 (API-013 / API-032; the spec is attnd-web docs/shared/logging.md,
// the contract attnd-web diagnostics/log_catalogue.json). One facade for the whole app:
//
//     AppLog.debug(.netRequestFinished, "GET events/{id}/bundle/ 304 in 182 ms", ["status": 304, "ms": .int(ms)])
//     AppLog.log(.storageBundleSaved, "Saved", […])          // at the event's catalogue level
//     AppLog.caught(error, .storage, "save")                  // error.caught at error level
//
//   - Events are `LogEvent` cases (LogCatalogue.generated.swift, generated from the catalogue:
//     never edit it, regenerate with attnd-web `scripts/logging/gen.py --ios`). The category and
//     the default level come from the catalogue.
//   - The level is checked first: the message and fields are autoclosures, built only when the
//     level is captured. Writing (JSON encoding, the file) happens on one serial utility queue.
//   - Records (`LogRecord`, LogModel.swift) carry the process facts (`LogEnvironment`: source,
//     env, app, build, os, model, session_id) and the context (event_id, screen, state, net,
//     req_id from `LogContext.requestId` while an API call runs, anon_id, diag).
//   - Redaction (`LogRedaction`, unit-tested): never search / Ask / plan text in production
//     (lengths only), never tokens, keys, push tokens, emails or the device id / support code;
//     URLs as path templates; coordinates rounded to 0.01°. Done again when a record is made.
//
// Levels and destinations (`LogPolicy`):
//   - Debug and Dev builds: `debug`, kept on disk. Dev builds (the `Dev` configuration, develop →
//     TestFlight) also upload continuously under one persistent debug code per install.
//   - Production (Release): errors only (`error`, `fault`) are kept on disk; the last 50 records
//     at debug and above are kept in memory as breadcrumbs, and every record at warning or above
//     (not the logging system's own) is uploaded with them (`reason: "error"`, spec §4): anonymous
//     (anon_id + session_id, no debug code), debounced, ≤ 20 uploads an hour.
//   - Debug mode (production, user-started from Options → About & support, 10 minutes): `debug`,
//     kept and uploaded under a random code `D-XXXXX`, from the moment it is turned on (nothing
//     from before); it turns itself off at the stored expiry, also across restarts. Never linked
//     to the device id.
//   - Screenshot mode: logs locally only, never uploads.

import Foundation
import Network
import os

extension LogLevel {
    var osLogType: OSLogType {
        switch self {
        case .trace, .debug:     return .debug
        case .info:              return .info
        case .notice, .warning:  return .default
        case .error:             return .error
        case .fault:             return .fault
        }
    }
}

/// The process facts every record carries (no identifiers but the per-launch `session_id`).
struct LogEnvironment: Sendable, Hashable {
    var source = "ios"
    /// "prod" (Release builds on the production server) or "dev".
    var env: String
    var app: String
    var build: String
    var os: String
    var model: String
    var isAppClip: Bool
    /// Random per launch (16 hex).
    var sessionId: String

    static let current: LogEnvironment = {
        let bundle = Bundle.main
        let version = ProcessInfo.processInfo.operatingSystemVersion
        var os = "iOS \(version.majorVersion).\(version.minorVersion)"
        if version.patchVersion > 0 { os += ".\(version.patchVersion)" }
        return LogEnvironment(
            env: LogPolicy.env(developerBuild: LogPolicy.isDeveloperBuild, serverHost: APIClient.serverHost),
            app: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
            os: os,
            model: SupportInfo.deviceModelIdentifier(),
            isAppClip: bundle.bundleIdentifier?.hasSuffix(".clip") ?? false,
            sessionId: LogContext.randomHex16()
        )
    }()
}

// MARK: - Redaction of errors (the rest is in LogModel.swift)

extension LogRedaction {

    /// `error.caught` fields: the error's domain, code and type (and the API error's kind).
    static func errorFields(_ error: Error) -> LogFields {
        let ns = error as NSError
        var fields: LogFields = [
            "domain": .string(ns.domain),
            "code": .int(ns.code),
            "type": .string(String(describing: type(of: error))),
        ]
        if let api = error as? APIError { fields["kind"] = .string(api.logKind) }
        if let url = error as? URLError { fields["url_error"] = .string(LogRedaction.urlErrorKind(url)) }
        return fields
    }

    /// The record's `error` object for a caught error.
    static func errorInfo(_ error: Error, where context: String) -> LogErrorInfo {
        let ns = error as NSError
        // Foundation's error structs report their bridged class ("NSError") through `type(of:)` once they are
        // an `Error` existential, so name them directly.
        let typeName: String
        switch error {
        case is URLError: typeName = "URLError"
        case is CocoaError: typeName = "CocoaError"
        case is POSIXError: typeName = "POSIXError"
        case is DecodingError: typeName = "DecodingError"
        case is EncodingError: typeName = "EncodingError"
        default: typeName = String(describing: type(of: error))
        }
        return LogErrorInfo(type: typeName, code: ns.code, domain: ns.domain, where: context)
    }

    /// `net.request.failed`'s `error` for a URLError: "timeout", "offline", "dns", "tls",
    /// "cancelled" or "other" (the catalogue).
    static func urlErrorKind(_ error: URLError) -> String {
        switch error.code {
        case .timedOut:
            return "timeout"
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
             .cannotConnectToHost, .callIsActive:
            return "offline"
        case .cannotFindHost, .dnsLookupFailed:
            return "dns"
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected,
             .clientCertificateRequired:
            return "tls"
        case .cancelled:
            return "cancelled"
        default:
            return "other"
        }
    }
}

// MARK: - Facade

enum AppLog {
    static let subsystem = "com.arcu.Attnd"

    /// At launch (AttndApp init): network state, Dev-build uploads, a debug mode that is still
    /// running. Safe to call more than once.
    static func start() { LogCore.shared.start() }

    /// Whether `level` is captured right now. `log` checks it first.
    static func isEnabled(_ level: LogLevel) -> Bool { LogCore.shared.isEnabled(level) }

    /// At the event's catalogue level.
    static func log(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(event.defaultLevel, event, msg(), fields())
    }

    static func log(
        _ level: LogLevel, _ event: LogEvent,
        _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]
    ) {
        let core = LogCore.shared
        guard core.isEnabled(level) else { return }
        core.emit(level, event.category, event.rawValue, msg(), fields(), error: nil)
    }

    static func trace(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.trace, event, msg(), fields())
    }

    static func debug(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.debug, event, msg(), fields())
    }

    static func info(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.info, event, msg(), fields())
    }

    static func notice(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.notice, event, msg(), fields())
    }

    static func warning(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.warning, event, msg(), fields())
    }

    static func error(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.error, event, msg(), fields())
    }

    static func fault(_ event: LogEvent, _ msg: @autoclosure () -> String = "", _ fields: @autoclosure () -> LogFields = [:]) {
        log(.fault, event, msg(), fields())
    }

    /// Every caught error: `error.caught` in the category of the code that caught it, with its
    /// domain, code and type, where it happened, and the record's `error` object. At `error` level
    /// (so production uploads it); pass `level: .warning` (or lower) only for a failure that is
    /// expected and handled.
    static func caught(
        _ error: Error, _ cat: LogCategory, _ context: String,
        level: LogLevel = .error, _ fields: @autoclosure () -> LogFields = [:]
    ) {
        let core = LogCore.shared
        guard core.isEnabled(level) else { return }
        let all = LogRedaction.errorFields(error)
            .merging(fields()) { _, new in new }
            .merging(["where": .string(context)]) { _, new in new }
        core.emit(level, cat, LogEvent.errorCaught.rawValue, "\(context): \(error.localizedDescription)", all,
                  error: LogRedaction.errorInfo(error, where: context))
    }

    /// The debug code sent as `X-Diag-Session` while logs are uploaded (nil otherwise).
    static var diagSession: String? { LogCore.shared.uploadSession?.code }

    /// The scene went to the foreground or background (records' `state`).
    static func setForeground(_ foreground: Bool) { LogCore.shared.setForeground(foreground) }

    /// The joined event (records' `event_id`).
    static func setEventId(_ eventId: Int?) { LogCore.shared.setEventId(eventId) }

    /// The screen shown (records' `screen`). Logging `ui.screen` sets it too.
    static func setScreen(_ screen: String?) { LogCore.shared.setScreen(screen) }

    /// Uploads what is pending now (the app is going to the background).
    static func flush() {
        if LogCore.shared.uploadSession != nil {
            Task.detached(priority: .utility) { await LogUploader.shared.uploadPending() }
        } else if LogCore.shared.hasPendingErrorUpload {
            Task.detached(priority: .utility) { await LogUploader.shared.uploadErrors() }
        }
    }
}

// MARK: - Core

/// Upload state: the debug code and why logs are uploaded.
struct LogUploadSession: Sendable, Hashable {
    var code: String
    /// "dev" (Dev builds, always) or "debug_mode" (production, user-started, 10 minutes).
    var reason: String
}

/// What Options shows about debug logging.
struct DebugModeStatus: Sendable, Hashable {
    var code: String
    /// When debug mode turns itself off; nil in Dev builds (always on).
    var until: Date?
}

/// The facade's shared state: levels, record context, the upload session, the production
/// breadcrumbs. Thread-safe (one lock); file work runs on `queue`, which owns `store`.
final class LogCore: @unchecked Sendable {
    static let shared = LogCore()

    private struct State {
        var seq: Int
        /// Kept on disk (and the system log) at this level and above.
        var diskLevel: LogLevel
        /// Production: breadcrumbs and error uploads (not in Debug / Dev builds or screenshot mode).
        var collectsCrumbs: Bool
        var foreground = true
        var net = "none"
        var eventId: Int?
        var screen: String?
        var anonId: String
        var anonMonthEnd: Date
        var session: LogUploadSession?
        var debugUntil: Date?
        var started = false
        var errors = ErrorReportBuffer()
        var errorUploadScheduled = false

        /// Captured at all: what goes to disk, plus the breadcrumbs in production.
        var captureLevel: LogLevel {
            collectsCrumbs && session == nil ? min(diskLevel, LogPolicy.breadcrumbLevel) : diskLevel
        }
    }

    private enum Keys {
        static let devCode = "log.devCode"
        static let debugCode = "log.debugMode.code"
        static let debugUntil = "log.debugMode.until"
        static let debugSince = "log.debugMode.since"
        static let cursor = "log.upload.cursor"
        static let anonId = "log.anon.id"
        static let anonMonth = "log.anon.month"
        static let errorUploads = "log.errorUploads"
    }

    /// The pause before an error upload, so a burst is one upload.
    static let errorUploadDelay: Duration = .seconds(2)

    let environment = LogEnvironment.current
    /// Serial queue owning `store` (encoding, the ring buffer files, pending uploads).
    let queue = DispatchQueue(label: "com.arcu.Attnd.log", qos: .utility)
    /// Only touched on `queue`.
    let store: LogStore

    private let lock = NSLock()
    private var state: State
    private let loggers: [LogCategory: Logger]
    private let pathMonitor = NWPathMonitor()
    private let timestamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    /// `mono_ms` counts from here (the first log call of the process, at launch).
    private let launchInstant = ContinuousClock.now

    init(directory: URL? = LogStore.defaultDirectory) {
        let store = LogStore(directory: directory)
        self.store = store
        let now = Date.now
        let anon = Self.storedAnonymousID(now: now)
        state = State(
            seq: store.lastSequence(), diskLevel: LogPolicy.baseLevel,
            collectsCrumbs: !LogPolicy.isDeveloperBuild && !ScreenshotMode.isActive,
            anonId: anon, anonMonthEnd: AnonymousID.monthEnd(after: now)
        )
        var loggers: [LogCategory: Logger] = [:]
        for category in LogCategory.allCases {
            loggers[category] = Logger(subsystem: AppLog.subsystem, category: category.rawValue)
        }
        self.loggers = loggers
        // A cursor ahead of the files (they were deleted) would skip everything new.
        if Self.cursor > state.seq { Self.cursor = state.seq }
    }

    /// This month's `anon_id` (made and stored on the month's first launch).
    private static func storedAnonymousID(now: Date) -> String {
        let defaults = UserDefaults.standard
        let resolved = AnonymousID.resolve(
            storedId: defaults.string(forKey: Keys.anonId), storedMonth: defaults.string(forKey: Keys.anonMonth), now: now
        )
        if resolved.changed {
            defaults.set(resolved.id, forKey: Keys.anonId)
            defaults.set(resolved.month, forKey: Keys.anonMonth)
        }
        return resolved.id
    }

    // MARK: Capture

    func isEnabled(_ level: LogLevel) -> Bool {
        lock.withLock { level >= state.captureLevel }
    }

    func emit(_ level: LogLevel, _ cat: LogCategory, _ event: String, _ msg: String, _ fields: LogFields, error: LogErrorInfo?) {
        let now = Date()
        let mono = Int64((ContinuousClock.now - launchInstant).wholeMilliseconds)
        let text = LogRedaction.scrub(String(msg.prefix(2000)))
        let clean: LogFields? = fields.isEmpty ? nil : LogRedaction.clean(fields)
        let requestId = LogContext.requestId
        let uploading = LogContext.isUploading
        let env = environment
        let stamp = timestamp.format(now)
        if now >= lock.withLock({ state.anonMonthEnd }) { rotateAnonymousID(now: now) }
        let (record, toDisk, scheduleUpload) = lock.withLock { () -> (LogRecord, Bool, Bool) in
            state.seq += 1
            if event == LogEvent.uiScreen.rawValue, case .string(let name)? = clean?["name"] { state.screen = name }
            let record = LogRecord(
                ts: stamp, monoMs: mono, seq: state.seq, level: level, cat: cat, event: event, msg: text, f: clean,
                error: error, source: env.source, env: env.env, app: env.app, build: env.build, os: env.os, model: env.model,
                state: state.foreground ? "fg" : "bg", net: state.net, eventId: state.eventId, reqId: requestId,
                sessionId: env.sessionId, anonId: state.anonId, diag: state.session?.code, screen: state.screen
            )
            var schedule = false
            if state.collectsCrumbs, state.session == nil {
                // A record logged by an upload itself (its token, its request) is a breadcrumb only.
                var noted = record
                if uploading { noted.crumb = true }
                if state.errors.note(noted), !state.errorUploadScheduled {
                    state.errorUploadScheduled = true
                    schedule = true
                }
            }
            return (record, level >= state.diskLevel, schedule)
        }
        if toDisk {
            systemLog(record)
            queue.async { self.store.append(record) }
        }
        if scheduleUpload {
            Task.detached(priority: .utility) {
                try? await Task.sleep(for: LogCore.errorUploadDelay)
                await LogUploader.shared.uploadErrors()
            }
        }
    }

    private func rotateAnonymousID(now: Date) {
        let id = LogContext.randomHex16()
        let defaults = UserDefaults.standard
        defaults.set(id, forKey: Keys.anonId)
        defaults.set(AnonymousID.month(of: now), forKey: Keys.anonMonth)
        lock.withLock {
            state.anonId = id
            state.anonMonthEnd = AnonymousID.monthEnd(after: now)
        }
    }

    private func systemLog(_ record: LogRecord) {
        guard let logger = loggers[record.cat] else { return }
        let fields = record.compactFields
        let text = fields.isEmpty ? record.msg : "\(record.msg) \(fields)"
        // The text is already scrubbed; it is still kept private in production builds.
        if LogPolicy.isDeveloperBuild {
            logger.log(level: record.level.osLogType, "\(record.event, privacy: .public) \(text, privacy: .public)")
        } else {
            logger.log(level: record.level.osLogType, "\(record.event, privacy: .public) \(text, privacy: .private)")
        }
    }

    // MARK: Production error uploads

    var hasPendingErrorUpload: Bool { lock.withLock { !state.errors.pending.isEmpty } }

    /// The lines of the next error upload (they leave the buffer).
    func takeErrorUpload() -> [LogRecord] {
        lock.withLock {
            state.errorUploadScheduled = false
            return state.errors.takePending()
        }
    }

    /// Spends one of the hour's 20 error uploads (stored across launches); false when none is left.
    func spendErrorUpload(now: Date = .now) -> Bool {
        lock.withLock {
            let defaults = UserDefaults.standard
            var budget = ErrorUploadBudget(sent: defaults.array(forKey: Keys.errorUploads) as? [Double] ?? [])
            let allowed = budget.spend(now: now)
            defaults.set(budget.sent, forKey: Keys.errorUploads)
            return allowed
        }
    }

    // MARK: Context

    func setForeground(_ foreground: Bool) {
        lock.withLock { state.foreground = foreground }
    }

    func setEventId(_ eventId: Int?) {
        lock.withLock { state.eventId = eventId }
    }

    func setScreen(_ screen: String?) {
        lock.withLock { state.screen = screen }
    }

    var anonymousID: String { lock.withLock { state.anonId } }

    private func setNet(_ net: String, constrained: Bool, expensive: Bool) {
        let changed = lock.withLock { () -> Bool in
            guard state.net != net else { return false }
            state.net = net
            return true
        }
        if changed {
            AppLog.info(.netReachability, "Network: \(net)", [
                "net": .string(net), "constrained": .bool(constrained), "expensive": .bool(expensive),
            ])
        }
    }

    // MARK: Sessions (Dev builds, debug mode)

    var uploadSession: LogUploadSession? { lock.withLock { state.session } }

    var debugStatus: DebugModeStatus? {
        lock.withLock { state.session.map { DebugModeStatus(code: $0.code, until: state.debugUntil) } }
    }

    func start() {
        let first = lock.withLock { () -> Bool in
            guard !state.started else { return false }
            state.started = true
            return true
        }
        guard first else { return }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let net: String
            if path.status != .satisfied {
                net = "none"
            } else if path.usesInterfaceType(.wifi) {
                net = "wifi"
            } else if path.usesInterfaceType(.cellular) {
                net = "cell"
            } else {
                net = "other"
            }
            self?.setNet(net, constrained: path.isConstrained, expensive: path.isExpensive)
        }
        pathMonitor.start(queue: queue)

        guard !ScreenshotMode.isActive else { return }
        let defaults = UserDefaults.standard
        if LogPolicy.isDevBuild {
            let code: String
            if let saved = defaults.string(forKey: Keys.devCode), DebugCode.isValid(saved) {
                code = saved
            } else {
                code = DebugCode.generate()
                defaults.set(code, forKey: Keys.devCode)
            }
            activate(LogUploadSession(code: code, reason: "dev"), until: nil, since: nil)
            return
        }
        let until = defaults.object(forKey: Keys.debugUntil) as? Double
        if let until, let code = defaults.string(forKey: Keys.debugCode), Date(timeIntervalSince1970: until) > .now {
            let since = (defaults.object(forKey: Keys.debugSince) as? Double).map(Date.init(timeIntervalSince1970:))
            activate(LogUploadSession(code: code, reason: "debug_mode"), until: Date(timeIntervalSince1970: until), since: since)
            AppLog.notice(.loggingDebugMode, "Debug mode still on after a restart", [
                "on": true, "reason": "restart", "minutes": .int(Int((until - Date.now.timeIntervalSince1970) / 60)),
            ])
        } else if until != nil {
            clearDebugDefaults()
        }
    }

    /// Options → "Turn on debug logging for 10 minutes" (production builds).
    @discardableResult
    func startDebugMode(now: Date = .now) -> DebugModeStatus? {
        guard !LogPolicy.isDevBuild, !ScreenshotMode.isActive else { return debugStatus }
        if let status = debugStatus { return status }
        let code = DebugCode.generate()
        let until = now.addingTimeInterval(LogPolicy.debugModeDuration)
        // From now on only: production keeps no pre-roll of what came before.
        let since = now
        let defaults = UserDefaults.standard
        defaults.set(code, forKey: Keys.debugCode)
        defaults.set(until.timeIntervalSince1970, forKey: Keys.debugUntil)
        defaults.set(since.timeIntervalSince1970, forKey: Keys.debugSince)
        activate(LogUploadSession(code: code, reason: "debug_mode"), until: until, since: since)
        AppLog.notice(.loggingDebugMode, "Debug mode on for 10 minutes", [
            "on": true, "reason": "user", "minutes": .int(Int(LogPolicy.debugModeDuration / 60)),
        ])
        return debugStatus
    }

    /// Options → "Turn off", or the 10 minutes are over: back to normal after a last upload.
    func stopDebugMode(expired: Bool = false) {
        guard !LogPolicy.isDevBuild else { return }
        let session = lock.withLock { () -> LogUploadSession? in
            guard let session = state.session, session.reason == "debug_mode" else { return nil }
            return session
        }
        guard let session else { return }
        AppLog.notice(.loggingDebugMode, "Debug mode off", ["on": false, "reason": .string(expired ? "expired" : "user")])
        lock.withLock {
            state.session = nil
            state.debugUntil = nil
            state.diskLevel = LogPolicy.baseLevel
        }
        clearDebugDefaults()
        Task.detached(priority: .utility) {
            await LogUploader.shared.finish(session)
        }
    }

    private func clearDebugDefaults() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: Keys.debugCode)
        defaults.removeObject(forKey: Keys.debugUntil)
        defaults.removeObject(forKey: Keys.debugSince)
    }

    private func activate(_ session: LogUploadSession, until: Date?, since: Date?) {
        lock.withLock {
            state.session = session
            state.debugUntil = until
            state.diskLevel = .debug
            // Everything is uploaded under the session meanwhile: no separate error uploads.
            state.errors = ErrorReportBuffer()
        }
        let cursor = Self.cursor
        let sinceStamp = since.map { timestamp.format($0) }
        let env = environment
        queue.async {
            self.store.beginPending(after: cursor, since: sinceStamp, source: env.source, env: env.env)
        }
        Task.detached(priority: .utility) { await LogUploader.shared.start() }
        if let until {
            let code = session.code
            Task.detached(priority: .utility) {
                let seconds = until.timeIntervalSinceNow
                if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
                // Only the session this timer was made for.
                if LogCore.shared.uploadSession?.code == code { LogCore.shared.stopDebugMode(expired: true) }
            }
        }
    }

    // MARK: Upload cursor (the last uploaded seq)

    static var cursor: Int {
        get { UserDefaults.standard.integer(forKey: Keys.cursor) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.cursor) }
    }

    func acknowledge(through seq: Int) {
        if seq > Self.cursor { Self.cursor = seq }
        queue.async { self.store.acknowledge(through: seq) }
    }

    // MARK: Queue access

    func onQueue<T: Sendable>(_ body: @escaping @Sendable (LogStore) -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: body(self.store)) }
        }
    }

    /// Everything on disk, oldest first (the viewer).
    func records() async -> [LogRecord] {
        await onQueue { $0.records() }
    }
}

// MARK: - Signposts (Instruments: subsystem com.arcu.Attnd, category perf)

enum AppSignpost {
    static let signposter = OSSignposter(subsystem: AppLog.subsystem, category: "perf")
    /// The same intervals on Points of Interest, so Instruments' Time Profiler shows them by default.
    static let pointsOfInterest = OSSignposter(subsystem: AppLog.subsystem, category: .pointsOfInterest)

    /// The intervals (Instruments name; `perf.signpost` `name` from LOG_EVENTS.md).
    enum Name: String, Sendable {
        case launch
        case bundleFetch = "bundle_fetch"
        case planner
        case mapFirstRender = "map_first_render"
        // Main-thread audit (batch 7).
        case bundleApply = "bundle_apply"
        case bundleSave = "bundle_save"
        case searchIndex = "search_index"

        var signpostName: StaticString {
            switch self {
            case .bundleApply:    return "bundle apply"
            case .bundleSave:     return "bundle save"
            case .searchIndex:    return "search index"
            case .launch:         return "launch"
            case .bundleFetch:    return "bundle fetch"
            case .planner:        return "planner"
            case .mapFirstRender: return "map first render"
            }
        }
    }

    /// One running interval: begin and end it in the same flow.
    struct Interval: @unchecked Sendable {
        let name: Name
        let state: OSSignpostIntervalState
        let poiState: OSSignpostIntervalState
        let started: ContinuousClock.Instant

        var elapsedMs: Int { (ContinuousClock.now - started).wholeMilliseconds }
    }

    static func begin(_ name: Name) -> Interval {
        MainThreadWatchdog.noteBegin(name.rawValue)
        let id = signposter.makeSignpostID()
        let poiID = pointsOfInterest.makeSignpostID()
        return Interval(name: name,
                        state: signposter.beginInterval(name.signpostName, id: id),
                        poiState: pointsOfInterest.beginInterval(name.signpostName, id: poiID),
                        started: .now)
    }

    /// Ends the interval and logs `perf.signpost` (name, ms). Returns the milliseconds.
    @discardableResult
    static func end(_ interval: Interval, _ fields: @autoclosure () -> LogFields = [:]) -> Int {
        signposter.endInterval(interval.name.signpostName, interval.state)
        pointsOfInterest.endInterval(interval.name.signpostName, interval.poiState)
        MainThreadWatchdog.noteEnd(interval.name.rawValue)
        let ms = interval.elapsedMs
        AppLog.debug(.perfSignpost, "\(interval.name.rawValue) in \(ms) ms",
                     fields().merging(["name": .string(interval.name.rawValue), "ms": .int(ms)]) { _, new in new })
        return ms
    }
}

extension Duration {
    /// Whole milliseconds (rounded down).
    var wholeMilliseconds: Int {
        let parts = components
        return Int(parts.seconds) * 1000 + Int(parts.attoseconds / 1_000_000_000_000_000)
    }
}

// MARK: - Launch timing

/// Cold launch = process start (or the App's init when iOS pre-warmed the process) → first
/// frame of the root view; warm launch = the scene leaving the background → active.
/// Logged as `lifecycle.launch` and counted as `perf_launch_cold` / `perf_launch_warm` (API-014;
/// the app and the App Clip alike).
@MainActor
enum LaunchTiming {
    private static var signpost: AppSignpost.Interval?
    private static var appInitAt: Date?
    private static var reported = false
    private static var wasInBackground = false
    private static var resumeStart: ContinuousClock.Instant?
    private static var backgroundAt: Date?
    private static var foregroundAt = Date.now

    /// The App's init (before the first scene).
    static func appDidInit() {
        guard appInitAt == nil else { return }
        appInitAt = .now
        signpost = AppSignpost.begin(.launch)
    }

    /// The root view's first frame.
    static func firstFrame() {
        guard !reported else { return }
        reported = true
        let start = isPrewarmed ? appInitAt : (processStartDate() ?? appInitAt)
        let ms = start.map { max(0, Int(Date.now.timeIntervalSince($0) * 1000)) } ?? 0
        if let signpost { AppSignpost.end(signpost, ["kind": "cold"]) }
        signpost = nil
        AppLog.info(.lifecycleLaunch, "Cold launch in \(ms) ms",
                    ["kind": "cold", "ms": .int(ms), "prewarmed": .bool(isPrewarmed)])
        PerfMetrics.shared.record(.perfLaunchCold, detail: PerfBucket.launch(ms: ms))
    }

    /// The scene phase changed (AppRootView).
    static func scenePhaseChanged(background: Bool, active: Bool) {
        if background {
            if !wasInBackground {
                AppLog.info(.lifecycleBackground, "To the background",
                            ["fg_s": .int(Int(Date.now.timeIntervalSince(foregroundAt)))])
                backgroundAt = .now
            }
            wasInBackground = true
            resumeStart = nil
            return
        }
        if wasInBackground, resumeStart == nil {
            resumeStart = .now
        }
        guard active, wasInBackground, let resumeStart else { return }
        wasInBackground = false
        let ms = (ContinuousClock.now - resumeStart).wholeMilliseconds
        self.resumeStart = nil
        foregroundAt = .now
        AppLog.info(.lifecycleForeground, "Back in the foreground",
                    ["since_bg_s": .int(backgroundAt.map { Int(Date.now.timeIntervalSince($0)) } ?? 0)])
        AppLog.info(.lifecycleLaunch, "Warm launch in \(ms) ms", ["kind": "warm", "ms": .int(ms)])
        PerfMetrics.shared.record(.perfLaunchWarm, detail: PerfBucket.launch(ms: ms))
    }

    /// iOS may start the process ahead of the user's tap ("pre-warming").
    static var isPrewarmed: Bool {
        ProcessInfo.processInfo.environment["ActivePrewarm"] == "1"
    }

    /// When the kernel started this process.
    nonisolated static func processStartDate() -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0 else { return nil }
        let started = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(started.tv_sec) + TimeInterval(started.tv_usec) / 1_000_000)
    }
}

// MARK: - Main-thread watchdog (batch 7; Debug and Dev builds only)

/// A background thread asks the main queue for a reply every 50 ms; when the main thread takes
/// longer than 100 ms to answer, the stall is logged as `perf.hang` with its length and the
/// signpost interval that was running (`AppSignpost`), so TestFlight logs show where the UI
/// stuttered. Never in Release builds or screenshot mode.
enum MainThreadWatchdog {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var running: [String] = []
    nonisolated(unsafe) private static var started = false

    static func noteBegin(_ name: String) {
        lock.lock(); running.append(name); lock.unlock()
    }

    static func noteEnd(_ name: String) {
        lock.lock()
        if let i = running.lastIndex(of: name) { running.remove(at: i) }
        lock.unlock()
    }

    private static var current: String? {
        lock.lock(); defer { lock.unlock() }
        return running.last
    }

    static func start() {
        #if DEBUG
        lock.lock()
        let first = !started
        started = true
        lock.unlock()
        guard first else { return }
        let thread = Thread {
            let threshold: TimeInterval = 0.1
            while true {
                let sent = Date()
                let signpostAtSend = current
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                if answered.wait(timeout: .now() + threshold) == .timedOut {
                    answered.wait()
                    let ms = Int(Date().timeIntervalSince(sent) * 1000)
                    let signpost = signpostAtSend ?? current
                    AppLog.warning(.perfHang, "Main thread busy for \(ms) ms", {
                        var fields: LogFields = ["ms": .int(ms)]
                        if let signpost { fields["signpost"] = .string(signpost) }
                        return fields
                    }())
                }
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        thread.name = "attnd.watchdog"
        thread.qualityOfService = .utility
        thread.start()
        #endif
    }
}
