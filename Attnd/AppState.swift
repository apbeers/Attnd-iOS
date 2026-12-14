// AppState.swift
// Attnd
//
// Central main-actor state: the joined event, its bundle (display config,
// locations, schedule, notifications), the selected tab, device identity,
// push registration and user preferences.
//
// Content always comes from one `GET events/<id>/bundle/` call (ETag-cached).
// It is refetched on join, on foreground, on pull-to-refresh, when a
// `content_updated` push announces a newer content_version (after a random
// 0–10 s delay) or a notification push arrives, and by ContentView's slow poll
// while the scene is active (`LiveRefreshPolicy`: every 60 s without a push
// token; a 5-minute safety poll with one).
//
// Offline (API-007): every applied bundle is saved to Application Support
// (`EventStore`, raw JSON + ETag + last refresh) and restored at launch before
// any network, so the event opens offline. Its images, logo and flyer are
// prefetched into `ImageStore`. Only a 404 for the event, leaving or switching
// events deletes the saved copy; network and server errors never do.

import CoreLocation
import Foundation
import MapKit
import Observation
import SwiftUI
import UIKit
import UserNotifications

/// What the event screens present over the tabs. The tab bar holds only the event's own
/// tabs (`display.tabs`, at most `DisplayConfig.maxTabs`, so there is never a "More" tab);
/// search (without the on-device model; with it the plan page is a full-screen cover), Options
/// and the tour are sheets opened from the floating search button, the Options toolbar item and
/// onboarding (ContentView).
enum EventSheet: String, Identifiable, Hashable, Sendable {
    /// Local search across the event (EventSearchView), with its own navigation stack.
    case search
    /// SettingsView.
    case options
    /// The onboarding cards (OnboardingView): after the first join, and Options → Tour.
    case tour

    var id: String { rawValue }

    /// `ui.screen` name (LOG_EVENTS.md).
    var screenName: String {
        switch self {
        case .search:  return "search"
        case .options: return "options"
        case .tour:    return "onboarding"
        }
    }

    /// `tab_view` detail (API-005) counted when the sheet opens: "options" (the server
    /// accepts the event tabs and options). nil for search, which counts as `search`, and
    /// for the tour.
    var usageDetail: String? {
        switch self {
        case .options:       return "options"
        case .search, .tour: return nil
        }
    }
}

extension EventTab {
    /// `ui.screen` name (LOG_EVENTS.md): the tab's raw value, "updates" for notifications.
    var screenName: String { self == .notifications ? "updates" : rawValue }
}

/// Why the bundle is refetched (`net.bundle.applied` / `not_modified` `source`).
enum RefreshSource: String, Sendable {
    case join, foreground, poll, push, pull
}

@MainActor
@Observable
final class AppState {

    // MARK: - Joined event content

    private(set) var currentEvent: Event? {
        didSet {
            guard oldValue?.id != currentEvent?.id else { return }
            // Logs carry the joined event's id; perf counts go with its usage batch.
            AppLog.setEventId(currentEvent?.id)
            usage.eventId = currentEvent?.id
            // Another event (or none) ends being a preview phone (API-026).
            if let preview = previewEventId, preview != currentEvent?.id {
                previewEventId = nil
            }
            updatePreviewPolling()
        }
    }
    private(set) var display: DisplayConfig = .default
    private(set) var categories: [String] = []
    private(set) var locations: [Location] = []
    private(set) var schedule: [ScheduleItem] = []
    private(set) var notifications: [AppNotification] = []
    /// API-024: the bundle's screen layouts (nil: none sent, or screenshot mode → the built-in ones).
    private(set) var screenLayouts: ScreenLayouts?
    /// API-027 `bundle.live_activity` (part of `currentBundle`; it was missing there before batch 7).
    @ObservationIgnored private var liveActivitySettings: LiveActivitySettings?

    // MARK: - Loading

    private(set) var isLoading = false
    private(set) var loadError: String?
    /// API-025: why the server refused the last join (an unpaid event's free limit), shown on the launch
    /// screen; cleared by the next join.
    private(set) var joinRefusal: String?
    /// Why the last refresh failed (nil after a success); drives the floating offline badge.
    private(set) var refreshProblem: RefreshProblem? {
        didSet {
            // A new problem (or the end of one) shows its pill again after a swipe away.
            if refreshProblem != oldValue { dismissedStatusBadges.remove("refresh") }
        }
    }
    /// An organizer update that arrived while the app was open (top banner, ~6 s).
    private(set) var inAppBanner: InAppBanner?
    @ObservationIgnored private var inAppBannerTask: Task<Void, Never>?

