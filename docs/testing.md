---
kind: reference
summary: Building, unit tests, the assistant eval, the Linux harness, live integration tests.
read-when: running or adding tests
owns:
  - "AttndTests/**"
  - "scripts/linux_harness.sh"
  - "run_tests.command"
  - "scripts/ci/test.sh"
  - "scripts/ci/test_summary.py"
---
# Building and testing

## Building

Open `Attnd.xcodeproj` in the latest Xcode. For simulator builds, create `Config/Secrets.xcconfig` (see above).

## Running Tests

**Assistant eval** (catalogue, grading and how to run: attnd-web `docs/assistant_eval/README.md`): 247 shared questions over the DEMO bundle at a fixed moment, embedded in `AttndTests/AssistantEvalData.swift` by `python3 scripts/assistant_eval/sync_data.py` (re-run after attnd-web's `questions.json` or `demo_bundle.json` change). `AssistantEval.swift` is the runner (a turn as `AssistantController.submit` runs it) and grader; `AssistantEvalTests` always checks the catalogue against the fixture and that every `critical` question (safety, injection, invented facts, core finding) passes on the router (~1 s), and runs the full router eval with `ATTND_ASSISTANT_EVAL=router` (`TEST_RUNNER_…` through xcodebuild; on Linux `ATTND_ASSISTANT_EVAL=router scripts/linux_harness.sh AssistantEvalTests`); `AssistantEvalModelTests` runs every question through `EventAssistant.assistantTurn` only with `ATTND_ASSISTANT_EVAL=model` and Apple Intelligence available. Reports: `build/assistant-eval/assistant-eval-ios-<mode>-<time>.json` (or `ATTND_ASSISTANT_EVAL_OUT`) and the test attachment; wrong answers never fail the full runs. The router's "Event facts and safety" rules (end of `AssistantRouter.swift`: safety → 911 + First Aid as `.safety`, never the model; amenities, FAQ / policy topics, menus and diets, updates and changes, names inside questions as `.facts`, which go to the model when it's there) came from the first run. **Linux harness**: `scripts/linux_harness.sh [filter]` builds every Foundation-only `Attnd/*.swift` plus a few shims into a SwiftPM package in `build/linux-harness/` and runs the pure tests in Docker `swift:6.1` (Swift 6 mode; `HARNESS_TESTS="…"` picks test files). `LiveActivityModel.swift` is copied without `import ActivityKit` (an `ActivityAttributes` stand-in in the shims), so `LiveFollowLogic.swift` and with it `MyScheduleTests` / `LiveFollowTests` run there too (`MyScheduleTests` failed with `ReminderPlanner` not in scope before). `APIClient.swift` isn't compiled there: the shims carry the `ServerSwitch.productionHost` and inert `APIClient` (`serverHost`, `shared.postJourneyMark`) that `JourneyProbe.swift` touches, so `JourneyProbeTests` runs.

In Xcode: **Product → Test** (`⌘U`), or `./run_tests.command` (runs `scripts/ci/test.sh build` + `unit`, like CI, and the live tests when `ATTND_IT_SERVER` / `ATTND_IT_KEY` are exported). Unit tests (`ModelDecodingTests`, `DisplayLogicTests`, `BusinessLogicTests`, `EventSearchTests`, `GlanceTests`, `CountdownTextTests`, `LiveFollowTests`, `PlannerTests`, `PlanRequestTests`, `LoggingTests`, and the assistant's `AssistantRouterTests`, `AssistantBlocksTests`, `PlanEditingTests`, `AssistantExtrasTests`, `AssistantFlowTests`, `PlanProposalTests` on `AssistantFixture`, the same cases and exact JSON as Android's, plus the iOS-only `MyScheduleTests`, `ConversationContextTests` (memory, the router's My schedule grammar end to end, clashes, vocabulary, other languages, the chat transcript), `ComponentTests` (one catalogue: layouts and chat decode alike, `show`, token budget, API-023 theme decoding), `TabLayoutTests`, `PlanDockTests` and `ContextDecodingTests` (API-018 lenient decoding, search and retrieval over performers / genres) and `ScreenLayoutTests` (API-024 layouts: defaults, validation, overrides, conditions, facts, decoding, the Home tab), `NetworkPolicyTests` (the refresh and App Attest backoffs, which App Attest failures discard the key, API-025's join message; Android's `RetryBackoffTest` / `LiveUpdatesTest` / `JoinErrorsTest` cases, also on the Linux harness)) need no network. Divergences from Android's shared cases (iOS only, My schedule): `AssistantRouterTests` — like / add / remove are `schedule_add` / `schedule_remove` (intent `.schedule`, clash question instead of the like-clash chip), entity chips say "Add to / Remove from my schedule", the Liked list / chip are "My Schedule"; registry adds `my_schedule` and the four `schedule_*` actions (add / remove undoable); planner reasons and WhyNot / recap / summaries say "in your schedule" / "added" / "Picked by"; `PlanProposalTests` uses "more bbq" (remove is a schedule command); `ScreenLayoutTests` — no `ask_about` in the defaults, Home `my_schedule` (no `now_next` by default), catalogue version 2, plus `DetailColumns` / `TabletopSplit`. Earlier: no `add_to_calendar` action (in `ActionName.neverAvailable`) and no `calendar` block (decoded as unknown, dropped); "share my plan" has no calendar chip; "add X to my calendar" answers "Attnd doesn't add things to your calendar." with a Share my plan chip; no App Clip write restriction in `ActionDispatcher` (one assistant); no stored assistant transcript (Android's `AssistantTranscript` and its test aren't ported: the answer card shows the last turn, the wide layout's chat column is in memory). The pure files also run on Linux in a SwiftPM harness: `scripts/linux_harness.sh` (see Assistant eval above).

**Live integration tests** (`AttndTests/APIClientIntegrationTests.swift`) run the app's real `APIClient` against a server's **DEMO** event (attnd-web `load_demo_event`): app-status, lookup (any case, 404, missing/wrong key → 401), bundle ETag/304/stale ETag/404, join/leave twice, devices (token omitted, never `""`), usage (invalid entries dropped with 200, empty batch), retired `/api/v9/` → 410 `update_required`, and full-bundle decoding against the demo facts (18 locations, 51 items, 4–6 notifications (2 are scheduled) …). They build their own client with `APIClient(serverHost:apiKey:apiVersion:attest:)` (static key, no App Attest) and are **skipped** unless the test process has `ATTND_IT_SERVER` (host) and `ATTND_IT_KEY`. xcodebuild forwards only `TEST_RUNNER_`-prefixed variables to tests (prefix stripped), so:
```bash
bash scripts/ci/test.sh build && ATTND_IT_SERVER=dev.attnd.app ATTND_IT_KEY=<dev key> bash scripts/ci/test.sh integration
# or: TEST_RUNNER_ATTND_IT_SERVER=… TEST_RUNNER_ATTND_IT_KEY=… xcodebuild test … -only-testing:AttndTests/APIClientIntegrationTests
```
In Xcode, put them in the scheme's Test environment locally (never commit a key). Device ids are `ci-ios-<run id>-<random>` and every test leaves the event. If the server's demo data changes, attnd-web's test of `load_demo_event` is the source of truth; update the three repos together.

## Customer journey (iOS participant)

attnd-web's **Customer journey** workflow (`journey.yml`, by hand only, dev only; attnd-web `docs/system/journey.md`)
has an **iOS (simulator)** job that checks out this repo at the run's `ios_ref` and runs `scripts/ci/journey.sh`: a
Debug simulator build (signed ad hoc so it carries the app's entitlements, `aps-environment` included; unsigned when
that build fails or `JOURNEY_SIGN_SIMULATOR=0`; static key, `ATTND_SERVER` = dev) on the newest `iPhone NN Pro` simulator, then
`scripts/ci/journey.py` (stdlib Python) drives it with simctl as an attendee of the run the web participant made, and
posts marks as participant `ios`. No UI test target: like the screenshots, the app is steered by launch arguments and
reports what it shows itself (`JourneyProbe.swift`, Debug / Dev only, active only with `-AttndJourneyDevicePrefix
ci-journey-<run>-`): after each bundle applied, link, push and screen it writes `attnd-journey.json` to its Documents
folder (event, content version, tabs, theme, places, items, updates, My schedule, pushes received, the screen opened;
phase 4: `push_registration` (`token` / `failed: <domain> <code>`), `offline`, `organizer_changes`
(`moved|<name>|<start>`, `cancelled|<name>`), `live_activity` (now, next, urgent, whether it has a push token)).
`-AttndJourneyOffline 1` makes `APIClient` refuse every request as offline for that launch (a simulator shares the
Mac's network); the screen `heart:<id>` hearts one item.

| Step (participant `ios`) | What |
|---|---|
| `app.wait_event` | Polls the run until the web participant names its event (`JOURNEY_EVENT_TIMEOUT`, 45 min) |
| `app.qr_payload` | The run's QR image (the run API's qr.png) decoded with Core Image (`scripts/ci/journey_qr.swift`, compiled by journey.sh beside the app build) = `links.qr` |
| `app.clip.invocation` | **Skipped** at once: a simulator never hands the App Clip `_XCAppClipURL` (Xcode's run action only); `JOURNEY_TRY_SIMULATOR_LINKS=1` tries it (~85 s) |
| `app.clip.join` | The App Clip joins from the QR payload (the scanner's path: `DeepLink.eventCode(fromScanned:)`), device `…-ios-clip-…` |
| `app.join.universal` | **Skipped** at once: an unsigned simulator build has no associated domains, so Safari gets the link; `JOURNEY_TRY_SIMULATOR_LINKS=1` tries `simctl openurl` (~110 s) |
| `app.join.qr`, `app.join.scheme` | A fresh install joins from the QR payload; another from `attnd://join/<CODE>` (must pass) as `-AttndJourneyOpenURL`, through the scene's own handler (`AppState.handleOpenURL`): `simctl openurl` never delivers it on a simulator (its "Open in Attnd?" confirmation), so it's tried first only with `JOURNEY_TRY_SIMULATOR_LINKS=1` (10 s, screenshot scheme-openurl.png); fact `route` says which. A `simctl` call over 8 s is printed with its time |
| `app.home` … `app.updates`, `app.details.place` / `.item`, `app.heart`, `app.my_schedule`, `app.assistant` | After `app.ready`, between the console checks (whenever the web has no edit for this phone to check: `tour`, `follow`); each screen by a command to the running app (`journey.py` writes `{"id", "screen"}` to Documents/attnd-journey-command.json in its data container; `AppState.followJourneyCommands` polls it twice a second and answers with `command` in the state, about 1 s instead of a relaunch: `simctl openurl` can't open the app's own URLs, they wait behind "Open in Attnd?"), else a relaunch (`-AttndJourneyScreen`): when the app's content is behind the bundle (the relaunch's refresh fetches it), on a retry, for My schedule (the hearts must survive a relaunch) and with a build that takes no commands; each must show what the attendees' bundle says (same places, items, updates, start times); the heart adds the next item to My schedule and it is still there after a relaunch; Ask Attnd is **skipped** without the on-device model |
| `app.push.token` | Phase 4: the app's APNs answer: with a token, dev must have it for the device (run API inspect → devices); from then on the console and live steps wait up to 30 s for dev's own `content_updated` push (`refreshed_by: apns`) before simctl; **skipped** with the reason when there is no token (an unsigned build: no `aps-environment`; or the ad-hoc signed one `journey.sh` makes, which GitHub's macOS runner never answers: no token and no error, run 48208626320; an APNs token needs team signing with a development profile, an owner step) |
| `app.push.content_updated`, `app.push.notification` | After the screens: `simctl push` a silent `content_updated` (must reach `handlePush`; skipped when simctl refuses it); the alert is **skipped** at once (no notification permission, which simctl can't grant; `JOURNEY_TRY_SIMULATOR_LINKS=1` tries it) |
| `console.*` (the web participant's names, `lib.APP_CHECKED`) | After each web console step is `done` (its mark's detail names the place, item, event-local time, words, title, colour or hidden tab): a `content_updated` push with the bundle's version (else the relaunch's foreground refresh), the step's screen, the app equal to the bundle, plus the step's own check (the draft place never shows, the new place / pin, the moved item, the theme colour, the Places tab gone, each update and its priority); a step a later web step already changed again is marked `superseded`; steps the web finished before this phone's `app.ready` (the edits start with the first ready phone) are checked `late`: one refresh, then each step's check against the latest state |
| `live.*`, `app.offline` | Phase 4 (attnd-web `docs/system/journey.md` → During the event): `live.setup` hearts both live items (`heart:<id>`), `live.item_move` / `live.item_cancel` must show as My schedule's organizer changes (moved to the web's event-local time; cancelled; these three are skipped as `late` when the web made them before this phone's `app.ready`: a slow simulator can't see them happen; a late `live.setup` also skips the move and the cancel, since the live items were never hearted on this phone: journey 49383002467), `live.urgent` the urgent update; each records the Live Activity (`live_activity`: none when the simulator started none) and the cancelled item must not be its Now. When the web reaches `live.offline`, `app.offline` relaunches with `-AttndJourneyOffline 1`: the event must open from storage with every item; at `live.offline` done, a normal launch must show the update sent and the item renamed meanwhile |
| `app.ready` | Posted right after the joins, once the app is in the event: from then on the web participant (`JOURNEY_APPS` with `ios`) waits for this participant's mark on each edit (180 s); it starts the edits with whichever phone is ready first |
| `participant.done` | Last mark (`done` / `failed`, with the totals): the web participant waits for it before `after.health` |

Screenshots per step (screens/NN-<step>.png, taken in the background while the step's marks go out; the next simctl call waits for it:
a screenshot alongside other simctl calls stalled CoreSimulator, `get_app_container` up to 120 s), results.json and
summary.md go to `JOURNEY_OUT` (artifact `journey-ios-<run>`); each step's `reached` mark goes out from a worker
thread (its final mark waits for it), so a step no longer waits ~3–4 s for those. journey.sh prints when the simulator
booted and the build finished (building for the generic destination during the boot was slower: the warm build
needs the CPU the boot takes). journey.yml keeps Xcode's compilation cache between runs (`COMPILATION_CACHE_DIR`, as
ios.yml does). An install the simulator cancels (IXErrorDomain, e.g. clipserviced still finishing the clip's uninstall) is tried
again twice, 5 s apart. A simctl call that doesn't answer fails its step, not the participant; anything that still stops the
script posts `app.ready` failed and `participant.done`, so the web participant doesn't wait out its timeouts. Once
simctl refuses the silent push (CI simulators answer UNErrorDomain 1401), the console steps refresh by relaunch only.
`JOURNEY_DRY_RUN=1 python3 scripts/ci/journey.py` runs on Linux against a real dev run with a
stand-in "app" made from the attendees' API (it checks the script, the run API and the marks, not the app). Not
covered on a simulator: Universal Links and the App Clip card, notification permission (so alert pushes never reach
the app: the urgent announcement is checked through the bundle), Live Activity push updates. Those need the owner's
phone in an attended run (attnd-web `docs/system/journey.md` → Attended runs): Dev builds (the dev server) that open a
join link with `?journey=<attend token>` post `device.joined`, `device.push`, `device.urgent` and `device.live`
(`AttendedJourney` in `JourneyProbe.swift`, logged `lifecycle.journey_mark`); Release builds never do.
