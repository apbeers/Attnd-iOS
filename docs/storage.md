---
kind: reference
summary: UserDefaults keys, Keychain, files in Application Support and the App Group.
read-when: adding or changing anything stored on the device
owns:
  - "Attnd/AppState.swift"
  - "Attnd/PlanStore.swift"
  - "Attnd/KeychainHelper.swift"
---
# What the app stores on the phone

## Persistent Preferences (UserDefaults)

| Key | Description |
|-----|-------------|
| `pref.savedEventCode` | Last joined event code; used for silent rejoin on launch |
| `pref.showUserLocation` | Map blue-dot toggle |
| `pref.notificationsEnabled` | Push opt-in; changes are sent with `POST devices/` |
| `pref.pushToken` | Last APNs token (hex) |
| `pref.event.<id>` | Per event: My schedule (`mySchedule`: entries with times, reminders, fingerprints, source, reason), the planner's preferences (`plannerPreferences`), check-offs (`checkedOff`) and the hearts that mirror it, when Updates was last seen, the dismissed update banner, dismissed urgent announcements, Follow on Lock Screen, reminders on / off (`reminders`, nil = as Follow on Lock Screen), skipped Live Activity items (`EventPersonalState` JSON; older builds' `notifyOnArrival` / `arrivalPromptDay` are ignored) |
| `pref.onboardingSeen` | The onboarding cards were shown (or skipped) once |
| `pref.plan.<id>` | Older builds: the planner's stored plan; absorbed into My schedule once (one list §6) and deleted |
| `pref.previewEventId` | API-026: the event this device is the organizer's preview phone for (the `changes/` long-poll) |
| `pref.pendingLeaves` | Event ids whose `POST leave/` hasn't reached the server yet (left offline); retried at launch and after a successful refresh |
| `pref.assistantTranscript.<id>` | Older builds only: moved on first read into `attnd-assistant/transcript-<id>.json` in the App Group container (`AssistantFiles` in `AppHandover.swift`, the app and the App Clip share the files, so the handover needs nothing more): the My plan chat's turns (≤ 40, block JSON, `ChatTranscript`); kept after leaving |
| `pref.planHistory.<id>` / `pref.assistantConversation.<id>` / `pref.sharedPlans.<id>` | The old plan undo stack (`pref.planHistory`, `plan-history-<id>.json`) is read once for the migration and deleted; the Undo history is now `attnd-assistant/schedule-history-<id>.json` (≤ 20 snapshots of My schedule). The model's conversation (≤ 40 turns) is a file (`conversation-<id>.json`, App Group container, moved from its key on first read); shared plans received (≤ 10) stay in UserDefaults; kept after leaving. The wide layout's chat column (`AssistantController.transcript`) is in memory only |
| `pref.dismissedUpdateVersion` | The "update available" banner's version the user dismissed (`AppState.dismissedUpdateVersion`) |
| `Application Support/attnd-plan/` | Not UserDefaults: the plan page's day summaries (`summaries-<event id>.json`); excluded from backup |
| `pref.liveActivity.scheduledStarts` | Activity id → scheduled start of pending (scheduled) Live Activities |
| `log.devCode` | Dev builds: the install's debug code |
| `log.debugMode.code` / `.until` / `.since` | Production debug mode: code, expiry, when it started (uploads begin there; cleared when it ends) |
| `log.upload.cursor` | The last uploaded log `seq` |
