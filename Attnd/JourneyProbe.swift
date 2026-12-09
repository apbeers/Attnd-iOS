import Foundation

/// The customer journey's iOS participant (attnd-web docs/system/journey.md → The iOS participant;
/// scripts/ci/journey.py drives a simulator with simctl). Debug / Dev builds only, and only on a
/// simulator whose `AttndJourneyDevicePrefix` default starts with `ci-journey-` (a launch argument
/// from the runner, kept in the app's defaults so a later launch by a link stays in the journey):
/// the server never counts or pushes to those device ids. It changes nothing a person sees; it writes
/// what the app shows to `Documents/attnd-journey.json` after each bundle applied, link, push and
/// screen, and opens the screens the runner asks for (`AppState.runJourney`: a launch argument, then commands in
/// `Documents/attnd-journey-command.json` without a relaunch).
enum JourneyProbe {
    /// Launch arguments only (never stored): the screen to open, a scanned QR payload to join, a URL to open
    /// as the scene would, the launch's id.
    static let screenKey = "AttndJourneyScreen"
    static let scannedKey = "AttndJourneyScanned"
    static let openURLKey = "AttndJourneyOpenURL"
    static let launchKey = "AttndJourneyLaunch"
    /// Launch argument `1`: every API request fails as offline (the journey's offline step: a simulator shares the
    /// Mac's network and can't drop it). Journey launches only, Debug only; fixed for the process.
    static let offlineKey = "AttndJourneyOffline"
    static let stateFileName = "attnd-journey.json"
    /// The runner's commands while the app runs: `{"id": "<new id>", "screen": "<screen>"}` opens that screen (the
    /// same names as `screenKey`). simctl can't open the app's own URLs on a simulator (they wait behind iOS's "Open
    /// in Attnd?"), so the runner writes this file into the app's data container instead of relaunching per screen.
    static let commandFileName = "attnd-journey-command.json"

    struct Command: Decodable, Equatable, Sendable {
        var id: String
        var screen: String
    }

    /// A command file's contents; nil for anything that isn't one (empty, mid-write, no id or screen).
    static func command(from data: Data) -> Command? {
        guard let command = try? JSONDecoder().decode(Command.self, from: data), !command.id.isEmpty,
              !command.screen.isEmpty else { return nil }
        return command
    }

    static func readCommand() -> Command? {
        guard let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? Data(contentsOf: dir.appendingPathComponent(commandFileName)) else { return nil }
        return command(from: data)
    }

    /// The run's device prefix (`ci-journey-<run>-`); nil outside a journey and always in Release builds.
    static func launchPrefix() -> String? {
        #if DEBUG
        guard let value = Preferences.journeyDevicePrefix, isValidPrefix(value) else { return nil }
        // A launch argument lives in the argument domain only: keep it for launches by a link.
        Preferences.journeyDevicePrefix = value
        return value
        #else
        return nil
        #endif
    }

    /// This launch is a journey's offline launch (`offlineKey`): `APIClient` refuses every request as offline.
    static let isOffline: Bool = {
        #if DEBUG
        guard let prefix = Preferences.journeyDevicePrefix, JourneyProbe.isValidPrefix(prefix) else { return false }
        return JourneyProbe.argument(JourneyProbe.offlineKey) == "1"
        #else
        return false
        #endif
    }()

