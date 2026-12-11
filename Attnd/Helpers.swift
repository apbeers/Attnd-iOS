// Helpers.swift
// Attnd
//
// Small shared utilities: ISO 8601 parsing, event-time-zone formatting,
// hex colours, deep-link parsing, live-update rules (API-007: polling intervals,
// content_updated handling, "last updated" text) and the offline media cache's
// naming / pruning rules. Everything here is pure and testable.

import CryptoKit
import Foundation

// MARK: - ISO 8601 parsing

enum ISODate {
    // ISO8601DateFormatter is documented as thread-safe for parsing.
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// Parses "2026-11-14T13:29:44+00:00", "…44Z", "…44.5Z" and Python's
    /// microsecond form "…44.123456+00:00". Returns nil for anything else.
    /// Parsed strings (perf, batch 7: the same set times repeat across bundles and refreshes).
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Date] = [:]

    static func parse(_ string: String) -> Date? {
        cacheLock.lock()
        let hit = cache[string]
        cacheLock.unlock()
        if let hit { return hit }
        let date = parseUncached(string)
        if let date {
            cacheLock.lock()
            if cache.count > 4096 { cache.removeAll(keepingCapacity: true) }
            cache[string] = date
            cacheLock.unlock()
        }
        return date
    }

    private static func parseUncached(_ string: String) -> Date? {
        if let date = plain.date(from: string) ?? fractional.date(from: string) {
            return date
        }
        // Normalise the fraction to exactly three digits and retry.
        guard let dot = string.firstIndex(of: ".") else { return nil }
        let afterDot = string[string.index(after: dot)...]
        let digits = afterDot.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let millis = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
        let normalised = String(string[..<dot]) + "." + millis + String(afterDot.dropFirst(digits.count))
        return fractional.date(from: normalised)
    }

    static func string(from date: Date) -> String {
        plain.string(from: date)
    }
}

// MARK: - Event-time-zone formatting

/// Formats event times in the event's own time zone, never the device's.
enum EventTimeFormat {