    func showInAppBanner(_ banner: InAppBanner) {
        guard !ScreenshotMode.isActive else { return }
        inAppBanner = banner
        inAppBannerTask?.cancel()
        inAppBannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(banner.urgent ? 10 : 6))
            guard !Task.isCancelled else { return }
            self?.dismissInAppBanner()
        }
    }

    func dismissInAppBanner() {
        inAppBannerTask?.cancel()
        inAppBanner = nil
    }

    /// The region the Map tab last showed (kept across fold / unfold, when the full-screen map and
    /// the split one swap, batch 7).
    @ObservationIgnored var lastMapRegion: MKCoordinateRegion?

    /// Where the last tap landed (window coordinates, x): the Undo toast stays in that pane of an
    /// unfolded iPhone Duo (batch 7 fix round). Not observed: read when a toast appears.
    @ObservationIgnored var lastTouchX: CGFloat?
    /// Network tidy-ups (owner's trace, Nov 22, 2026): when app-status was last asked, the last
    /// device registration the server accepted, and the last successful bundle fetch.
    @ObservationIgnored private var lastAppStatusCheck: Date?
    @ObservationIgnored private var lastDeviceSyncBody: String?
    @ObservationIgnored private var lastFetchAt: (eventId: Int, at: Date)?
    /// A personal-state write waiting for its debounce (`savePersonalState`).
    @ObservationIgnored private var pendingPersonal: (eventId: Int, state: EventPersonalState)?
    @ObservationIgnored private var personalSaveTask: Task<Void, Never>?

    /// Tabletop "at the event" mode (iPhone Duo half-folded): the top half a big Now / Next with
    /// the countdown, the bottom half controls. Offered once during a live event.
    var tabletopAtEventMode: Bool = UserDefaults.standard.bool(forKey: "pref.tabletopAtEvent") {
        didSet { UserDefaults.standard.set(tabletopAtEventMode, forKey: "pref.tabletopAtEvent") }
    }
    var tabletopModeOffered: Bool = UserDefaults.standard.bool(forKey: "pref.tabletopOffered") {
        didSet { UserDefaults.standard.set(tabletopModeOffered, forKey: "pref.tabletopOffered") }
    }

    /// Status pills swiped away this session ("ended", "refresh", "instant"); Options keeps the info.
    var dismissedStatusBadges: Set<String> = []
    /// API-026: this phone is the event's preview phone and the long-poll runs ("Instant updates on").
    private(set) var instantUpdates = false
    /// The last successful refresh (restored from disk at launch).
    private(set) var lastRefreshed: Date?

    // MARK: - Navigation

    /// The selected tab (TabLayout: the event's own tabs, `display.tabs`). The plan is the
    /// plan page from the floating "My plan" button (AssistantView.swift), not a tab.
    var selectedTab: EventTab = .map {
        didSet {
            guard oldValue != selectedTab else { return }
            // The first tab is counted in `apply` once the bundle has chosen it.
            if hasAppliedDefaultTab {
                track(.tabView, detail: selectedTab.rawValue)
            }
            AppLog.debug(.uiScreen, "Tab \(selectedTab.screenName)", ["name": .string(selectedTab.screenName)])
        }
    }

    /// The search or Options sheet over the tabs (nil: none). Opening Options counts a
    /// `tab_view` "options", as the Options tab did.
    var presentedSheet: EventSheet? {
        didSet {
            if oldValue != presentedSheet, let detail = presentedSheet?.usageDetail {
                track(.tabView, detail: detail)
            }
            if oldValue != presentedSheet, let sheet = presentedSheet {
                AppLog.debug(.uiScreen, "Sheet \(sheet.screenName)", ["name": .string(sheet.screenName)])
            }
            if oldValue != nil, presentedSheet == nil {
                // Records' `screen` is the tab again.
                AppLog.setScreen(selectedTab.screenName)
            }
        }
    }

    /// Incremented when the Map tab is re-tapped; MapView re-centres on change.
    var mapCenterToken = 0

    /// The Map tab's stack (place details pushed over the map) and the pin to focus next
    /// (`MapNavigation`, TabLayout.swift). MapView consumes the focus.
    var mapNavigation = MapNavigation()

    /// Set by the map's secondary pane and "Show on Map" to focus a pin; MapView consumes it.
    var mapFocusLocationId: Int? {
        get { mapNavigation.focusLocationId }
        set { mapNavigation.focusLocationId = newValue }
    }

    // MARK: - Search and jumps

    /// The search sheet's query. Never sent anywhere.
    var searchText = ""

    /// The onboarding cards are due (first join); ContentView presents them once it is on screen.
    var pendingTour = false

    /// The search sheet's navigation stack: result details (`SearchTarget`), the locations they
    /// link to, and anything whose tab is hidden.
    var searchPath = NavigationPath()

    /// An item to show, consumed by the tab that shows it (Locations, Schedule, Updates).
    var focusRequest: SearchTarget?

    /// The joined event prepared for local search; rebuilt with every applied bundle.
    private(set) var searchIndex: EventSearchIndex?

    // MARK: - Glance (location, hearts, unread updates)

    /// The user's position and heading while a screen showing distances is visible.
    let userLocation = UserLocationTracker()
    /// The Undo toast over the tabs (a swiped-away urgent card, a heart tapped).
    var undoToast: UndoToast?
    /// Walking routes for the map card.
    let walkingRoutes = WalkingRouteProvider()
    /// Hearts and the Updates "seen" mark for the current event (UserDefaults, per event).
    private(set) var personal = EventPersonalState()
    @ObservationIgnored private var personalEventId: Int?

    /// A shared plan link (`/p/<code>/<payload>`, API-015) opened for the joined event, waiting
    /// for the assistant to show it read-only ("Use this plan" / "Merge with mine"). Cleared
    /// when the event is left or switched; the assistant clears it once shown.
    /// The last Universal Link handled and when (`handleDeepLink` drops a repeat within 5 s).
    @ObservationIgnored private var lastDeepLink: (url: URL, at: Date)?
    var pendingSharedPlan: PendingSharedPlan?

    /// "My plan" (spec §6): the current event's plan and the planner's progress (PlanStore.swift;
    /// app and App Clip, offered while Apple Intelligence's on-device model is available).
    let planner = PlanStore()

    /// The event assistant (AssistantController.swift, spec §1–8): the conversation, its actions
    /// and live hints. The floating My plan button opens its plan page (only with the on-device
    /// model; otherwise, like screenshot mode, the search button and sheet).
    let assistant = AssistantController()

    /// Apple Intelligence's on-device model can be used, never in screenshot mode
    /// (planner_view_spec §1: the My plan button, plan page, planner and assistant exist only
    /// then; otherwise the search button and sheet). Checked at launch and every scene
    /// activation (`refreshOnDeviceModel`), so a model that finished downloading shows them.
    /// Observable, for views.
    private(set) var hasAssistant = false
    /// The same for static and non-view callers.
    private(set) static var modelReady = false

    // MARK: - Device

    let deviceId: String

    /// APNs device token (hex). Persisted so join requests can include it.
    private(set) var pushToken: String? {
        didSet { UserDefaults.standard.set(pushToken, forKey: Keys.pushToken) }
    }

    /// APNs registration failed this launch (simulator, no entitlement, no network);
    /// the live poll then runs every 60 s instead of relying on silent pushes.
    private(set) var pushRegistrationFailed = false

    /// The running Live Activity's ActivityKit push token (hex, API-011); nil when none runs.
    /// Sent with `POST devices/` as `live_activity_token` (`null` once it ends).
    @ObservationIgnored private var liveActivityToken: String?
    /// False while `liveActivityToken` hasn't reached the server yet.
    @ObservationIgnored private var liveActivityTokenSynced = true
    /// The last `POST devices/` failed (offline, server down): sent again after the next
    /// successful bundle refresh, so an opt-out made offline reaches the server without a relaunch.
    @ObservationIgnored private var deviceSyncPending = false
    @ObservationIgnored private var sendingLeaves = false

    /// How often ContentView re-checks the bundle while active (API-007).
    var liveRefreshInterval: Duration {
        LiveRefreshPolicy.interval(
            canReceivePush: LiveRefreshPolicy.canReceivePush(
                pushToken: pushToken,
                registrationFailed: pushRegistrationFailed,
                silentPushAllowed: LiveRefreshPolicy.declaresSilentPush(Bundle.main.infoDictionary)
            ),
            failures: refreshProblem == nil ? 0 : refreshFailures,
            jitterUnit: refreshJitterUnit
        )
    }

    /// Failed bundle refreshes in a row (the retry backoff, `LiveRefreshPolicy`); a success resets it.
    private(set) var refreshFailures = 0
    /// The retry's jitter, drawn once per failure (the poll's task restarts when the interval changes).
    @ObservationIgnored private var refreshJitterUnit = 0.5

    // MARK: - Preferences (persisted)

    /// Show the user's blue dot on the map.
    var showUserLocation: Bool {
        didSet { UserDefaults.standard.set(showUserLocation, forKey: Keys.showUserLocation) }
    }

    /// Whether the user opted into push notifications. Use `setNotificationsEnabled(_:)`
    /// to change it, so permission is requested and the server is told.
    private(set) var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: Keys.notificationsEnabled) }
    }

    /// The event code of the last joined event, for silent rejoin on launch.
    private var savedEventCode: String? {
        get { UserDefaults.standard.string(forKey: Keys.savedEventCode) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.savedEventCode) }
    }

    /// Events left while `POST leave/` couldn't be sent (offline, server down). Kept until the
    /// server accepted it (the server only detaches the device from that event, so a late leave
    /// never affects a newer join); rejoining the event drops it.
    private var pendingLeaveEventIds: [Int] {
        get { UserDefaults.standard.array(forKey: Keys.pendingLeaves) as? [Int] ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Keys.pendingLeaves) }
    }

    // MARK: - Private bookkeeping

    // MARK: App updates (API-003)

    /// From GET /api/app-status/. `.required` replaces the whole UI with the update screen.
    private(set) var appStatus = AppStatus()

    /// The `latest_version` whose "update available" banner the user closed.
    private var dismissedUpdateVersion: String? {
        didSet { UserDefaults.standard.set(dismissedUpdateVersion, forKey: Keys.dismissedUpdateVersion) }
    }

    var mustUpdate: Bool { appStatus.update == .required }

    var showUpdateBanner: Bool {
        appStatus.update == .available && appStatus.latestVersion != dismissedUpdateVersion
    }

    @ObservationIgnored private var etag: String?
    /// `content_version` of the applied bundle; compared with `content_updated` pushes.
    @ObservationIgnored private var contentVersion: Int?
    /// API-026: a preview token from a "Preview on my phone" link, sent once with the next join.
    @ObservationIgnored private var pendingPreviewToken: String?
    /// API-026: this device is the organizer's preview phone for this event (kept across launches;
    /// `changes/` answering `preview: false`, leaving or switching ends it).
    private var previewEventId: Int? {
        get { UserDefaults.standard.object(forKey: Self.previewKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: Self.previewKey) }
    }
    private static let previewKey = "pref.previewEventId"
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var inForeground = true
    /// The raw JSON of the applied bundle, re-saved with a new `lastRefreshed` after a 304.
    @ObservationIgnored private var bundleData: Data?
    /// `lastRefreshed` as last written to disk (304s re-save at most every few minutes).
    @ObservationIgnored private var lastSavedRefresh: Date?
    /// The event the server has confirmed our `join/` for. A failed join (offline launch)
    /// is retried after the next successful refresh.
    @ObservationIgnored private var joinedEventId: Int?
    @ObservationIgnored private var joiningEventId: Int?
    /// Restoring the saved event runs once per process (launch, or a silent push that woke the app).
    @ObservationIgnored private var restoreTask: Task<Void, Never>?
    /// Serial chain of disk writes/deletes for `EventStore`, so they land in order.
    @ObservationIgnored private var diskTask: Task<Void, Never>?
    /// Serial chain of image prefetches / clears; a new prefetch cancels the previous one.
    @ObservationIgnored private var imageTask: Task<Void, Never>?
    /// The last prefetch left something missing (e.g. offline); retried after a successful refresh.
    @ObservationIgnored private var imagesIncomplete = false
    @ObservationIgnored private var hasAppliedDefaultTab = false
    /// The customer journey (JourneyProbe.swift, Debug / Dev only): the run's device prefix and what
    /// the probe reports besides the content (links, pushes, the screen opened).
    private let journeyPrefix: String?
    @ObservationIgnored private var journeyNotes = JourneyProbe.Notes()
    /// A notification tap that arrived before its event finished loading (cold launch).
    @ObservationIgnored private var pendingNotificationsEventId: Int?
    @ObservationIgnored private var inflightRefresh: (eventId: Int, token: UUID, task: Task<Void, Never>)?
    /// Anonymous usage counts (API-005).
    private let usage: UsageReporter

    private enum Keys {
        static let deviceId = "com.arcu.attnd.deviceId"
        static let savedEventCode = "pref.savedEventCode"
        static let showUserLocation = "pref.showUserLocation"
        static let notificationsEnabled = "pref.notificationsEnabled"
        static let pushToken = "pref.pushToken"
        static let dismissedUpdateVersion = "pref.dismissedUpdateVersion"
        /// The onboarding cards were shown (or skipped) once on this device.
        static let onboardingSeen = "pref.onboardingSeen"
        /// Event ids whose `POST leave/` is still to be sent.
        static let pendingLeaves = "pref.pendingLeaves"
        /// `EventPersonalState` JSON (hearts, Updates seen) for one event.
        static func personal(_ eventId: Int) -> String { "pref.event.\(eventId)" }
    }

    // MARK: - Init

    init() {
        // App Clip → full app: the clip's event, My schedule, chat and settings, once (AppHandover.swift).
        let handedOver = AppHandover.importAtLaunch()
        usage = UsageReporter()
        usage.attachPerfMetrics()
        let defaults = UserDefaults.standard
        // The device id survives a reinstall through the Keychain (this phone only; DeviceIdentity).
        // Screenshot mode and the customer journey leave the Keychain alone.
        let journey = JourneyProbe.launchPrefix()
        journeyPrefix = journey
        let identity = DeviceIdentity.resolve(
            defaults: defaults.string(forKey: Keys.deviceId),
            keychain: ScreenshotMode.isActive || journey != nil ? nil : KeychainHelper.read(key: DeviceIdentity.keychainKey),
            make: { UUID().uuidString })
        if let journey {
            // The run's device prefix (`ci-journey-<run>-`): the server never counts or pushes to it.
            deviceId = JourneyProbe.deviceId(stored: identity.id, prefix: journey, appClip: JourneyProbe.isAppClip,
                                             make: { UUID().uuidString })
            defaults.set(deviceId, forKey: Keys.deviceId)
        } else {
            deviceId = identity.id
            if identity.saveDefaults { defaults.set(identity.id, forKey: Keys.deviceId) }
            if identity.saveKeychain && !ScreenshotMode.isActive {
                KeychainHelper.save(key: DeviceIdentity.keychainKey, value: identity.id)
            }
        }
        // Screenshot mode: no blue dot and no push (property observers don't run in init,
        // so the stored preferences are left untouched).
        let isScreenshot = ScreenshotMode.isActive
        showUserLocation = isScreenshot ? ScreenshotMode.allowsPosition : defaults.object(forKey: Keys.showUserLocation) as? Bool ?? true
        notificationsEnabled = isScreenshot ? false : defaults.object(forKey: Keys.notificationsEnabled) as? Bool ?? false
        pushToken = defaults.string(forKey: Keys.pushToken)
        dismissedUpdateVersion = defaults.string(forKey: Keys.dismissedUpdateVersion)
        // Any API call answered with 410/426 means this build's API version is retired.
        NotificationCenter.default.addObserver(forName: .attndUpdateRequired, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in await self?.handleUpdateRequired() }
        }
        assistant.appState = self
        refreshOnDeviceModel()
        if handedOver {
            AppLog.notice(.lifecycleEventJoined, "Opened the App Clip's event", ["event_id": .int(currentEvent?.id ?? 0), "via": "app_clip"])
        }
    }

    /// Re-checks the on-device model (launch, scene activation). When it goes away the plan page
    /// closes and the search button comes back.
    func refreshOnDeviceModel() {
        let ready = !ScreenshotMode.isActive && EventAssistant.isAvailable
        Self.modelReady = ready
        guard hasAssistant != ready else { return }
        hasAssistant = ready
        AppLog.info(.plannerAvailability, "On-device model \(ready ? "available" : "unavailable")", [
            "status": .string(ready ? "available" : "unavailable"),
        ])
        if !ready { assistant.closePage() }
    }

    // MARK: - App updates

    /// Asks the server whether this build should update. Failures leave the last answer in place.
    func checkForUpdate() async {
        // Screenshot mode never shows the update banner.
        guard !ScreenshotMode.isActive else { return }
        // Once at launch, then at most hourly on foreground (network trace, Nov 22, 2026: 3× in 73 s).
        if let last = lastAppStatusCheck, Date.now.timeIntervalSince(last) < 3600 { return }
        lastAppStatusCheck = .now
        do {
            let status = try await APIClient.shared.appStatus()
            appStatus = status
            AppLog.notice(.lifecycleUpdatePrompt, "Update: \(status.update.rawValue)", [
                "update": .string(status.update.rawValue), "min_version": .string(status.minVersion ?? ""),
                "latest_version": .string(status.latestVersion ?? ""),
            ])
        } catch {
            AppLog.caught(error, .net, "app_status", level: .notice)
        }
    }

    func dismissUpdateBanner() {
        dismissedUpdateVersion = appStatus.latestVersion
    }

    private func handleUpdateRequired() async {
        AppLog.warning(.lifecycleUpdatePrompt, "This build's API version is retired", ["update": "required"])
        var status = (try? await APIClient.shared.appStatus()) ?? appStatus
        status.update = .required
        appStatus = status
    }

    // MARK: - Derived

    var timeZone: TimeZone { currentEvent?.timeZone ?? .current }

    /// API-034: the event has a map (`EventBundle.hasMap`); true before a bundle is loaded. Without
    /// one there's no Map tab, no distances and no location permission asked for.
    var hasMap: Bool {
        guard currentEvent != nil else { return true }
        return EventBundle.hasMap(display, locations)
    }

    /// The tab bar (TabLayout.swift): the event's own tabs (`display.tabs`, ≤ 5), no Map without `hasMap`.
    var tabLayout: TabLayout {
        let layout = TabLayout.resolve(display, hasFlyer: currentEvent?.flyerUrl != nil, hasMap: hasMap)
        // Screenshot mode opens the tab of its screen (Home is otherwise always the default).
        return ScreenshotMode.current.map { layout.opening($0.screen.tab) } ?? layout
    }

    var tabs: [EventTab] { tabLayout.tabs }

    /// The tab whose root screen has the Options button: Updates, else the first tab.
    var optionsTab: EventTab? { tabLayout.optionsTab }

    /// The tab's title ("Places" for Locations).
    func title(of tab: EventTab) -> String { TabLayout.title(tab) }

    /// `tab` (Map, Places, Schedule, Flyer, Updates) is one of the tabs.
    func shows(_ tab: EventTab) -> Bool { tabLayout.contains(tab) }

    /// Selects `tab`. Returns false when `display.tabs` hides it.
    @discardableResult
    func select(_ tab: EventTab) -> Bool {
        guard shows(tab) else { return false }
        selectedTab = tab
        return true
    }

    /// `display.accent_color`, falling back to the event's. nil → views use the
    /// asset AccentColor (brand purple), never system blue.
    var accentHex: String? { display.accentColor ?? currentEvent?.accentColor }

    var logoUrl: URL? { display.logoUrl ?? currentEvent?.logoUrl }

    /// Categories for the filter chips (empty unless `group_by_category`).
    var filterCategories: [String] {
        guard display.groupByCategory else { return [] }
        return LocationGrouping.categories(categories, locations: locations)
    }

    func location(id: Int?) -> Location? {
        guard let id else { return nil }
        return locations.first { $0.id == id }
    }

    func scheduleItems(at locationId: Int) -> [ScheduleItem] {
        schedule.filter { $0.locationId == locationId }
    }

    // MARK: - Launch

    /// Registers the device, then reopens the last event: from the copy saved on disk when
    /// there is one (shown immediately, even offline; join and refresh follow in the
    /// background), otherwise by looking the saved code up. Only a 404 forgets the event.
    func launch() async {
        if let screenshot = ScreenshotMode.current {
            await launchForScreenshots(screenshot)
            return
        }
        #if DEBUG
        if let audit = LayoutAudit.screen {
            await launchForAudit(audit)
            return
        }
        #endif
        if journeyPrefix != nil {
            Task { await self.runJourney() }
        }
        Task { await syncDevice() }
        Task { await checkForUpdate() }
        Task { await sendPendingLeaves() }
        await restoreSavedEventIfNeeded()
        if currentEvent != nil {
            if let event = currentEvent {
                AppLog.notice(.lifecycleEventJoined, "Reopened the saved event", ["event_id": .int(event.id), "via": "rejoin"])
            }
            track(.appOpen)
            Task { await self.ensureJoined() }
            Task { await self.refreshBundle(source: .foreground) }
            return
        }
        guard let code = savedEventCode else {
            AppLog.debug(.uiScreen, "Launch screen", ["name": "launch"])
            return
        }
        do {
            let event = try await APIClient.shared.lookupEvent(query: code)
            await joinEvent(event, via: "rejoin")
            track(.appOpen)
        } catch APIError.notFound {
            AppLog.notice(.lifecycleEventLeft, "The saved event is gone (404)", ["event_id": 0, "reason": "404"])
            savedEventCode = nil
        } catch {
            // Offline or server trouble with nothing saved on disk: show the launch screen
            // but keep the code, so the next launch tries again.
            AppLog.caught(error, .lifecycle, "rejoin_lookup", level: .warning)
        }
    }

    // MARK: - Offline copy (API-007)

    /// Restores the saved event from disk once per process. Called by `launch()` and by a
    /// push that may have woken the app in the background before any scene launched.
    func restoreSavedEventIfNeeded() async {
        if let restoreTask {
            await restoreTask.value
            return
        }
        let task = Task { await self.restoreSavedEvent() }
        restoreTask = task
        await task.value
    }

    private func restoreSavedEvent() async {
        guard !ScreenshotMode.isActive, currentEvent == nil else { return }
        let code = savedEventCode
        let started = ContinuousClock.now
        guard let restored = await EventStore.shared.load() else { return }
        let ms = (ContinuousClock.now - started).wholeMilliseconds
        AppLog.info(.storageBundleRestored, "Saved event read in \(ms) ms", [
            "ms": .int(ms), "bytes": .int(restored.0.bundleJSON.count), "content_version": .int(restored.1.contentVersion),
            "age_s": .int(restored.0.lastRefreshed.map { Int(Date.now.timeIntervalSince($0)) } ?? -1),
        ])
        let (saved, bundle) = restored
        guard saved.belongs(toEventCode: code) else {
            // Left over from an event the user left or switched away from.
            enqueueDisk { await EventStore.shared.delete() }
            clearImages()
            return
        }
        // A deep link may have joined another event while we read the file.
        guard currentEvent == nil else { return }
        etag = saved.usableETag
        lastRefreshed = saved.lastRefreshed
        lastSavedRefresh = saved.lastRefreshed
        bundleData = saved.bundleJSON
        apply(bundle)
    }

    /// Saves the applied bundle (raw JSON) with its ETag and refresh time. Atomic, in order.
    private func saveEvent() {
        guard let event = currentEvent, let data = bundleData else { return }
        let saved = SavedEvent(
            eventId: event.id,
            eventCode: event.eventCode,
            etag: etag,
            lastRefreshed: lastRefreshed,
            bundleJSON: data,
            sections: SectionCatalogue.version
        )
        lastSavedRefresh = lastRefreshed
        let version = contentVersion ?? event.contentVersion
        enqueueDisk {
            await EventStore.shared.save(saved, contentVersion: version)
            // The App Clip keeps its handover for the full app current (AppHandover.swift).
            await MainActor.run { self.flushPersonalState() }
            AppHandover.exportFromClip()
        }
    }

    /// Deletes the saved event and its cached images (leave, switch, 404).
    private func deleteSavedEvent() {
        enqueueDisk { await EventStore.shared.delete() }
        clearImages()
    }

    private func enqueueDisk(_ operation: @escaping @Sendable () async -> Void) {
        let previous = diskTask
        diskTask = Task {
            await previous?.value
            await operation()
        }
    }

    /// Prefetches every image the current content references; a newer call cancels the older one.
    private func scheduleImageSync() {
        let urls = MediaCache.referencedURLs(event: currentEvent, display: display, locations: locations)
        let previous = imageTask
        imagesIncomplete = false
        imageTask = Task {
            previous?.cancel()
            await previous?.value
            guard !Task.isCancelled else { return }
            let complete = await ImageStore.shared.sync(urls)
            if !complete, !Task.isCancelled { self.imagesIncomplete = true }
        }
    }

    /// Removes every cached image (after any running prefetch has stopped).
    private func clearImages() {
        let previous = imageTask
        imagesIncomplete = false
        ImageMemoryCache.shared.removeAll()
        imageTask = Task {
            previous?.cancel()
            await previous?.value
            await ImageStore.shared.removeAll()
        }
    }

    /// Screenshot mode (`ScreenshotMode`): joins the demo event through the normal
    /// lookup → join → bundle path, retrying while the dev server wakes up, then writes
    /// the ready marker once the content has had time to settle (map tiles, images).
    private func launchForScreenshots(_ screenshot: ScreenshotMode) async {
        ScreenshotMode.clearMarker()
        if screenshot.screen == .orientationProbe {
            // AppRootView shows the probe instead of any event; nothing to load.
            Task {
                try? await Task.sleep(for: .seconds(2))
                ScreenshotMode.writeMarker("ready \(screenshot.screen.rawValue) \(Self.keyWindowSize)")
            }
            return
        }
        if screenshot.screen == .launch {
            // The story's join step: the launch screen, whatever was joined before (in memory only;
            // nothing saved is changed and no leave is sent).
            if currentEvent != nil {
                currentEvent = nil
                resetContent()
            }
            Task {
                try? await Task.sleep(for: .seconds(3))
                StoryElements.shared.write()  // its element boxes (launch.scan, launch.nearby), as for the other screens
                ScreenshotMode.writeMarker("ready \(screenshot.screen.rawValue) \(Self.keyWindowSize)")
            }
            return
        }
        for attempt in 1...8 {
            if currentEvent == nil {
                _ = await join(code: screenshot.eventCode)
            } else {
                await refreshBundle(source: .join)
            }
            if hasAppliedDefaultTab { break }
            if attempt < 8 { try? await Task.sleep(for: .seconds(5)) }
        }
        guard hasAppliedDefaultTab else {
            let reason = currentEvent == nil ? "no event for code \(screenshot.eventCode)" : (loadError ?? "bundle not loaded")
            ScreenshotMode.writeMarker("failed \(reason)")
            return
        }
        if let failure = await prepareScreenshot(screenshot.screen) {
            ScreenshotMode.writeMarker("failed \(failure)")
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(screenshot.settleSeconds))
            StoryElements.shared.write()
            ScreenshotMode.writeMarker("ready \(screenshot.screen.rawValue) \(Self.keyWindowSize)")
        }
    }

    /// The `live-activity-preview` screen's content (the same attributes and state as the real
    /// activity), drawn by `LiveActivityScreenshotView`. nil otherwise.
    private(set) var screenshotActivity: LiveActivityViewContext?

    /// Screenshot mode, once the event is shown: My schedule's entries (in memory only), then
    /// Ask Attnd's turns or the Live Activity. Returns why the screen can't be shown, or nil.
    private func prepareScreenshot(_ screen: ScreenshotMode.Screen) async -> String? {
        guard let bundle = currentBundle else { return "bundle not loaded" }
        if screen.seedsMySchedule {
            // Never stored: savePersonalState and the Undo history are off in screenshot mode,
            // and nothing here calls them.
            // `wrap` ("That's a wrap"): the day's last sets, all ended (the story clock is after them).
            let seed: (items: [Int], place: Int?) = screen == .wrap
                ? (items: ScreenshotMode.wrapSeed(schedule: bundle.schedule, now: .now), place: nil)
                : ScreenshotMode.seed(schedule: bundle.schedule, locations: bundle.locations, now: .now)
            personal.updateSchedule { schedule in
                for id in seed.items { _ = schedule.add(.scheduleItem(id)) }
                if let place = seed.place { _ = schedule.add(.location(place)) }
                _ = schedule.fillFingerprints(bundle)
            }
            refreshDerivedPlan()
            AppLog.debug(.uiAction, "Screenshot My schedule", ["name": "screenshot_seed", "count": .int(seed.items.count)])
        }
        switch screen {
        case .assistant, .ask:
            // The chat over Home once the tabs are on screen (launch returns first); the router
            // answers (the model is never ready in screenshot mode). ~2.5 s, inside the settle time.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                assistant.openPage()
                try? await Task.sleep(for: .milliseconds(800))
                for turn in ScreenshotMode.turns(for: screen) {
                    assistant.submit(turn)
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        case .liveActivity:
            guard await LiveFollowController.shared.startForScreenshot() else { return "no live activity" }
        case .liveActivityPreview, .wrap:
            guard let content = await LiveFollowController.shared.screenshotContent(summary: screen == .wrap) else { return "no live activity content" }
            screenshotActivity = content
        case .walk:
            // The story's walk: the Map tab on the place, its card and route (the position comes
            // from the simulator, set by the capture script).
            guard let place = ScreenshotMode.current?.screenshotLocation(in: bundle.locations) else { return "no place to walk to" }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                showOnMap(locationId: place.id)
            }
        default:
            break
        }
        return nil
    }

    #if DEBUG
    /// The iPhone Duo layout audit (Debug / Dev builds; scripts/ci/screenshots.sh with
    /// SCREENSHOT_MODE=duo-audit): NOT screenshot mode, so Home, My schedule and the chat are the
    /// real ones. Joins `-AttndEventCode` (default DEMO) through the normal path, opens the screen
    /// and writes the same ready marker.
    private func launchForAudit(_ screen: String) async {
        ScreenshotMode.clearMarker()
        let code = UserDefaults.standard.string(forKey: "AttndEventCode") ?? "DEMO"
        for attempt in 1...8 {
            if currentEvent == nil { _ = await join(code: code) } else { await refreshBundle(source: .join) }
            if hasAppliedDefaultTab { break }
            if attempt < 8 { try? await Task.sleep(for: .seconds(5)) }
        }
        guard hasAppliedDefaultTab, let bundle = currentBundle else {
            ScreenshotMode.writeMarker("failed bundle not loaded")
            return
        }
        pendingTour = false
        switch screen {
        case "home": _ = select(.home)
        case "schedule": _ = select(.schedule)
        case "map": _ = select(.map)
        case "locations": _ = select(.locations)
        case "place":
            if let first = bundle.locations.first { navigate(to: .location(first.id)) }
        case "chat":
            guard hasAssistant else {
                ScreenshotMode.writeMarker("failed no on-device model in this simulator")
                return
            }
            openPlanPage()
        default:
            ScreenshotMode.writeMarker("failed unknown audit screen \(screen)")
            return
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            ScreenshotMode.writeMarker("ready \(screen) \(Self.keyWindowSize)")
        }
    }
    #endif

    /// The key window's size in points ("669x951") for the screenshot ready marker, so the
    /// capture script can check which iPhone Duo display hosts the app. Diagnostics only.
    private static var keyWindowSize: String {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let size = window?.bounds.size else { return "unknown" }
        return "\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
    }

    // MARK: - Join / Leave

    /// `via` says how (`lifecycle.event.joined`): "qr", "link", "search", "nearby", "rejoin".
    func joinEvent(_ event: Event, via: String = "search") async {
        // A new join (not the relaunch's rejoin): what iOS already allows is on (batch 7).
        if via != "rejoin" {
            Task { await self.applySystemPermissionsOnJoin() }
        }
        if currentEvent?.id != event.id {
            if let old = currentEvent {
                AppLog.notice(.lifecycleEventLeft, "Switching events", ["event_id": .int(old.id), "reason": "switch"])
            }
            // Send the old event's counts before switching.
            usage.flush()
            resetContent()
            deleteSavedEvent()
        }
        AppLog.notice(.lifecycleEventJoined, "Joined event \(event.id)", ["event_id": .int(event.id), "via": .string(via)])
        joinRefusal = nil
        if pendingLeaveEventIds.contains(event.id) { pendingLeaveEventIds.removeAll { $0 == event.id } }
        savedEventCode = event.eventCode
        currentEvent = event
        loadPersonalState(for: event.id)
        Task { await self.ensureJoined() }
        await refreshBundle(source: .join)
    }

    /// `POST events/<id>/join/` until the server has accepted it once for this event.
    /// Failures (offline) are retried after the next successful bundle refresh.
    private func ensureJoined() async {
        guard let event = currentEvent, joinedEventId != event.id, joiningEventId != event.id else { return }
        joiningEventId = event.id
        defer { if joiningEventId == event.id { joiningEventId = nil } }
        let token = pendingPreviewToken
        do {
            let answer = try await APIClient.shared.joinEvent(eventId: event.id, deviceId: deviceId, pushToken: pushToken,
                                                               previewToken: token)
            if currentEvent?.id == event.id { joinedEventId = event.id }
            if token != nil { pendingPreviewToken = nil }
            if answer.preview == true, currentEvent?.id == event.id {
                AppLog.notice(.lifecycleEventJoined, "Joined as the organizer's preview phone",
                              ["event_id": .int(event.id), "via": "preview"])
                previewEventId = event.id
                updatePreviewPolling()
            }
        } catch APIError.eventFull(let message) {
            // API-025: the server didn't register this device (an unpaid event's free limit). Back to the
            // launch screen with its message; never retried on its own (the user can try again there).
            AppLog.warning(.uiErrorShown, "Join refused: the event is full on its free trial",
                           ["kind": "join", "status": 409])
            guard currentEvent?.id == event.id else { return }
            refuseJoin(message)
        } catch {
            // Retried later; the bundle works without it.
            AppLog.caught(error, .net, "join", level: .warning)
        }
    }

    /// API-025: leaves the event on this phone only (the server never registered it) and shows why.
    private func refuseJoin(_ message: String) {
        AppLog.notice(.lifecycleEventLeft, "Join refused: back to the launch screen",
                      ["event_id": .int(currentEvent?.id ?? 0), "reason": "event_full_free"])
        previewEventId = nil
        updatePreviewPolling()
        usage.flush()
        savedEventCode = nil
        currentEvent = nil
        resetContent()
        deleteSavedEvent()
        joinRefusal = message
    }

    func leaveEvent() async {
        previewEventId = nil
        updatePreviewPolling()
        AppLog.notice(.lifecycleEventLeft, "Left the event", ["event_id": .int(currentEvent?.id ?? 0), "reason": "user"])
        usage.flush()
        savedEventCode = nil
        if let event = currentEvent {
            // Queued, so a leave made offline still reaches the server (no pushes for an event
            // the user left); sent now, and again at launch / after a refresh until it succeeds.
            if !pendingLeaveEventIds.contains(event.id) { pendingLeaveEventIds.append(event.id) }
            Task { await self.sendPendingLeaves() }
        }
        currentEvent = nil
        resetContent()
        deleteSavedEvent()
    }

    /// Options → Server (test installs only, `ServerSwitch`): leaves the current event on this server,
    /// drops this server's token and stores the choice; the next launch talks to the other server
    /// (`APIClient.serverHost` is fixed per process).
    func switchServer(to choice: ServerSwitch.Choice) async {
        guard ServerSwitch.isSwitchable else { return }
        AppLog.notice(.lifecycleServerSwitch, "Server switch for the next launch", ["to": .string(choice.rawValue)])
        if currentEvent != nil { await leaveEvent() }
        await sendPendingLeaves()
        pendingLeaveEventIds = []
        await AttestationManager.shared.clearToken()
        Preferences.serverChoice = choice.rawValue
    }

    /// Sends the queued `POST leave/`s; each one the server accepted (or answered 404) is dropped.
    func sendPendingLeaves() async {
        guard !sendingLeaves, !ScreenshotMode.isActive else { return }
        sendingLeaves = true
        defer { sendingLeaves = false }
        for eventId in pendingLeaveEventIds where eventId != currentEvent?.id {
            do {
                _ = try await APIClient.shared.leaveEvent(eventId: eventId, deviceId: deviceId)
                pendingLeaveEventIds.removeAll { $0 == eventId }
            } catch APIError.notFound, APIError.badRequest {
                // The event is gone (or the server refuses it): nothing left to leave.
                pendingLeaveEventIds.removeAll { $0 == eventId }
            } catch {
                AppLog.caught(error, .net, "leave", level: .notice)
                return
            }
        }
    }

    /// Server work that failed offline, sent once the server answers again (a bundle refresh
    /// succeeded): the join, a device registration, queued leaves.
    private func retryPendingServerWork(eventId: Int) {
        if joinedEventId != eventId {
            Task { await self.ensureJoined() }
        }
        if deviceSyncPending {
            deviceSyncPending = false
            Task { await self.syncDevice() }
        }
        if !pendingLeaveEventIds.isEmpty {
            Task { await self.sendPendingLeaves() }
        }
    }

    /// The event is gone (404 from the bundle): forget it and return to the launch screen.
    private func forgetEvent() {
        AppLog.notice(.lifecycleEventLeft, "The event is gone (404): back to the launch screen",
                      ["event_id": .int(currentEvent?.id ?? 0), "reason": "404"])
        usage.flush()
        savedEventCode = nil
        currentEvent = nil
        resetContent()
        deleteSavedEvent()
    }

    private func resetContent() {
        inflightRefresh?.task.cancel()
        inflightRefresh = nil
        etag = nil
        contentVersion = nil
        bundleData = nil
        lastSavedRefresh = nil
        joinedEventId = nil
        display = .default
        categories = []
        locations = []
        schedule = []
        notifications = []
        screenLayouts = nil
        lastMapRegion = nil
        liveActivitySettings = nil
        loadError = nil
        refreshProblem = nil
        refreshFailures = 0
        lastRefreshed = nil
        hasAppliedDefaultTab = false
        mapNavigation.reset()
        searchText = ""
        searchPath = NavigationPath()
        focusRequest = nil
        presentedSheet = nil
        searchIndexTask?.cancel()
        searchIndex = nil
        pendingTour = false
        pendingSharedPlan = nil
        loadPersonalState(for: nil)
        // Ends the Live Activity and removes reminders (the server clears the token on leave).
        liveFollowNeedsUpdate()
    }

    // MARK: - Bundle

    /// Fetches the bundle for the current event. Concurrent calls for the same
    /// event share one request; a 304 just marks the content as fresh.
    /// `silent` (polls and pushes) doesn't toggle `isLoading`, so no spinners
    /// flash; errors are recorded the same way as any refresh.
    /// `fresh` (the preview phone's long-poll): a fetch already in flight is waited for, then
    /// this one fetches again, since that fetch may have started before the change it was told about.
    func refreshBundle(silent: Bool = false, source: RefreshSource = .foreground, fresh: Bool = false) async {
        guard let eventId = currentEvent?.id else { return }
        // Right after a fetch (a join's, say) a foreground or poll refresh adds nothing; pushes and
        // pull to refresh always go (network trace: 3 bundle requests within a minute).
        if source == .foreground || source == .poll, let last = lastFetchAt, last.eventId == eventId,
           Date.now.timeIntervalSince(last.at) < 15 {
            return
        }
        if let inflight = inflightRefresh, inflight.eventId == eventId {
            await inflight.task.value
            guard fresh, currentEvent?.id == eventId, !Task.isCancelled else { return }
        }
        let token = UUID()
        let task = Task { await self.fetchBundle(eventId: eventId, silent: silent, source: source) }
        inflightRefresh = (eventId, token, task)
        await task.value
        if inflightRefresh?.token == token { inflightRefresh = nil }
    }

    /// A 304 re-saves `lastRefreshed` at most this often (the content itself is unchanged).
    private static let refreshSaveInterval: TimeInterval = 5 * 60

    private func fetchBundle(eventId: Int, silent: Bool, source: RefreshSource) async {
        if !silent { isLoading = true }
        defer { if !silent { isLoading = false } }
        let signpost = AppSignpost.begin(.bundleFetch)
        do {
            let result = try await APIClient.shared.bundle(eventId: eventId, etag: etag, deviceId: deviceId)
            let notModified: Bool
            if case .notModified = result { notModified = true } else { notModified = false }
            let ms = AppSignpost.end(signpost, ["cache": .string(notModified ? "304" : "none"), "source": .string(source.rawValue)])
            PerfMetrics.shared.record(notModified ? .perfBundle304 : .perfBundleFetch, detail: PerfBucket.bundleFetch(ms: ms))
            // The user may have left or switched events while we waited.
            guard currentEvent?.id == eventId, !Task.isCancelled else { return }
            let now = Date.now
            lastRefreshed = now
            lastFetchAt = (eventId, now)
            // Avoid needless observation churn from the polls.
            if loadError != nil { loadError = nil }
            if refreshProblem != nil { refreshProblem = nil }
            if refreshFailures != 0 { refreshFailures = 0 }
            switch result {
            case .updated(let bundle, let newEtag, let data):
                let previous = contentVersion
                etag = newEtag
                bundleData = data
                apply(bundle)
                saveEvent()
                AppLog.info(.netBundleApplied, "Bundle v\(bundle.contentVersion) applied", [
                    "content_version": .int(bundle.contentVersion), "previous_version": .int(previous ?? -1),
                    "source": .string(source.rawValue), "bytes": .int(data.count),
                    "locations": .int(bundle.locations.count), "items": .int(bundle.schedule.count),
                    "notifications": .int(bundle.notifications.count),
                ])
            case .notModified:
                AppLog.debug(.netBundleNotModified, "Bundle unchanged (304)", [
                    "content_version": .int(contentVersion ?? -1), "source": .string(source.rawValue),
                ])
                if lastSavedRefresh.map({ now.timeIntervalSince($0) >= Self.refreshSaveInterval }) ?? true {
                    saveEvent()
                }
                if imagesIncomplete { scheduleImageSync() }
            }
            retryPendingServerWork(eventId: eventId)
        } catch APIError.notFound {
            // The event was deleted or unpublished: the only error that drops the saved copy.
            AppSignpost.end(signpost, ["error": "not_found"])
            guard currentEvent?.id == eventId else { return }
            forgetEvent()
        } catch {
            AppSignpost.end(signpost, ["error": .string((error as? APIError)?.logKind ?? "other")])
            AppLog.caught(error, .net, "bundle_refresh", level: silent ? .notice : .warning)
            guard currentEvent?.id == eventId else { return }
            // Saved content stays on screen; the badge shows the last successful refresh.
            loadError = error.localizedDescription
            refreshJitterUnit = Double.random(in: 0...1)
            refreshFailures += 1
            refreshProblem = RefreshProblem(error)
        }
    }

    private func apply(_ bundle: EventBundle) {
        // "See it work" story clock (screenshot mode only): the bundle rebased in memory, never saved.
        let bundle = ScreenshotMode.current?.storyBundle(bundle, now: .now) ?? bundle
        let signpost = AppSignpost.begin(.bundleApply)
        defer { AppSignpost.end(signpost, ["items": .int(bundle.schedule.count)]) }
        let isFirstApply = !hasAppliedDefaultTab
        liveActivitySettings = bundle.liveActivity
        currentEvent = bundle.event
        loadPersonalState(for: bundle.event.id)
        contentVersion = bundle.contentVersion
        display = ScreenshotMode.current?.adjusted(bundle.display) ?? bundle.display
        categories = bundle.categories
        locations = bundle.locations
        schedule = bundle.schedule
        notifications = bundle.notifications
        // Migrated entries start from the content as it is now (organizer changes count from here).
        if !ScreenshotMode.isActive, personal.mySchedule != nil, personal.updateSchedule({ $0.fillFingerprints(bundle) }) {
            savePersonalState()
        }
        // Screenshot mode always draws the built-in layouts, so the store screenshots never change.
        screenLayouts = ScreenshotMode.isActive ? nil : bundle.layout

        let layout = tabLayout
        if pendingNotificationsEventId == bundle.event.id, layout.contains(.notifications) {
            selectedTab = .notifications
            hasAppliedDefaultTab = true
        } else if !hasAppliedDefaultTab {
            selectedTab = layout.defaultTab
            hasAppliedDefaultTab = true
        } else if !layout.tabs.contains(selectedTab) {
            // The organizer hid the tab we were on.
            selectedTab = layout.defaultTab
        }
        pendingNotificationsEventId = nil
        if isFirstApply, hasAppliedDefaultTab {
            // The tab the event opens on (later changes are counted in selectedTab's didSet).
            track(.tabView, detail: selectedTab.rawValue)
        }
        // New images download first; files the new content no longer uses are deleted after.
        scheduleImageSync()
        rebuildSearchIndex(bundle)
        // The onboarding cards after the first join on this device (never in screenshot mode).
        if isFirstApply, !ScreenshotMode.isActive, !UserDefaults.standard.bool(forKey: Keys.onboardingSeen) {
            pendingTour = true
        }
        refreshDerivedPlan()
        assistant.refreshLive()
        liveFollowNeedsUpdate()
        writeJourneyState("bundle")
    }

    /// The search index is built off the main actor (main-thread audit, batch 7: thousands of
    /// tokens for a big event) and assigned in one go when it still matches the content shown.
    @ObservationIgnored private var searchIndexTask: Task<Void, Never>?

    private func rebuildSearchIndex(_ bundle: EventBundle) {
        searchIndexTask?.cancel()
        let version = bundle.contentVersion
        let eventId = bundle.event.id
        searchIndexTask = Task { [weak self] in
            let index = await Self.buildSearchIndex(bundle)
            guard !Task.isCancelled, let self, self.currentEvent?.id == eventId,
                  (self.contentVersion ?? version) == version else { return }
            self.searchIndex = index
        }
    }

    @concurrent
    nonisolated private static func buildSearchIndex(_ bundle: EventBundle) async -> EventSearchIndex {
        let signpost = AppSignpost.begin(.searchIndex)
        defer { AppSignpost.end(signpost, ["items": .int(bundle.schedule.count + bundle.locations.count)]) }
        return EventSearchIndex(bundle)
    }

    /// The content shown, as one bundle (nil outside an event). For search and the assistant.
    var currentBundle: EventBundle? {
        guard let event = currentEvent, hasAppliedDefaultTab else { return nil }
        return EventBundle(
            contentVersion: contentVersion ?? event.contentVersion,
            event: event,
            display: display,
            categories: categories,
            locations: locations,
            schedule: schedule,
            notifications: notifications,
            layout: screenLayouts,
            liveActivity: liveActivitySettings
        )
    }

    // MARK: - Jumps (search results, links, notifications)

    /// Shows one item: in its own tab when that tab is visible (Locations / Schedule select
    /// it, Updates scrolls to and highlights it; the event opens Options), closing any sheet;
    /// otherwise in the search sheet with the item pushed on its stack, so hidden tabs
    /// (`display.tabs`) work too (Back returns to the search results). An open plan page
    /// closes first, so the item is in view.
    func navigate(to target: SearchTarget) {
        guard currentEvent != nil else { return }
        // The plan page is a full-screen cover: it closes first, then the tab (or the search
        // sheet, which can't be presented while the cover is) shows the item.
        if assistant.pageOpen {
            assistant.closePage()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                self.navigate(to: target)
            }
            return
        }
        let tab: EventTab
        switch target {
        case .location:     tab = .locations
        case .scheduleItem: tab = .schedule
        case .notification: tab = .notifications
        case .event:
            presentedSheet = .options
            return
        }
        if shows(tab) {
            presentedSheet = nil
            focusRequest = target
            select(tab)
        } else {
            searchPath = NavigationPath([target])
            presentedSheet = .search
        }
    }

    /// A tap on an item inside the app (cards, results, plan rows): on the plan page its detail
    /// is pushed on the page's own stack (Back returns to the plan); elsewhere its own tab, or
    /// the search sheet for a hidden tab — `navigate(to:)`.
    func open(_ target: SearchTarget) {
        if assistant.pageOpen {
            assistant.pagePath.append(target)
            return
        }
        navigate(to: target)
    }

    /// The floating search button (no on-device model, screenshot mode): opens the search sheet on
    /// its results (the last query stays, like the old search tab), with the field focused. With
    /// the model the floating button is "My plan" and opens the plan page instead.
    func openSearch() {
        guard currentEvent != nil else { return }
        if Self.modelReady {
            openPlanPage()
            return
        }
        searchPath = NavigationPath()
        presentedSheet = .search
    }

    /// Opens the plan page (a full-screen cover over the tabs; no-op without the on-device model).
    /// A sheet that is shown closes first; the cover follows once it has gone.
    /// `fromButton`: the floating Ask Attnd button, which records what is open (API-037).
    func openPlanPage(fromButton: Bool = false) {
        guard Self.modelReady, currentEvent != nil else { return }
        let open = fromButton ? assistantOpenContext : nil
        guard presentedSheet != nil else {
            assistant.openPage(from: open)
            return
        }
        presentedSheet = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            self.assistant.openPage(from: open)
        }
    }

    /// API-035: events whose Home About card is expanded (per launch, not stored).
    var expandedAbout: Set<Int> = []

    // MARK: - What's open (API-037)

    /// Item / place / update details on screen, in the order they appeared (a detail beside the list on
    /// a wide window counts). Details register themselves (`tracksOpenDetail`).
    @ObservationIgnored private var visibleDetails: [EntityRef] = []
    /// The map's selected pin while its card shows (Map tab).
    @ObservationIgnored var mapPinCard: Int?

    func detailAppeared(_ ref: EntityRef) {
        visibleDetails.append(ref)
    }

    func detailDisappeared(_ ref: EntityRef) {
        if let index = visibleDetails.lastIndex(of: ref) { visibleDetails.remove(at: index) }
    }

    /// What the floating button opens the chat from: the newest detail on screen, else the map's open
    /// pin card, else the selected tab (Options while its sheet shows).
    var assistantOpenContext: AssistantOpenContext {
        let tab = presentedSheet == .options ? "options" : selectedTab.rawValue
        return AssistantOpenContext.of(visible: visibleDetails, mapPin: selectedTab == .map && presentedSheet == nil ? mapPinCard : nil,
                                       tab: tab, currentBundle)
    }

    /// "Show on Map" in a location's detail: the Map tab, focused on that pin (any sheet closes).
    /// A detail pushed over the map itself pops, so the map shows the pin's card and route.
    func showOnMap(locationId: Int) {
        guard shows(.map) else { return }
        mapNavigation.showOnMap(locationId)
        presentedSheet = nil
        assistant.closePage()
        select(.map)
    }

    /// Pull to refresh: counted, then a normal bundle refresh.
    func pullToRefresh() async {
        track(.refresh)
        await refreshBundle(source: .pull)
    }

    // MARK: - Deep links

    /// Handles https://attnd.app/join/<event_code>/ and shared plan links
    /// https://attnd.app/p/<event_code>/<payload> (API-015; Universal Links, App Clip
    /// invocations). A shared plan link joins its event, then (readable payload)
    /// keeps the plan in `pendingSharedPlan` for the assistant. On failure the user stays where
    /// they are.
    /// A URL the scene was opened with (`onOpenURL`): Universal Links, the website's `attnd://` button
    /// (the app only) and Live Activity links (`attnd-live://`).
    func handleOpenURL(_ url: URL) async {
        if url.scheme == "https" || url.scheme == "http" {
            await handleDeepLink(url)
        } else if url.scheme?.lowercased() == "attnd" {
            if let link = DeepLink.httpsURL(fromAppScheme: url) {
                await handleDeepLink(link)
            }
        } else {
            await openLiveActivityLink(url)
        }
    }

    func handleDeepLink(_ url: URL) async {
        // The same link can arrive twice (onOpenURL and onContinueUserActivity): handle it once.
        let now = Date()
        if let last = lastDeepLink, last.url == url, now.timeIntervalSince(last.at) < 5 { return }
        lastDeepLink = (url, now)
        if journeyPrefix != nil {
            journeyNotes.lastLink = url.absoluteString
            writeJourneyState("link")
        }
        // A link that launched the app: the saved event first, so a link to the event already
        // joined works offline (`join(code:)` needs no lookup then).
        await restoreSavedEventIfNeeded()
        if let shared = SharedPlanLink.parse(url) {
            AppLog.info(.lifecycleDeepLink, "Opened by a shared plan link", ["kind": "open", "target": "/p/{code}/{payload}/"])
            guard await join(code: shared.eventCode, via: "link") else { return }
            if let payload = shared.payload {
                pendingSharedPlan = PendingSharedPlan(eventCode: shared.eventCode, payload: payload, receivedAt: .now)
                // The plan page shows it as a proposal ("Use This Plan" / "Merge with Mine").
                openPlanPage()
            }
            return
        }
        guard let code = DeepLink.eventCode(from: url) else { return }
        AppLog.info(.lifecycleDeepLink, "Opened by a join link", ["kind": "join", "target": "/join/{id}/"])
        let attend = AttendedJourney.isAllowed ? AttendedJourney.token(from: url) : nil
        if let attend { AttendedJourney.current = attend }  // an attended journey run (dev server builds only)
        let joined = await join(code: code, via: "link", previewToken: DeepLink.previewToken(from: url))
        if attend != nil, joined {
            AttendedJourney.mark("device.joined", ["event": code, "app_version": APIClient.shared.appVersion ?? "",
                                                   "push_token": pushToken == nil ? "none" : "yes"])
        }
    }

    /// Looks up an event by code (QR codes, deep links) and joins it, leaving any
    /// current event first. Returns false if no live event matches.
    @discardableResult
    func join(code: String, via: String = "search", previewToken: String? = nil) async -> Bool {
        if let previewToken { pendingPreviewToken = previewToken }
        if let current = currentEvent, current.eventCode.caseInsensitiveCompare(code) == .orderedSame {
            // Already in it: a preview link still joins again once, with its token.
            if pendingPreviewToken != nil {
                joinedEventId = nil
                await ensureJoined()
            }
            return true
        }
        let event: Event
        do {
            event = try await APIClient.shared.lookupEvent(query: code)
        } catch {
            AppLog.caught(error, .net, "lookup", level: .notice)
            return false
        }
        if let current = currentEvent, current.id != event.id {
            Task { _ = try? await APIClient.shared.leaveEvent(eventId: current.id, deviceId: self.deviceId) }
        }
        await joinEvent(event, via: via)
        return true
    }

    /// Batch 7 (owner): when iOS already allows them, notifications (subscribed) and the location
    /// dot are on for every event joined; never a prompt here.
    func applySystemPermissionsOnJoin() async {
        guard !ScreenshotMode.isActive else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus), !notificationsEnabled {
            notificationsEnabled = true
            liveFollowNeedsUpdate()
            await syncDevice()
        }
        let location = CLLocationManager().authorizationStatus
        if location == .authorizedWhenInUse || location == .authorizedAlways { showUserLocation = true }
    }

    // MARK: - Push notifications

    /// Turns alert notifications on (asking for permission if needed) or off and tells the
    /// server (`subscribed`). The APNs token is registered either way (silent
    /// `content_updated` pushes need no permission). Returns false if permission was denied.
    @discardableResult
    func setNotificationsEnabled(_ enabled: Bool) async -> Bool {
        guard enabled else {
            notificationsEnabled = false
            liveFollowNeedsUpdate()
            await syncDevice()
            return true
        }
        let granted = await Self.requestNotificationAuthorization()
        AppLog.notice(.pushPermission, "Alert permission \(granted ? "granted" : "denied")",
                      ["status": .string(granted ? "granted" : "denied"), "asked": true])
        notificationsEnabled = granted
        registerForRemoteNotifications()
        // Reminders need the permission this may have just granted.
        liveFollowNeedsUpdate()
        await syncDevice()
        return granted
    }

    /// Called at every launch (AppDelegate; the app and the App Clip), whatever the notification
    /// opt-in: silent `content_updated` pushes keep the event live without polling (API-007).
    func registerForRemoteNotifications() {
        guard !ScreenshotMode.isActive else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// Stores a new APNs token and sends it to the server.
    func updatePushToken(_ token: String) {
        pushRegistrationFailed = false
        // Never the token itself.
        AppLog.info(.pushToken, "APNs token received", ["kind": "apns", "changed": .bool(token != pushToken), "length": .int(token.count)])
        if journeyPrefix != nil {
            journeyNotes.pushRegistration = "token"
            writeJourneyState("push-token")
        }
        guard !token.isEmpty, token != pushToken else { return }
        pushToken = token
        Task { await syncDevice() }
    }

    /// APNs registration failed: no silent pushes this launch, so poll more often.
    func pushRegistrationDidFail(_ error: Error? = nil) {
        pushRegistrationFailed = true
        let ns = error.map { $0 as NSError }
        if journeyPrefix != nil {
            journeyNotes.pushRegistration = "failed: \(ns?.domain ?? "unknown") \(ns?.code ?? 0)"
            writeJourneyState("push-token")
        }
        AppLog.warning(.pushTokenFailed, "APNs registration failed: polling every 60 s", [
            "error": .string(ns?.localizedDescription ?? "unknown"), "domain": .string(ns?.domain ?? ""), "code": .int(ns?.code ?? 0),
        ])
    }

    /// `POST devices/` with the current token (omitted while there is none) and the alert
    /// preference as `subscribed`. The server keeps the token even when `subscribed` is false.
    /// Also carries the Live Activity's push token (`live_activity_token`, API-011) until the
    /// server has it: the hex token, or `null` once the activity ended.
    func syncDevice() async {
        guard !ScreenshotMode.isActive else { return }
        let token = liveActivityToken
        let change: LiveActivityTokenChange = liveActivityTokenSynced ? .unchanged : (token.map { LiveActivityTokenChange.set($0) } ?? .clear)
        // Only when something changed since the last registration the server accepted (network
        // trace: 5 identical POSTs in 73 s).
        let body = "\(pushToken ?? "-")|\(notificationsEnabled)|\(currentEvent?.id ?? 0)"
        if change == .unchanged, !deviceSyncPending, body == lastDeviceSyncBody { return }
        do {
            _ = try await APIClient.shared.registerDevice(
                deviceId: deviceId,
                pushToken: pushToken,
                subscribed: notificationsEnabled,
                liveActivityToken: change
            )
            lastDeviceSyncBody = body
            if change != .unchanged, liveActivityToken == token { liveActivityTokenSynced = true }
            deviceSyncPending = false
            AppLog.info(.netDeviceRegistered, "Device registered", [
                "status": 200, "has_push_token": .bool(pushToken != nil), "subscribed": .bool(notificationsEnabled),
                "has_live_activity_token": .bool(liveActivityToken != nil),
            ])
            if change != .unchanged {
                AppLog.info(.liveToken, "Live Activity token sent", ["action": .string(token == nil ? "cleared" : "sent"), "status": 200])
            }
        } catch {
            // Retried with the next registration (launch, token change, Live Activity update) or
            // after the next successful bundle refresh.
            deviceSyncPending = true
            AppLog.caught(error, .push, "device_registration", level: .warning)
        }
    }

    /// A new Live Activity push token (hex), or nil when the activity ended: sent to the server.
    func setLiveActivityToken(_ hex: String?) {
        let token = APIClient.nonEmpty(hex)
        guard token != liveActivityToken || !liveActivityTokenSynced else { return }
        AppLog.info(.liveToken, token == nil ? "Live Activity token cleared" : "Live Activity token received",
                    ["action": .string(token == nil ? "cleared" : "received")])
        liveActivityToken = token
        liveActivityTokenSynced = false
        Task { await syncDevice() }
    }

    /// A push arrived. `content_updated` refetches the bundle (after a random 0–10 s delay)
    /// only when it announces a newer content_version; other pushes refetch right away, and
    /// an opened notification switches to the Notifications tab. Returns whether a refresh
    /// ran (for the background fetch result). The saved copy is on disk before this returns,
    /// so a background wake leaves fresh content for the next launch.
    @discardableResult
    func handlePush(_ payload: PushPayload, opened: Bool) async -> Bool {
        let received = ContinuousClock.now
        if journeyPrefix != nil {
            journeyNotes.note(JourneyProbe.Push(kind: payload.kindName, eventId: payload.eventId,
                                                contentVersion: payload.contentVersion, at: JourneyProbe.timestamp(.now)))
            writeJourneyState("push")
        }
        if AttendedJourney.current != nil {
            AttendedJourney.mark("device.push", ["type": payload.kindName, "opened": opened ? "yes" : "no"])
        }
        AppLog.info(opened ? .pushOpened : .pushReceived, "Push \(payload.kindName)\(opened ? " opened" : "")", {
            var fields: LogFields = ["type": .string(payload.kindName)]
            if let version = payload.contentVersion { fields["content_version"] = .int(version) }
            if let id = payload.notificationId { fields["notification_id"] = .int(id) }
            fields["state"] = .string(UIApplication.shared.applicationState == .active ? "fg" : "bg")
            return fields
        }())
        guard let eventId = payload.eventId else {
            AppLog.warning(.pushDropped, "Push without an event", ["type": .string(payload.kindName), "reason": "no_event"])
            return false
        }
        if opened, currentEvent == nil || currentEvent?.id == eventId {
            // Counted against the push's event, so a tap that cold-launches the app counts too.
            usage.record(.notificationOpen, detail: payload.notificationId.map { String($0) }, eventId: eventId)
        }
        if currentEvent == nil {
            // A silent push may wake the app in the background before any scene launched.
            await restoreSavedEventIfNeeded()
        }
        guard let current = currentEvent else {
            // Cold launch with nothing saved: the event is still being rejoined. Apply once it loads.
            if opened { pendingNotificationsEventId = eventId }
            return false
        }
        guard current.id == eventId else {
            AppLog.info(.pushHandled, "Push for another event", ["type": .string(payload.kindName), "action": "ignored_other_event"])
            return false
        }
        if opened, shows(.notifications) {
            presentedSheet = nil
            select(.notifications)
        }
        if payload.kind == .contentUpdated, !opened {
            guard ContentUpdatePolicy.shouldRefresh(pushedVersion: payload.contentVersion, currentVersion: contentVersion) else {
                AppLog.info(.pushHandled, "content_updated: already current", [
                    "type": .string(payload.kindName), "action": "skipped_not_newer",
                    "ms": .int((ContinuousClock.now - received).wholeMilliseconds),
                ])
                return false
            }
            let delay = ContentUpdatePolicy.jitter(maxMilliseconds: payload.jitterMilliseconds)
            try? await Task.sleep(for: delay)
            guard currentEvent?.id == eventId else { return false }
            // `fresh`: a fetch in flight may predate the version this push announces.
            await refreshBundle(silent: true, source: .push, fresh: true)
            let ms = (ContinuousClock.now - received).wholeMilliseconds
            PerfMetrics.shared.record(.perfPushRefreshDelay, detail: PerfBucket.pushRefreshDelay(ms: ms))
            await diskTask?.value
            AppLog.info(.pushHandled, "content_updated: refreshed in \(ms) ms", [
                "type": .string(payload.kindName), "action": "refreshed", "ms": .int(ms), "delay_ms": .int(delay.wholeMilliseconds),
            ])
            return true
        } else {
            await refreshBundle(source: .push)
        }
        await diskTask?.value
        if AttendedJourney.current != nil, payload.kind == .notification,
           let id = payload.notificationId, notifications.first(where: { $0.id == id })?.priority == .urgent {
            AttendedJourney.mark("device.urgent", ["notification_id": String(id)])
            if let live = LiveFollowController.shared.journeySummary {
                AttendedJourney.mark("device.live", ["urgent_shown": live.urgent == nil ? "no" : "yes",
                                                     "push_token": live.pushToken ? "yes" : "no"])
            }
        }
        AppLog.info(.pushHandled, "Push handled", [
            "type": .string(payload.kindName), "action": .string(opened ? "shown" : "refreshed"),
            "ms": .int((ContinuousClock.now - received).wholeMilliseconds),
        ])
        return true
    }

    // MARK: - Hearts (API-009 usage) and unread updates

    /// Loads the event's hearts and Updates mark when the event changes (nil clears them).
    private func loadPersonalState(for eventId: Int?) {
        guard personalEventId != eventId else { return }
        flushPersonalState()
        personalEventId = eventId
        walkingRoutes.clear()
        // Screenshot mode starts clean and never writes.
        guard let eventId, !ScreenshotMode.isActive,
              let data = UserDefaults.standard.data(forKey: Keys.personal(eventId)),
              let saved = try? JSONDecoder().decode(EventPersonalState.self, from: data) else {
            personal = EventPersonalState()
            loadPlan(for: eventId)
            migrateScheduleIfNeeded()
            return
        }
        personal = saved
        loadPlan(for: eventId)
        migrateScheduleIfNeeded()
    }

    /// My schedule replaces likes (iOS, Nov 21, 2026) and the stored plan (one list, Nov 22,
    /// 2026): once per event the hearted items and places become entries, and an older build's
    /// plan is absorbed (`source: planner`, its meal places, preferences and check-offs), saved,
    /// then its keys deleted. Re-running finds nothing. No metrics.
    private func migrateScheduleIfNeeded() {
        guard let eventId = personalEventId, !ScreenshotMode.isActive else { return }
        var changed = personal.migrateSchedule(plan: nil)
        let legacy = planner.takeLegacyPlan()
        if let legacy { changed = personal.absorbLegacy(plan: legacy) || changed }
        if changed {
            if let bundle = currentBundle { _ = personal.updateSchedule { $0.fillFingerprints(bundle) } }
            savePersonalState()
            flushPersonalState()
            AppLog.debug(.uiAction, "My schedule migrated", ["name": "schedule_migrate", "count": .int(personal.schedule.entries.count)])
        }
        if legacy != nil { planner.deleteLegacy(eventId) }
        refreshDerivedPlan()
    }

    private func loadPlan(for eventId: Int?) {
        planner.load(eventId: eventId)
        assistant.load(eventId: eventId)
    }

    /// Coalesced (perf, batch 7: every heart, "Updates seen" and dismissal encoded the whole
    /// per-event JSON into UserDefaults at once): the in-memory `personal` is the source of truth,
    /// written ~0.6 s after the last change, and at once before it is read back (another event
    /// loads), on background and before the App Clip's handover export.
    func savePersonalState() {
        guard let eventId = personalEventId, !ScreenshotMode.isActive else { return }
        pendingPersonal = (eventId, personal)
        personalSaveTask?.cancel()
        personalSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.flushPersonalState()
        }
    }

    /// Writes a pending personal-state change now (no-op without one).
    func flushPersonalState() {
        personalSaveTask?.cancel()
        personalSaveTask = nil
        guard let pending = pendingPersonal else { return }
        pendingPersonal = nil
        guard let data = try? JSONEncoder().encode(pending.state) else { return }
        UserDefaults.standard.set(data, forKey: Keys.personal(pending.eventId))
    }

    func isHearted(_ target: SearchTarget) -> Bool {
        personal.isHearted(target)
    }

    /// Places shown by the My Schedule chip (Map, Places): saved / timed places and the places of
    /// the schedule's items.
    var myScheduleLocationIds: Set<Int> {
        MySchedule.placeIds(heartedLocations: personal.heartedLocations,
                            heartedItems: personal.heartedScheduleItems, schedule: schedule)
    }

    /// Hearts or unhearts a location or schedule item of the current event, counted as
    /// `location_heart` / `schedule_item_unheart` … with the item's id (API-009).
    func setHeart(_ hearted: Bool, for target: SearchTarget) {
        hearted ? addToSchedule(target) : removeFromSchedule(target)
    }

    func toggleHeart(_ target: SearchTarget) {
        setHeart(!isHearted(target), for: target)
    }

    // MARK: - My schedule (iOS, replaces likes and the stored plan)

    /// The current event's My schedule (empty outside an event and in screenshot mode).
    var mySchedule: MySchedule { personal.schedule }

    func isInSchedule(_ target: SearchTarget) -> Bool { personal.schedule.contains(target) }

    /// Adds an item, or a place at a time (nil: saved without one). A place already there gets
    /// the new time. Counted (API-009) only when it wasn't in My schedule.
    func addToSchedule(_ target: SearchTarget, at: Date? = nil, minutes: Int? = nil,
                       source: ScheduleEntrySource = .you, reason: String? = nil) {
        guard currentEvent != nil else { return }
        let bundle = currentBundle
        let before = personal.schedule
        let change: MyScheduleChange? = personal.updateSchedule { (schedule: inout MySchedule) -> MyScheduleChange? in
            let change = schedule.add(target, at: at, minutes: minutes)
            if change?.metric != nil, let (kind, id) = MySchedule.key(target),
               let index = schedule.entries.firstIndex(where: { $0.kind == kind && $0.id == id }) {
                schedule.entries[index].source = source
                schedule.entries[index].reason = ScheduleEntry.cleanReason(reason)
            }
            if let bundle { _ = schedule.fillFingerprints(bundle) }
            return change
        }
        // One Undo history (one list §3): adds and time changes are undoable.
        if change != nil { planner.push(before) }
        scheduleDidChange(change.map { [$0] } ?? [])
    }

    /// The heart: adds at once (a place as a saved place, no time), with an Undo toast.
    func addToScheduleWithUndo(_ target: SearchTarget) {
        guard currentEvent != nil, !isInSchedule(target) else { return }
        addToSchedule(target)
        guard isInSchedule(target) else { return }
        let name: String
        switch target {
        case .scheduleItem(let id): name = schedule.first { $0.id == id }?.name ?? "It"
        case .location(let id): name = location(id: id)?.name ?? "It"
        default: name = "It"
        }
        showUndo("\(name) added to My Schedule") { [weak self] in _ = self?.undoScheduleChange() }
    }

    /// Items in My schedule the organizer moved, changed or cancelled (Schedule tab hints).
    var scheduleOrganizerChanges: [MySchedule.OrganizerChange] {
        guard let bundle = currentBundle, !ScreenshotMode.isActive else { return [] }
        return mySchedule.organizerChanges(bundle)
    }

    /// "Keep" on an organizer change: the item as it is now.
    func keepOrganizerChange(_ itemId: Int) {
        guard let bundle = currentBundle else { return }
        personal.updateSchedule { $0.keepChange(itemId, bundle) }
        savePersonalState()
        refreshDerivedPlan()
        liveFollowNeedsUpdate()
    }

    func removeFromSchedule(_ target: SearchTarget) {
        guard currentEvent != nil else { return }
        let before = personal.schedule
        let change = personal.updateSchedule { $0.remove(target) }
        if change != nil { planner.push(before) }
        scheduleDidChange(change.map { [$0] } ?? [])
    }

    /// A place entry's time (nil: keep it saved without a time).
    func moveEntry(_ target: SearchTarget, to at: Date?) {
        guard currentEvent != nil else { return }
        let before = personal.schedule
        let change = personal.updateSchedule { $0.move(target, to: at) }
        if change != nil { planner.push(before) }
        scheduleDidChange(change.map { [$0] } ?? [])
    }

    /// The entry's reminder (minutes before; 0 = off; nil = the default 15 min).
    func setReminder(_ target: SearchTarget, minutes: Int?) {
        guard currentEvent != nil else { return }
        scheduleDidChange(personal.updateSchedule { $0.setReminder(target, minutes: minutes) }.map { [$0] } ?? [])
    }

    /// Check-offs (tap or auto): a per-event set, outside the Undo history.
    func setCheckedOff(_ itemId: Int, _ done: Bool) {
        guard currentEvent != nil else { return }
        let before = personal.checkedOff
        if done { personal.checkedOff.insert(itemId) } else { personal.checkedOff.remove(itemId) }
        guard personal.checkedOff != before else { return }
        savePersonalState()
        refreshDerivedPlan()
    }

    /// What the planner was told (one list §1), kept with the personal state.
    func setPlannerPreferences(_ preferences: SchedulePreferences) {
        guard currentEvent != nil, preferences != personal.plannerPreferences else { return }
        personal.plannerPreferences = preferences
        savePersonalState()
    }

    /// Applies a proposal to My schedule (one list §3) as one entry on the Undo history.
    func applyScheduleProposal(_ proposal: ScheduleProposal, source: ScheduleEntrySource = .planner) {
        guard currentEvent != nil, !ScreenshotMode.isActive, !proposal.isEmpty else { return }
        let bundle = currentBundle
        let before = personal.schedule
        let changes = personal.updateSchedule { (schedule: inout MySchedule) -> [MyScheduleChange] in
            let changes = schedule.apply(proposal, source: source)
            if let bundle { _ = schedule.fillFingerprints(bundle) }
            return changes
        }
        if personal.schedule != before { planner.push(before) }
        scheduleDidChange(changes)
    }

    /// "undo", the Undo card and the toast: My schedule as it was before the last change. Adds and
    /// removes it reverses are counted (API-009) like any other. False with nothing to undo.
    @discardableResult
    func undoScheduleChange() -> Bool {
        guard currentEvent != nil, let restored = planner.pop() else { return false }
        let before = personal.schedule
        personal.updateSchedule { $0 = restored }
        var changes: [MyScheduleChange] = []
        for id in restored.itemIds.subtracting(before.itemIds).sorted() { changes.append(MyScheduleChange(metric: .scheduleItemHeart, target: .scheduleItem(id))) }
        for id in before.itemIds.subtracting(restored.itemIds).sorted() { changes.append(MyScheduleChange(metric: .scheduleItemUnheart, target: .scheduleItem(id))) }
        for id in restored.placeIds.subtracting(before.placeIds).sorted() { changes.append(MyScheduleChange(metric: .locationHeart, target: .location(id))) }
        for id in before.placeIds.subtracting(restored.placeIds).sorted() { changes.append(MyScheduleChange(metric: .locationUnheart, target: .location(id))) }
        if changes.isEmpty, let first = restored.entries.first ?? before.entries.first {
            changes.append(MyScheduleChange(metric: nil, target: first.target))
        }
        scheduleDidChange(changes)
        return true
    }

    /// Saves, counts real adds / removes (API-009), recomputes the day view and updates the Live
    /// Activity, reminders and widgets that follow My schedule.
    private func scheduleDidChange(_ changes: [MyScheduleChange]) {
        guard !changes.isEmpty else { return }
        savePersonalState()
        for change in changes {
            guard let metric = change.metric else { continue }
            switch change.target {
            case .location(let id), .scheduleItem(let id): track(metric, id: id)
            case .notification, .event: break
            }
        }
        refreshDerivedPlan()
        liveFollowNeedsUpdate()
    }

    var hasHearts: Bool { personal.hasHearts }

    /// The Updates tab's badge: updates sent since the tab was last seen (0 in screenshot mode).
    var unreadUpdatesCount: Int {
        guard !ScreenshotMode.isActive else { return 0 }
        return UpdatesInbox.unreadCount(notifications, seenAt: personal.updatesSeenAt)
    }

    /// The newest unread update (≤ 24 h old, not dismissed) for the banner above the other tabs.
    func latestUpdateBanner(now: Date = .now) -> AppNotification? {
        guard !ScreenshotMode.isActive, currentEvent != nil else { return nil }
        return UpdatesInbox.banner(
            notifications,
            seenAt: personal.updatesSeenAt,
            dismissedId: personal.dismissedUpdateBannerId,
            now: now
        )
    }

    /// The Updates list is on screen: everything in it counts as seen.
    func markUpdatesSeen() {
        guard currentEvent != nil else { return }
        let unread = UpdatesInbox.unreadCount(notifications, seenAt: personal.updatesSeenAt)
        guard unread > 0 || personal.updatesSeenAt == nil else { return }
        personal.updatesSeenAt = UpdatesInbox.seenMark(notifications, now: .now)
        savePersonalState()
    }

    func dismissLatestUpdate(_ notificationId: Int) {
        personal.dismissedUpdateBannerId = notificationId
        savePersonalState()
    }

    // MARK: - Urgent announcements (API-011)

    /// The newest urgent announcement (≤ 12 h old, not dismissed) for the prominent banner above
    /// the tabs and the Live Activity.
    func urgentBanner(now: Date = .now) -> AppNotification? {
        guard !ScreenshotMode.isActive, currentEvent != nil else { return nil }
        return UpdatesInbox.urgent(notifications, dismissed: personal.dismissedUrgentIds, now: now)
    }

    /// Dismisses an urgent announcement everywhere (banner, Live Activity, newest-update banner).
    func dismissUrgent(_ notificationId: Int) {
        guard currentEvent != nil else { return }
        personal.dismissedUrgentIds.insert(notificationId)
        personal.dismissedUpdateBannerId = notificationId
        savePersonalState()
        liveFollowNeedsUpdate()
    }

    /// Home's urgent card swiped away: dismissed like the banner, with an Undo toast (~6 s).
    func dismissUrgentWithUndo(_ notificationId: Int) {
        dismissUrgent(notificationId)
        showUndo("Urgent update dismissed") { [weak self] in self?.restoreUrgent(notificationId) }
    }

    /// Shows the Undo toast for ~6 s (a newer one replaces it).
    func showUndo(_ message: String, undo: @escaping @MainActor () -> Void) {
        let token = UUID()
        undoToast = UndoToast(id: token, message: message, undo: undo, touchX: lastTouchX)
        lastTouchX = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if self?.undoToast?.id == token { self?.undoToast = nil }
        }
    }

    /// Undo of a dismissed urgent announcement.
    func restoreUrgent(_ notificationId: Int) {
        guard currentEvent != nil, personal.dismissedUrgentIds.remove(notificationId) != nil else { return }
        if personal.dismissedUpdateBannerId == notificationId { personal.dismissedUpdateBannerId = nil }
        savePersonalState()
        liveFollowNeedsUpdate()
    }

    // MARK: - Follow on Lock Screen (Live Activity), reminders, onboarding

    /// "Follow on Lock Screen" for this event (default on: batch 7 starts the activity on join).
    var followsOnLockScreen: Bool {
        return personal.followOnLockScreen ?? true
    }

    func setFollowOnLockScreen(_ on: Bool) {
        guard currentEvent != nil, personal.followOnLockScreen != on else { return }
        AppLog.notice(.liveFollowChanged, on ? "Follow on Lock Screen on" : "Follow on Lock Screen off", ["on": .bool(on), "default": false])
        personal.followOnLockScreen = on
        savePersonalState()
        liveFollowNeedsUpdate()
    }

    /// Reminders before My schedule's entries for this event (shared live-follow §8, like Android's
    /// `PlanStore.reminders`): the user's choice, else on while following on the Lock Screen. They
    /// also need the notification permission; the organizer's notifications (`notificationsEnabled`)
    /// are a separate switch.
    var remindersOn: Bool {
        personal.reminders ?? followsOnLockScreen
    }

    /// The assistant's `reminders(on)` and its setting card. Turning them on asks for the
    /// notification permission when it isn't decided; returns false when it was denied.
    @discardableResult
    func setReminders(_ on: Bool) async -> Bool {
        guard currentEvent != nil else { return false }
        let granted = on ? await Self.requestNotificationAuthorization() : true
        AppLog.debug(.uiAction, "Reminders \(on ? "on" : "off")", ["name": .string(on ? "reminders_on" : "reminders_off")])
        if personal.reminders != on {
            personal.reminders = on
            savePersonalState()
        }
        liveFollowNeedsUpdate()
        return granted
    }

    /// "Skip" in the Live Activity: it moves on to the item after this one.
    func skipActivityItem(_ itemId: Int) {
        guard currentEvent != nil, personal.skippedItems.insert(itemId).inserted else { return }
        savePersonalState()
        liveFollowNeedsUpdate()
    }

    /// My schedule's places with a time, for the Live Activity.
    func followPlaces(_ bundle: EventBundle) -> [FollowPlace] {
        mySchedule.entries.compactMap { entry -> FollowPlace? in
            guard entry.kind == .place, let start = entry.at, let location = bundle.location(entry.id) else { return nil }
            let end = start.addingTimeInterval(TimeInterval((entry.minutes ?? MySchedule.defaultMinutes) * 60))
            return FollowPlace(locationId: location.id, name: location.name, start: start, end: end)
        }
    }

    /// The user's position changed (walk minutes in the Live Activity).
    func userLocationDidChange() {
        // Position samples for auto check-off and running late (only while already tracked).
        assistant.onLocation(userLocation.isAuthorized ? userLocation.location : nil)
        liveFollowNeedsUpdate()
    }

    // MARK: - Preview phone (API-026)

    /// The scene came to the foreground or left it: the preview long-poll runs only in the foreground.
    func setForeground(_ active: Bool) {
        inForeground = active
        updatePreviewPolling()
    }

    /// Holds `changes/` while this is the event's preview phone and the app is on screen.
    private func updatePreviewPolling() {
        let wanted = inForeground && previewEventId != nil && previewEventId == currentEvent?.id && !ScreenshotMode.isActive
        let preview = previewEventId != nil && previewEventId == currentEvent?.id && !ScreenshotMode.isActive
        if instantUpdates != preview { instantUpdates = preview }
        if !wanted {
            previewTask?.cancel()
            previewTask = nil
            return
        }
        guard previewTask == nil else { return }
        let task = Task<Void, Never> { [weak self] in
            guard let self else { return }
            await self.previewLoop()
        }
        previewTask = task
        Task { [weak self] in
            await task.value
            if self?.previewTask == task { self?.previewTask = nil }
        }
    }

    private func previewLoop() async {
        while !Task.isCancelled {
            guard let event = currentEvent, previewEventId == event.id, inForeground else { return }
            do {
                let since = contentVersion
                let answer = try await APIClient.shared.changes(eventId: event.id, since: since, deviceId: deviceId)
                guard !Task.isCancelled, currentEvent?.id == event.id else { return }
                switch PreviewPoll.next(answer, since: since) {
                case .refresh:
                    // At once, no random wait (a preview phone), and `fresh`: a fetch already in
                    // flight may have started before the change and answer the old version, so this
                    // one fetches after it instead of sharing it (Dec 2, 2026: that cost a 15 s wait).
                    // A refresh that didn't move the version (offline, an error) waits before asking again.
                    await refreshBundle(silent: true, source: .push, fresh: true)
                    if contentVersion == since { try await Task.sleep(for: .seconds(15)) }
                case .wait(let seconds):
                    if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) }
                case .stop:
                    AppLog.notice(.lifecycleEventJoined, "No longer the preview phone",
                                  ["event_id": .int(event.id), "via": "preview_ended"])
                    previewEventId = nil
                    return
                }
            } catch is CancellationError {
                return
            } catch {
                // Retried every 15 s while the preview phone polls: expected offline.
                AppLog.caught(error, .net, "preview_changes", level: .notice)
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    /// The scene became active: the Live Activity can start now (foreground only).
    func sceneDidBecomeActive() {
        refreshOnDeviceModel()
        liveFollowNeedsUpdate()
    }

    /// Shows the onboarding cards (first join, or Options → Tour).
    func showTour() {
        guard currentEvent != nil, !ScreenshotMode.isActive else { return }
        pendingTour = false
        presentedSheet = .tour
    }

    /// The onboarding cards were shown: not again automatically.
    func markTourSeen() {
        pendingTour = false
        UserDefaults.standard.set(true, forKey: Keys.onboardingSeen)
    }

    /// Links from the Live Activity and the app's notifications (`attnd-live://…`): an item's
    /// detail, the map at a location (with the walking route), Updates at a notification, or
    /// "follow" (start the Live Activity). Links for another event are ignored.
    func openLiveActivityLink(_ url: URL) async {
        guard let parsed = LiveActivityLink.parse(url) else { return }
        await restoreSavedEventIfNeeded()
        guard currentEvent?.id == parsed.eventId else { return }
        switch parsed.link {
        case .item(let id):
            navigate(to: .scheduleItem(id))
        case .map(let locationId):
            if shows(.map) {
                showOnMap(locationId: locationId)
            } else {
                navigate(to: .location(locationId))
            }
        case .updates(let id?):
            navigate(to: .notification(id))
        case .updates(nil):
            if shows(.notifications) {
                presentedSheet = nil
                select(.notifications)
            }
        case .follow:
            LiveFollowController.shared.followNow()
        case .plan:
            showMyPlan()
        case .place(let id):
            navigate(to: .location(id))
        }
    }

    /// The Live Activity and reminders follow the content.
    private func liveFollowNeedsUpdate() {
        LiveFollowController.shared.setNeedsUpdate()
    }

    // MARK: - Usage (API-005)

    /// Counts one anonymous usage event for the joined event. No-op when not in an event.
    /// Never pass identifying data or search text as `detail`.
    func track(_ metric: UsageMetric, detail: String? = nil) {
        // Screenshot runs don't count as usage.
        guard !ScreenshotMode.isActive else { return }
        guard let eventId = currentEvent?.id else { return }
        switch metric {
        case .locationView, .scheduleItemView:
            // Detail screens (tabs and sheets log themselves).
            let name = metric == .locationView ? "location" : "schedule_item"
            AppLog.debug(.uiScreen, "\(name) \(detail ?? "")", ["name": .string(name), "id": .string(detail ?? "")])
        case .locationHeart, .scheduleItemHeart, .locationUnheart, .scheduleItemUnheart, .refresh:
            let name = metric == .refresh ? "refresh" : (metric == .locationHeart || metric == .scheduleItemHeart ? "heart" : "unheart")
            AppLog.debug(.uiAction, name, ["name": .string(name), "id": .string(detail ?? "")])
        default:
            break
        }
        usage.record(metric, detail: detail, eventId: eventId)
    }

    /// API-036: an attendee opened a link: usage `link_tap` (`<target>.<sha256 8>` of the URL as sent) and
    /// `ui.link_tap` (target, kind, id, host; never the full URL). The view opens it.
    func linkTapped(_ link: ContextLink, target: LinkTarget) {
        var fields: LogFields = [:]
        for (key, value) in LinkTap.logFields(target, kind: link.kind, url: link.sent) {
            fields[key] = key == "id" ? (Int(value).map(LogValue.int) ?? .string(value)) : .string(value)
        }
        AppLog.info(.uiLinkTap, "Link tap", fields)
        track(.linkTap, detail: LinkTap.detail(target, url: link.sent))
    }

    /// `track(.locationView, id: location.id)`
    func track(_ metric: UsageMetric, id: Int) {
        track(metric, detail: String(id))
    }

    /// Sends pending counts now (the app is going to the background).
    func flushUsage() {
        usage.flush()
    }

    /// Asks for alert permission if it hasn't been decided yet.
    /// Runs off the main actor so only the Sendable result crosses back.
    nonisolated private static func requestNotificationAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            return false
        }
    }
}

