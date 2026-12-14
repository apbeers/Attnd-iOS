---
kind: reference
summary: How iOS keeps My schedule: types, storage, migration, the heart, the Schedule tab and Home sections, reminders, proposals and Undo.
read-when: changing My schedule, the heart, reminders or how proposals apply
owns:
  - "Attnd/MySchedule.swift"
  - "Attnd/PlanStore.swift"
  - "AttndTests/MyScheduleTests.swift"
shared:
  - shared/my-schedule.md
---
# My schedule (iOS)

The rules: [`../Attnd-Web/docs/shared/my-schedule.md`](../../../Attnd-Web/docs/shared/my-schedule.md). This doc says
how iOS implements them. Every phone, with or without Apple Intelligence; never in screenshot mode (nothing is stored
there, so no section, chip or hint appears).

## Types and storage

- **`MySchedule.swift`** (pure, `MyScheduleTests`; Foundation only, so it runs in the Linux harness too):
  `ScheduleEntry` (`ScheduleEntryKind`, `ScheduleEntrySource.of`, `cleanReason`, a `Codable` with `lenient` keys and
  a lossy entry list), `MySchedule` (`add` / `remove` / `move` / `setReminder` / `nearestReminder`,
  `organizerChanges` / `keepChange` / `fillFingerprints`, `rows` / `sectionRows` / `upNext` / `rows(on:)` / `clashes`
  / `span` / `suggestedTimes` / `date`, `migrate` / `absorb(legacy:)`, `mealsCovered` / `isFood` / `mealKind`,
  `proposal(for:explicit:)`, `apply(_:source:)`, `dayPlan` (its `constraints.mealsDone` include `mealsCovered`), the
  static `placeIds` for the chip), `PlanEdit.keepingScheduleMeals` (called by `PlanEditor.preview`: an edit of the day
  view keeps its timed food places), `MyScheduleRow`,
  `MyScheduleChange` (its `metric` is a `UsageMetric`), `ScheduleProposal` (`pillText`, `title`), `ScheduleHistory`,
  `SchedulePreferences` (`planPreferences`, `constraints`), and `Planner.propose`. `MyScheduleTitle` holds "My
  Schedule" and the reminder words shared with the UI.
