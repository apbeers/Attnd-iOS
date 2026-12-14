---
kind: reference
summary: How the app reads the bundle: lenient decoding, coordinates, time zones, place photos, Apple Music, website, preview phones, context, tags, urgent, live updates, offline copy, image cache; how iOS draws server-driven screens, tabs, the theme and status pills.
read-when: decoding a new bundle field or changing how the app reacts to one, or changing layouts, Home, tabs, the theme or status pills
owns:
  - "Attnd/Models.swift"
  - "Attnd/APIClient.swift"
  - "Attnd/ThemeColors.swift"
  - "Attnd/ThemeContrast.swift"
  - "Attnd/ScreenLayout.swift"
  - "Attnd/ScreenLayoutViews.swift"
  - "Attnd/TabLayout.swift"
  - "Attnd/CountdownText.swift"
  - "AttndTests/CountdownTextTests.swift"
shared:
  - system/overview.md
  - shared/screens.md
---
# API v2 in the iOS app

## API v2 Notes

- Base URL `https://attnd.app/api/v2/`. Attestation endpoints remain at `/api/v1/attest/`.
- `JoinRequest` / `DeviceRequest` send `app_clip` (API-019, see Push Notifications).
- Free limit (API-025): a `409` whose `error` is `event_full_free` becomes `APIError.eventFull(message)` (`JoinErrors.message`: the server's `message`, trimmed, ≤ 300 characters, else "This event is full for now. Ask the organizer, then try again."; any other 409 stays `serverError(409)`). `join/` runs after the app has already opened the event (`ensureJoined`), so on that answer `AppState.refuseJoin` leaves it on this phone only (the server never registered it: no `leave/`), forgets the saved event and shows the message on the launch screen (`joinRefusal`, cleared by the next join); it isn't retried on its own. Logged `ui.error.shown` (`kind` join, `status` 409).
- Nearby search (`events/nearby/`) sends the coordinates rounded to 0.01° (about 1 km, `APIClient.coarse`): the privacy manifest declares coarse location only.
- Models must ignore unknown keys and default missing ones (see attnd-web `API_V2.md` → Display defaults). Decoding helpers in `Models.swift` (`lenient`, `lossyArray`) enforce this; add new fields the same way.
- Coordinates may be `null`; `0,0` is treated as unknown. Never drop a pin without a valid coordinate.
- Schedule items may have no location — shown under "General".
- All times are displayed in the **event's** `timezone` (`EventTimeFormat`), never the device's. Clocks without AM/PM
  (`EventTimeFormat.clock` / `weekdayClock`, the Live Activity's `shortClock`) go through `ClockText.unpadded`
  (`LiveActivityModel.swift`): iOS 26.0 writes "04:30" for them in 12-hour locales, later releases "4:30".
- Live Google photos (API-031): a place's `image_url` may be `https://<host>/img/places/<id>/` (`MediaCache.isLivePlacePhoto`) with `image_credit` "Photo: Google Maps" and `image_attribution_url` (`Location.imageCredit` / `imageAttributionUrl`, https only). Such photos are never prefetched or written to `attnd-images/` (Google's terms): `ImageStore.data(for:)` loads them through an HTTP-caching session (the server's `max-age`), plus the in-memory cache. The place detail's hero shows the credit small over its bottom-trailing corner (`PhotoCreditLine`): `image_credit`, replaced by the attribution JSON's `credit` with the authors' names linked (`PhotoAttribution`, lenient) once it loads.
- Apple Music (API-030): `performers[].apple_music_url` → `Performer.appleMusicURL` only as an `https` link to `music.apple.com` (or a subdomain; anything else ignored). Performer rows on the item detail, the `performers` component (Home and chat answers) show **Listen on Apple Music** (`ListenOnAppleMusicButton`, a `Link`: the Music app via the universal link, else Safari); no MusicKit, no account, no Spotify.
- Links for everyone involved (API-036): every `links[]` entry decodes `kind` (`ContextLink.kind`, `LinkKind`; unknown or missing → `website`) and keeps the URL exactly as sent (`ContextLink.raw`); `performers[].links` (≤ 5) and `event.context.involved` (≤ 20, `InvolvedParty`, role unknown → `other`) decode leniently (missing = none). Drawn as `LinkRow` (icon by kind, title): the place detail (its `website` first, "Visit Website", then `context.links`), the item detail (`context.links`, each performer's links and Apple Music under the performer), the event info page (`context.links`, then "Organizer & sponsors"), Home's `links` section (`context.links`) and Home's About card ("Organizer & sponsors" only, so event links never show twice, as on Android). A tap opens the link (`openURL`), counts usage `link_tap` with `LinkTap.detail` (`e` / `l<id>` / `s<id>` + `.` + the first 8 hex of SHA-256 of the URL as sent) and logs `ui.link_tap` (target, kind, id, host) through `AppState.linkTapped`.
- Home's About summary (API-035): `event.about_summary` → `Event.aboutSummary` (blank or null → nil). `HomeAboutCard` (Home only, not chat answers: `EnvironmentValues.isHomeScreen`) shows the summary with **Show more** (VoiceOver "Show the full About text"), the full merged About text with **Show less**; no button when they match (`AboutCardText`); without a summary the full text cut to 4 lines, the button once it is cut. Expanded per event for this launch (`AppState.expandedAbout`).
- Event website (API-016): `event.website_url` → `Event.websiteUrl` only when it is an absolute `https` URL with a host (`httpsURL`; missing, null, blank, `http` or relative → nil). When set, `EventWebsiteLink` (a `Link`, so `openURL` → Safari, never an in-app web view; nothing from the app goes to it) shows **Website** under the event header in Options and in `EventInfoView` (search's event result); not in any tab bar, not in screenshots.
- `bundle.live_activity` (API-027, `LiveActivitySettings` in `ScreenLayout.swift`, lenient): `follows` my_schedule (default) / everything (every item, no likes or plan) / location (`location_id`'s items, unknown place = default) through `LiveActivityPlanner.inputs`; `buttons` → the activity's Skip / Map (`add` accepted, not drawn); `stale_text` (≤ 60) replaces "Open Attnd to update".
- Preview phones (API-026): a join link or the console's QR with `?preview=<token>` (kept by `DeepLink.httpsURL(fromAppScheme:)`, read by `DeepLink.previewToken`) sends `preview_token` once with `join/` (never shown or logged); `preview: true` in the answer makes this the event's preview phone (`pref.previewEventId`, until leaving, switching or `preview: false`). Then, only while the scene is active, `GET events/<id>/changes/?since=<content_version>` long-polls (`PreviewPoll`: changed / newer → refetch at once, else wait `retry_after`, errors 15 s). That refetch, and a `content_updated` push's, is `refreshBundle(fresh: true)`: a fetch already in flight (a poll or resume that started before the change) is waited for and then fetched again, instead of shared (it answered the old version and cost a 15 s wait). Screenshot mode never.
- Rich context (API-018; attnd-web `API_V2.md` → Context): `event.context` (only in `bundle/`; lookup / nearby events have no key), `locations[].context` and `schedule[].context` (null or an object): about, FAQ, amenities (`kind` restrooms|water|atm|first_aid|charging|lockers|info|accessible_entrance|food|merch|parking|shuttle|other, `location_id`), menus, hours, performers (bio, lower-case genres), price, age limit, accessibility, policies, getting there, weather plan, links (https only). Decoded leniently into `EventContext` / `LocationContext` / `ScheduleItemContext` (`Models.swift`: missing parts default, list entries without their required part dropped, empty objects → nil). Used by the on-device assistant (tools, retrieval, item lines), search (performer names and genres weigh like tags, bios like descriptions, in `EventSearch` and `AssistantSearch`) and the detail screens (`ContextViews.swift`). Offline automatically (the saved bundle is the raw JSON).
- Tags (API-010): `Location.tags` and `ScheduleItem.tags` arrive lower case (`"live music"`); filter and search on them as sent, show them through `TagText` ("Live music · Free"). Location tags are searched like item tags (weight 2).
- `AppNotification.priority` (API-011): `urgent` (anything else or missing = `normal`) is shown with a red "Urgent" label and a red-tinted row in Updates, and for 12 h (until dismissed) as the prominent red `UrgentUpdateBanner` above the other tabs and in the Live Activity's urgent block.
- Live updates (API-007): silent `content_updated` pushes drive them; `ContentView` adds a fallback `refreshBundle(silent: true)` poll at `AppState.liveRefreshInterval` (`LiveRefreshPolicy`: 60 s without a push token — not registered or registration failed — 5 min safety poll with one; after failed refreshes in a row 15 s, doubling to 5 min, ±20 % jitter drawn once per failure (`RetryBackoff.refreshRetry` in `NetworkPolicy.swift`, the same constants and cases as Android's RetryBackoff), reset by a success; pull to refresh always fetches at once). No `isLoading` spinners for polls/pushes.
- Offline copy (API-007): every applied bundle is saved as one `SavedEvent` (raw bundle JSON + ETag + last refresh, atomic write) in `Application Support/attnd-event/event.json` (`EventStore`, excluded from backup) and restored at launch before any network, so the event opens offline. The file also records the catalogue (`SavedEvent.sections`); its ETag is only sent again for a body of this build's catalogue (`usableETag`), so a 304 never keeps a body made for another one. Network/server errors never clear it; only a 404 from the bundle (or lookup), leaving or switching events does (with the images). The App Clip uses the same code (the system may purge its storage).
- Image cache (API-007): `ImageStore` (`ImageStore.swift`, with the arch rule `network-in-api-client`'s two exceptions: it and App Attest's calls) keeps location images, the logo(s) and the flyer (image or PDF) in `Application Support/attnd-images/<sha256(url)>.<ext>` — Application Support rather than Caches because Caches may be purged exactly when the attendee is offline at the venue; excluded from backup. After every applied bundle (and on restore) it prefetches every referenced URL (4 at a time; files older than 24 h are re-downloaded, keeping the old one on failure), then deletes files the bundle no longer references; ≤ 15 MB per file, 300 MB total (largest referenced files dropped first). Views use `CachedImage` (memory → disk → network), never `AsyncImage`; `FlyerView` loads the cached file into its `WKWebView` with a sniffed MIME type.

## Server-driven screens and display

The rules both apps follow (the header, layout validation, facts, catalogue 2 screens, display defaults, tabs, theme
roles, status pills, swipe to dismiss, the in-app banner) are in
[`../Attnd-Web/docs/shared/screens.md`](../../Attnd-Web/docs/shared/screens.md). How iOS builds them:

- **Header and saved copy**: `APIClient` sends `X-Attnd-Sections` = `SectionCatalogue.version` (2) on every `bundle/`
  request. `SavedEvent.sections` records the catalogue of the saved body; `SavedEvent.usableETag` is the ETag only
  when it equals this build's (`AppState` sends it, test `testSavedCopy_ETagPerCatalogueAndHomeKept`).
- **Rules** (`ScreenLayout.swift`, pure, also run in the Linux harness): `LayoutScreen`, `LayoutSection` (`when` is
  the JSON's `when`), `ScreenLayouts` (decoded with `lenient` / `lossyArray`; `LossyScreens` decodes each screen on its
  own), `SectionCatalogue` (`version`, `facts`, `states`; its types come from `ComponentCatalogue.screenTypes` in
  `Component.swift`), `ScreenLayout` (`defaults`, `validate`, `sections(for:)`, `matches`, `resolve`, `holds`),
  `ScreenFacts` (`common`, `item`, `place`, `event`, `subject`), `AboutText`, `TabListLayout`, `UpdatesLayout`,
  `OnboardingLayout`, and the fold rules `DetailColumns`, `HomeColumns`, `TabletopSplit`, `FoldRules`
  ([`features/iphone-duo.md`](features/iphone-duo.md)). Tests `ScreenLayoutTests`, `ComponentTests`.
- **App state** (`ScreenLayoutViews.swift`): `AppState.screenLayouts` (nil in screenshot mode),
  `screenFactsState(now:)` (`modelAvailable` = `hasAssistant`, plan and likes = My schedule not empty),
  `screenSections(_:now:subject:facts:)`, `layoutSections(_:)`, `scheduleTabLayout`, `placesTabLayout`,
  `placesUpdateBanner(on:)`. The place detail sets `withinWalk` from the attendee's distance
  (`ScreenFacts.withinWalk(distanceMeters:)`: ≤ 8,000 m, "here" included; `LocationsView.swift`; test
  `testWithinWalkFromTheDistance`, Android's same case); the other screens have no subject at a distance.
- **The one renderer**: `ComponentView` / `ScreenComponentView` (`ScreenLayoutViews.swift`, drawing with the
  assistant's `Components/` library) for Home and chat components, and the one `switch` over section types (arch rule
  `one-renderer`, an error): the detail screens (`ScheduleItemDetailView`, `LocationDetailView`), `EventInfoView` and
  Options' event rows hand each resolved section to `ScreenComponentView` as
  `ComponentCatalogue.component(section, subject:, screen:)` with a `ScreenSubject` (the item, the place, the event).
  `Component.screen` (nil = Home's style) picks the screen's own look: List sections on the item detail and the info
  page, the place detail's stack, Options' rows; those parts (`ItemDetailHeader`, `ItemPlaceLink`,
  `PlaceDetailHeader`, `PlaceWalkSection`, `PlaceDirectionsButton`, `PlaceAtThisLocation`) stay next to their screens.
  The place detail's dividers are `DetailColumns.dividerBefore` (pure). Tests `testDetailSectionsCarryScreenAndSubject`,
  `testPlaceDetailDividers` (Linux harness too). The map overlay draws its sections with its own pieces. `HomeTab` / `HomeScreen`: nothing but the `home` sections, taps push the detail on Home's own stack;
  Home's urgent card is `SwipeAwayUrgentCard` (a horizontal drag past 100 pt; it uses the banner's per-event dismissed
  urgent ids); the header line is `HomeHeaderText`; Up next is `MyScheduleUpNext`.
  Home's `countdown` ("Starts In"), the item `countdown` (`Countdown(item:)`, detail and chat) and the tabletop
  glance's Next draw `CountdownLabel` (`CountdownText.swift`, shared screens §5: "2:14:05" under a day, "3d 4h 12m"
  to 7 days, "45 days" after; units spelled out for VoiceOver): a `TimelineView` on `CountdownSchedule`, so it
  redraws only when the text changes; static in screenshot mode (the item card shows its relative text there). The
  Live Activity keeps `Text(timerInterval:)` (a widget can't redraw custom text each second). Tests
  `CountdownTextTests` (Linux harness too).
- **Catalogue 2**: the Schedule tab (`ScheduleView.swift`) shows `MyScheduleSection` and the featured section only
  when not searching, not filtered to a place and not in the map's linked pane; Places (`LocationsView.swift`) the
  featured places only when not searching. The Updates tab draws `UpdatesLayout.groups`; onboarding
  `OnboardingLayout`.
- **Tabs** (`TabLayout.swift`): `TabLayout.resolve(_:hasFlyer:screenshotMode:)`, `withHome()`, `title(_:screenshotMode:)`,
  `optionsTab`; `MapNavigation` is the Map tab's stack. `DisplayConfig` (`Models.swift`) holds the defaults and
  `maxTabs` (5); `tab_view` sends `home` for Home. No Map tab when the event has no map (API-034 `display.map`,
  `EventBundle.hasMap`). Tests `TabLayoutTests`. The tab bar is the system's (`TabView`;
  [`features/liquid-glass.md`](features/liquid-glass.md)).
- **Theme** (`ThemeColors.swift`): `Event.theme` / `EventTheme` (`Models.swift`, `HexColor`); `ThemePalette.dynamic`
  makes a light / dark `UIColor`; `AppState.tintColor` (theme primary, else `accentHex`; nil = the asset
  `AccentColor`, `#431F86` / `#9D7BEA`, the same in the App Clip's asset catalog), `themeSoftColor`,
  `themeHighlightColor`, `liveActivityAccentHex`, `liveActivityTheme` (`LiveThemeMapping`). `.eventTheme(_:)` sets the
  `.tint` (TabView, glass prominent buttons, links) and the environment values `onTint` (`AppState.onTintColor`:
  text on the filled tint, white or ink `#120F22` per mode by the WCAG rule, `ThemeContrast.onColor` in
  `ThemeContrast.swift`, from the tint's hex or the brand's; applied with `onTintForeground()` on every prominent
  button, the selected category chip and the map's cluster count), `themeSoft` (the wash on `blockCardBackground`,
  `Components/AssistantCards.swift`: the secondary at 14 % light / 24 % dark over the card, `ThemeContrast.softWash`,
  the server's `--color-brand-soft`, as on Android) and `themeHighlight` (progress bars). Tests
  `ComponentTests.testThemeOnColorFollowsTheWCAGRule` (Android `ThemeTest`'s cases). Screenshot mode: no theme, no
  accent (the brand purple; text on it still follows the rule, so ink on the dark mode's `#9D7BEA`).
- **Status pills** (`ContentView.swift`): `EventStatusBadgeKind.all` (ids `ended` / `refresh` / `instant`, text from
  `LastUpdatedText.badgeTitle`), drawn by `eventStatusBanners` in a `GlassEffectContainer`. On the list tabs (Places,
  Schedule, Updates, Flyer) they take a top safe-area inset of `EventStatusBadgeKind.reservedTopHeight` (36 pt per
  pill, `reservedHeight`; the list starts below and scrolls under it); over the map they float
  (`reservesSpace: false`) and the map chips move down by the same height. Touches pass through around them; they go
  through `ReservedRegionAvoiding` (clear of the fold and camera housings). Dismissed ids are
  `AppState.dismissedStatusBadges` (session only).
- **Swipe to dismiss**: `SwipeUpToDismiss` / `SwipeDismissRule` (`DisplayLogic.swift`, test
  `DisplayLogicTests.testSwipeDismissRule`), on the pills, `LatestUpdateBanner`, `UrgentUpdateBanner` and the in-app
  banner; the fixed banner above each tab but Updates is `latestUpdateBanner(enabled:)`, off on Home while Home's
  layout places `update_banner`.
- **In-app banner**: `InAppBannerOverlay` over the tab view; `AppState.showInAppBanner` (6 s, urgent 10 s; never in
  screenshot mode) / `dismissInAppBanner`; the system banner is suppressed while the app is active.

### Differences from the shared rules

- **No container colours**: SwiftUI has no Material-style container roles, so iOS sets the tint, the on-tint colour,
  the wash and the highlight only; Android also fills Material's containers from the theme.

## Tickets (parked)

Ticketing (API-017) is parked (organizers use Eventbrite for now). The code was removed from `develop`; it lives on the branch `parked/tickets` (tag `tickets-parked-2026-11-19`, the same commit; that commit's CLAUDE.md has the full spec and the steps to restore it). The bundle's `tickets` / `event.tickets_url` keys are ignored by lenient decoding.