// MARK: - Usage reporter (API-005)

/// Aggregates anonymous usage counts in memory (`UsageAggregator`) and sends them with
/// `POST events/<id>/usage/` at most every ~60 s while there is pending data, when the
/// app goes to the background and before leaving or switching events. A batch that fails
/// is retried once on the next flush, then dropped. Never blocks, never surfaces errors.
@MainActor
final class UsageReporter {

    typealias Sender = @Sendable (_ eventId: Int, _ entries: [UsageEntry]) async throws -> Void

    private struct Batch {
        var eventId: Int
        var entries: [UsageEntry]
    }

    static let flushInterval: Duration = .seconds(60)

    private var aggregator = UsageAggregator()
    /// The joined event: waiting perf counts (API-014, `PerfMetrics`) go into its batches.
    var eventId: Int? {
        didSet { if eventId != nil, !PerfMetrics.shared.isEmpty { scheduleFlush() } }
    }
    private var drainsPerfMetrics = false
    /// Batches whose first send failed; sent once more on the next flush.
    private var retryBatches: [Batch] = []
    private var timer: Task<Void, Never>?
    private let sender: Sender

    init(sender: @escaping Sender = { eventId, entries in
        try await APIClient.shared.sendUsage(eventId: eventId, entries: entries)
    }) {
        self.sender = sender
    }

