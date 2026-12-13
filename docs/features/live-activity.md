---
kind: reference
summary: How iOS implements Follow on Lock Screen (the Live Activity: start, scheduled start, push token, links, views, theme), reminders and the onboarding cards.
read-when: changing the Live Activity, its widgets, reminders or onboarding
owns:
  - "Attnd/LiveActivity*.swift"
  - "Attnd/LiveFollow*.swift"
  - "Attnd/OnboardingView.swift"
  - "AttndWidgets/**"
  - "AttndTests/LiveFollowTests.swift"
  - "tools/simulator/**"
shared:
  - shared/live-follow.md
  - shared/planner.md
  - shared/my-schedule.md
---
# Follow on Lock Screen, reminders, onboarding (iOS)

The rules: [`../Attnd-Web/docs/shared/live-follow.md`](../../../Attnd-Web/docs/shared/live-follow.md) (what it follows,
content, start, links, urgent, reminders) and, for onboarding,
[`../Attnd-Web/docs/shared/planner.md`](../../../Attnd-Web/docs/shared/planner.md) §7. This doc says how iOS implements
them. The app and the App Clip (the clip through its own `AttndClipWidgets` extension); never in screenshot mode, except
the App Store screenshot's activity (below).

## Files and types

- `LiveFollowLogic.swift` (pure; tests `LiveFollowTests`): `LiveActivityPlanner` (`followDay`, `inputs`, `decision`,
  `content`, `decorate`, `staleDate`, `urgent`, `emptyHint`), `LiveThemeMapping`, `ReminderPlanner`, `FollowPromptText`.
  `FollowDay` (`dayStart`, `followsHearts`, `items`, `gatesOpen`, `startAt`, `endAt`, `places`, `eventItems`),
  `FollowPlace` (My schedule's timed places).
- `LiveFollowController.swift`: the runtime (starts, updates, ends, push tokens, reminders, the "tap to follow"
  notification, notification taps). The planning walks the whole schedule, so it runs off the main actor on a copy
  (`LiveFollowInputs.compute`).
- `LiveActivity*.swift`: `EventActivityAttributes` (`eventId`, `eventName`, `accentHex`, `timeZoneIdentifier`,
  `dayStart`, `theme`) and its `ContentState` (`current`, `next`, `after` slots, `walk_minutes_to_next`, `urgent`,
  `opens_at`, `follows_hearts`, `follows_plan`, `day_complete`, `completed_count`, `now_source`, `next_source`,
  `free_until`, `next_point`, `next_distance`, `next_direction_label`, `hint`, `buttons`, `stale_text`, `leave_by`,
  `late_state`; every field optional, so the server's urgent-only push decodes).
- `AttndWidgets/EventLiveActivity.swift`: the widget configuration and the previews (every state). The views are
  `LiveActivityViews.swift` (app, App Clip and both extensions), over `LiveActivityViewContext` (attributes, state,
  stale), which the widget builds from ActivityKit's `ActivityViewContext`, so the app can draw the Lock Screen view too.
- **Store screenshot** (`ScreenshotMode` `live-activity` / `live-activity-preview`, [`docs/store.md`](../store.md)):
  `LiveFollowController.screenshotContent` computes today's content with the planner from the screenshot's in-memory
  My schedule (followed now, no urgent block, no theme); `startForScreenshot` starts it for real (no push token, no
  reminders, nothing stored), `LiveActivityScreenshotView` draws its Lock Screen view on a Lock Screen–style background.

## How iOS does it

- **One activity per event day** (`EventActivityAttributes.dayStart`); ActivityKit's 8 h limit makes it restart each
  day. It follows My schedule, else the day; there is no plan-first list (`follows_plan` stays decodable for an
  activity an older build started).
- **Running late** (`LiveActivityPlanner.decorate`, like Android's `LiveFollow.decorate`): while following My
  schedule, `LiveAssist.runningLate` over My schedule's day view (`PlanStore.plan`) with the user's last position;
  when its item is Next, `leave_by`, `late_state` and the walk minutes ("Leave now" / "Running late").
- **Setting**: `EventPersonalState.followOnLockScreen` (nil = on, `AppState.followsOnLockScreen`). Options: "Follow on
  Lock Screen" and **Start Now** (a forced start, shown only while the followed day is today: `canFollowNow`), with
  "Starts by itself" and the time while it is scheduled (`nextStart`; a scheduled activity doesn't count as following). "Tell Me When I Arrive" (the `CLMonitor` venue circle) is gone; old
  `notifyOnArrival` / `arrivalPromptDay` values are ignored and `pref.venueMonitorKey` is deleted at launch.
- **Start**: while the app is in the foreground (scene activation, any change) it starts at once from `startAt` (3 h
  before the first followed item or the gates), never earlier. Before `startAt`, from the foreground, it is **scheduled** with
  iOS 26's `Activity.request(…, style:, alertConfiguration:, start:)` (the system starts it at that time even in the
  background, with an alert; only ≤ 36 h ahead; the time is remembered in `pref.liveActivity.scheduledStarts`, so a
  changed time replaces the pending one). iOS 26/27 allow no other background start except a `LiveActivityIntent` or
  push-to-start, so when scheduling isn't possible (app in the background, or ActivityKit refused) a local
  notification at that time says "Prairie Lights in 3 h · tap to follow on your Lock Screen" (`FollowPromptText`;
  "Gates open in 3 h" when the gates come first; category `attnd.follow`, id `attnd.follow.<event>`); tapping it opens
  the app at the item and starts the activity (`forcedDay` skips the 3 h lead for today, never a day ahead).
- **Updates**: `Activity.update` with `staleDate` and `relevanceScore` (100 with an urgent block, else 50); a new
  urgent block in a local update alerts (lights the screen). No background app refresh (App Clips can't run
  background tasks); between foreground visits the activity's own timers tick and silent pushes refresh it.
- **Push token (API-011)**: activities start with `pushType: .token` (falling back to none); each token from
  `pushTokenUpdates` (hex) goes to `POST devices/` as `live_activity_token`, `null` when that activity ends or
  following is turned off (`AppState.setLiveActivityToken`, retried with the next `syncDevice`). The server's push
  replaces the content state with `{"urgent": {...}}` only; the app's next update refills the rest and keeps `urgent`
  (`LiveActivityPlanner.urgent`). The **Time Sensitive Notifications** entitlement
  (`com.apple.developer.usernotifications.time-sensitive`) is in `Attnd.entitlements` only (not the clip's: unverified
  that App Clip App IDs offer it; without it the clip's alerts arrive as active); the urgent alert push uses
  `interruption-level: time-sensitive`.
- **Links**: scheme `attnd-live` (`CFBundleURLTypes`), routed by `AttndApp.onOpenURL` (`AppState.handleOpenURL`) →
  `AppState.openLiveActivityLink`; a timed place opens `place/<id>`; `attnd-live://event/<id>/plan` opens Ask Attnd
  (the Schedule tab without the model). Buttons are `LiveActivityIntent`s, on the Lock Screen and the expanded Dynamic
  Island only (compact / minimal are tap-to-open): Skip and Map (per `buttons`), Dismiss (urgent). Map only when the
  place it opens (Next's, else Now's) has a valid coordinate and the Map tab is shown (API-034, as Android:
  `LiveActivityPlanner.decorate(mapPlaces:)` drops `map` from `buttons`). Skips are stored in
  `EventPersonalState.skippedItems`.
- **Views** (every presentation shows Now and Next):
  - **Lock Screen** (Apple's limit 84–160 pt tall, 14 pt margins: content ≤ 126 pt): one header row with the event name
    and "Free until 2:00" / "Gates open 10:00" / the stale note (`stale_text`, else "Open Attnd to update"; never
    Next's name again), or the compact urgent block; Now ("At the event") + progress on a soft card; Next with time ·
    place and the countdown; one row with "Then: X" and the small Skip / Map buttons; `ViewThatFits` drops the Then
    text, Now's place, the Now row, then the urgent body and Next's detail line at larger Dynamic Type, never Next or
    the buttons. StandBy uses it too. End of day: "That's a wrap for today".
  - **Dynamic Island**: compact leading = Now's name (short), trailing = Next's countdown; where
    `isDynamicIslandLimitedInWidth` (iPhone Duo's vertical island on the outer right edge, behind `IOS27_SDK`) a
    progress ring and Next's clock time (`ActivityStyle.shortClock`, unpadded by `ClockText`: "4:30", never iOS
    26.0's "04:30" in 12-hour locales); the trailing region is never empty. Minimal: progress ring or icon. Expanded:
    Now on top, Next with countdown, Then, the buttons; or the urgent block.
  - **Apple Watch Smart Stack and CarPlay**: `.supplementalActivityFamilies([.small])`, two lines (Now / Next); never an
    empty first line (the event's name), the countdown shrinks to fit, the hint while nothing is next.
  - Countdowns and progress are `Text(timerInterval:)` / `ProgressView(timerInterval:)`; more than an hour out they
    read "2 hr, 5 min" / "2 days" (`Text(_, style: .relative)`), the last hour ticks.
  - **Theme** (API-023, `attributes.theme`, `LiveThemeMapping`): primary for progress, buttons and the island's keyline,
    secondary for the Now card's soft background, tertiary for "Now" and the countdown, light / dark per appearance
    (the island always dark); without a theme (or with the organizer's apps switch off: the server sends none) the
    event's accent. Attributes are fixed per activity, so a changed theme or accent ends the activity and starts a new
    one (foreground only).
  - The views still draw "↗ 0.4 mi · 8 min walk" (VoiceOver "Northeast, 0.4 miles") when older content carries
    `next_point` / `next_distance`; current content never does.
- **Reminders** (`ReminderPlanner`, scheduled as `UNNotificationRequest`s): category `attnd.reminder`,
  `interruptionLevel = .timeSensitive`, only while the event's reminders are on (`AppState.remindersOn`:
  `EventPersonalState.reminders`, nil = Follow on Lock Screen; set by the assistant's `reminders(on)` and its setting
  card, `AppState.setReminders`, which asks for the permission) and the permission allows alerts, never for an archived
  event; items skipped in the activity get none. Each is a `UNNotificationRequest` at its time, so one whose time has
  passed is never scheduled. Local notifications carry `attnd_local` / `attnd_event` /
  `attnd_item` (never `type`), so `PushPayload` ignores them; `AppDelegate` sends their taps to
  `LiveFollowController.handleNotificationTap`. At most 40 because iOS keeps at most 64 pending local notifications per
  app.
- **Onboarding** (`OnboardingView`, `EventSheet.tour`): after the first join on the device (`pref.onboardingSeen`;
  `AppState.pendingTour` → ContentView presents it), reopened from Options → Tour. The plan card needs
  `AppState.modelReady` (Apple Intelligence's on-device model) and `PlanRequest.examples`; the organizer's cards come
  from `OnboardingLayout`. A plan chip makes the plan and opens the plan page (`AppState.useExample`); the question
  opens it and asks as a model turn (`assistant.submit(_, forced: .ask)`).
- **App Clip**: the same Live Activity, reminders, "tap to follow" notification and push token as the app
  (`AttndClipWidgets` draws it; App Clips may offer Live Activities only through a widget extension of their own).
  ActivityKit may refuse a scheduled start in a clip; the code falls back to the "tap to follow" notification. When the
  full app takes over (`AppHandover.clipSuperseded`) the clip ends its activities and reminders.

## Differences from the shared rules

None in behaviour. Platform mechanics: the Live Activity (scheduled start, "tap to follow" notification, Start Now,
the stale note, a dismissed activity coming back on the next foreground visit) versus Android's Live Update are in
Android's planner-and-live-update doc → Differences.

The customer journey's probe reads the running activity (`LiveFollowController.journeySummary`: now, next, urgent, push token; Debug journey launches only, [testing](../testing.md) → Customer journey).
