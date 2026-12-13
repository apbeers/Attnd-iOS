---
kind: reference
summary: App flow, AppState, offline behaviour, device identity, usage reporting, support info, display config.
read-when: changing app state, launch / join / refresh flow, offline storage, the device id or usage counts
owns:
  - "Attnd/AppState.swift"
  - "Attnd/AttndApp.swift"
  - "Attnd/AppDelegate.swift"
  - "Attnd/APIClient.swift"
  - "Attnd/Models.swift"
  - "Attnd/Helpers.swift"
  - "Attnd/DisplayLogic.swift"
  - "Attnd/KeychainHelper.swift"
  - "Attnd/AttestationManager.swift"
  - "Attnd/AppHandover.swift"
shared:
  - system/overview.md
  - system/auth-and-links.md
---
# iOS architecture

## App Flow

```
Launch
├── registerForRemoteNotifications() (app and App Clip, every launch, opt-in or not)
├── POST devices/ (registration, push token if any — never "", subscribed = alert opt-in)
├── Saved copy on disk for the saved event code? → shown at once (works offline), then
│   POST join/ + GET bundle/ in the background (join retried after a later successful refresh)
├── Else saved event code? → GET events/lookup/?q=<code> → join silently
│   └── 404 → code forgotten; offline / none saved → LaunchScreen
│
LaunchScreen
├── GET events/nearby/?lat=&lng=
├── QR scan / search → GET events/lookup/?q=<code or exact name>
│
Join event
├── POST events/<id>/join/ {device_id, platform: "ios", push_token, app_version}
│   └── 409 event_full_free (API-025) → back to LaunchScreen with the server's message, no retry
└── GET events/<id>/bundle/ (If-None-Match, X-Device-Id)
│
ContentView (TabLayout: display.tabs — Map · Places · Schedule · Flyer · Updates, default_tab)
├── "My plan" button → the plan page, a full-screen cover (only with the on-device model; otherwise, and in screenshot mode: search button → Search sheet); Options sheet
├── Bundle refetched on: foreground, pull-to-refresh, a content_updated push with a newer
│   content_version (random 0–10 s delay; foreground or background), notification pushes,
│   and a fallback poll while active: 60 s without a push token,
│   5 min with one, after failed refreshes 15 s doubling to 5 min ±20 % (304 when unchanged)
├── Every applied bundle → saved to disk + images prefetched + search index rebuilt;
│   a 404 → event forgotten
├── POST events/<id>/usage/ (anonymous counts): every ~60 s with pending data, on background
└── Live Activity / reminders follow every applied bundle, heart and scene activation
    (LiveFollowController; app and App Clip); its push token → POST devices/
    live_activity_token (null when it ends)
│
Leave event (or switch)
├── Pending usage counts flushed first
├── Saved copy and cached images deleted
└── POST events/<id>/leave/ {device_id}
```

## Usage reporting (API-005)

- Anonymous counts only: `POST events/<id>/usage/` with `{"platform": "ios", "events": [{name, detail?, count, at}]}`. **Never** a device ID, any identifier, or search text.
- Call sites use `appState.track(.metric, detail:)` / `track(.metric, id:)`; it is a no-op outside an event. `UsageReporter` (main actor, in `AppState.swift`) aggregates in a pure `UsageAggregator` (`Models.swift`) keyed by (event, name, detail, UTC 5-minute bucket; `at` = start of the bucket, e.g. `2026-11-14T16:05:00Z`) and flushes at most every 60 s, when the scene goes to the background (`AppRootView`) and before leaving or switching events. A failed batch is retried once on the next flush, then dropped; errors are never shown. Max 200 entries per request.
- Hearts (API-009): `location_heart` / `location_unheart` (detail = location id) and `schedule_item_heart` / `schedule_item_unheart` (detail = item id), counted by `AppState.setHeart` (rows, details, map card, search, peeks, the assistant, Live Activity buttons) only when the state actually changes. Older servers drop unknown names harmlessly.
- Instrumented: `app_open` (silent rejoin at launch; scene becomes active in `ContentView`), `tab_view` (`selectedTab` didSet; nothing for the plan page; the opening tab when the first bundle is applied; `options` when the Options sheet opens, `presentedSheet` didSet), `location_view` / `schedule_item_view` (`.task(id:)` on `LocationDetailView` / `ScheduleItemDetailView`, so every route counts), `notification_open` (`handlePush(opened: true)`), `search` (`SearchUsageCounting`, used by `SearchableIf` and the search sheet: on submit, or once a non-empty query settles for 1.5 s; no detail, never the text), no `tab_view` for the search sheet (`EventSheet.search.usageDetail` is nil: the server accepts only the event tabs and `options`), `refresh` (`AppState.pullToRefresh()` from every `.refreshable` in an event).

## Support info (API-004)

