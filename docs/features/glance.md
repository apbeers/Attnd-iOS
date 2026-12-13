---
kind: reference
summary: How iOS implements the glance rules: relative times, distances, compass and heading, battery, walking map and routes, map glanceables, peeks, updates badge, hearts.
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
  - shared/my-schedule.md
---
# Glance, distance and hearts (iOS)

The rules: [`../Attnd-Web/docs/shared/glance.md`](../../../Attnd-Web/docs/shared/glance.md). This doc says how iOS
implements them. Pure rules in `Glance.swift` (no SwiftUI, MapKit or CoreLocation), views in `GlanceViews.swift`;
tests `GlanceTests` (the shared cases; time strings compared with narrow / no-break spaces turned into plain spaces)
and `DisplayLogicTests` (the place disclosure, `PlaceWalkMap`).

## Types

| Shared rule | iOS |
|---|---|
| Relative time | `RelativeTimeText.start` / `.item` / `.event` (nearby events); long form = `includeEnd` |
| Distance units | `DistanceText` (`usesImperial` from `Locale.region`), `DistanceText.hereMeters` |
| Arrow, compass point | `Compass`, `CompassPoint`, `TargetDirection`; view `DistanceBadge` |
| Walking | `WalkTime`, `WalkRoute`, `RouteCache`; `WalkingRouteProvider` (MapKit) |
| Place line, pins | `LocationGlance` (`pinSubtitle`, `rowLine`), `PinGlanceBadge` |
| Now playing | `NowPlayingItem.items` |
| Progress | `ScheduleTiming.progress` |
| Badge, banner, urgent | `UpdatesInbox` (`unread`, `banner`, `urgent`, `seenMark`) |
| Tags | `TagText.display` / `.line` |
| Hearts, seen mark | `EventPersonalState` |
| Place disclosure, walk map | `PlaceEvents`, `PlaceWalkMap` in `DisplayLogic.swift` |

## How iOS does it

- **Relative times** are used by schedule rows / details, location detail rows and the launch screen (`start_time`, or
  `starts_in_hours` turned into a date).
- **Heading**: `CLHeading.trueHeading`, `magneticHeading` when the true heading is invalid, none when
  `headingAccuracy < 0`; at most 5 updates/s, animated the short way round. On iOS 27 (`IOS27_SDK` +
  `#available(iOS 27.0, *)`) `headingBody` = the key window, so headings follow the UI (and the active iPhone Duo
  display); on iOS 26 the interface orientation is added (`Compass.interfaceHeading`; `headingOrientation` is
  deprecated in 27 and not used). The arrow also shows in the Locations pane beside the map.
- **Battery**: `UserLocationTracker` (owned by `AppState`) runs only while a view using
  `usesUserLocation(heading:active:)` is on screen and the scene is active (`AppRootView` → `setSceneActive`); heading
  only for views that ask for it (the Schedule list asks for position only, for walk times; the map only while a pin
  is selected). It never asks for permission (Launch and the map's location button do) and does nothing in screenshot
  mode. 10 m distance filter, `kCLLocationAccuracyNearestTenMeters`, 2° heading filter.
- **Walking route** (map card): `MKDirections` (`.walking`, never navigation) → `MapPolyline` + the card text;
  directions open Apple Maps (walking).
- **Walking map on a place's detail** (`PlaceWalkMapCard` in `LocationsView.swift`): the same `WalkingRouteProvider` /
  `RouteCache`; position only while the detail is visible (`usesUserLocation`). It replaces the big "Get Walking
  Directions" button, which stays otherwise.
- **Map**: clustering merges only pins that would overlap (< 24 pt apart at the current zoom,
  `MapClustering.overlapping` with the map's measured size); the location button cycles like Apple Maps: off → follow
  (`location.fill`) → follow with heading (`location.north.line.fill`) → off, and a pan ends following; a pulse dot
  flows along the walking line from the user to the place every 2 s (`RoutePulse`, not with Reduce Motion). Home
  always ends with the event's **website** section (shown when the event has one).
- **User dot**: every map (the Map tab, mini maps, the place walk map) draws `HeadingUserDot` in
  `UserAnnotation { user in … }`: the dot plus a soft 70° cone toward `user.heading` whenever MapKit has a compass
  heading, rotated by the camera's heading on the Map tab.
- **Pins**: the live marker is "● Happening now", a small capsule under the place's name; with "Next 7:30" it is
  `PinGlanceBadge`, a non-selectable `Annotation` above the `Marker` (String ids so the `ForEach` never tags it).
- **Now playing**: glass chips under the map chips; a tap focuses the pin.
- **Schedule rows**: the live countdown is a 30 s `TimelineView`.
- **Peek**: `.contextMenu` with a preview card (`LocationPeek` / `ScheduleItemPeek`) and Heart / Show on Map / Open.
- **Updates**: `EventPersonalState.updatesSeenAt` is set while `NotificationsView` is visible; the banner is
  `LatestUpdateBanner`, a glass card in `safeAreaInset(edge: .top)` above every other tab; the dismissed id is
  `dismissedUpdateBannerId`. Urgent announcements get the red-tinted `UrgentUpdateBanner` above every tab except
  Updates, in the newest-update banner's place, dismissed in `EventPersonalState.dismissedUrgentIds` (the same set the
  Live Activity's Dismiss uses).
- **Hearts**: `HeartButton` on schedule / location rows, cards, details (toolbar, icon + title), the map card, search
  results (`HeartableResultRow`; the plain `SearchResultRow` stays state-free) and peeks. The **My Schedule** chip is
  first in `CategoryChips` (icon + full title); with nothing there Places and the Map show `NothingLikedView` in the
  middle; the search sheet's "My Schedule" suggestion pushes `HeartedListView`. Hearts are My schedule entries
  (`docs/features/my-schedule.md`); `EventPersonalState.updateSchedule` mirrors them into `heartedScheduleItems` /
  `heartedLocations`. Stored per event in UserDefaults (`pref.event.<id>`, JSON `EventPersonalState`, lenient
  decoding, part of the device backup).
- There is no "Ask About This" button and no Add to Calendar.
- **Schedule-only events** (API-034, no map): `EventBundle.hasMap` / `AppState.hasMap` is `display.map` when sent,
  else whether any place has a valid coordinate (`Coordinate.valid`: nil, non-finite and 0,0 aren't). Without a map:
  no Map tab, listed or default (`TabLayout.resolve(hasMap:)`; a Map-only list keeps Home and Schedule), no location
  tracking (`usesUserLocation` does nothing, so no distances or arrows), no Location card in onboarding (built-in or
  the organizer's list) and no map line on the intro card, no Location row in Options → Permissions, and an item's
  detail drops the "Location: General" section when the item has no place and the event has no places
  (`ItemPlaceLink`). The Live Activity's Map button and the assistant's replies: [`live-activity.md`](live-activity.md),
  [`assistant.md`](assistant.md). Tests: `TabLayoutTests` (decoding `display.map`, `hasMap`, the tabs).

## Differences from the shared rules

None.
