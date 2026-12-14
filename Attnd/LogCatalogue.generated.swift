// GENERATED from attnd-web diagnostics/log_catalogue.json by scripts/logging/gen.py: do not edit.
// The log catalogue (record format v2): every event name, its category, default level and fields.

enum LogEvent: String, CaseIterable, Sendable {
    case assistantAction = "assistant.action"
    case assistantAnswer = "assistant.answer"
    case assistantBlock = "assistant.block"
    case assistantError = "assistant.error"
    case assistantIndex = "assistant.index"
    case assistantModelDownload = "assistant.model.download"
    case assistantModelStatus = "assistant.model.status"
    case assistantPromptTrimmed = "assistant.prompt_trimmed"
    case assistantReport = "assistant.report"
    case assistantRequest = "assistant.request"
    case assistantTurn = "assistant.turn"
    case authAttestFailed = "auth.attest.failed"
    case authAttestFinished = "auth.attest.finished"
    case authAttestStarted = "auth.attest.started"
    case authTokenExpired = "auth.token.expired"
    case backgroundRefreshExpired = "background.refresh.expired"
    case backgroundRefreshFailed = "background.refresh.failed"
    case backgroundRefreshFinished = "background.refresh.finished"
    case backgroundRefreshStarted = "background.refresh.started"
    case backgroundTaskScheduled = "background.task.scheduled"
    case backgroundWake = "background.wake"
    case errorAssertion = "error.assertion"
    case errorCaught = "error.caught"
    case lifecycleAnr = "lifecycle.anr"
    case lifecycleBackground = "lifecycle.background"
    case lifecycleCrash = "lifecycle.crash"
    case lifecycleDeepLink = "lifecycle.deep_link"
    case lifecycleJourneyMark = "lifecycle.journey_mark"
    case lifecycleEventJoined = "lifecycle.event.joined"
    case lifecycleEventLeft = "lifecycle.event.left"
    case lifecycleExitReason = "lifecycle.exit_reason"
    case lifecycleForeground = "lifecycle.foreground"
    case lifecycleHang = "lifecycle.hang"
    case lifecycleLaunch = "lifecycle.launch"
    case lifecycleMemoryWarning = "lifecycle.memory_warning"
    case lifecycleServerSwitch = "lifecycle.server_switch"
    case lifecycleTerminate = "lifecycle.terminate"
    case lifecycleUpdatePrompt = "lifecycle.update_prompt"
    case liveAction = "live.action"
    case liveArrival = "live.arrival"
    case liveCheckoff = "live.checkoff"
    case liveEnd = "live.end"
    case liveFollowChanged = "live.follow.changed"
    case livePushReceived = "live.push.received"
    case liveReminderScheduled = "live.reminder.scheduled"
    case liveReminderShown = "live.reminder.shown"
    case liveRunningLate = "live.running_late"
    case liveStart = "live.start"
    case liveStartFailed = "live.start.failed"
    case liveToken = "live.token"
    case liveUpdate = "live.update"
    case liveWakeScheduled = "live.wake.scheduled"
    case locationError = "location.error"
    case locationFix = "location.fix"
    case locationHeadingSource = "location.heading.source"
    case locationPermission = "location.permission"
    case locationUpdates = "location.updates"
    case loggingBreadcrumbs = "logging.breadcrumbs"
    case loggingDebugMode = "logging.debug_mode"
    case loggingDropped = "logging.dropped"
    case loggingExport = "logging.export"
    case loggingReportSent = "logging.report.sent"
    case loggingRingTrimmed = "logging.ring.trimmed"
    case loggingUpload = "logging.upload"
    case loggingUploadFailed = "logging.upload.failed"
    case mapFirstRender = "map.first_render"
    case mapFit = "map.fit"
    case mapPinSelected = "map.pin.selected"
    case mapRouteShown = "map.route.shown"
    case mapTilesError = "map.tiles.error"
    case netAppStatus = "net.app_status"
    case netBundleApplied = "net.bundle.applied"
    case netBundleNotModified = "net.bundle.not_modified"
    case netDeviceRegistered = "net.device.registered"
    case netImageFailed = "net.image.failed"
    case netImageFetched = "net.image.fetched"
    case netOfflineNotice = "net.offline_notice"
    case netPollScheduled = "net.poll.scheduled"
    case netReachability = "net.reachability"
    case netRequestFailed = "net.request.failed"
    case netRequestFinished = "net.request.finished"
    case netRequestRetry = "net.request.retry"
    case netRequestStarted = "net.request.started"
    case netRouteFetched = "net.route.fetched"
    case netUsageFlushed = "net.usage.flushed"
    case perfFrameDrops = "perf.frame_drops"
    case perfHang = "perf.hang"
    case perfMetric = "perf.metric"
    case perfSignpost = "perf.signpost"
    case planEdit = "plan.edit"
    case planUndo = "plan.undo"
    case plannerAvailability = "planner.availability"
    case plannerChanged = "planner.changed"
    case plannerExtract = "planner.extract"
    case plannerRequest = "planner.request"
    case plannerRun = "planner.run"
    case plannerSwap = "planner.swap"
    case pushDropped = "push.dropped"
    case pushHandled = "push.handled"
    case pushOpened = "push.opened"
    case pushPermission = "push.permission"
    case pushReceived = "push.received"
    case pushToken = "push.token"
    case pushTokenFailed = "push.token.failed"
    case searchOpen = "search.open"
    case searchQuery = "search.query"
    case shareCreated = "share.created"
    case shareOpened = "share.opened"
    case storageBundleFailed = "storage.bundle.failed"
    case storageBundleRestored = "storage.bundle.restored"
    case storageBundleSaved = "storage.bundle.saved"
    case storageImagesPrefetch = "storage.images.prefetch"
    case storageImagesPruned = "storage.images.pruned"
    case storagePrefsMigrated = "storage.prefs.migrated"
    case ticketsDoorManifest = "tickets.door.manifest"
    case ticketsDoorRevocations = "tickets.door.revocations"
    case ticketsDoorScan = "tickets.door.scan"
    case ticketsDoorSignin = "tickets.door.signin"
    case ticketsDoorSync = "tickets.door.sync"
    case ticketsMineFetched = "tickets.mine.fetched"
    case ticketsMineSignin = "tickets.mine.signin"
    case ticketsQrShown = "tickets.qr.shown"
    case ticketsWalletAdd = "tickets.wallet.add"
    case uiAction = "ui.action"
    case uiBanner = "ui.banner"
    case uiErrorShown = "ui.error.shown"
    case uiHang = "ui.hang"
    case uiLayoutLoop = "ui.layout_loop"
    case uiLinkTap = "ui.link_tap"
    case uiScreen = "ui.screen"

