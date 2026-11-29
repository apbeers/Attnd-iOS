---
kind: reference
summary: Relative times, distances, compass, battery rules, walking map and routes, map glanceables, peeks, updates badge, hearts.
read-when: changing glanceables, distances, the compass, walking routes, the map pins or hearts
owns:
  - "Attnd/Glance.swift"
  - "Attnd/GlanceViews.swift"
  - "Attnd/MapView.swift"
  - "Attnd/MapArrangement.swift"
  - "Attnd/LocationsView.swift"
  - "Attnd/ScheduleView.swift"
  - "Attnd/NotificationsView.swift"
  - "Attnd/LocationPermissionManager.swift"
  - "AttndTests/GlanceTests.swift"
  - "AttndTests/DisplayLogicTests.swift"
shared:
  - shared/glance.md
---
# Glance, distance and hearts (iOS)

## Glance, distance and hearts ("likes")

**Hearts are My schedule** (see `docs/features/my-schedule.md`): the heart icon adds to or opens the entry in My
schedule; the UI never says "like". Identifiers, storage keys (`heartedScheduleItems`, …) and the API-009 metric
names (`location_heart`, …) keep "heart"; planner reasons say "In your schedule" / "Because X is in your schedule" /
"At X, in your schedule" / "Picked by 3 of you" / "Similar to X".

Everything here is local (no server change except the API-009 heart metric names). Rules and tests are shared with Android (`Glance.swift`, `GlanceTests`; fixed `now`, America/Chicago, `en_US`).