    func record(_ metric: UsageMetric, detail: String? = nil, eventId: Int) {
        aggregator.record(metric, detail: detail, eventId: eventId, at: .now)
        scheduleFlush()
    }

    /// The app's reporter (not the tests') also sends the perf counts.
    func attachPerfMetrics() {
        drainsPerfMetrics = true
        PerfMetrics.shared.setObserver { [weak self] in
            Task { @MainActor in
                guard let self, self.eventId != nil else { return }
                self.scheduleFlush()
            }
        }
    }

    /// Sends everything pending in the background. Safe to call often.
    func flush() {
        timer?.cancel()
        timer = nil
        // Perf counts made outside an event wait for the next one (or are dropped after 6 days).
        if drainsPerfMetrics, let eventId {
            for entry in PerfMetrics.shared.drain() {
                aggregator.record(entry.metric, detail: entry.detail, eventId: eventId, at: entry.at, count: entry.count)
            }
        }
        let retries = retryBatches
        retryBatches = []
        let fresh = aggregator.drain()
        guard !retries.isEmpty || !fresh.isEmpty else { return }
        let sender = self.sender
        Task { [weak self] in
            for batch in retries {
                // Second attempt: on failure the batch is dropped.
                try? await sender(batch.eventId, batch.entries)
            }
            var failed: [Batch] = []
            for (eventId, entries) in fresh {
                for chunk in UsageAggregator.chunks(entries) {
                    do {
                        try await sender(eventId, chunk)
                        AppLog.debug(.netUsageFlushed, "Usage batch sent", ["entries": .int(chunk.count), "status": 200])
                    } catch {
                        AppLog.debug(.netUsageFlushed, "Usage batch failed (retried once)", [
                            "entries": .int(chunk.count), "status": 0, "retry": .bool(false),
                        ])
                        failed.append(Batch(eventId: eventId, entries: chunk))
                    }
                }
            }
            guard let self, !failed.isEmpty else { return }
            self.retryBatches.append(contentsOf: failed)
            self.scheduleFlush()
        }
    }