    /// The category the event is logged in (error.caught may be logged in the caller's category).
    var category: LogCategory {
        switch self {
        case .assistantAction: return .assistant
        case .assistantAnswer: return .assistant
        case .assistantBlock: return .assistant
        case .assistantError: return .assistant
        case .assistantIndex: return .assistant
        case .assistantModelDownload: return .assistant
        case .assistantModelStatus: return .assistant
        case .assistantPromptTrimmed: return .assistant
        case .assistantReport: return .assistant
        case .assistantRequest: return .assistant
        case .assistantTurn: return .assistant
        case .authAttestFailed: return .auth
        case .authAttestFinished: return .auth
        case .authAttestStarted: return .auth
        case .authTokenExpired: return .auth
        case .backgroundRefreshExpired: return .background
        case .backgroundRefreshFailed: return .background
        case .backgroundRefreshFinished: return .background
        case .backgroundRefreshStarted: return .background
        case .backgroundTaskScheduled: return .background
        case .backgroundWake: return .background
        case .errorAssertion: return .ui
        case .errorCaught: return .ui
        case .lifecycleAnr: return .lifecycle
        case .lifecycleBackground: return .lifecycle
        case .lifecycleCrash: return .lifecycle
        case .lifecycleDeepLink: return .lifecycle
        case .lifecycleJourneyMark: return .lifecycle
        case .lifecycleEventJoined: return .lifecycle
        case .lifecycleEventLeft: return .lifecycle
        case .lifecycleExitReason: return .lifecycle
        case .lifecycleForeground: return .lifecycle
        case .lifecycleHang: return .lifecycle
        case .lifecycleLaunch: return .lifecycle
        case .lifecycleMemoryWarning: return .lifecycle
        case .lifecycleServerSwitch: return .lifecycle
        case .lifecycleTerminate: return .lifecycle
        case .lifecycleUpdatePrompt: return .lifecycle
        case .liveAction: return .live
        case .liveArrival: return .live
        case .liveCheckoff: return .live
        case .liveEnd: return .live
        case .liveFollowChanged: return .live
        case .livePushReceived: return .live
        case .liveReminderScheduled: return .live
        case .liveReminderShown: return .live
        case .liveRunningLate: return .live
        case .liveStart: return .live
        case .liveStartFailed: return .live
        case .liveToken: return .live
        case .liveUpdate: return .live
        case .liveWakeScheduled: return .live
        case .locationError: return .location
        case .locationFix: return .location
        case .locationHeadingSource: return .location
        case .locationPermission: return .location
        case .locationUpdates: return .location
        case .loggingBreadcrumbs: return .logging
        case .loggingDebugMode: return .logging
        case .loggingDropped: return .logging
        case .loggingExport: return .logging
        case .loggingReportSent: return .logging
        case .loggingRingTrimmed: return .logging
        case .loggingUpload: return .logging
        case .loggingUploadFailed: return .logging
        case .mapFirstRender: return .map
        case .mapFit: return .map
        case .mapPinSelected: return .map
        case .mapRouteShown: return .map
        case .mapTilesError: return .map
        case .netAppStatus: return .net
        case .netBundleApplied: return .net
        case .netBundleNotModified: return .net
        case .netDeviceRegistered: return .net
        case .netImageFailed: return .net
        case .netImageFetched: return .net
        case .netOfflineNotice: return .net
        case .netPollScheduled: return .net
        case .netReachability: return .net
        case .netRequestFailed: return .net
        case .netRequestFinished: return .net
        case .netRequestRetry: return .net
        case .netRequestStarted: return .net
        case .netRouteFetched: return .net
        case .netUsageFlushed: return .net
        case .perfFrameDrops: return .perf
        case .perfHang: return .perf
        case .perfMetric: return .perf
        case .perfSignpost: return .perf
        case .planEdit: return .planner
        case .planUndo: return .planner
        case .plannerAvailability: return .planner
        case .plannerChanged: return .planner
        case .plannerExtract: return .planner
        case .plannerRequest: return .planner
        case .plannerRun: return .planner
        case .plannerSwap: return .planner
        case .pushDropped: return .push
        case .pushHandled: return .push
        case .pushOpened: return .push
        case .pushPermission: return .push
        case .pushReceived: return .push
        case .pushToken: return .push
        case .pushTokenFailed: return .push
        case .searchOpen: return .search
        case .searchQuery: return .search
        case .shareCreated: return .ui
        case .shareOpened: return .ui
        case .storageBundleFailed: return .storage
        case .storageBundleRestored: return .storage
        case .storageBundleSaved: return .storage
        case .storageImagesPrefetch: return .storage
        case .storageImagesPruned: return .storage
        case .storagePrefsMigrated: return .storage
        case .ticketsDoorManifest: return .tickets
        case .ticketsDoorRevocations: return .tickets
        case .ticketsDoorScan: return .tickets
        case .ticketsDoorSignin: return .tickets
        case .ticketsDoorSync: return .tickets
        case .ticketsMineFetched: return .tickets
        case .ticketsMineSignin: return .tickets
        case .ticketsQrShown: return .tickets
        case .ticketsWalletAdd: return .tickets
        case .uiAction: return .ui
        case .uiBanner: return .ui
        case .uiErrorShown: return .ui
        case .uiHang: return .ui
        case .uiLayoutLoop: return .ui
        case .uiLinkTap: return .ui
        case .uiScreen: return .ui
        }
    }

