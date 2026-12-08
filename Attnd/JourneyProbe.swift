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

        mutating func note(_ push: Push) {
            pushes = Array((pushes + [push]).suffix(20))
        }
    }
}