    static func isValidPrefix(_ value: String) -> Bool {
        value.hasPrefix("ci-journey-") && value.hasSuffix("-") && value.count <= 48
            && value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// The journey's device id: the stored one when it already has the run's prefix, else a new
    /// `<prefix>ios-<8>` (`ios-clip-` from the App Clip).
    static func deviceId(stored: String?, prefix: String, appClip: Bool, make: () -> String) -> String {
        if let stored, stored.hasPrefix(prefix) { return stored }
        let suffix = String(make().lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.prefix(8)
            .map(Character.init))
        return prefix + (appClip ? "ios-clip-" : "ios-") + suffix
    }

    static var isAppClip: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".clip") ?? false }

    /// A launch argument (never a stored value), trimmed; nil when absent or empty.
    static func argument(_ key: String) -> String? {
        let domain = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        guard let value = (domain[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    // MARK: - What the app shows

    struct Place: Encodable, Equatable {
        var id: Int
        var name: String
        var snippet: String
        var description: String
        var latitude: Double?
        var longitude: Double?
    }

    struct Item: Encodable, Equatable {
        var id: Int
        var name: String
        var description: String
        var startTime: String?
    }

    struct Note: Encodable, Equatable {
        var id: Int
        var title: String
        var priority: String
    }

    struct Push: Encodable, Equatable {
        var kind: String
        var eventId: Int?
        var contentVersion: Int?
        var at: String
    }

    /// The running Live Activity as it shows (phase 4: live changes and the urgent announcement).
    struct LiveActivity: Encodable, Equatable {
        var now: String?
        var next: String?
        var nextStart: String?
        var urgent: String?
        var pushToken: Bool
    }

    struct EventInfo: Encodable, Equatable {
        var id: Int
        var code: String
        var name: String
        var timeZone: String?
    }

    /// Documents/attnd-journey.json (snake_case keys), read by scripts/ci/journey.py.
    struct State: Encodable {
        var reason: String
        var writtenAt: String
        var launch: String?
        var deviceId: String
        var appClip: Bool
        var event: EventInfo?
        var contentVersion: Int?
        var tabs: [String] = []
        var defaultTab: String?
        var selectedTab: String?
        var sheet: String?
        var pendingTour = false
        var themeLightPrimary: String?
        var locations: [Place] = []
        var schedule: [Item] = []
        var notifications: [Note] = []
        var myScheduleItems: [Int] = []
        var hasAssistant = false
        var assistantOpen = false
        var screen: String?
        var screenError: String?
        /// The last command (`commandFileName`) the app carried out.
        var command: String?
        var lastLink: String?
        var pushes: [Push] = []
        /// Phase 4: "token" (APNs gave one, sent to the server), "failed: <domain> <code>", or nil (no answer yet).
        var pushRegistration: String?
        var offline = false
        /// My schedule's organizer changes: "moved|<name>|<ISO start>", "changed|<name>", "cancelled|<name>".
        var organizerChanges: [String] = []
        var liveActivity: LiveActivity?
    }

    static func place(_ location: Location) -> Place {
        Place(id: location.id, name: location.name, snippet: String(location.snippet.prefix(200)),
              description: String(location.description.prefix(200)),
              latitude: location.latitude, longitude: location.longitude)
    }

    static func item(_ item: ScheduleItem) -> Item {
        Item(id: item.id, name: item.name, description: String(item.description.prefix(200)),
             startTime: item.startTime.map(timestamp))
    }

    static func note(_ notification: AppNotification) -> Note {
        Note(id: notification.id, title: notification.title, priority: notification.priority.rawValue)
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    static func encode(_ state: State) -> Data? {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(state)
    }

    static func write(_ state: State) {
        guard let data = encode(state),
              let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent(stateFileName), options: .atomic)
    }
}

extension JourneyProbe {
    /// What the probe reports besides the content: the last link, the pushes (newest 20) and the screen opened.
    struct Notes {
        var lastLink: String?
        var pushes: [Push] = []
        var screen: String?
        var screenError: String?
        var command: String?
        var pushRegistration: String?

        mutating func note(_ push: Push) {
            pushes = Array((pushes + [push]).suffix(20))
        }
    }
}

// MARK: - Attended runs (attnd-web docs/system/journey.md → Attended runs)

/// The owner's own phone in an attended customer journey run: a join link with `?journey=<attend token>` opened by a
/// build that talks to the dev server makes this phone post `device.…` marks (joined, each push, the urgent one, the
/// Live Activity shown) to the run. Release builds talk to attnd.app, where the journey doesn't exist: never there.
enum AttendedJourney {
    static let parameter = "journey"

    /// The attend token in a join link (24 hex characters), nil otherwise.
    static func token(from url: URL) -> String? {
        guard let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let value = items.first(where: { $0.name == parameter })?.value?.lowercased(),
              value.count == 24, value.allSatisfy({ $0.isHexDigit }) else { return nil }
        return value
    }

    static var isAllowed: Bool { APIClient.serverHost != ServerSwitch.productionHost }

    /// The run this phone reports to (kept across launches: the run lasts hours), nil outside one.
    static var current: String? {
        get { isAllowed ? Preferences.journeyAttendToken : nil }
        set { Preferences.journeyAttendToken = newValue }
    }

    /// Posts one mark (`device.…`) to the run; failures are logged, never retried (the run reads what came).
    static func mark(_ step: String, _ detail: [String: String] = [:]) {
        guard let token = current else { return }
        var body = detail
        body["platform"] = "ios"
        Task.detached {
            let status = await APIClient.shared.postJourneyMark(attendToken: token, step: step, detail: body)
            AppLog.info(.lifecycleJourneyMark, "Attended journey: \(step) \(status)",
                        ["step": .string(step), "status": .string(status == 200 ? "sent" : "failed"), "http": .int(status)])
        }
    }
}