    var defaultLevel: LogLevel {
        switch self {
        case .assistantAction: return .info
        case .assistantAnswer: return .debug
        case .assistantBlock: return .debug
        case .assistantError: return .warning
        case .assistantIndex: return .debug
        case .assistantModelDownload: return .info
        case .assistantModelStatus: return .info
        case .assistantPromptTrimmed: return .debug
        case .assistantReport: return .info
        case .assistantRequest: return .info
        case .assistantTurn: return .info
        case .authAttestFailed: return .warning
        case .authAttestFinished: return .info
        case .authAttestStarted: return .info
        case .authTokenExpired: return .info
        case .backgroundRefreshExpired: return .warning
        case .backgroundRefreshFailed: return .warning
        case .backgroundRefreshFinished: return .info
        case .backgroundRefreshStarted: return .info
        case .backgroundTaskScheduled: return .debug
        case .backgroundWake: return .info
        case .errorAssertion: return .fault
        case .errorCaught: return .error
        case .lifecycleAnr: return .fault
        case .lifecycleBackground: return .info
        case .lifecycleCrash: return .fault
        case .lifecycleDeepLink: return .info
        case .lifecycleJourneyMark: return .info
        case .lifecycleEventJoined: return .notice
        case .lifecycleEventLeft: return .notice
        case .lifecycleExitReason: return .notice
        case .lifecycleForeground: return .info
        case .lifecycleHang: return .fault
        case .lifecycleLaunch: return .info
        case .lifecycleMemoryWarning: return .warning
        case .lifecycleServerSwitch: return .notice
        case .lifecycleTerminate: return .info
        case .lifecycleUpdatePrompt: return .notice
        case .liveAction: return .info
        case .liveArrival: return .notice
        case .liveCheckoff: return .info
        case .liveEnd: return .notice
        case .liveFollowChanged: return .notice
        case .livePushReceived: return .info
        case .liveReminderScheduled: return .debug
        case .liveReminderShown: return .info
        case .liveRunningLate: return .notice
        case .liveStart: return .notice
        case .liveStartFailed: return .warning
        case .liveToken: return .info
        case .liveUpdate: return .debug
        case .liveWakeScheduled: return .debug
        case .locationError: return .warning
        case .locationFix: return .trace
        case .locationHeadingSource: return .debug
        case .locationPermission: return .notice
        case .locationUpdates: return .debug
        case .loggingBreadcrumbs: return .debug
        case .loggingDebugMode: return .notice
        case .loggingDropped: return .warning
        case .loggingExport: return .info
        case .loggingReportSent: return .info
        case .loggingRingTrimmed: return .trace
        case .loggingUpload: return .debug
        case .loggingUploadFailed: return .warning
        case .mapFirstRender: return .info
        case .mapFit: return .trace
        case .mapPinSelected: return .debug
        case .mapRouteShown: return .debug
        case .mapTilesError: return .warning
        case .netAppStatus: return .debug
        case .netBundleApplied: return .info
        case .netBundleNotModified: return .debug
        case .netDeviceRegistered: return .info
        case .netImageFailed: return .warning
        case .netImageFetched: return .debug
        case .netOfflineNotice: return .notice
        case .netPollScheduled: return .trace
        case .netReachability: return .info
        case .netRequestFailed: return .warning
        case .netRequestFinished: return .debug
        case .netRequestRetry: return .info
        case .netRequestStarted: return .trace
        case .netRouteFetched: return .debug
        case .netUsageFlushed: return .debug
        case .perfFrameDrops: return .debug
        case .perfHang: return .warning
        case .perfMetric: return .debug
        case .perfSignpost: return .debug
        case .planEdit: return .info
        case .planUndo: return .info
        case .plannerAvailability: return .info
        case .plannerChanged: return .notice
        case .plannerExtract: return .info
        case .plannerRequest: return .info
        case .plannerRun: return .info
        case .plannerSwap: return .info
        case .pushDropped: return .warning
        case .pushHandled: return .info
        case .pushOpened: return .info
        case .pushPermission: return .notice
        case .pushReceived: return .info
        case .pushToken: return .info
        case .pushTokenFailed: return .warning
        case .searchOpen: return .debug
        case .searchQuery: return .debug
        case .shareCreated: return .info
        case .shareOpened: return .notice
        case .storageBundleFailed: return .error
        case .storageBundleRestored: return .info
        case .storageBundleSaved: return .debug
        case .storageImagesPrefetch: return .debug
        case .storageImagesPruned: return .debug
        case .storagePrefsMigrated: return .notice
        case .ticketsDoorManifest: return .info
        case .ticketsDoorRevocations: return .debug
        case .ticketsDoorScan: return .info
        case .ticketsDoorSignin: return .info
        case .ticketsDoorSync: return .info
        case .ticketsMineFetched: return .info
        case .ticketsMineSignin: return .info
        case .ticketsQrShown: return .debug
        case .ticketsWalletAdd: return .info
        case .uiAction: return .debug
        case .uiBanner: return .debug
        case .uiErrorShown: return .warning
        case .uiHang: return .warning
        case .uiLayoutLoop: return .warning
        case .uiLinkTap: return .info
        case .uiScreen: return .debug
        }
    }

