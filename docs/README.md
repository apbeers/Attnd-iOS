---
kind: reference
summary: Index of the iOS docs and how they relate to attnd-web's shared docs.
read-when: adding, moving or splitting a doc, or changing scripts/docs/check.py
owns:
  - "scripts/docs/**"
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
attnd-web's; attnd-web's tests fail when the copies differ). `docs/files.md` must name every Swift file in `Attnd/`.

## Index

<!-- generated:index -->
### `docs/`

| Doc | What it covers | Read when |
|---|---|---|
| [`api-notes.md`](api-notes.md) | How the app reads the bundle: lenient decoding, coordinates, time zones, badges, place photos, Apple Music, website, layouts, preview phones, context, tags, urgent, theme, live updates, offline copy, image cache. (reference) | decoding a new bundle field or changing how the app reacts to one |
| [`architecture.md`](architecture.md) | App flow, AppState, offline behaviour, device identity, usage reporting, support info, display config. (reference) | changing app state, launch / join / refresh flow, offline storage, the device id or usage counts |
| [`ci.md`](ci.md) | The ios.yml pipeline, compilation cache, signing, size and App Intents reports, version numbers, the server switch. (reference) | changing CI, signing, archive or upload |
| [`decisions.md`](decisions.md) | Dated owner decisions behind how the iOS app works, one line each, linked to the doc that describes the result. (decision) | you wonder why something is the way it is, or record a new decision |
| [`files.md`](files.md) | What every Swift file in Attnd/ does (a test fails when a file is missing here). (reference) | looking for where something lives, or adding / renaming a Swift file |
| [`logging.md`](logging.md) | The iOS side of unified logging: facade, context, redaction, levels, uploads, signposts, MetricKit, perf counts. (reference) | logging, adding a log event, or changing uploads, signposts or MetricKit |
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
| [`assistant.md`](features/assistant.md) | Memory, router grammar, the Foundation Models path and tools, the chat, sequences, components, scrolling; the one component catalogue. (reference) | changing the assistant, the chat, its tools or components |
| [`deep-links.md`](features/deep-links.md) | Associated domains, join and shared-plan links, the attnd:// scheme. (reference) | changing link handling |
| [`glance.md`](features/glance.md) | Relative times, distances, compass, battery rules, walking map and routes, map glanceables, peeks, updates badge, hearts. (reference) | changing glanceables, distances, the compass, walking routes, the map pins or hearts |
| [`iphone-duo.md`](features/iphone-duo.md) | Apple guidance, PanePair, reserved regions, tabletop, fold continuity, the premium Duo screens. (reference) | changing anything layout-related, panes, the map arrangement or Duo features |
| [`liquid-glass.md`](features/liquid-glass.md) | Where glass goes and where it never does, toolbar and tab rules. (reference) | changing toolbars, tab bars, floating controls or sheets |
| [`live-activity.md`](features/live-activity.md) | The Live Activity: what it follows, content, start, running late, updates, links and buttons, urgent, views; reminders; onboarding. (reference) | changing the Live Activity, its widgets, reminders or onboarding |
| [`my-schedule.md`](features/my-schedule.md) | The one list: entries, migration, the heart, the Schedule tab and Home sections, reminders, proposals and Undo. (reference) | changing My schedule, the heart, reminders or how proposals apply |
| [`planner.md`](features/planner.md) | The planner port: preferences, similarity, scheduling, proposals, shared plan links. (reference) | changing the planner or plan requests |
| [`push.md`](features/push.md) | APNs registration, alert and silent pushes, urgent, the App Clip topic. (reference) | changing push registration or handling |
| [`search-and-ask.md`](features/search-and-ask.md) | The search sheet, who gets Ask Attnd, jumps to items, no AI in the search sheet. (reference) | changing search, the search sheet or jumps to items |
<!-- /generated:index -->
