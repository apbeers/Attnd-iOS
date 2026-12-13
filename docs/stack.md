---
kind: reference
summary: Swift 6 / SwiftUI, Apple frameworks only, the Xcode project, configurations, targets, entitlements, the app icon.
read-when: adding a framework, target, entitlement, build setting or file to the Xcode project
owns:
  - "Attnd.xcodeproj/**"
  - "Config/**"
  - "Attnd/Info.plist"
  - "Attnd/Attnd.entitlements"
  - "Attnd/Assets.xcassets/**"
  - "Attnd/PrivacyInfo.xcprivacy"
  - "VERSION"
  - ".gitignore"
shared:
  - system/overview.md
---
# iOS stack and project

## Dependency Policy

**Apple frameworks only; no third-party packages.** No SPM, CocoaPods or Carthage dependencies, no Firebase. Push uses APNs directly via `UIApplication` / `UserNotifications`.

The Xcode version and GitHub Actions are upgraded by attnd-web's weekly maintenance run (`docs/ops/weekly-maintenance.md`); there is no .github/dependabot.yml (no Dependabot version updates). Dependabot security alerts still apply.

## Tech Stack

- **Swift 6 / SwiftUI** — iOS 26+, Swift 6 language mode, `@Observable` + `@MainActor` state
- **URLSession** — networking
- **Apple App Attest** — device attestation for API authentication in production
- **APNs** (`UserNotifications`) — organizer notifications and silent `content_updated` pushes
- **DataScannerViewController** (VisionKit) — QR code scanning
- **MapKit** — map view
- **Foundation Models** — the event assistant on the plan page (one session per conversation with tool calling: reads, My schedule writes and `show`), the planner's preference extraction (structured output) and the plan page's day summaries, with Apple Intelligence's on-device model (the plan page, planner and assistant exist only when the model is available)
- **ActivityKit + WidgetKit** (`AttndWidgets` extension in the app, `AttndClipWidgets` in the App Clip, the same sources) — "Follow on Lock Screen" Live Activity, Dynamic Island, Apple Watch Smart Stack
- **Core Image** — QR codes for shared plan links (`ShareCard`)
- **UserNotifications** (local) — reminders before liked / planned items and the "tap to follow" notification. No BackgroundTasks and no `CLMonitor` (background app refresh and "Tell me when I arrive" were removed: App Clips can't run background tasks, and the app and the clip are the same)
- **os (`Logger`, `OSSignposter`) + Network (`NWPathMonitor`)** — structured logging, signposts; **MetricKit** — crash/hang reports. See Logging & diagnostics
- **Xcode project**: `Attnd.xcodeproj` in Xcode 27.2's JSON format (`project.xcproj`, converted with `xcodebuild -convert-project "Xcode Project"` on Xcode 27.2; JSON with trailing commas — edit carefully or in Xcode; `-convert-project pbxproj` converts back). **Xcode 27.2** (build 27B52) is required: the JSON project format needs 27.2 and the iPhone Duo APIs need 27.1. CI pins it with `XCODE_VERSION` (repo variable, default `27.2`) on the `xcode-27` runner; bump it when a newer release lands on the image. Xcode Cloud is not used (it would number builds independently and collide with CI's).
- **Build configurations**: `Debug` (local), `Dev` (a copy of Debug **optimised for size like Release** (`-Osize`, C `-Os`, testability off; the App Clip carries the whole app and must stay under Apple's 15 MB limit in TestFlight builds too — the unoptimised clip was ~20 MB of code), with the `DEBUG` + `DEV` Swift conditions and `DEBUG=1 DEV=1` preprocessor macros, assertions on, `dwarf-with-dsym` (crash reports symbolicate), `ENABLE_DEBUG_DYLIB = NO` and product validation; `Config/Dev.xcconfig` includes `Debug.xcconfig`; for all targets, the tests inherit it; `Debug` stays `-Onone` for local debugging; the Dev archive is therefore about the Release size), `Release` (**`-Osize`**: the App Store build is the one that must stay small). CI archives **Dev for `develop`** (TestFlight builds with debug flags, continuous log upload) and **Release for `main`**; both are distribution-signed by the export.
- **Targets**: `Attnd` (iPhone only, including iPhone Duo; all orientations; no iPad), `AttndAppClip` (`com.arcu.Attnd.clip`), `AttndWidgets` (widget extension `com.arcu.Attnd.widgets`, embedded in `Attnd` by the "Embed Foundation Extensions" copy phase, `bundle-base-path: plugins-directory`), `AttndClipWidgets` (widget extension `com.arcu.Attnd.clip.widgets`, embedded in `AttndAppClip` the same way: an App Clip may only embed extensions whose bundle id starts with its own, so it can't share `AttndWidgets`), `AttndTests`. Both widget extensions are the Live Activity only (the "Now & Next" Home Screen widget was removed), compile the same sources (the `AttndWidgets/` folder plus `LiveActivityModel.swift` / `LiveActivityIntents.swift`), use `Config/*.xcconfig` and have their own empty entitlements (`AttndWidgets/AttndWidgets.entitlements`, `AttndWidgets/AttndClipWidgets.entitlements`, both excluded from the synchronized folder's membership) so they don't inherit the app's
- **Entitlements**: no WeatherKit (removed with the weather: WeatherKit isn't offered for App Clip App IDs) the **App Group `group.com.arcu.Attnd`** again (in `Attnd.entitlements` and `AttndAppClip.entitlements` only, not the widget extensions: the App Clip → full app handover, `AppHandover.swift`; the owner enabled it on both App IDs and regenerated the app, clip and widgets profiles). The app and the clip both have `aps-environment`, associated domains (`applinks:` / `appclips:`) and App Attest; the app also Time Sensitive Notifications. CI signs manually (see CI/CD → Signing); automatic signing with the API key had failed on the App Group.
- **Build settings note**: the `Attnd` and `AttndAppClip` targets and both widget extensions run Xcode's App Intents metadata step (the Live Activity buttons are `LiveActivityIntent`s; don't skip it there). `LM_SKIP_METADATA_EXTRACTION = YES` is set only on `AttndTests`. **The app and the App Clip are identical** ("nothing in one that isn't in the other"): they compile the same source files (keep `project.xcproj` membership identical for `Attnd/compile-sources` and `AttndAppClip/compile-sources`), the clip defines no `APP_CLIP` condition and there is no `#if APP_CLIP` in the code; what still differs is listed under App Clip. CI prints a deduplicated warnings summary (`scripts/ci/warnings.py`) after every xcodebuild; keep it at zero.

## Privacy manifest

`Attnd/PrivacyInfo.xcprivacy` is one file in both the app's and the App Clip's resources (`Attnd/resources`,
`AttndAppClip/resources`); `AttndWidgets/PrivacyInfo.xcprivacy` reaches both widget extensions through the
synchronized folder. No tracking, no tracking domains. Required-reason APIs: **UserDefaults** `CA92.1` (the app's
own defaults) and `1C8F.1` (the App Group `group.com.arcu.Attnd`, the clip → app handover); **file timestamps**
`C617.1` (`contentModificationDate` of the app's own files: `ImageStore`'s cache pruning, `MetricKitReporter`'s
queued reports); **system boot time** `35F9.1` (`ProcessInfo.systemUptime` in `FoldableLayout`'s `RegionUpdateGate`,
elapsed time between layout updates). No disk-space or keyboard APIs. Collected, none linked to identity or used
for tracking: crash data, performance data, other diagnostic data (MetricKit reports, perf counts and error logs,
`docs/logging.md`; app functionality), product interaction (`usage/` counts; analytics), device ID (the app's own
random device id, for join and push; app functionality) and coarse location (nearby search, rounded to about 1 km
before it is sent; app functionality). The widget extensions declare nothing (they read only the activity's state
and send nothing). A new required-reason API or a new upload updates the manifest, `docs/logging.md` → App Privacy
and App Store Connect's App Privacy answers together.

## App icon

The app icon is a classic `AppIcon.appiconset` in each target's asset catalog (`Attnd/Assets.xcassets`, `AttndAppClip/Assets.xcassets`, the same PNGs; `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`). Icon Composer (`AppIcon.icon`) was tried and dropped: it made `Assets.car` ~5 MB per bundle (app and App Clip each), versus a few hundred KB.

## API Key Configuration

`ATTND_API_KEY` (static key for simulators / CI) reaches `Info.plist` as `$(ATTND_API_KEY)` from `Config/Debug.xcconfig` / `Release.xcconfig`, which define it empty and `#include? "Secrets.xcconfig"`. Copy `Config/Secrets.xcconfig.example` to `Config/Secrets.xcconfig` (gitignored) and add your key, or pass `ATTND_API_KEY=…` to `xcodebuild`. **Never commit a key.** Production builds use App Attest.