    /// Fields every record of this event must carry (unit-tested).
    var requiredFields: [String] {
        switch self {
        case .assistantAction: return ["name", "result"]
        case .assistantAnswer: return ["ms", "citations"]
        case .assistantBlock: return ["type", "ids"]
        case .assistantError: return ["kind", "error"]
        case .assistantIndex: return ["ms", "entities"]
        case .assistantModelDownload: return ["state"]
        case .assistantModelStatus: return ["status"]
        case .assistantPromptTrimmed: return ["dropped"]
        case .assistantReport: return ["result"]
        case .assistantRequest: return ["kind", "name", "ms", "ok"]
        case .assistantTurn: return ["path", "intent", "ms", "blocks"]
        case .authAttestFailed: return ["kind", "error"]
        case .authAttestFinished: return ["kind", "ms", "ok"]
        case .authAttestStarted: return ["kind"]
        case .authTokenExpired: return ["reason"]
        case .backgroundRefreshExpired: return ["task"]
        case .backgroundRefreshFailed: return ["task", "ms", "error"]
        case .backgroundRefreshFinished: return ["task", "ms"]
        case .backgroundRefreshStarted: return ["task"]
        case .backgroundTaskScheduled: return ["task", "at"]
        case .backgroundWake: return ["reason"]
        case .errorAssertion: return ["where"]
        case .errorCaught: return ["domain", "code", "type"]
        case .lifecycleAnr: return ["kind"]
        case .lifecycleBackground: return []
        case .lifecycleCrash: return ["kind"]
        case .lifecycleDeepLink: return ["kind"]
        case .lifecycleJourneyMark: return ["step", "status"]
        case .lifecycleEventJoined: return ["event_id"]
        case .lifecycleEventLeft: return ["event_id"]
        case .lifecycleExitReason: return ["reason"]
        case .lifecycleForeground: return []
        case .lifecycleHang: return ["kind"]
        case .lifecycleLaunch: return ["kind", "ms"]
        case .lifecycleMemoryWarning: return []
        case .lifecycleServerSwitch: return []
        case .lifecycleTerminate: return []
        case .lifecycleUpdatePrompt: return ["update"]
        case .liveAction: return ["action"]
        case .liveArrival: return ["action"]
        case .liveCheckoff: return ["item_id", "source", "done"]
        case .liveEnd: return ["reason"]
        case .liveFollowChanged: return ["on"]
        case .livePushReceived: return ["kind"]
        case .liveReminderScheduled: return ["count"]
        case .liveReminderShown: return ["item_id"]
        case .liveRunningLate: return ["item_id", "minutes_left"]
        case .liveStart: return ["mode", "source"]
        case .liveStartFailed: return ["reason"]
        case .liveToken: return ["action"]
        case .liveUpdate: return ["mode"]
        case .liveWakeScheduled: return ["at", "reason"]
        case .locationError: return ["error"]
        case .locationFix: return ["accuracy_m"]
        case .locationHeadingSource: return ["source"]
        case .locationPermission: return ["status", "precision"]
        case .locationUpdates: return ["on"]
        case .loggingBreadcrumbs: return ["count"]
        case .loggingDebugMode: return ["on"]
        case .loggingDropped: return ["count", "reason"]
        case .loggingExport: return ["entries"]
        case .loggingReportSent: return ["kind", "count", "status"]
        case .loggingRingTrimmed: return ["bytes"]
        case .loggingUpload: return ["entries", "bytes", "status"]
        case .loggingUploadFailed: return ["error"]
        case .mapFirstRender: return ["ms"]
        case .mapFit: return ["pins"]
        case .mapPinSelected: return ["location_id"]
        case .mapRouteShown: return ["location_id", "kind"]
        case .mapTilesError: return ["error"]
        case .netAppStatus: return ["status", "ms"]
        case .netBundleApplied: return ["content_version"]
        case .netBundleNotModified: return ["content_version"]
        case .netDeviceRegistered: return ["status"]
        case .netImageFailed: return ["error"]
        case .netImageFetched: return ["ms"]
        case .netOfflineNotice: return ["shown"]
        case .netPollScheduled: return ["interval_s"]
        case .netReachability: return ["net"]
        case .netRequestFailed: return ["method", "path", "req_id", "ms", "error"]
        case .netRequestFinished: return ["method", "path", "status", "ms", "req_id"]
        case .netRequestRetry: return ["path", "req_id", "reason"]
        case .netRequestStarted: return ["method", "path", "req_id"]
        case .netRouteFetched: return ["ms", "ok"]
        case .netUsageFlushed: return ["entries", "status"]
        case .perfFrameDrops: return ["screen", "dropped"]
        case .perfHang: return ["ms"]
        case .perfMetric: return ["name", "bucket"]
        case .perfSignpost: return ["name", "ms"]
        case .planEdit: return ["ops", "source"]
        case .planUndo: return ["depth"]
        case .plannerAvailability: return ["status"]
        case .plannerChanged: return ["removed", "moved"]
        case .plannerExtract: return ["ms", "ok"]
        case .plannerRequest: return ["query_len"]
        case .plannerRun: return ["ms", "items"]
        case .plannerSwap: return ["item_id"]
        case .pushDropped: return ["type", "reason"]
        case .pushHandled: return ["type", "action"]
        case .pushOpened: return ["type"]
        case .pushPermission: return ["status"]
        case .pushReceived: return ["type"]
        case .pushToken: return ["kind"]
        case .pushTokenFailed: return ["error"]
        case .searchOpen: return ["kind", "id"]
        case .searchQuery: return ["query_len", "results", "ms"]
        case .shareCreated: return ["target", "items"]
        case .shareOpened: return ["target", "items", "action"]
        case .storageBundleFailed: return ["op", "error"]
        case .storageBundleRestored: return ["bytes", "ms", "content_version"]
        case .storageBundleSaved: return ["bytes", "ms", "content_version"]
        case .storageImagesPrefetch: return ["total", "fetched"]
        case .storageImagesPruned: return ["files", "bytes"]
        case .storagePrefsMigrated: return ["from", "to"]
        case .ticketsDoorManifest: return ["event_id", "tickets", "status"]
        case .ticketsDoorRevocations: return ["count"]
        case .ticketsDoorScan: return ["result", "offline"]
        case .ticketsDoorSignin: return ["step"]
        case .ticketsDoorSync: return ["sent", "status"]
        case .ticketsMineFetched: return ["status", "count"]
        case .ticketsMineSignin: return ["step"]
        case .ticketsQrShown: return ["event_id"]
        case .ticketsWalletAdd: return ["platform", "ok"]
        case .uiAction: return ["name"]
        case .uiBanner: return ["kind", "shown"]
        case .uiErrorShown: return ["kind"]
        case .uiHang: return ["ms"]
        case .uiLayoutLoop: return ["view", "changes"]
        case .uiLinkTap: return ["target", "kind"]
        case .uiScreen: return ["name"]
        }
    }