    private func scheduleFlush() {
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: UsageReporter.flushInterval)
            guard !Task.isCancelled, let self else { return }
            self.timer = nil
            self.flush()
        }
    }
}

// MARK: - Offline event copy (API-007)

/// The joined event's bundle on disk: `Application Support/attnd-event/event.json`, one
/// `SavedEvent` written atomically. Application Support (not Caches) because the system
/// may purge Caches under storage pressure, and the point is that the event still opens
/// with no signal at the venue; the directory is excluded from backups (it's re-downloadable).
/// The App Clip has its own container, which the system may purge; that's fine.
actor EventStore {
    static let shared = EventStore()

    private let fileURL: URL?

    init(directoryName: String = "attnd-event") {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        fileURL = base?.appendingPathComponent(directoryName, isDirectory: true)
            .appendingPathComponent("event.json")
    }

    /// The saved event and its decoded bundle, or nil (none, unreadable or another format).
    /// An unreadable file is deleted.
    func load() -> (SavedEvent, EventBundle)? {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return nil }
        do {
            let saved = try SavedEvent.decode(data)
            return (saved, try saved.decodedBundle())
        } catch {
            AppLog.error(.storageBundleFailed, "The saved event could not be read", {
                var fields = LogRedaction.errorFields(error)
                fields["op"] = "restore"
                fields["error"] = .string(String(describing: type(of: error)))
                return fields
            }())
            try? FileManager.default.removeItem(at: fileURL)
            return nil
        }
    }

    func save(_ saved: SavedEvent, contentVersion: Int? = nil) {
        guard let fileURL else { return }
        let started = ContinuousClock.now
        let signpost = AppSignpost.begin(.bundleSave)
        defer { AppSignpost.end(signpost) }
        do {
            let data = try SavedEvent.encode(saved)
            let directory = fileURL.deletingLastPathComponent()
            StorageDirectory.prepare(directory)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let ms = (ContinuousClock.now - started).wholeMilliseconds
            AppLog.debug(.storageBundleSaved, "Saved event written (\(data.count) bytes, \(ms) ms)",
                         ["bytes": .int(data.count), "ms": .int(ms), "content_version": .int(contentVersion ?? -1)])
        } catch {
            AppLog.error(.storageBundleFailed, "The saved event could not be written", {
                var fields = LogRedaction.errorFields(error)
                fields["op"] = "save"
                fields["error"] = .string(String(describing: type(of: error)))
                return fields
            }())
        }
    }

    func delete() {
        guard let fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }
}