- Options shows an orange **Internal test build** warning when `APIClient.serverHost != "attnd.app"`.
- Customer journey only (Debug, a journey launch): `-AttndJourneyOffline 1` makes every API request fail as offline (`JourneyProbe.isOffline`); dev server builds post an attended run's marks with `postJourneyMark` ([testing](testing.md) → Customer journey).
- **About & support** (`SupportInfo` in `Helpers.swift`): support code (first 8 characters of the device ID, no dashes, upper case; selectable), app version and build, App Clip, server, API version, iOS version, device model (`utsname` machine, e.g. `iPhone17,2`), current event (name, code, id, content version) and last refresh. **Copy Support Info** puts all of that plus the full device ID on the pasteboard.

## Offline (backend down during the event)

Once the event was loaded, everything works with no server: the saved bundle opens at launch before any network (a deep link waits for it, so `/join/` and `/p/` links to the joined event need no lookup), all tabs, search, the plan page (router, planner, proposals, undo, the day summaries; the model is on-device), API-018 context (part of the saved bundle JSON), likes, Live Activity content and reminders (local), cached images and flyer, share links / QR (built locally), Options. Requests never block the UI and never clear local state (only a bundle 404, leaving or switching does). Queued until the server answers again: the join (after the next successful refresh), `POST devices/` (`deviceSyncPending`, same), `POST leave/` (`pref.pendingLeaves`, at launch and after a refresh), usage counts (one retry, then dropped), diagnostics logs and MetricKit reports (on disk). Needs the network by nature: map tiles (MapKit; pins and estimates still show), MKDirections routes (dashed estimate instead), joining a new event, nearby events, App Attest. Server work that must survive an outage goes through `AppState.retryPendingServerWork`.

## App Attest (`AttestationManager.swift`)

Production builds authenticate with an App Attest JWT (attnd-web `docs/system/auth-and-links.md`): key (kept in
`pref.attestKeyId`), server nonce, `attestKey`, `POST /api/v1/attest/ios/` → JWT in the Keychain, reused until 60 s
before `exp`. One attestation at a time (an actor, concurrent callers share the task). Failures
(`NetworkPolicy.swift`, `NetworkPolicyTests`):
- **The key is thrown away only when it is invalid** (`AttestKeyPolicy`): `DCError.invalidKey` (replaced once at
  once, in the same attempt, then attested again) or the server rejecting the attestation object (a `400` that isn't
  about the nonce or the body). `serverUnavailable` and other `attestKey` errors, offline, timeouts, `429` and `5xx`
  keep it (Apple: retry later with the same key).
- **Backoff** (`AttestBackoff`, in memory): after a failure no new attestation starts for 10 min, then 20, 40, at
  most 60 min while they keep failing; `token()` throws `backingOff` meanwhile, so requests go out with the static
  key (none in Release). A 401 drops the JWT (`invalidateToken`) but never shortens the wait, and `APIClient` doesn't
  resend the request while it runs (no fresh token can come); only a success resets it. A device with no network at
  all (`notConnectedToInternet`, `dataNotAllowed`, `internationalRoamingOff`) doesn't start the wait: nothing reached
  a server, and the venue's signal coming back must not leave the phone without a token for 10 min. A relaunch tries
  again at once.
- Logged `auth.attest.failed` with `domain`, `code`, `status` (the server's) and `retry_after_s`.

## Device Identity

A random UUID made by the app on first launch (never `identifierForVendor`, the IDFA or any other system identifier), stored in `UserDefaults` under `com.arcu.attnd.deviceId` **and** in the Keychain under the same name (`DeviceIdentity` in `Helpers.swift`): `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronizable, so it stays on this phone (no iCloud Keychain, not restored onto another phone) and survives deleting and reinstalling the app, which then rejoins as the same phone (free-limit counts, usage, the support code stay the same). Order at launch (`DeviceIdentity.resolve`, tested in `BusinessLogicTests`): the app's own UserDefaults copy (an existing install, or the App Clip's id the handover just imported), else the Keychain's (a reinstall), else a new UUID; whichever store lacks it is filled. The App Clip keeps its own Keychain copy (its own access group); the handover still moves the clip's id into the app. Screenshot mode doesn't touch the Keychain. Apple doesn't promise that Keychain items outlive the app; if a release ever clears them, a reinstall simply gets a new id as before. Android keeps the plain preference for now (parity item).

## Display Config (`bundle.display`)

| Key | Where |
|-----|-------|
| `tabs`, `default_tab` | `TabLayout.resolve` → `ContentView` / `AppState.apply` |
| `map` (API-034) | `EventBundle.hasMap` / `AppState.hasMap` (missing: any place with a valid coordinate): no Map tab, location or distances without it ([`features/glance.md`](features/glance.md)) |
| `locations_style` | `LocationsView` |
| `schedule_style` | `ScheduleView` via `ScheduleGrouping` |
| `map_clustering`, `map_fit_all` | `MapView` via `MapClustering`, `MapRegionMath` |
| `show_location_images`, `enable_search`, `group_by_category` | Locations, Schedule, Map |
| `secondary_pane` | `MapTab` in `MapArrangement.swift` (a `PanePair`, regular width only) |
