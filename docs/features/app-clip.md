---
kind: reference
summary: The App Clip is the app: what still differs and why, size.
read-when: changing targets, entitlements, Info.plists or anything the App Clip might not support
owns:
  - "AttndAppClip/**"
  - "Attnd/AppHandover.swift"
---
# App Clip

## App Clip

**The App Clip is the app** (people will mostly scan the code at the event, use Attnd for a few hours or days and never look at it again, so the clip gets everything; "the App Clip and the main app should be identical"). `AttndAppClip` compiles exactly the same `Attnd/` sources as `Attnd`, including the entry point (`AttndApp.swift` + `AppDelegate.swift`; AttndAppClipApp.swift is gone), the plan page / planner / assistant / Foundation Models, push, the Live Activity and reminders, MetricKit and the logging files. There is no `APP_CLIP` compilation condition and no `#if APP_CLIP`. **Every new `.swift` file in `Attnd/` goes into both `Attnd/compile-sources` and `AttndAppClip/compile-sources`** in `project.xcproj` (the `Attnd` group and its `Components` subgroup are plain groups, not synchronized). `AttndAppClip/` holds only the clip's `Info.plist` (ephemeral notifications, `remote-notification`, `NSSupportsLiveActivities`, the `attnd-live` URL scheme, the same camera / location texts), `AttndAppClip.entitlements` (`appclips:attnd.app`, App Attest, parent app, `aps-environment`) and its asset catalog.

What still differs (and why):
- **Bundles**: the clip embeds `AttndClipWidgets` (`com.arcu.Attnd.clip.widgets`) instead of `AttndWidgets` (an App Clip can only embed extensions prefixed by its own bundle id); same sources. App Store Connect requires an App Clip's extension to carry `com.apple.developer.on-demand-install-capable` (only that key, in `AttndClipWidgets.entitlements`), so its App ID has the On Demand Install Capable capability ticked (no Configure option for an extension).
- **Info.plist**: the clip has no `UIBackgroundModes` (App Clips may not declare any): no silent pushes, the 60 s poll (see Push Notifications).
- **Entitlements**: Time Sensitive Notifications is only in the app's (unverified for App Clip App IDs; the clip's urgent alerts and reminders arrive as active). `applinks:` (app) vs `appclips:` (clip).
- **Asset catalogs**: each target has its own (`Attnd/Assets.xcassets`, `AttndAppClip/Assets.xcassets`), with the same accent colour and the same classic `AppIcon.appiconset` PNGs (see App icon).
- **Runtime only**: `SupportInfo` / `LogEnvironment` report "App Clip" (from the bundle id); the system may purge the clip's storage (saved bundle, plan, likes); App Clip limits Apple enforces (size, background execution) apply only to the clip.
- **Unverified on a device**: the `attnd-live` URL scheme in a clip (Live Activity taps), silent push wakes, scheduled Live Activity starts, MetricKit delivery and Foundation Models availability in an App Clip. The code paths are the app's and fail quietly (a tap just opens the clip; the 60 s poll (no silent pushes in a clip); the "tap to follow" notification; no reports; the search sheet without the model).
- **Invocation**: the join QR (`https://attnd.app/join/<CODE>/`) opens the clip through the default App Clip experience (the App Store version's card) and the advanced experience for `https://attnd.app/join/` (prefix match covers every code; `store-app-clip-experience.yml`, see Store listing in `docs/store.md`). Both need the clip's `appclips:attnd.app` AASA entry on the server. A phone that already opened a code in Safari may keep doing so until Safari's data for attnd.app is cleared.
- **Size**: Apple's limit for clips opened from QR codes and NFC is 15 MB uncompressed (`-Osize` Release builds). Before the planner and assistant moved in the clip was 2.3 MB download / 4.8 MB install; it now carries nearly the whole app (the app's code was 4.0 MB with `-Osize`), so expect roughly the app's size (~5 MB install) plus the small widget extension. Dev (TestFlight) builds are `-Osize` too, so their size report is representative (only local Debug builds are `-Onone`; the unoptimised app was 24.7 MB install): watch the size report for the clip.
