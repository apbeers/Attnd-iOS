---
kind: reference
summary: APNs registration, alert and silent pushes, urgent, the App Clip topic.
read-when: changing push registration or handling
owns:
  - "Attnd/AppDelegate.swift"
shared:
  - system/overview.md
---
# Push notifications (iOS)

## Push Notifications

- The app and the App Clip register for remote notifications at **every launch** (`AppDelegate` → `AppState.registerForRemoteNotifications()`), whatever the opt-in: silent pushes need no permission (API-007). The hex token goes to `POST devices/` with `subscribed` = the Options opt-in; the server keeps the token even when `subscribed` is false. A missing token is omitted, never sent as `""` (that clears it on the server; `APIClient.nonEmpty`). Registration failure (`pushRegistrationDidFail`) switches the poll to 60 s. Not in screenshot mode. The clip asks for ephemeral notifications (`NSAppClipRequestEphemeralUserNotification`, 8 h, no prompt) and has the normal opt-in in Options. **App Clips may not declare `UIBackgroundModes`** (App Store Connect rejects the upload), so the clip gets no silent `content_updated` pushes: `LiveRefreshPolicy.canReceivePush` also needs the `remote-notification` background mode in the bundle's Info.plist (`declaresSilentPush`), so the clip keeps the 60 s poll; its alerts (organizer and urgent notifications) still arrive.
- Enabling notifications in Options only requests alert authorization (and re-registers); turning it off sends `subscribed: false` and keeps the token.
- `type = "notification"` → alert (subscribed devices only); tapping opens the Updates tab for that event. With `priority = "urgent"` (API-011) the server sends it to every device with a token, time-sensitive, plus an ActivityKit `liveactivity` push to each registered `live_activity_token` (see Follow on Lock Screen).
- `type = "content_updated"` → silent (`content-available`), sent to every device in the event with a token (debounced, ≤ 1 per 15 s per event). `handlePush` refetches only when its `content_version` is newer than the shown bundle's (`ContentUpdatePolicy`), after a random delay of 0…`jitter_ms` (API-026, the server scales it to the event; 0 = at once, missing = 0–10 s), in the foreground or background; `didReceiveRemoteNotification` returns after the fetch and the save to disk. A push that wakes a terminated app restores the saved event first. Requires the `remote-notification` background mode (in `Info.plist`).
- `aps-environment` is `development` in `Attnd.entitlements` and `AttndAppClip.entitlements`; CI sets both to production for the App Store profiles.
- **App Clip topic (API-019)**: the clip's bundle id is `com.arcu.Attnd.clip`, so its tokens need that APNs topic (and `com.arcu.Attnd.clip.push-type.liveactivity`). `join/` and `devices/` bodies always carry `app_clip` (`APIClient.isAppClip`: `Bundle.main.bundleIdentifier` ends in `.clip`, decided at runtime, no compile-time switch; `true` from the clip, `false` from the app), and the server sends each device's pushes on its own topic.