/// Creates an Application Support subdirectory (once) and excludes it from backups.
enum StorageDirectory {
    static func prepare(_ directory: URL) {
        guard !FileManager.default.fileExists(atPath: directory.path) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// The Undo toast over the tabs.
struct UndoToast: Identifiable {
    var id: UUID
    var message: String
    var undo: @MainActor () -> Void
    /// Where the action was tapped (window x), so the toast stays in that pane; nil = the primary pane.
    var touchX: CGFloat? = nil
}

#if DEBUG
/// `-AttndAudit <home|schedule|map|locations|place|chat>`: the iPhone Duo layout audit (Debug / Dev
/// builds only; see `AppState.launchForAudit`).
enum LayoutAudit {
    static var screen: String? {
        UserDefaults.standard.string(forKey: "AttndAudit")?.trimmingCharacters(in: .whitespaces).lowercased().nilIfEmptyAudit
    }
}

private extension String {
    var nilIfEmptyAudit: String? { isEmpty ? nil : self }
}

// MARK: - Customer journey (JourneyProbe.swift)

extension AppState {
    /// Writes what the app shows for the journey runner (nothing outside a journey).
    fileprivate func writeJourneyState(_ reason: String) {
        guard journeyPrefix != nil else { return }
        let layout = tabLayout
        var state = JourneyProbe.State(reason: reason, writtenAt: JourneyProbe.timestamp(.now),
                                       launch: JourneyProbe.argument(JourneyProbe.launchKey), deviceId: deviceId,
                                       appClip: JourneyProbe.isAppClip)
        if let event = currentEvent, hasAppliedDefaultTab {
            state.event = JourneyProbe.EventInfo(id: event.id, code: event.eventCode, name: event.name,
                                                 timeZone: event.timeZoneIdentifier)
            state.contentVersion = contentVersion ?? event.contentVersion
            state.tabs = layout.tabs.map(\.rawValue)
            state.defaultTab = layout.defaultTab.rawValue
            state.selectedTab = selectedTab.rawValue
            state.themeLightPrimary = event.theme?.light?.primary
            state.locations = locations.map(JourneyProbe.place)
            state.schedule = schedule.map(JourneyProbe.item)
            state.notifications = notifications.map(JourneyProbe.note)
            state.myScheduleItems = mySchedule.itemIds.sorted()
        }
        state.sheet = presentedSheet?.rawValue
        state.pendingTour = pendingTour
        state.hasAssistant = hasAssistant
        state.assistantOpen = assistant.pageOpen
        state.screen = journeyNotes.screen
        state.screenError = journeyNotes.screenError
        state.command = journeyNotes.command
        state.lastLink = journeyNotes.lastLink
        state.pushes = journeyNotes.pushes
        state.pushRegistration = journeyNotes.pushRegistration
        state.offline = JourneyProbe.isOffline
        state.liveActivity = LiveFollowController.shared.journeySummary
        if let bundle = currentBundle {
            state.organizerChanges = mySchedule.organizerChanges(bundle).map { change in
                switch change.kind {
                case .moved(let start): return "moved|\(change.name)|\(JourneyProbe.timestamp(start))"
                case .changed: return "changed|\(change.name)"
                case .cancelled: return "cancelled|\(change.name)"
                }
            }
        }
        JourneyProbe.write(state)
    }

    /// The runner's launch arguments: a scanned QR payload to join (the scanner's path), then a screen to open.
    fileprivate func runJourney() async {
        writeJourneyState("launch")
        if let scanned = JourneyProbe.argument(JourneyProbe.scannedKey) {
            if let code = DeepLink.eventCode(fromScanned: scanned) {
                _ = await join(code: code, via: "qr", previewToken: DeepLink.previewToken(fromScanned: scanned))
            } else {
                journeyNotes.screenError = "QR payload not recognised"
            }
            writeJourneyState("scanned")
        }
        // A link handed over as an argument takes the scene's own path (`handleOpenURL`), for when the
        // simulator holds `simctl openurl` behind its "Open in Attnd?" confirmation.
        if let raw = JourneyProbe.argument(JourneyProbe.openURLKey), let url = URL(string: raw) {
            await handleOpenURL(url)
            writeJourneyState("opened")
        }
        if let screen = JourneyProbe.argument(JourneyProbe.screenKey) {
            // The saved event is restored and refreshed by the normal launch; wait for it to be shown.
            var waited = 0
            while !(hasAppliedDefaultTab && currentEvent != nil), waited < 90 {
                try? await Task.sleep(for: .seconds(1))
                waited += 1
            }
            journeyNotes.screenError = openJourneyScreen(screen)
            // Give SwiftUI time to show it before the runner takes the screenshot.
            try? await Task.sleep(for: .seconds(2))
            journeyNotes.screen = screen
            writeJourneyState("screen")
        }
        await followJourneyCommands()
    }

    /// The runner's later screens without a relaunch (`JourneyProbe.commandFileName`, polled twice a second while the
    /// app runs). A command already there at launch is an earlier launch's: never carried out again.
    private func followJourneyCommands() async {
        var handled = JourneyProbe.readCommand()?.id
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(500))
            guard let command = JourneyProbe.readCommand(), command.id != handled else { continue }
            handled = command.id
            journeyNotes.screenError = openJourneyScreen(command.screen)
            try? await Task.sleep(for: .seconds(1))
            journeyNotes.screen = command.screen
            journeyNotes.command = command.id
            writeJourneyState("command")
        }
    }

