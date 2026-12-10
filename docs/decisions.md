---
kind: decision
summary: Dated owner decisions behind how the iOS app works, one line each, linked to the doc that describes the result.
read-when: you wonder why something is the way it is, or record a new decision
owns:
---

# Decisions (iOS)

One line per decision: date · the doc it changed · what was decided (and why, when given). The docs say how things
work now; this log says when and why it became so. Platform-wide decisions are in `../Attnd-Web/docs/decisions.md`.

- 2026-11-14 · [iPhone Duo](features/iphone-duo.md) · iPhone Duo work checks Apple's current docs online, not training data, because the device is new.
- 2026-11-14 · [Stack and project](stack.md) · The Xcode project is in Xcode 27.2's JSON format and Xcode 27.2 is required, because the JSON format needs 27.2 and the iPhone Duo APIs need 27.1.
- 2026-11-15 · [CI/CD](ci.md) · CI runs in lean mode to save private-repo minutes: pushes to `develop` only archive and upload, and the Test job runs on `main`, by hand or with `CI_FULL=true`.
- 2026-11-15 · [Planner](features/planner.md) · The iOS planner is a rule-for-rule port of Android's `domain/Planner.kt` (its KDoc rules are the source of truth) with the same fixture and expected plans.
- 2026-11-16 · [Search and Ask Attnd entry](features/search-and-ask.md) · iOS leaves the shared plan-tab spec: the tab bar is the event's own tabs and the plan opens from a floating button, while Android keeps its My plan and Explore tabs for now.
- 2026-11-19 · [Logging](logging.md) · Launch times come from `LaunchTiming` in the app and the App Clip; MetricKit's daily launch histograms are no longer used.
- 2026-11-19 · [API v2 notes](api-notes.md) · The ticketing code is removed with ticketing parked, and the bundle's ticket keys are ignored by lenient decoding.
- 2026-11-19 · [Stack and project](stack.md) · Weather and WeatherKit are removed, because WeatherKit isn't offered for App Clip App IDs.
- 2026-11-19 · [Glance](features/glance.md) · No Add to Calendar, because nobody will use it.
- 2026-11-19 · [Search and Ask Attnd entry](features/search-and-ask.md) · The search sheet has no AI: it exists only without the on-device model (and in screenshot mode).
- 2026-11-19 · [App Clip](features/app-clip.md) · The App Clip is the app: it compiles exactly the same sources, because people mostly scan the code at the event, use Attnd for a few hours or days and never look at it again.
- 2026-11-19 · [Stack and project](stack.md) · The app icon is a classic PNG `AppIcon.appiconset`, because Icon Composer made `Assets.car` about 5 MB per bundle.
- 2026-11-19 · [Stack and project](stack.md) · The `Dev` configuration is optimised for size like Release, because the App Clip carries the whole app and must stay under Apple's 15 MB limit in TestFlight builds too.
- 2026-11-19 · [Search and Ask Attnd entry](features/search-and-ask.md) · Siri, Shortcuts, Spotlight and on-screen awareness are removed, because App Intents can't run in an App Clip; only the Live Activity's buttons stay App Intents.
- 2026-11-19 · [Search and Ask Attnd entry](features/search-and-ask.md) · The plan, the planner and the assistant exist only when Apple Intelligence's on-device model is available, in the app and the App Clip alike and never in screenshot mode.
- 2026-11-19 · [CI/CD](ci.md) · Signing is manual only: the automatic-signing fallback and the Apple Development certificate are removed.
- 2026-11-19 · [Stack and project](stack.md) · Background app refresh and "Tell me when I arrive" (`CLMonitor`) are removed, because App Clips can't run background tasks and the app and the clip are the same.
- 2026-11-19 · [CI/CD](ci.md) · TestFlight and Xcode installs show a Test server switch (Production / Dev).
- 2026-11-20 · [Deep links](features/deep-links.md) · The app claims both `attnd.app` and `dev.attnd.app` as associated domains, so dev links open the app too.
- 2026-11-21 · [Glance](features/glance.md) · Map pins cluster only when they would overlap and the location button cycles off → follow → follow with heading like Apple Maps.
- 2026-11-21 · [My schedule](features/my-schedule.md) · The Live Activity follows My schedule's items and its timed places.
- 2026-11-21 · [API v2 notes](api-notes.md) · No Demo badge (and no demo label on the launch screen), because the free limit of unpaid events is the server's (API-025).
- 2026-11-21 · [Follow on Lock Screen](features/live-activity.md) · The Live Activity's Heart / Add button is removed.
- 2026-11-21 · [Liquid Glass](features/liquid-glass.md) · Options is a toolbar item on the Updates tab's root screen only (or the first tab's root when Updates is hidden).
- 2026-11-21 · [My schedule](features/my-schedule.md) · The heart icon is the My schedule toggle: an outline heart adds at once and a filled heart in the tint means it is in My schedule.
- 2026-11-21 · [Ask Attnd](features/assistant.md) · The assistant is one continuous chat that replaces the plan page and its dock, and typing does nothing until Return.
- 2026-11-21 · [Follow on Lock Screen](features/live-activity.md) · Now and Next are always filled, falling back to what's on at the event when My schedule has nothing there.
- 2026-11-21 · [My schedule](features/my-schedule.md) · Likes become My schedule (iOS ahead of Android), and Home's `my_schedule` section replaces `plan_today` and `liked`.
- 2026-11-21 · [iPhone Duo](features/iphone-duo.md) · Layouts follow the container's width, never device checks: the tab bar is the system default and Home and details go two columns from 700 pt.
- 2026-11-21 · [Assistant](features/assistant.md) · Ask Attnd is one continuous chat replacing the plan page and its dock: components over text, no token streaming, a done line per turn, sequences as one proposal.
- 2026-11-21 · [Glance](features/glance.md) · "Ask about this" on details and updates is removed.
- 2026-11-21 · [Deep links](features/deep-links.md) · The app registers the `attnd://` scheme for the console's Open in Attnd button (the website stopped linking to it on Nov 26).
- 2026-11-21 · [Glance](features/glance.md) · The saved-items chip is always shown on Places, Schedule and the Map.
- 2026-11-21 · [Stack and project](stack.md) · The App Group is back, in the app and the App Clip only, for the App Clip → full app handover.
- 2026-11-21 · [Ask Attnd](features/assistant.md) · The chat's block types and the API-024 section types are one component catalogue drawn by one renderer.
- 2026-11-22 · [Logging](logging.md) · Network calls are cut from the owner's trace: `app-status/` once per launch then at most hourly, `POST devices/` only when something changed, and no bundle refresh within 15 s of a successful fetch.
- 2026-11-22 · [iPhone Duo](features/iphone-duo.md) · iPhone Duo gets screens of its own (`DuoViews.swift`), such as a time-travel map that lights the pins of what's on at the scrubbed time and linked panes.
- 2026-11-22 · [iPhone Duo](features/iphone-duo.md) · One map for every posture (one `MKMapView`, the `PanePair` primary), so the camera and tiles survive fold and unfold.
- 2026-11-22 · [Logging](logging.md) · Fixes from the owner's Instruments runs: Keychain reads cached per run and per-event state written about 0.6 s after the last change instead of on every heart.
- 2026-11-22 · [Follow on Lock Screen](features/live-activity.md) · Follow on Lock Screen is on by default and starts at once when the app is in the foreground, even for a day ahead, as a way back into the App Clip after a force quit.
- 2026-11-22 · [Logging](logging.md) · The download, JSON decode, offline copy, images and search index run off the main thread, and the result is applied in one main-actor turn.
- 2026-11-22 · [iPhone Duo](features/iphone-duo.md) · The Map tab has no navigation bar and its buttons sit in one row in the bottom-leading corner, away from the vertical tab bar and the camera island.
- 2026-11-22 · [CI/CD](ci.md) · CI reports every App Intents metadata file in the archive, so only the two Live Activity buttons ship as App Intents.
- 2026-11-22 · [iPhone Duo](features/iphone-duo.md) · Unfolded, Home's two columns scroll independently and every section, carousels included, stays inside its column.
- 2026-11-22 · [CI/CD](ci.md) · A manual iOS 26 / 27 check builds with deployment target 26.0 and runs the unit tests on both simulators.
- 2026-11-22 · [Glance](features/glance.md) · Every map draws the user dot with a soft cone toward the compass heading.
- 2026-11-22 · [Ask Attnd](features/assistant.md) · The My plan button and chat are renamed Ask Attnd (icon `sparkles`) with the one-list change.
- 2026-11-22 · [Architecture](architecture.md) · The device id is kept in the Keychain (this device only, not synced) as well as UserDefaults, so it survives a reinstall.
- 2026-11-22 · [Storage](storage.md) · The assistant's transcript and history move from UserDefaults to files in the App Group container, which the app and the App Clip share.
- 2026-11-26 · [Deep links](features/deep-links.md) · The app also claims `www.attnd.app`, and the website's Open in Attnd buttons use it instead of `attnd://`, because iOS doesn't open a Universal Link to the domain Safari is showing and `attnd://` showed "the address is invalid" without the app.
- 2026-11-27 · [iPhone Duo](features/iphone-duo.md) · Every two-pane screen uses one container, `PanePair` (SwiftUI `ArrangementView` on iOS 27.1+, a plain row on iOS 26).
- 2026-11-27 · [CI/CD](ci.md) · A release to `main` submits for App Review only when asked (the `submit_for_review` input or `APP_REVIEW_SUBMIT=true`), and Claude may submit when the owner asks.
- 2026-11-27 · [iPhone Duo](features/iphone-duo.md) · The `IOS27_SDK` compile flag is removed, because the app always builds with the iOS 27.2 SDK.
- 2026-11-29 · [API notes](api-notes.md) · Text on the filled tint follows the WCAG on-colour rule (white or ink `#120F22`) instead of the system's white, and the card wash is 14 % light / 24 % dark (was 12 %), to match the server and Android.
- 2026-11-30 · [Store listing](store.md) · The App Store screenshots start with Home and add Ask Attnd and the Live Activity, so screenshot mode keeps the app's own tabs (Home, "Places") and fills My schedule in memory; the Live Activity is captured on the real Lock Screen when the simulator can be locked (private side-button SPI), else drawn by the app with the widget's own view.
- 2026-12-02 · [API notes](api-notes.md) · The preview phone's long-poll refetch and `content_updated` pushes no longer share a bundle fetch already in flight (`refreshBundle(fresh: true)`): one that started before the change answered the old version, and the preview phone then waited 15 s.
- 2026-12-02 · [CI](ci.md) · The architecture check runs here (`scripts/arch/check.py`, rules in `docs/arch.toml`, all `warn`) in its own Linux workflow `arch.yml` on every push, so a rules change never starts a Mac archive; `LogCatalogueTests.testNoSilentCatches` became the `no-silent-catch` rule (its two allow-listed sites moved to `docs/arch.toml`) and the hard "Docs check" steps in ios.yml became the `docs-check` rule.
- 2026-12-02 · [API notes](api-notes.md) · Every architecture rule is an error (`docs/arch.toml`): the item and place details, the event's info page and Options' event rows draw their sections through `ScreenComponentView` (`Component.screen` + `ScreenSubject`), UserDefaults goes through the storage layer (new `Preferences.swift`, same keys), `ImageStore` has its own file, and the strict `id` / `event` decoding, App Attest's and the images' network calls and the Live Activity's saved-state zone fallback are allow-listed with their reasons.
- 2026-12-02 · [App Store listing](store.md) · "See it work" story captures: `store-screenshots.yml` gets a `story` input (never uploads) that captures attnd-web's story states on the 6.3" iPhone at a story clock; the clock rebases the DEMO bundle in memory (times moved, a fixed-offset zone) instead of changing the simulator's clock, and the element boxes come from the app (`storyElement`), not a UI test target.
- 2026-12-02 · [API notes](api-notes.md) · attnd-web's platform connection graph (`../Attnd-Web/docs/system/platform-graph.md`) scans this app (CodingKeys → API fields, screens → the properties they read); where a scan can't see a field a view is handed, a `// graph: reads <key path>` comment says it (first: `PlaceHoursLine`), checked by attnd-web's `graph-annotations` rule.
- 2026-12-03 · [App Store listing](store.md) · The story captures add each screen in dark mode (`<step>.dark.png`) and a `launch` story screen (the join step: the launch screen with location granted, so the nearby list shows without a prompt).
- 2026-12-03 · [App Store listing](store.md) · The main screens carry element ids (`storyElement`, `storyElement(_:when:)` for one row) with `// graph:` comments for the platform graph, and `store-screenshots.yml` gains a manual `screens` capture (light only, artifact `screens-ios`) that attnd-web's deploys join to the graph.
- 2026-12-08 · [Building and testing](testing.md) · The customer journey's iOS participant is simctl-driven with an in-app probe (`JourneyProbe`, Debug / Dev only, launch arguments; the state as JSON in Documents), not an XCUITest target: the same pattern as the screenshots, no new target in the JSON project, and the app reports what it shows instead of a UI test reading the screen. Universal Links, the App Clip invocation and alert pushes are skipped on the unsigned simulator build (phase 4 on a device).
- 2026-12-08 · [Building and testing](testing.md) · Faster journey participant: `app.ready` right after the joins and the screens' tour between the web's edits; the simulator steps that never work unsigned (App Clip invocation URL, Universal Link, alert push) skip at once (`JOURNEY_TRY_SIMULATOR_LINKS=1` tries them); the location is set once; edits the web made before this phone was ready are checked late, against the latest state.
- 2026-12-08 · [Deep links](features/deep-links.md) · Join links are read in any case (scheme, host, `join`) and a link typed or pasted into the launch screen's field joins by its code (it was looked up as a name and not found); the same cases as Android, whose capitalising code field failed a typed link.
- 2026-12-08 · [Building and testing](testing.md) · The journey opens screens by a command file in the app's container (`JourneyProbe.commandFileName`) instead of a relaunch per screen: about 1 s instead of ~8 s, and `simctl openurl` doesn't deliver the app's own URLs on a simulator.
- 2026-12-09 · [Building and testing](testing.md) · Faster journey participant: the build targets the generic simulator destination so it compiles while the simulator boots; screenshots and `reached` marks no longer hold a step up (background); `app.join.scheme` goes straight to the scene's handler (`simctl openurl` was never delivered). Installing once and clearing the data between joins was left out: only the scheme join would skip a reinstall, and an in-app reset can't be built and tried outside the Mac runner.
- 2026-12-09 · [Building and testing](testing.md) · Journey: back to building for the booted simulator (the generic destination during the boot took 8:00 vs ~6:20 in turn), and one simctl call at a time (a background screenshot alongside stalled `get_app_container` for up to 120 s).
- 2026-12-10 · [iPhone Duo](features/iphone-duo.md) · `ReservedRegionAvoiding`'s probe measures the space offered (behind a `Color.clear`, the content an overlay), not the padded content, and applies at most 6 inset changes a second (`RegionUpdateGate`, `ui.layout_loop` when it holds one): build 214 on an iPhone Duo was killed by the watchdog (0x8BADF00D, "Failed to terminate gracefully") with the main thread busy in SwiftUI layout, and a probe whose measured size depends on its own insets can loop.