    var allowedFields: Set<String> {
        switch self {
        case .assistantAction: return ["name", "result", "confirm"]
        case .assistantAnswer: return ["ms", "citations", "tool_calls", "fallback"]
        case .assistantBlock: return ["type", "ids", "dropped"]
        case .assistantError: return ["kind", "error", "domain", "code"]
        case .assistantIndex: return ["ms", "entities", "action"]
        case .assistantModelDownload: return ["state", "pct"]
        case .assistantModelStatus: return ["status", "reason"]
        case .assistantPromptTrimmed: return ["dropped", "tokens", "budget"]
        case .assistantReport: return ["result", "reason", "answer_len"]
        case .assistantRequest: return ["kind", "name", "ms", "ok", "results", "query_len"]
        case .assistantTurn: return ["path", "intent", "ms", "blocks", "query_len", "fallback", "tool_calls", "opened"]
        case .authAttestFailed: return ["kind", "error", "domain", "code", "status", "retry_after_s"]
        case .authAttestFinished: return ["kind", "ms", "ok", "status"]
        case .authAttestStarted: return ["kind"]
        case .authTokenExpired: return ["reason"]
        case .backgroundRefreshExpired: return ["task", "ms"]
        case .backgroundRefreshFailed: return ["task", "ms", "error"]
        case .backgroundRefreshFinished: return ["task", "ms", "result"]
        case .backgroundRefreshStarted: return ["task", "reason"]
        case .backgroundTaskScheduled: return ["task", "at", "window_s"]
        case .backgroundWake: return ["reason"]
        case .errorAssertion: return ["where", "detail"]
        case .errorCaught: return ["domain", "code", "type", "where", "pending", "silent", "detail"]
        case .lifecycleAnr: return ["kind", "report_id", "reason"]
        case .lifecycleBackground: return ["fg_s"]
        case .lifecycleCrash: return ["kind", "report_id", "reason"]
        case .lifecycleDeepLink: return ["kind", "target"]
        case .lifecycleJourneyMark: return ["step", "status", "http", "error"]
        case .lifecycleEventJoined: return ["event_id", "via"]
        case .lifecycleEventLeft: return ["event_id", "reason"]
        case .lifecycleExitReason: return ["reason", "status", "importance"]
        case .lifecycleForeground: return ["since_bg_s"]
        case .lifecycleHang: return ["kind", "report_id", "reason"]
        case .lifecycleLaunch: return ["kind", "ms", "restored"]
        case .lifecycleMemoryWarning: return ["level"]
        case .lifecycleServerSwitch: return ["to"]
        case .lifecycleTerminate: return []
        case .lifecycleUpdatePrompt: return ["update", "min_version", "latest_version"]
        case .liveAction: return ["action"]
        case .liveArrival: return ["action", "radius_m"]
        case .liveCheckoff: return ["item_id", "source", "done", "minutes_near"]
        case .liveEnd: return ["reason"]
        case .liveFollowChanged: return ["on", "default"]
        case .livePushReceived: return ["kind"]
        case .liveReminderScheduled: return ["count"]
        case .liveReminderShown: return ["item_id", "walk_min"]
        case .liveRunningLate: return ["item_id", "minutes_left", "walk_min", "action"]
        case .liveStart: return ["mode", "source", "scheduled", "items"]
        case .liveStartFailed: return ["reason", "domain", "code"]
        case .liveToken: return ["action", "status"]
        case .liveUpdate: return ["mode", "changed", "stale_at"]
        case .liveWakeScheduled: return ["at", "reason", "window_s"]
        case .locationError: return ["error", "domain", "code"]
        case .locationFix: return ["accuracy_m", "age_s", "lat", "lng"]
        case .locationHeadingSource: return ["source", "accuracy"]
        case .locationPermission: return ["status", "precision", "background", "asked"]
        case .locationUpdates: return ["on", "heading", "consumers"]
        case .loggingBreadcrumbs: return ["count"]
        case .loggingDebugMode: return ["on", "minutes", "reason"]
        case .loggingDropped: return ["count", "reason"]
        case .loggingExport: return ["entries"]
        case .loggingReportSent: return ["kind", "count", "status"]
        case .loggingRingTrimmed: return ["bytes"]
        case .loggingUpload: return ["entries", "bytes", "status", "retry_after_s", "preroll"]
        case .loggingUploadFailed: return ["error", "status", "entries"]
        case .mapFirstRender: return ["ms", "pins", "clustered"]
        case .mapFit: return ["pins", "reason"]
        case .mapPinSelected: return ["location_id"]
        case .mapRouteShown: return ["location_id", "kind", "min"]
        case .mapTilesError: return ["error"]
        case .netAppStatus: return ["status", "ms"]
        case .netBundleApplied: return ["content_version", "previous_version", "source", "locations", "items", "notifications"]
        case .netBundleNotModified: return ["content_version", "source"]
        case .netDeviceRegistered: return ["status", "has_push_token", "subscribed", "has_live_activity_token"]
        case .netImageFailed: return ["error", "status", "kind", "domain"]
        case .netImageFetched: return ["ms", "bytes", "status", "kind"]
        case .netOfflineNotice: return ["shown", "failures"]
        case .netPollScheduled: return ["interval_s", "has_push_token"]
        case .netReachability: return ["net", "constrained", "expensive"]
        case .netRequestFailed: return ["method", "path", "req_id", "ms", "error", "domain", "code"]
        case .netRequestFinished: return ["method", "path", "status", "ms", "req_id", "bytes", "cache", "attempt"]
        case .netRequestRetry: return ["path", "req_id", "reason"]
        case .netRequestStarted: return ["method", "path", "req_id"]
        case .netRouteFetched: return ["ms", "ok", "fallback", "m", "legs"]
        case .netUsageFlushed: return ["entries", "status", "retry"]
        case .perfFrameDrops: return ["screen", "dropped", "ms"]
        case .perfHang: return ["ms", "signpost"]
        case .perfMetric: return ["name", "bucket"]
        case .perfSignpost: return ["name", "ms"]
        case .planEdit: return ["ops", "source", "applied", "removed", "added", "moved", "ms"]
        case .planUndo: return ["depth", "ok"]
        case .plannerAvailability: return ["status", "reason"]
        case .plannerChanged: return ["removed", "moved"]
        case .plannerExtract: return ["ms", "ok", "model", "liked_tags", "disliked_tags", "days"]
        case .plannerRequest: return ["query_len", "source"]
        case .plannerRun: return ["ms", "items", "candidates", "days", "meals", "pace"]
        case .plannerSwap: return ["item_id", "alternatives"]
        case .pushDropped: return ["type", "reason"]
        case .pushHandled: return ["type", "action", "ms", "delay_ms"]
        case .pushOpened: return ["type", "notification_id"]
        case .pushPermission: return ["status", "asked"]
        case .pushReceived: return ["type", "priority", "content_version", "notification_id", "state"]
        case .pushToken: return ["kind", "changed", "length"]
        case .pushTokenFailed: return ["error", "domain", "code"]
        case .searchOpen: return ["kind", "id"]
        case .searchQuery: return ["query_len", "results", "ms", "time_words", "source"]
        case .shareCreated: return ["target", "items", "payload_len", "via"]
        case .shareOpened: return ["target", "items", "action", "known", "joined"]
        case .storageBundleFailed: return ["op", "error"]
        case .storageBundleRestored: return ["bytes", "ms", "content_version", "age_s"]
        case .storageBundleSaved: return ["bytes", "ms", "content_version"]
        case .storageImagesPrefetch: return ["total", "fetched", "failed", "ms"]
        case .storageImagesPruned: return ["files", "bytes"]
        case .storagePrefsMigrated: return ["from", "to"]
        case .ticketsDoorManifest: return ["event_id", "tickets", "status", "ms", "bytes", "cache"]
        case .ticketsDoorRevocations: return ["count", "cursor"]
        case .ticketsDoorScan: return ["result", "offline", "kind", "manual", "ms"]
        case .ticketsDoorSignin: return ["step", "events", "error"]
        case .ticketsDoorSync: return ["sent", "status", "flagged", "queued", "ms"]
        case .ticketsMineFetched: return ["status", "count", "ms", "cache", "offline"]
        case .ticketsMineSignin: return ["step", "error"]
        case .ticketsQrShown: return ["event_id", "offline"]
        case .ticketsWalletAdd: return ["platform", "ok", "error"]
        case .uiAction: return ["name", "id", "event_id"]
        case .uiBanner: return ["kind", "shown"]
        case .uiErrorShown: return ["kind", "status"]
        case .uiHang: return ["ms"]
        case .uiLayoutLoop: return ["view", "changes"]
        case .uiLinkTap: return ["target", "kind", "id", "host"]
        case .uiScreen: return ["name", "id"]
        }
    }
}

enum LogCatalogue {
    static let recordVersion = 2
    static let breadcrumbs = 50
    static let sensitiveKeys: [String] = ["token", "password", "secret", "authorization", "api_key", "apikey", "email", "device_id", "deviceid", "support_code", "cookie", "jwt"]
    static let textKeys: [String] = ["query", "text", "prompt", "q"]
    static let flagPrefixes: [String] = ["has_"]
}