- **Relative times** (`RelativeTimeText`): "Ended", "Started 20 min ago" (< 1 h; "Started just now" < 1 min), "Now" (" · ends 8:30 PM" in details/peeks), "Starting now" (< 1 min), "in 12 min", "in 3 h 20 min" (< 6 h, " 0 min" dropped), then by calendar day in the **event's** zone: "today 7:30 PM", "tomorrow 7:30 PM", "in 3 days" (< 7), "in 2 weeks" (< 35 days), "in 4 months" (< 12), "in 1 year". A missing end = start + 1 h. Used by schedule rows/details, location detail rows, the launch screen (nearby events: `start_time`, or `starts_in_hours` turned into a date; never printed as hours). Search subtitles keep the absolute "Sat 7:30 – 8:30 PM" (search spec).
- **Distance** (`DistanceText`, region US/GB/LR/MM → imperial): "500 ft" (< 0.1 mi, nearest 10 ft), "0.6 mi" (< 10), "12 mi"; else "350 m" (nearest 10 m), "1.2 km" (< 10), "12 km"; locale decimal separator. "Here" under 20 m.
- **Compass arrow** (`DistanceBadge`): bearing (user → target) − heading. Heading = `CLHeading.trueHeading`, `magneticHeading` when true is invalid, none when `headingAccuracy < 0`; at most 5 updates/s, animated the short way round. On iOS 27 (`IOS27_SDK` + `#available(iOS 27.0, *)`) `headingBody` = the key window, so headings follow the UI (and the active iPhone Duo display); on iOS 26 the interface orientation is added (`Compass.interfaceHeading`; `headingOrientation` is deprecated in 27 and not used). No arrow without a heading, under 20 m, with Approximate Location or a fix worse than 100 m. VoiceOver: "Northeast, 0.6 miles". Shown on nearby events, location rows/cards/detail, the map card, the Locations pane beside the map, search results for places and the schedule detail's location row.
- **Battery**: `UserLocationTracker` (owned by `AppState`) runs only while a view using `usesUserLocation(heading:active:)` is on screen and the scene is active (`AppRootView` → `setSceneActive`); heading only for views that ask for it (the Schedule list asks for position only, for walk times; the map only while a pin is selected). It never asks for permission (Launch and the map's location button do) and does nothing in screenshot mode. 10 m distance filter, `kCLLocationAccuracyNearestTenMeters`, 2° heading filter.
- **Walking map on a place's detail** (`PlaceWalkMapCard` in `LocationsView.swift`, rule `PlaceWalkMap` in `DisplayLogic.swift`): with a position, the user more than 20 m and at most 8 km away and not in screenshot mode, a small non-interactive map (route or dashed line, user dot, the place's pin, framed to fit) with "12 min walk · 0.6 mi" / "about 8 min walk" and a **Directions** button (Apple Maps, walking) replaces the big "Get Walking Directions" button (kept otherwise); a tap on the map opens the Map tab on the place. Same `WalkingRouteProvider` / `RouteCache`; position only while the detail is visible (`usesUserLocation`).
- **Walking route** (map card, `WalkingRouteProvider`): with permission and the user within 8 km of the selected pin, `MKDirections` (`.walking`, never navigation) → `MapPolyline` + "12 min walk · 0.6 mi". No route, an error, or a route > 2.5× the straight line (festival grounds) → a dashed straight line + "about 8 min walk" (straight × 1.2 at 1.3 m/s, minutes rounded up). One route per location, reused until the user is > 50 m from where it was computed (`RouteCache`). Schedule rows show the same estimate ("8 min walk", "You're here") when the user is within 8 km of the item's location.
- **Map **: clustering merges only pins that would overlap (< 24 pt apart at the current zoom, `MapClustering.overlapping` with the map's measured size); the location button cycles like Apple Maps: off → follow (`location.fill`) → follow with heading (`location.north.line.fill`) → off, and a pan ends following; a pulse dot flows along the walking line from the user to the place every 2 s (`RoutePulse`, not with Reduce Motion). Home always ends with the event's **website** section (shown when the event has one).
- **User dot**: every map (the Map tab, mini maps, the place walk map) draws `HeadingUserDot` in `UserAnnotation { user in … }`: the dot plus a soft 70° cone toward `user.heading` whenever MapKit has a compass heading, rotated by the camera's heading on the Map tab.
- **Glanceables**: pins get "● Happening now" (a small capsule under the place's name) when something is on there and "Next 7:30" when the next item starts within 3 h (`PinGlanceBadge`, a non-selectable `Annotation` above the `Marker`, String ids so the ForEach never tags it); a "now playing" strip of glass chips under the map chips ("Main Stage · Prairie Lights", tap → focus the pin; hidden when nothing is on); location rows/cards/detail: "Now: X · Next 8:30 Y"; Places rows with schedule items: a "3 events ⌄" disclosure listing the place's upcoming items inline (time in the event's zone, name, Now / "in 12 min", heart; "2 ended", greyed, when nothing is ahead; none without items); schedule rows: live countdown (30 s timeline), a thin progress bar while in progress, walk time. None of the map glance in screenshot mode.
- **Peek**: long press on a location or schedule row → `.contextMenu` with a preview card (`LocationPeek` / `ScheduleItemPeek`) and Heart / Show on Map / Open.
- **Updates**: the Updates tab's badge counts updates sent after the tab was last seen (`EventPersonalState.updatesSeenAt`, set while `NotificationsView` is visible; never seen = all unread; no send time = never unread); the newest unread update sent within 24 h shows as a dismissible glass card (`LatestUpdateBanner`, `safeAreaInset(edge: .top)`) above every other tab; dismissing remembers its id per event. Neither in screenshot mode.
- **Hearts**: `HeartButton` on schedule / location rows, cards, details (toolbar, icon + title), the map card, search
  results (`HeartableResultRow`; the plain `SearchResultRow` stays state-free) and peeks. A **My Schedule** chip (first
  in `CategoryChips`, icon + full title) filters Places and the Map to the places in My schedule (saved and timed places
  plus the places of its items); with nothing there it shows `NothingLikedView` in the middle; the Schedule tab has its
  My Schedule section instead of a chip, and the search sheet's suggestions get "My Schedule" (pushes `HeartedListView`).
  Stored per event in UserDefaults (`pref.event.<id>`, JSON `EventPersonalState`, lenient decoding, part of the device
  backup; kept after leaving so a rejoin keeps them).
- **Ask About This** (removed; was assistant spec §8): a button on the location and schedule item details and a context-menu item on updates → `AppState.askAbout(_)`: the plan page's assistant with "Tell me about X" (a model turn); only with the on-device model, not in screenshot mode. No Add to Calendar (removed).
