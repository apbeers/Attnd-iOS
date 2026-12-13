# Attnd iOS

SwiftUI app (and an identical App Clip) that lets attendees follow a live event: map, places, schedule, updates, My
schedule, the Ask Attnd assistant on Apple Intelligence's on-device model, and a Live Activity. iPhone only, including
iPhone Duo; iOS 26+, Swift 6. It consumes the Attnd REST API v2 served by **attnd-web**.

## How it fits with the other repos: read attnd-web first

**attnd-web is the coordinating repo. This repo alone doesn't explain how the platform works.** Before working on a
feature, read in attnd-web (checked out next to this repo as `../Attnd-Web`; if it isn't there, add the repository
`apbeers/Attnd-Web` to the session and read it there):
- `../Attnd-Web/docs/system/overview.md`: how the server, iOS and Android work together (the bundle, pushes, offline,
  what is shared)
- `../Attnd-Web/API_V2.md`: the API contract (this repo has no copy) and `../Attnd-Web/API_CHANGES.md`: the tracker
- `../Attnd-Web/docs/shared/`: the rules this app and Android both implement (search, glance and Live Activity,
  My schedule, the assistant, logging) and `../Attnd-Web/docs/assistant_eval/`

This repo's `docs/` says how **iOS** implements them and where it differs. Each doc's path-scoped rule (in
`.claude/rules/docs/`) names the shared spec next to it.

## Working here

- **Keep the main chat free**: do the owner's requests in background sub-agents (builds, tests, CI and deploy waits, releases included); the main session plans, launches, answers and reports, and never sits waiting on a pipeline.
- `main` = production (default branch), `develop` = dev / TestFlight. While there are no real users, commit and push
  straight to `develop` (no feature branches or PRs); merge `develop` → `main` to release.
- **API changes start in attnd-web**: don't build against API behaviour that isn't in `API_V2.md`. A feature that
  needs one gets a tracker entry, the server change and the contract there first. Implement what the entry's iOS
  section says, put its id in the commit message (`API-003: …`), then tick this app's column in `API_CHANGES.md`.
- **Keep decoding lenient**: ignore unknown keys and default missing ones, so additive server changes never break
  shipped builds (`lenient`, `lossyArray` in `Attnd/Models.swift`).
- **A change to a shared rule** goes into attnd-web's `docs/shared/` doc too, with the same unit-test cases on both
  apps; iOS-only differences go in this repo's doc.
- **iPhone Duo** is new (late Oct 2026): check Apple's current docs online, not training data
  ([`docs/features/iphone-duo.md`](docs/features/iphone-duo.md)).

## Rules for code here

- **Before committing**, run `python3 scripts/arch/check.py --changed origin/develop` and fix the warnings in files you
  touched (rules in `docs/arch.toml`; `../Attnd-Web/docs/system/architecture-checks.md` → App rules).
- **Apple frameworks only**: no SPM, CocoaPods, Carthage or Firebase; push is APNs directly.
- **The app and the App Clip are identical**: every new `.swift` file in `Attnd/` goes into both `Attnd/compile-sources`
  and `AttndAppClip/compile-sources` in `Attnd.xcodeproj/project.xcproj` (JSON, trailing commas; Xcode 27.2), and
  into [`docs/files.md`](docs/files.md) (the docs check fails otherwise). No `#if APP_CLIP`.
- **Logging** through `AppLog` with `LogEvent` cases generated from attnd-web's catalogue (never edit
  `LogCatalogue.generated.swift`: add the event in attnd-web, run its `scripts/logging/gen.py --ios ../Attnd-iOS`);
  every `catch` logs or rethrows ([`docs/logging.md`](docs/logging.md)).
- **Times** in the event's time zone, never the device's; coordinates may be null and `0,0` is unknown.
- **Screenshot mode** stays working when navigation or join changes ([`docs/store.md`](docs/store.md)).
- Keep CI's warnings summary at zero.

## Commands

```bash
./run_tests.command                                   # build + unit tests like CI (Mac)
ATTND_ASSISTANT_EVAL=router scripts/linux_harness.sh  # pure-logic tests in Docker swift:6.1 (Linux, no Xcode)
python3 scripts/docs/check.py --write                 # refresh generated doc parts, then check the docs
```

More: [`docs/testing.md`](docs/testing.md), [`docs/ci.md`](docs/ci.md).

## Docs

Detail lives in `docs/` ([`docs/README.md`](docs/README.md)); the writing rules are attnd-web's
(`../Attnd-Web/docs/README.md` → Keeping docs true). **A change that alters behaviour updates the doc that owns the
file in the same commit** (`python3 scripts/docs/check.py --owner <path>`). Docs say how things work now; a decision
that changes something gets one dated line in `docs/decisions.md`. Run `python3 scripts/docs/check.py` before
committing (CI runs it too).

Read before working on:

<!-- generated:read-before -->
- `docs/api-notes.md`: decoding a new bundle field or changing how the app reacts to one, or changing layouts, Home, tabs, the theme or status pills
- `docs/architecture.md`: changing app state, launch / join / refresh flow, offline storage, the device id or usage counts
- `docs/ci.md`: changing CI, signing, archive or upload
- `docs/files.md`: looking for where something lives, or adding / renaming a Swift file
- `docs/logging.md`: logging, adding a log event, or changing uploads, signposts or MetricKit
- `docs/stack.md`: adding a framework, target, entitlement, build setting or file to the Xcode project
- `docs/storage.md`: adding or changing anything stored on the device
- `docs/store.md`: updating the store listing or screenshots
- `docs/testing.md`: running or adding tests
- `docs/checklists/iphone-duo.md`: testing a layout change on iPhone Duo by hand
- `docs/checklists/links.md`: testing link handling by hand
- `docs/features/app-clip.md`: changing targets, entitlements, Info.plists or anything the App Clip might not support
- `docs/features/assistant.md`: changing the assistant, the chat, its tools or components
- `docs/features/deep-links.md`: changing link handling
- `docs/features/glance.md`: changing glanceables, distances, the compass, walking routes, the map pins or hearts
- `docs/features/iphone-duo.md`: changing anything layout-related, panes, the map arrangement or Duo features
- `docs/features/liquid-glass.md`: changing toolbars, tab bars, floating controls or sheets
- `docs/features/live-activity.md`: changing the Live Activity, its widgets, reminders or onboarding
- `docs/features/my-schedule.md`: changing My schedule, the heart, reminders or how proposals apply
- `docs/features/planner.md`: changing the planner or plan requests
- `docs/features/push.md`: changing push registration or handling
- `docs/features/search-and-ask.md`: changing search, the search sheet or jumps to items
<!-- /generated:read-before -->