- **Storage**: My schedule is `EventPersonalState.mySchedule` (with `plannerPreferences` and `checkedOff`) in the
  per-event JSON at `pref.event.<id>`, written ~0.6 s after the last change (`AppState.savePersonalState`, flushed at
  once before another event loads, on background and before the App Clip's handover).
  `EventPersonalState.updateSchedule` runs every change and mirrors the entries into `heartedScheduleItems` /
  `heartedLocations`. The Undo history is `schedule-history-<id>.json` in the App Group (`AssistantFiles`), kept by
  `PlanStore`.
- **`PlanStore`** holds the derived day view (`plan`, set by `AppState.refreshDerivedPlan` after every change, bundle
  and load), `isPlanning` / `error`, the Undo history (`push` / `pop`), the assistant's conversation file and received
  shared plans (`pref.sharedPlans.<id>`). Its `PlanStore.swift` extension on `AppState` has `makePlan` (the on-device
  model reads the request, merged with the plain-rule reading, then `Planner.propose`; `perf_planner_ms` times the
  planner only), `applyPlan` (`proposal(for:explicit:)` → `applyScheduleProposal`; `records` keeps the plan's
  preferences), `showMyPlan` (Ask Attnd, or the Schedule tab without the model) and `useExample`.

## Changes (AppState)

`addToSchedule(target, at:, minutes:, source:, reason:)`, `addToScheduleWithUndo` (the heart; toast via `showUndo`),
`removeFromSchedule`, `moveEntry`, `setReminder`, `setCheckedOff`, `setPlannerPreferences`, `keepOrganizerChange`,
`applyScheduleProposal` and `undoScheduleChange`; each pushes the previous schedule onto `PlanStore` when the rules
say so, then `scheduleDidChange` saves, counts API-009 (`track`), refreshes the day view and calls
`liveFollowNeedsUpdate` (Live Activity, reminders, widgets). `plannedItemIds` and `myScheduleLocationIds` (the My
Schedule chip on Places and Map, `MySchedule.placeIds`) are what other screens read.

**Migration** (`migrateScheduleIfNeeded`, at every event load): `EventPersonalState.migrateSchedule` (likes, only
while `mySchedule` is nil), then `PlanStore.takeLegacyPlan` (read by `PlanStore.load` from `pref.plan.<id>`, else the
newest of `pref.planHistory.<id>` / `plan-history-<id>.json`) → `EventPersonalState.absorbLegacy`; fingerprints from
the current bundle when there is one; saved and flushed at once, then `PlanStore.deleteLegacy`. Logged as `ui.action`
`schedule_migrate`.

## UI

- **The heart**: `HeartButton` in `GlanceViews.swift` (icon `heart` / `heart.fill` in the tint, 32 pt minimum;
  `titled` for detail toolbars through `HeartToolbarItem`, pinned trailing), `.sensoryFeedback(.selection)`; the toast
  is `UndoToastOverlay` over the tabs, in the touched pane on an unfolded iPhone Duo (`lastTouchX`). The filled heart
  is a `Menu` of `ScheduleEntryMenuItems` (clock, a `Picker` for Remind Me with `bell` / `bell.slash`,
  `minus.circle` destructive Remove: `removeFromScheduleWithUndo` in `PlanStore.swift`, toast "X removed from My
  Schedule", `MyScheduleTitle.removed`). "When?" is `scheduleTimeDialog` (a `confirmationDialog`; the walk from
  `WalkTime` within walking range). Words in `MyScheduleText` (same file). No `plus` / checkmark "added" icons remain.
- **Schedule tab** (`ScheduleView.swift`): `MyScheduleSection` (ended rows at 0.5 opacity; `OrganizerChangeRow` with
  `exclamationmark.circle.fill` in orange; Find Another calls `assistant.proposeSwap(itemId)`), shown when
  `scheduleTabLayout?.showsMySchedule` (default on), not in the map's linked pane, not while searching or filtering by
  place; while My schedule is entirely empty (no items, no saved places) one row with the same heart hint takes its
  place (API-038); then the organizer's featured items (API-027), then the schedule.
- **Share**: the section header's Share button (`qrcode`) opens "Share My Schedule": `ShareCard` with
  `assistant.shareLink("schedule")` (title "My schedule at <event>", subtitle "N items, read-only. Friends can use it
  or merge it with theirs."), logged by `assistant.logShare`.
- **Home** (`MyScheduleUpNext` in `ScreenLayoutViews.swift`, a `CarouselRow` of `ItemCard` / `PlaceCard`; empty
  state `MyScheduleHeartHint`: an outline `heart` in the accent colour and "Tap the heart on any item or place to add
  it to your schedule.", API-038, also in the chat's Your Day): the saved places row opens `HeartedListRoute(savedPlacesOnly: true)`; an item or
  place dragged onto it from the other pane of an unfolded Duo is added with Undo. The Home header is plain text, no
  card (event name + "Sat Nov 21 · Panther Island, Fort Worth", `HomeHeaderText`; the code stays in Options); the
  urgent card is compact (title + time, one line of body) and swipes away sideways (`dismissUrgentWithUndo`: the
  per-event dismissed urgent ids, Undo toast; it stays in Updates). The built-in Home has no `now_next` (still in the
  catalogue for organizers).
- **No "Ask About This"** (place / item details, the updates context menu): the `ask_about` layout section stays in the
  catalogue so older layouts validate, and draws nothing.
- **Reminders**: `ReminderPlanner.reminders(leadMinutes:places:)` in `LiveFollowLogic.swift`, posted by
  `LiveFollowController` as local notifications (id `attnd.reminder.<event>.<item>` / `…p<place>`, `attnd_location`
  in userInfo opens the place); the cap of 40 leaves room under iOS's 64 pending notifications.
- The Live Activity follows My schedule (no plan source); its `attnd-live://…/plan` link opens Ask Attnd.

## Tests

`MyScheduleTests` (the shared cases, on `PlannerFixture` / `AssistantFixture`), `PlanProposalTests` (proposal
cards, marks, apply as My schedule edits), `LiveFollowTests` (reminders in the follow).

## Differences from the shared rules

- None: iOS is the reference for these rules. Android's one difference (the heart in screenshot mode) is in its
  doc.