    /// Opens one screen the way a person would get there; returns why it couldn't (nil: opened).
    private func openJourneyScreen(_ screen: String) -> String? {
        guard let bundle = currentBundle else { return "no event shown" }
        pendingTour = false
        presentedSheet = nil
        if assistant.pageOpen { assistant.closePage() }
        let tabs: [String: EventTab] = ["home": .home, "map": .map, "places": .locations, "schedule": .schedule,
                                        "my-schedule": .schedule, "updates": .notifications]
        if let tab = tabs[screen] {
            return select(tab) ? nil : "\(tab.rawValue) isn't one of the event's tabs"
        }
        if screen.hasPrefix("heart:") {
            // Phase 4: the heart on one item by id (the live items), then the Schedule tab.
            guard let id = Int(screen.dropFirst(6)), bundle.scheduleItem(id) != nil else { return "no item \(screen)" }
            if !isInSchedule(.scheduleItem(id)) { setHeart(true, for: .scheduleItem(id)) }
            _ = select(.schedule)
            return isInSchedule(.scheduleItem(id)) ? nil : "the heart didn't add \(id)"
        }
        switch screen {
        case "place":
            guard let place = bundle.locations.first else { return "no place" }
            navigate(to: .location(place.id))
        case "item":
            guard let item = bundle.schedule.first else { return "no schedule item" }
            navigate(to: .scheduleItem(item.id))
        case "heart":
            // The heart on the first upcoming item (else the first), then My schedule (the Schedule tab's first section).
            let now = Date.now
            guard let item = bundle.schedule.first(where: { ($0.startTime ?? .distantPast) > now }) ?? bundle.schedule.first
            else { return "no schedule item" }
            if !isInSchedule(.scheduleItem(item.id)) { setHeart(true, for: .scheduleItem(item.id)) }
            _ = select(.schedule)
            return isInSchedule(.scheduleItem(item.id)) ? nil : "the heart didn't add \(item.id)"
        case "assistant":
            guard hasAssistant else { return "unavailable: no on-device model on this simulator" }
            openPlanPage()
        case "options":
            presentedSheet = .options
        default:
            return "unknown screen \(screen)"
        }
        return nil
    }
}