    static func calendar(in timeZone: TimeZone) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.locale = .current
        return cal
    }

    /// "7:30 PM"
    static func time(_ date: Date, in timeZone: TimeZone, locale: Locale = .current) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = timeZone
        style.locale = locale
        return date.formatted(style)
    }

    /// "7:30" (no AM/PM; "19:30" in 24-hour locales): pin subtitles and "Next 8:30 …" lines.
    static func clock(_ date: Date, in timeZone: TimeZone, locale: Locale = .current) -> String {
        var style = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()
        style.timeZone = timeZone
        style.locale = locale
        return ClockText.unpadded(date.formatted(style), locale: locale)
    }

    /// "Sun 10:00" (weekday + clock without AM/PM).
    static func weekdayClock(_ date: Date, in timeZone: TimeZone, locale: Locale = .current) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).hour(.defaultDigits(amPM: .omitted)).minute()
        style.timeZone = timeZone
        style.locale = locale
        return ClockText.unpadded(date.formatted(style), locale: locale)
    }

    /// "7:30 PM" today (in the event's zone), otherwise "Sat 7:30 PM".
    static func shortDayTime(_ date: Date, in timeZone: TimeZone, now: Date = .now, locale: Locale = .current) -> String {
        if calendar(in: timeZone).isDate(date, inSameDayAs: now) {
            return time(date, in: timeZone, locale: locale)
        }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).hour().minute()
        style.timeZone = timeZone
        style.locale = locale
        return date.formatted(style)
    }

    /// "Saturday, Nov 14"
    static func dayTitle(_ date: Date, in timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "Nov 14, 7:30 PM"
    static func dateTime(_ date: Date, in timeZone: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// "7:30 – 9:00 PM"-style range; just the start when there is no end.
    static func range(start: Date?, end: Date?, in timeZone: TimeZone, now: Date = .now) -> String {
        guard let start else { return "Time TBA" }
        let startText = shortDayTime(start, in: timeZone, now: now)
        guard let end, end > start else { return startText }
        return "\(startText) – \(time(end, in: timeZone))"
    }

    /// "Times shown in CST" when the event's zone differs from the device's, else nil.
    static func zoneNote(for timeZone: TimeZone, deviceZone: TimeZone = .current, at date: Date = .now) -> String? {
        guard timeZone.secondsFromGMT(for: date) != deviceZone.secondsFromGMT(for: date) else { return nil }
        let name = timeZone.abbreviation(for: date) ?? timeZone.identifier
        return "Times shown in \(name) (event time)"
    }
}

// MARK: - Hex colours

enum HexColor {
    /// Parses "#RRGGBB" / "RRGGBB" into 0…1 components. Returns nil for anything else.
    static func components(_ hex: String?) -> (red: Double, green: Double, blue: Double)? {
        guard var s = hex?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let value = UInt32(s, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }
}

// MARK: - Deep links / QR codes

enum DeepLink {
    /// `https://attnd.app/join/<event_code>/` → "<event_code>". Only the path is checked; `join` in any case (an
    /// all-caps QR code or a capitalised typed link: attnd-web docs/system/auth-and-links.md → Join links).
    static func eventCode(from url: URL) -> String? {
        // pathComponents for /join/FWFM2026/ → ["/", "join", "FWFM2026"]
        let parts = url.pathComponents
        guard parts.count >= 3, parts[1].lowercased() == "join", !parts[2].isEmpty else { return nil }
        return parts[2]
    }

    /// A scanned QR string: a join URL or a shared plan link (any host), or a bare event code.
    static func eventCode(fromScanned raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed), url.scheme != nil {
            let parts = url.pathComponents.filter { $0 != "/" }
            if let joinIndex = parts.firstIndex(where: { $0.lowercased() == "join" }), parts.indices.contains(joinIndex + 1) {
                return parts[joinIndex + 1]
            }
            // A shared plan's QR code (`/p/<code>/<payload>`, API-015) joins its event.
            if let shared = SharedPlanLink.parse(url) {
                return shared.eventCode
            }
            return nil
        }
        return trimmed
    }

    /// What the launch screen's field joins with: a pasted or typed join link (`http(s)://…`, any case) gives its code,
    /// anything else (a code or an event's name) is looked up as typed.
    static func eventCode(fromTyped raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://") else { return trimmed }
        return eventCode(fromScanned: trimmed) ?? trimmed
    }

    /// The website's "Open in Attnd" button on iPhone (attnd-web `live_on_phone`): Safari doesn't open a Universal
    /// Link to the domain it is showing, so the button uses the app's own scheme. `attnd://join/<code>` and
    /// `attnd://p/<code>/<payload>` become the equivalent `https://attnd.app/…` link, which `AppState.handleDeepLink`
    /// reads by its path. nil for anything else (the App Clip doesn't register the scheme).
    static func httpsURL(fromAppScheme url: URL) -> URL? {
        guard url.scheme?.lowercased() == "attnd", let host = url.host?.lowercased(),
              host == "join" || host == "p" else { return nil }
        let rest = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard let code = rest.first,
              code.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
        if host == "p", rest.count >= 2,
           rest[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) {
            return URL(string: "https://attnd.app/p/\(code)/\(rest[1])")
        }
        // API-026: a "Preview on my phone" link keeps its `?preview=` token.
        if let token = previewToken(from: url) {
            return URL(string: "https://attnd.app/join/\(code)/?preview=\(token)")
        }
        return URL(string: "https://attnd.app/join/\(code)/")
    }

    /// API-026: the organizer's preview token of a join link (`?preview=<token>`), only plain
    /// token characters (letters, digits, `-_.:`), ≤ 512; nil otherwise.
    static func previewToken(from url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let raw = items.first(where: { $0.name == "preview" })?.value?.trimmingCharacters(in: .whitespaces),
              !raw.isEmpty, raw.count <= 512,
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.:".contains($0)) }) else { return nil }
        return raw
    }

    /// A scanned QR string's preview token (a join link with `?preview=`), nil otherwise.
    static func previewToken(fromScanned raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme != nil else { return nil }
        return previewToken(from: url)
    }
}

// MARK: - Live updates (API-007)

/// How often an open app re-checks the bundle while the scene is active. A silent
/// `content_updated` push does the real work; the timer is only a fallback.
enum LiveRefreshPolicy {
    /// Whether this bundle's Info.plist declares the `remote-notification` background mode.
    static func declaresSilentPush(_ info: [String: Any]?) -> Bool {
        (info?["UIBackgroundModes"] as? [String])?.contains("remote-notification") ?? false
    }

    /// No push token (not registered, or registration failed).
    static let withoutPush: Duration = .seconds(60)
    /// Push works: a slow safety poll in case a silent push is dropped or throttled.
    static let withPush: Duration = .seconds(5 * 60)
    /// The first retry after a failed refresh (offline, server down), so the offline badge clears quickly;
    /// further failures in a row back off from it (`RetryBackoff.refreshRetry`: doubling to 5 min, ±20 %).
    static let afterFailure: Duration = .seconds(RetryBackoff.refreshFirst)

    /// 5 min with push, 60 s without; after `failures` failed refreshes in a row the retry backoff instead
    /// (`jitterUnit`: a uniform random number in 0…1, drawn once per failure so the interval stays put
    /// between failures). A success resets `failures`; pull to refresh never waits for this.
    static func interval(canReceivePush: Bool, failures: Int = 0, jitterUnit: Double = 0.5) -> Duration {
        if failures > 0 { return .milliseconds(Int((RetryBackoff.refreshRetry(failures: failures, unit: jitterUnit) * 1000).rounded())) }
        return canReceivePush ? withPush : withoutPush
    }

    /// Silent pushes can reach this install only with a token, a working registration and the
    /// `remote-notification` background mode (the App Clip may not declare background modes, so it
    /// keeps the 60 s poll even with a token: its pushes still alert, but silent ones never arrive).
    static func canReceivePush(pushToken: String?, registrationFailed: Bool, silentPushAllowed: Bool = true) -> Bool {
        guard silentPushAllowed, !registrationFailed, let pushToken else { return false }
        return !pushToken.isEmpty
    }
}

/// What to do with a `content_updated` silent push.
enum ContentUpdatePolicy {
    /// Refreshes are spread over a random 0–10 s so an event's open apps don't all hit the server at once.
    static let maxJitterMilliseconds = 10_000

    /// Refetch only when the push announces a newer `content_version` than the one shown.
    /// A push without a version, or no content loaded yet, always refetches (a 304 is cheap).
    static func shouldRefresh(pushedVersion: Int?, currentVersion: Int?) -> Bool {
        guard let pushedVersion, let currentVersion else { return true }
        return pushedVersion > currentVersion
    }

    /// 0…`jitter_ms` when the push says (API-026: smaller events wait less, a preview phone 0),
    /// else 0–10 s.
    static func jitter(maxMilliseconds: Int? = nil) -> Duration {
        let limit = maxMilliseconds.map { min(max($0, 0), 60_000) } ?? maxJitterMilliseconds
        return .milliseconds(limit == 0 ? 0 : Int.random(in: 0...limit))
    }
}

/// Why the last bundle refresh failed. Saved content stays on screen either way.
enum RefreshProblem: Hashable, Sendable {
    /// No connection (or it timed out).
    case offline
    /// The server answered with an error.
    case serverError

    init(_ error: Error) {
        if let apiError = error as? APIError, case .networkError = apiError {
            self = .offline
        } else {
            self = .serverError
        }
    }
}

/// "Offline · Updated 3:41 PM" for the floating status badge. "Last updated" is a moment
/// on this device, so it uses the device's time zone (event times use the event's).
enum LastUpdatedText {
    /// "3:41 PM" when `date` is today, otherwise "Nov 13, 3:41 PM".
    static func time(_ date: Date, now: Date = .now, timeZone: TimeZone = .current, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var style = calendar.isDate(date, inSameDayAs: now)
            ? Date.FormatStyle.dateTime.hour().minute()
            : Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        style.timeZone = timeZone
        style.locale = locale
        return date.formatted(style)
    }

    static func badgeTitle(
        _ problem: RefreshProblem,
        lastRefreshed: Date?,
        now: Date = .now,
        timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> String {
        let state = problem == .offline ? "Offline" : "Can't update"
        guard let lastRefreshed else { return state }
        // Reassuring (batch 7): the saved copy keeps everything working.
        let still = problem == .offline ? " · everything still works" : ""
        return "\(state) · Updated \(time(lastRefreshed, now: now, timeZone: timeZone, locale: locale))\(still)"
    }

    static func accessibilityText(
        _ problem: RefreshProblem,
        lastRefreshed: Date?,
        now: Date = .now,
        timeZone: TimeZone = .current,
        locale: Locale = .current
    ) -> String {
        let state = problem == .offline ? "You're offline." : "Attnd can't reach the server right now."
        guard let lastRefreshed else { return state + " Everything still works." }
        return "\(state) Showing content last updated \(time(lastRefreshed, now: now, timeZone: timeZone, locale: locale)). Everything still works."
    }
}

// MARK: - Offline media cache rules

/// Naming, selection and pruning rules for `ImageStore` (location images, logos and the flyer,
/// kept on disk so the event works offline). Pure; the actor does the I/O.
enum MediaCache {
    /// Larger files are never cached (they're shown from the network as before).
    static let maxFileBytes = 15 * 1024 * 1024
    /// Total budget for the cache directory.
    static let maxTotalBytes = 300 * 1024 * 1024
    static let maxConcurrentDownloads = 4
    /// A cached file older than this is downloaded again on the next prefetch (kept if that fails).
    static let revalidateAfter: TimeInterval = 24 * 60 * 60

    /// A file in the cache directory.
    struct CachedFile: Hashable, Sendable {
        var name: String
        var bytes: Int
        var modified: Date
    }

    /// "<sha256 of the URL>.<ext>": stable per URL, safe as a file name. The extension comes
    /// from the URL path when it looks like one, else "bin" (the content is sniffed when needed).
    static func fileName(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let ext = url.pathExtension.lowercased()
        let isSane = (1...5).contains(ext.count) && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return "\(hex).\(isSane ? ext : "bin")"
    }

    /// Every http(s) media URL the bundle shows, deduplicated, most visible first:
    /// logo(s), location images in organizer order, then the flyer (image or PDF).
    static func referencedURLs(for bundle: EventBundle) -> [URL] {
        referencedURLs(event: bundle.event, display: bundle.display, locations: bundle.locations)
    }

    static func referencedURLs(event: Event?, display: DisplayConfig, locations: [Location]) -> [URL] {
        var candidates: [URL?] = [display.logoUrl, event?.logoUrl]
        candidates += locations.map(\.imageUrl)
        candidates.append(event?.flyerUrl)
        var seen = Set<String>()
        return candidates.compactMap { $0 }.filter { url in
            guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
            // API-031: live Google photos are never kept for offline use (Google's terms).
            guard !isLivePlacePhoto(url) else { return false }
            return seen.insert(url.absoluteString).inserted
        }
    }

    /// API-031: Attnd's live Google Places photo redirect (`/img/places/<id>/`). Loaded per view
    /// with the HTTP cache only (its `max-age`), never written to the image directory.
    static func isLivePlacePhoto(_ url: URL) -> Bool {
        let parts = url.path.split(separator: "/")
        return parts.count == 3 && parts[0] == "img" && parts[1] == "places" && parts[2].allSatisfy(\.isNumber)
    }

    /// Whether a URL must be downloaded: never cached, or cached long enough ago to re-check.
    static func needsDownload(existing: CachedFile?, now: Date = .now) -> Bool {
        guard let existing else { return true }
        return now.timeIntervalSince(existing.modified) > revalidateAfter
    }

    /// Files to delete after a prefetch: everything the current bundle no longer references,
    /// then, if the referenced files alone exceed `maxTotalBytes`, the largest of them until
    /// the rest fits. Returned in deletion order.
    static func filesToDelete(_ files: [CachedFile], referenced: Set<String>, maxTotalBytes: Int = maxTotalBytes) -> [String] {
        var doomed = files.filter { !referenced.contains($0.name) }.map(\.name)
        let kept = files.filter { referenced.contains($0.name) }
        var total = kept.reduce(0) { $0 + $1.bytes }
        for file in kept.sorted(by: { $0.bytes > $1.bytes || ($0.bytes == $1.bytes && $0.name < $1.name) }) {
            guard total > maxTotalBytes else { break }
            doomed.append(file.name)
            total -= file.bytes
        }
        return doomed
    }

    /// The MIME type of a cached file from its first bytes (PDF, PNG, JPEG, GIF, WebP, HEIC), or nil.
    static func sniffMIMEType(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        func starts(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + prefix.count && Array(bytes[offset..<offset + prefix.count]) == prefix
        }
        if starts(Array("%PDF".utf8)) { return "application/pdf" }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if starts([0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if starts(Array("GIF8".utf8)) { return "image/gif" }
        if starts(Array("RIFF".utf8)), starts(Array("WEBP".utf8), at: 8) { return "image/webp" }
        if starts(Array("ftyp".utf8), at: 4) {
            for brand in ["heic", "heix", "mif1", "msf1", "hevc"] where starts(Array(brand.utf8), at: 8) {
                return "image/heic"
            }
        }
        return nil
    }
}

// MARK: - Support info (API-004)

/// Build, device and event details shown in Options → About & support and copied
/// as plain text for support requests. Pure: the caller gathers the values.
/// The device id (a random UUID made by the app, never a system identifier) and where it is kept.
/// UserDefaults holds the live copy; the Keychain keeps one on this phone only
/// (`AfterFirstUnlockThisDeviceOnly`, not synced to iCloud, not restored onto another phone), which
/// survives deleting and reinstalling the app, so a reinstall rejoins as the same phone.
/// Order: the app's own copy (an existing install, or the one the App Clip handed over), else the
/// Keychain's (a reinstall), else a new one; whichever store lacks it gets it.
enum DeviceIdentity {
    static let keychainKey = "com.arcu.attnd.deviceId"

    struct Resolution: Equatable {
        var id: String
        var saveDefaults: Bool
        var saveKeychain: Bool
    }

    static func resolve(defaults: String?, keychain: String?, make: () -> String) -> Resolution {
        let stored = valid(defaults), kept = valid(keychain)
        let id = stored ?? kept ?? make()
        return Resolution(id: id, saveDefaults: stored != id, saveKeychain: kept != id)
    }

    private static func valid(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
}

struct SupportInfo: Hashable, Sendable {
    /// The legal entity that provides Attnd (attnd-web `LEGAL_NAME`; owner, Nov 29, 2026): the LLC, never a person.
    static let legalName = "Attnd, LLC"
    var appVersion: String
    var buildNumber: String
    var serverHost: String
    var apiVersion: Int
    var osVersion: String
    var deviceModel: String
    var isAppClip: Bool
    var deviceId: String
    var eventName: String? = nil
    var eventCode: String? = nil
    var eventId: Int? = nil
    var contentVersion: Int? = nil
    var lastRefreshed: Date? = nil

    static let productionHost = "attnd.app"

    var isProductionServer: Bool { serverHost == Self.productionHost }

    var supportCode: String { Self.supportCode(deviceId: deviceId) }

    /// First 8 characters of the device ID without dashes, upper case
    /// ("3f2a9c1e-…" → "3F2A9C1E"). The admin console looks devices up by it.
    static func supportCode(deviceId: String) -> String {
        String(deviceId.replacingOccurrences(of: "-", with: "").prefix(8)).uppercased()
    }

    /// Plain-text block for the pasteboard: everything above plus the full device ID.
    var plainText: String {
        var lines = [
            "Attnd support info",
            "Support code: \(supportCode)",
            "Device ID: \(deviceId)",
            "App version: \(appVersion) (\(buildNumber))\(isAppClip ? " App Clip" : "")",
            "Server: \(serverHost)\(isProductionServer ? "" : " (internal test build)")",
            "API version: \(apiVersion)",
            "Platform: iOS \(osVersion)",
            "Device model: \(deviceModel)",
        ]
        if let eventId {
            lines.append("Event: \(eventName ?? "") (code \(eventCode ?? ""), id \(eventId))")
            if let contentVersion { lines.append("Content version: \(contentVersion)") }
        } else {
            lines.append("Event: none")
        }
        lines.append("Last refresh: \(lastRefreshed.map(ISODate.string(from:)) ?? "never")")
        return lines.joined(separator: "\n")
    }

    /// The hardware model identifier, e.g. "iPhone17,2" (the simulated model on a simulator).
    static func deviceModelIdentifier() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simulated.isEmpty {
            return simulated
        }
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafeBytes(of: systemInfo.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return machine.isEmpty ? "unknown" : machine
    }
}

// MARK: - Story clock ("See it work")

/// "See it work" (attnd-web docs/web/see-it-work-story.md): screenshot mode at a given event-local time.
/// The device clock stays real; instead the bundle is rebased in memory: every time moves by `delta`
/// and the event's zone becomes a fixed offset, so that the event's first day opens at `opens` and the
/// real "now" reads `clock` (to the minute, a few seconds past it). The shown date is the event day
/// moved by whole days to keep the offset within ±12 h of the zone's own. Updates not sent by then
/// are dropped. Pure; the same cases as Android's `StoryClockTest` (DisplayLogicTests).
struct StoryClock: Sendable, Equatable {
    /// Minutes after the event-local midnight.
    var clock: Int
    var opens: Int

    /// The capture happens a few seconds after the bundle is applied: "now" reads the clock then.
    static let lead: TimeInterval = 8

    /// nil unless `clock` is "HH:MM" (24 h); `opens` defaults to 10:00.
    init?(clock: String?, opens: String?) {
        guard let clock = Self.minutes(clock) else { return nil }
        self.clock = clock
        self.opens = Self.minutes(opens) ?? 600
    }

    init(clockMinutes: Int, opensMinutes: Int) {
        clock = clockMinutes
        opens = opensMinutes
    }

    /// "13:05" → 785; nil for anything else.
    static func minutes(_ text: String?) -> Int? {
        let parts = (text ?? "").split(separator: ":")
        guard parts.count == 2, parts[0].count <= 2, parts[1].count == 2,
              let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    struct Shift: Sendable, Equatable {
        /// Added to every time of the bundle.
        var delta: TimeInterval
        /// The fixed offset the event's times are shown in (whole minutes).
        var secondsFromGMT: Int
    }

    /// The shift for an event starting at `eventStart` in `timeZone`, at real time `now`; nil when the
    /// offset would leave ±18 h.
    func shift(eventStart: Date, timeZone: TimeZone, now: Date) -> Shift? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.startOfDay(for: eventStart)
        guard let opensAt = calendar.date(byAdding: .minute, value: opens, to: day),
              let clockAt = calendar.date(byAdding: .minute, value: clock, to: day) else { return nil }
        let offset = timeZone.secondsFromGMT(for: clockAt)
        let ahead = now.addingTimeInterval(Self.lead).timeIntervalSince(clockAt)
        let days = (ahead / 86_400).rounded()
        let rest = ahead - days * 86_400
        // Rounded up to the minute, so "now" reads the clock or a few seconds past it, never a minute early.
        let shown = Int(((Double(offset) - rest) / 60).rounded(.up)) * 60
        guard abs(shown) <= 18 * 3600 else { return nil }
        let delta = opensAt.timeIntervalSince(eventStart) + days * 86_400 + Double(offset - shown)
        return Shift(delta: delta, secondsFromGMT: shown)
    }

    /// The bundle rebased (see the type): times moved, the zone fixed, unsent updates dropped.
    /// Unchanged when the event has no start (nor any timed item) or the shift fails.
    func apply(to bundle: EventBundle, now: Date) -> EventBundle {
        guard let start = bundle.event.startTime ?? bundle.schedule.compactMap(\.startTime).min(),
              let shift = shift(eventStart: start, timeZone: bundle.event.timeZone, now: now),
              let zone = TimeZone(secondsFromGMT: shift.secondsFromGMT) else { return bundle }
        func move(_ date: Date?) -> Date? { date?.addingTimeInterval(shift.delta) }
        var bundle = bundle
        bundle.event.startTime = move(bundle.event.startTime)
        bundle.event.endTime = move(bundle.event.endTime)
        bundle.event.timeZoneIdentifier = zone.identifier
        bundle.schedule = bundle.schedule.map { item in
            var item = item
            item.startTime = move(item.startTime)
            item.endTime = move(item.endTime)
            return item
        }
        bundle.notifications = bundle.notifications.compactMap { note in
            var note = note
            note.sendTime = move(note.sendTime)
            if let sent = note.sendTime, sent > now { return nil }
            return note
        }
        return bundle
    }
}

// MARK: - Screenshot mode (App Store screenshots)

/// App Store screenshot mode, driven by launch arguments from `scripts/ci/screenshots.sh`:
///
///     -AttndScreenshotMode YES -AttndScreen <home|map|map-pane|locations|location|schedule|updates|assistant|
///                                            live-activity|live-activity-preview|orientation-probe|
///                                            walk|urgent|wrap|heart|ask>
///     [-AttndEventCode DEMO] [-AttndLocation "Main Stage"] [-AttndScheduleStyle now_next]
///     [-AttndPane now_next] [-AttndSettleSeconds 4] [-AttndStoryClock 13:00 -AttndStoryOpens 10:30]
///
/// (or the environment: ATTND_SCREENSHOT_MODE=1, ATTND_SCREEN=map — `simctl launch` passes
/// SIMCTL_CHILD_-prefixed variables). Launch arguments land in UserDefaults' volatile argument
/// domain, so nothing is persisted and normal launches never enter this mode.
///
/// In this mode the app joins `eventCode` through the normal lookup → join → bundle path at
/// launch (skipping the launch screen and any saved event), opens the requested screen, and
/// skips the update check, device registration, usage counts, the demo badge, the blue dot
/// and push registration. The map shows every pin (fit all, no clustering). The tabs are the
/// app's own (Home first), opened on the screen's tab. `home`, `assistant` and the Live Activity
/// screens first put a few entries in My schedule, in memory only (`seed`): the set on now and
/// the next ones. `assistant` opens Ask Attnd with fixed turns answered by the rule-based router
/// (never the on-device model); `live-activity` starts the real Live Activity (the capture
/// script then locks the simulator); `live-activity-preview` draws the activity's Lock Screen
/// view inside the app on a Lock Screen–style background (the fallback when locking fails).
/// Nothing is stored. When the content has loaded and settled it writes
/// `Documents/attnd-screenshot-ready` ("ready <screen> <W>x<H>", the key window's size in
/// points, or "failed <reason>"), which the script waits for before capturing (and uses to check
/// that the iPhone Duo really shows its unfolded inner display); `Documents/attnd-screenshot-background`
/// once the scene went to the background (the simulator was locked).
///
/// The "See it work" story states (attnd-web docs/web/see-it-work-story.md): `walk`, `urgent`, `wrap`,
/// `heart`, `ask` and `launch`, and a story clock (`storyClock`, `StoryClock`) that rebases the bundle in memory so
/// the event-local time reads `-AttndStoryClock` on a day that opens at `-AttndStoryOpens`. With a clock the
/// ready marker is joined by `Documents/attnd-story-elements.json`: the frames of the views tagged with
/// `storyElement(_:)` in percent of the window.
struct ScreenshotMode: Sendable, Equatable {

    enum Screen: String, Sendable, CaseIterable {
        /// The Home tab (the built-in Home layout) with My schedule filled in.
        case home
        case map
        /// The map beside the secondary pane (iPhone Duo, unfolded).
        case mapPane = "map-pane"
        case locations
        /// The detail page of `locationName` (list + detail side by side on wide layouts).
        case location
        case schedule
        case updates
        /// Not a store screenshot: a red top half over a blue bottom half, shown without joining
        /// an event, so the capture script can tell which way a display's capture is rotated.
        case orientationProbe = "orientation-probe"
        /// Ask Attnd's chat over Home, with `assistantTurns` answered by the router.
        case assistant
        /// The real Live Activity, started over Home (captured on the locked simulator's Lock Screen).
        case liveActivity = "live-activity"
        /// The Live Activity's Lock Screen view drawn by the app on a Lock Screen–style background.
        case liveActivityPreview = "live-activity-preview"
        /// Story: the Map tab on `locationName` with the walk from the simulator's position (the
        /// capture script sets it and grants location; the only screen that shows the position).
        case walk
        /// Story: Home with an urgent update ("Gates moved to Lot B", `urgentUpdate`) just sent.
        case urgent
        /// Story: the Live Activity's Lock Screen view after the day (`wrapSeed`: "That's a wrap").
        case wrap
        /// Story: the Schedule tab's My Schedule, the next set just added.
        case heart
        /// Story: Ask Attnd over Home answering `askTurns`.
        case ask
        /// Story: the launch screen (join by scanning, nearby or the code), no event joined.
        case launch

        var tab: EventTab {
            switch self {
            case .home, .assistant, .liveActivity, .liveActivityPreview, .urgent, .wrap, .ask, .launch: return .home
            case .map, .mapPane, .orientationProbe, .walk: return .map
            case .locations, .location: return .locations
            case .schedule, .heart:     return .schedule
            case .updates:              return .notifications
            }
        }

        /// Screens that show My schedule: a few entries are put in it (in memory, `seed`; `wrapSeed`
        /// for `wrap`).
        var seedsMySchedule: Bool {
            switch self {
            case .home, .assistant, .liveActivity, .liveActivityPreview, .urgent, .wrap, .heart, .ask: return true
            default: return false
            }
        }

        /// The screens that draw the Live Activity's Lock Screen view in the app (`LiveActivityScreenshotView`).
        var drawsLockScreen: Bool { self == .liveActivityPreview || self == .wrap }

        var showsLiveActivity: Bool { self == .liveActivity || drawsLockScreen }

        /// Only the story's `walk` shows the user's position (and so walk times and the route).
        var showsPosition: Bool { self == .walk }

        /// The screens that open Ask Attnd with fixed turns.
        var asksAssistant: Bool { self == .assistant || self == .ask }
    }

    /// What the `assistant` screen asks, in order: both answered by the rule-based router (the
    /// on-device model is never used in screenshot mode). The second is a plan request
    /// (`PlanProposals.sequence`), so the chat ends on a proposal card.
    static let assistantTurns = ["What's on now?", "Music, then tacos, then more music"]

    /// What the story's `ask` screen asks (the router again).
    static let askTurns = ["Tacos near the main stage"]

    /// The turns for a screen that `asksAssistant`.
    static func turns(for screen: Screen) -> [String] {
        screen == .ask ? askTurns : assistantTurns
    }

    /// The story's urgent update (`urgent`): sent 2 minutes before the story time.
    static let urgentUpdate = (title: "Gates moved to Lot B", body: "The main gate is closed for the storm cleanup. Use the Lot B gate on Main St; shuttles run every 10 minutes.")

    /// My schedule for the screens that show it (in memory only, never stored): the set on now
    /// (the latest one that started), then up to three later sets at another place than the one
    /// before, each after the previous one ends; plus one saved place with a photo that none of
    /// them is at. Items without a time or a place are skipped. Pure (DisplayLogicTests).
    static func seed(schedule: [ScheduleItem], locations: [Location], now: Date) -> (items: [Int], place: Int?) {
        let timed = schedule
            .compactMap { item -> (start: Date, end: Date, item: ScheduleItem)? in
                guard let start = item.startTime, item.locationId != nil else { return nil }
                let end = item.endTime.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(3600)
                return (start, end, item)
            }
            .sorted { ($0.start, $0.item.id) < ($1.start, $1.item.id) }
        var picked: [(start: Date, end: Date, item: ScheduleItem)] = []
        if let current = timed.last(where: { $0.start <= now && $0.end > now }) {
            picked.append(current)
        }
        for entry in timed where entry.start > now && picked.count < 4 {
            if let last = picked.last, entry.start < last.end || entry.item.locationId == last.item.locationId { continue }
            picked.append(entry)
        }
        let used = Set(picked.compactMap(\.item.locationId))
        let place = locations.first { $0.imageUrl != nil && !used.contains($0.id) }?.id
        return (picked.map(\.item.id), place)
    }

    /// The story's `wrap` My schedule: the day's last items that ended by `now` (the latest end
    /// first when picking, at most 3, each at another place and not overlapping the one picked after
    /// it), in time order, so the follow shows the end-of-day summary. Pure (DisplayLogicTests).
    static func wrapSeed(schedule: [ScheduleItem], now: Date) -> [Int] {
        let ended = schedule
            .compactMap { item -> (start: Date, end: Date, item: ScheduleItem)? in
                guard let start = item.startTime, item.locationId != nil else { return nil }
                let end = item.endTime.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(3600)
                guard end <= now, now.timeIntervalSince(end) < 12 * 3600 else { return nil }
                return (start, end, item)
            }
            .sorted { ($0.end, $0.item.id) > ($1.end, $1.item.id) }
        var picked: [(start: Date, end: Date, item: ScheduleItem)] = []
        for entry in ended where picked.count < 3 {
            if let later = picked.last, entry.end > later.start || entry.item.locationId == later.item.locationId { continue }
            picked.append(entry)
        }
        return picked.reversed().map(\.item.id)
    }

    var screen: Screen = .map
    var eventCode: String = "DEMO"
    /// "See it work": the event-local time the screen shows (nil: real time, the store screenshots).
    var storyClock: StoryClock? = nil
    var locationName: String = "Main Stage"
    var scheduleStyle: ScheduleStyle = .nowNext
    var pane: SecondaryPane = .nowNext
    var settleSeconds: Double = 4

    /// Read once per launch.
    static let current: ScreenshotMode? = ScreenshotMode(
        arguments: UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain),
        environment: ProcessInfo.processInfo.environment
    )

    static var isActive: Bool { current != nil }

    /// nil unless `AttndScreenshotMode` (argument) or `ATTND_SCREENSHOT_MODE` (environment) is truthy.
    init?(arguments: [String: Any], environment: [String: String]) {
        func value(_ argument: String, _ variable: String) -> String? {
            let raw = (arguments[argument] as? String) ?? environment[variable]
            let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let flag = value("AttndScreenshotMode", "ATTND_SCREENSHOT_MODE"),
              ["yes", "true", "1"].contains(flag.lowercased()) else { return nil }
        if let raw = value("AttndScreen", "ATTND_SCREEN"), let screen = Screen(rawValue: raw.lowercased()) {
            self.screen = screen
        }
        if let code = value("AttndEventCode", "ATTND_EVENT_CODE") { eventCode = code }
        if let name = value("AttndLocation", "ATTND_LOCATION") { locationName = name }
        if let raw = value("AttndScheduleStyle", "ATTND_SCHEDULE_STYLE"), let style = ScheduleStyle(rawValue: raw) {
            scheduleStyle = style
        }
        if let raw = value("AttndPane", "ATTND_PANE"), let pane = SecondaryPane(rawValue: raw), pane != .none {
            self.pane = pane
        }
        if let raw = value("AttndSettleSeconds", "ATTND_SETTLE_SECONDS"), let seconds = Double(raw), seconds >= 0 {
            settleSeconds = seconds
        }
        storyClock = StoryClock(clock: value("AttndStoryClock", "ATTND_STORY_CLOCK"),
                                opens: value("AttndStoryOpens", "ATTND_STORY_OPENS"))
    }

    /// Whether this launch may show the user's position: always outside screenshot mode, else only
    /// the story's `walk`.
    static var allowsPosition: Bool { current.map { $0.screen.showsPosition } ?? true }

    /// The bundle as this screenshot shows it, in memory only: rebased by the story clock (when
    /// there is one, `StoryClock.apply`) and, for `urgent`, with the story's urgent update.
    func storyBundle(_ bundle: EventBundle, now: Date) -> EventBundle {
        guard let storyClock else { return bundle }
        var bundle = storyClock.apply(to: bundle, now: now)
        if screen == .urgent {
            let id = (bundle.notifications.map(\.id).max() ?? 0) + 1
            bundle.notifications.insert(AppNotification(id: id, title: Self.urgentUpdate.title, body: Self.urgentUpdate.body,
                                                        sendTime: now.addingTimeInterval(-120), priority: .urgent), at: 0)
        }
        return bundle
    }

    /// The server's display config with what makes screenshots complete and deterministic:
    /// every pin framed, the chosen schedule style and pane, and the requested tab first.
    func adjusted(_ display: DisplayConfig) -> DisplayConfig {
        var display = display
        display.mapFitAll = true
        display.mapClustering = false
        display.scheduleStyle = scheduleStyle
        display.secondaryPane = pane
        display.defaultTab = screen.tab
        return display
    }

    /// The location shown by the `location` screen: by name, else the first with an image.
    func screenshotLocation(in locations: [Location]) -> Location? {
        locations.first { $0.name.caseInsensitiveCompare(locationName) == .orderedSame }
            ?? locations.first { $0.imageUrl != nil }
            ?? locations.first
    }

    // MARK: Ready marker

    private static var markerURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("attnd-screenshot-ready")
    }

    private static var backgroundURL: URL? {
        markerURL?.deletingLastPathComponent().appendingPathComponent("attnd-screenshot-background")
    }

    static func clearMarker() {
        for url in [markerURL, backgroundURL].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// The scene went to the background (the capture script locked the simulator): written once
    /// per launch for the Live Activity screens, so the script knows the lock took.
    static func noteBackground() {
        guard current?.screen.showsLiveActivity == true, let url = backgroundURL else { return }
        try? Data("background\n".utf8).write(to: url, options: .atomic)
    }

    /// "ready <screen> <W>x<H>" or "failed <reason>" for the capture script.
    static func writeMarker(_ text: String) {
        guard let url = markerURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((text + "\n").utf8).write(to: url, options: .atomic)
    }
}
