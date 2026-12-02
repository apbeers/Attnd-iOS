---
kind: reference
summary: Index of the iOS docs and how they relate to attnd-web's shared docs.
read-when: adding, moving or splitting a doc, or changing scripts/docs/check.py or scripts/arch/check.py
owns:
  - "scripts/docs/**"
  - "scripts/arch/**"
shared:
  - README.md
  - system/overview.md
---

# Attnd iOS docs

How the iOS app does things. How the platform works as a whole, the API contract and the rules both apps share live
in attnd-web (`../Attnd-Web/docs/system/overview.md`, `../Attnd-Web/API_V2.md`, `../Attnd-Web/docs/shared/`); the
docs here link to them and say what iOS does differently.

The same rules as attnd-web's docs apply (`../Attnd-Web/docs/README.md` → Keeping docs true): front matter with
`owns`, present tense, decisions in [`decisions.md`](decisions.md), checked by `scripts/docs/check.py` (a copy of
attnd-web's; attnd-web's tests fail when the copies differ). `scripts/arch/check.py` is attnd-web's architecture
check engine, also an identical copy; this repo's rules are in `docs/arch.toml` (none yet;
`../Attnd-Web/docs/system/architecture-checks.md`). `docs/files.md` must name every Swift file in `Attnd/`.

## Index

<!-- generated:index -->
### `docs/`

| Doc | What it covers | Read when |
|---|---|---|
| [`api-notes.md`](api-notes.md) | How the app reads the bundle: lenient decoding, coordinates, time zones, place photos, Apple Music, website, preview phones, context, tags, urgent, live updates, offline copy, image cache; how iOS draws server-driven screens, tabs, the theme and status pills. (reference) | decoding a new bundle field or changing how the app reacts to one, or changing layouts, Home, tabs, the theme or status pills |
| [`architecture.md`](architecture.md) | App flow, AppState, offline behaviour, device identity, usage reporting, support info, display config. (reference) | changing app state, launch / join / refresh flow, offline storage, the device id or usage counts |
| [`ci.md`](ci.md) | The ios.yml pipeline, compilation cache, signing, size and App Intents reports, version numbers, the server switch. (reference) | changing CI, signing, archive or upload |
| [`decisions.md`](decisions.md) | Dated owner decisions behind how the iOS app works, one line each, linked to the doc that describes the result. (decision) | you wonder why something is the way it is, or record a new decision |
| [`files.md`](files.md) | What every Swift file in Attnd/ does (a test fails when a file is missing here). (reference) | looking for where something lives, or adding / renaming a Swift file |
| [`logging.md`](logging.md) | The iOS side of unified logging: facade, context, redaction, levels, ring buffer, uploads, debug mode, the viewer, signposts, MetricKit, perf counts. (reference) | logging, adding a log event, or changing uploads, signposts or MetricKit |
| [`stack.md`](stack.md) | Swift 6 / SwiftUI, Apple frameworks only, the Xcode project, configurations, targets, entitlements, the app icon. (reference) | adding a framework, target, entitlement, build setting or file to the Xcode project |
| [`storage.md`](storage.md) | UserDefaults keys, Keychain, files in Application Support and the App Group. (reference) | adding or changing anything stored on the device |
| [`store.md`](store.md) | Store text, the App Clip card, screenshots and the workflows that upload them. (reference) | updating the store listing or screenshots |
| [`testing.md`](testing.md) | Building, unit tests, the assistant eval, the Linux harness, live integration tests. (reference) | running or adding tests |

### `docs/archive/`

| Doc | What it covers | Read when |
|---|---|---|
| [`plan-page.md`](archive/plan-page.md) | The plan page as it was before the Ask Attnd chat replaced it (its code is deleted). (snapshot) | only for history |

### `docs/checklists/`

| Doc | What it covers | Read when |
|---|---|---|
| [`iphone-duo.md`](checklists/iphone-duo.md) | Manual test matrix for iPhone Duo (folded, unfolded, tabletop). (reference) | testing a layout change on iPhone Duo by hand |
| [`links.md`](checklists/links.md) | Manual checks for Universal Links, the App Clip card and /p/ links across app, clip and Android. (reference) | testing link handling by hand |

### `docs/features/`

| Doc | What it covers | Read when |
|---|---|---|
| [`app-clip.md`](features/app-clip.md) | The App Clip is the app: what still differs and why, size. (reference) | changing targets, entitlements, Info.plists or anything the App Clip might not support |
| [`assistant.md`](features/assistant.md) | How iOS implements Ask Attnd: the types and files, the Foundation Models session and tools, the chat view, storage keys, components, tests, and where iOS differs. (reference) | changing the assistant, the chat, its tools or components |
| [`deep-links.md`](features/deep-links.md) | Associated domains, join and shared-plan links, the attnd:// scheme. (reference) | changing link handling |
| [`glance.md`](features/glance.md) | How iOS implements the glance rules: relative times, distances, compass and heading, battery, walking map and routes, map glanceables, peeks, updates badge, hearts. (reference) | changing glanceables, distances, the compass, walking routes, the map pins or hearts |
| [`iphone-duo.md`](features/iphone-duo.md) | Apple's iPhone Duo guidance, how iOS builds the shared two-pane and posture rules (PanePair, reserved regions, columns, tabletop, Undo toast, fold continuity), and the iOS-only Duo screens. (reference) | changing anything layout-related, panes, the map arrangement or Duo features |
| [`liquid-glass.md`](features/liquid-glass.md) | Where glass goes and where it never does, toolbar and tab rules. (reference) | changing toolbars, tab bars, floating controls or sheets |
| [`live-activity.md`](features/live-activity.md) | How iOS implements Follow on Lock Screen (the Live Activity: start, scheduled start, push token, links, views, theme), reminders and the onboarding cards. (reference) | changing the Live Activity, its widgets, reminders or onboarding |
| [`my-schedule.md`](features/my-schedule.md) | How iOS keeps My schedule: types, storage, migration, the heart, the Schedule tab and Home sections, reminders, proposals and Undo. (reference) | changing My schedule, the heart, reminders or how proposals apply |
| [`planner.md`](features/planner.md) | How iOS implements the planner: preferences from Foundation Models, plan requests, similarity, scheduling, proposals, shared plan links. (reference) | changing the planner or plan requests |
| [`push.md`](features/push.md) | APNs registration, alert and silent pushes, urgent, the App Clip topic. (reference) | changing push registration or handling |
| [`search-and-ask.md`](features/search-and-ask.md) | The search sheet, who gets Ask Attnd, jumps to items, no AI in the search sheet. (reference) | changing search, the search sheet or jumps to items |
<!-- /generated:index -->