extension AppState {
    /// Previews only (DuoViews.swift `PreviewFixture`): shows a bundle as if it had just arrived.
    func applyForPreview(_ bundle: EventBundle) {
        apply(bundle)
    }
}
#else
// Release has no customer journey (JourneyProbe is Debug / Dev only, `journeyPrefix` is always nil there), but the
// call sites are shared: these keep the Release (App Store) archive compiling.
extension AppState {
    fileprivate func writeJourneyState(_ reason: String) {}
    fileprivate func runJourney() async {}
}
#endif

// MARK: - App Clip → full app (AppHandover.swift holds the pure part)

extension AppHandover {
    static var sharedDefaults: UserDefaults? { UserDefaults(suiteName: groupId) }

    static var sharedDirectory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupId)
    }

    /// `Application Support/attnd-event/event.json` (EventStore's file).
    static var eventFile: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("attnd-event", isDirectory: true)
            .appendingPathComponent("event.json")
    }

    static var isAppClip: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".clip") ?? false }

    /// The app at launch (before AppState reads its preferences).
    static func importAtLaunch() -> Bool {
        guard !isAppClip, let shared = sharedDefaults else { return false }
        return importIfNeeded(into: .standard, from: shared, eventFile: eventFile, sharedDirectory: sharedDirectory)
    }

    /// The clip, after saving and when it goes to the background.
    static func exportFromClip() {
        guard isAppClip, let shared = sharedDefaults else { return }
        // The transcript, plan history and conversation are already files in the group
        // container (AssistantFiles); make sure the queued writes have landed.
        AssistantFiles.shared.flush()
        export(from: .standard, to: shared, eventFile: eventFile, sharedDirectory: sharedDirectory)
    }

    /// The clip, before running its Live Activity and reminders.
    static var clipSuperseded: Bool { isAppClip && appTookOver(sharedDefaults) }
}

/// An organizer update shown inside the app while it was open.
struct InAppBanner: Equatable, Sendable {
    var notificationId: Int
    var title: String
    var body: String
    var urgent = false
}
