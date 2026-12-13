---
kind: reference
summary: Apple's iPhone Duo guidance, how iOS builds the shared two-pane and posture rules (PanePair, reserved regions, columns, tabletop, Undo toast, fold continuity), and the iOS-only Duo screens.
read-when: changing anything layout-related, panes, the map arrangement or Duo features
owns:
  - "Attnd/PanePair.swift"
  - "Attnd/FoldableLayout.swift"
  - "Attnd/DuoFeatures.swift"
  - "Attnd/DuoViews.swift"
  - "Attnd/FlyerView.swift"
  - "AttndTests/DuoFeaturesTests.swift"
  - "scripts/ci/duo_audit.sh"
  - "scripts/ci/duo_hinge.m"
  - ".github/workflows/duo-screenshots.yml"
  - "docs/checklists/iphone-duo.md"
shared:
  - shared/foldables.md
---
# iPhone Duo and foldables

The rules both apps follow (PanePair, the primary pane per screen, `FoldPosture`, `DetailColumns`, `HomeColumns`, the
tabletop glance and split, the Undo toast pane, keeping state) are in
[`../Attnd-Web/docs/shared/foldables.md`](../../../Attnd-Web/docs/shared/foldables.md). This doc is how iOS builds
them, Apple's guidance, and the Duo screens only iOS has. Manual test matrix:
[`docs/checklists/iphone-duo.md`](../checklists/iphone-duo.md).

## The platform

**iPhone Duo is brand new: always check online for the latest Apple docs, Xcode / simulator release notes and App
Store Connect behaviour before working on anything Duo-related; don't rely on model training data.**

- Duo screenshots (inner 2007×2853, outer 1398×2034) are accepted in App Store Connect and via the API as
  `APP_IPHONE_DUO` (not yet in Apple's API reference), show a "made for iPhone Duo" badge, and become required in
  April 2027 for apps on the iOS 27.1 SDK or later.
- Xcode 27.1's Device Hub simulator can open, close and partially fold the Duo (UI only; there is no `simctl`
  command, so CI keeps `scripts/ci/duo_hinge.m`); captures need `simctl io … screenshot --display=…`.
- On Duo the Dynamic Island is vertical on the outer display's right edge and `isDynamicIslandLimitedInWidth` is
  true; iOS 27–27.2 breaks the layout when the compact trailing region is empty, so it always has content
  (`EventLiveActivity.swift`). On the vertical island the compact trailing clock is rounded, bold and tabular and
  urgent is one bold symbol.
- Apple's docs pages are a JavaScript shell; read their text from the JSON mirror:
  `https://developer.apple.com/documentation/<path>` →
  `https://developer.apple.com/tutorials/data/documentation/<path>.json` (HIG:
  `/design/human-interface-guidelines/<page>` → `/tutorials/data/design/human-interface-guidelines/<page>.json`); the
  text is in `primaryContentSections` (e.g. `documentation/technologyoverviews/preparing-your-app-for-iphone-duo`).

Following Apple's "Preparing your app for iPhone Duo" and HIG "Designing for iPhone Duo":

- Build with the latest Xcode; support all orientations; never use `UIScreen` bounds, `userInterfaceIdiom` or the
  interface orientation for layout: size classes and container geometry only.
- System bars only; nothing overrides them. The **tab bar** is the system default (no `defaultTabBarPlacement`; it
  goes vertical on the outer display and in side positions on the inner one). Toolbar items always have an icon
  **and** a title (`Label`), so they work in vertical bars; must-see items are pinned (`.pinnedTrailing`, the heart
  on details). `tabViewBottomAccessory` doesn't fit the My plan button (a full-width accessory, not a button in a
  vertical bar) and a search-role tab would make it a tab, so the button stays floating.
- Hero images use `.backgroundExtensionEffect()`.
- New-SDK symbols live in `PanePair.swift` / `FoldableLayout.swift` (+ the widget's island width) behind
  `#available(iOS 27.1, *)` (27.0 for a few); the app always builds with the 27.2 SDK, so there is no SDK compile
  flag.

## How iOS builds the shared rules

- **PanePair** (`PanePair.swift`): SwiftUI's `ArrangementView` with `.split.axes(…)` on iOS 27.1+ (the system places
  the panes, splits them on the fold, and shows the primary alone where Apple's rules say so, e.g. a closed Duo in
  landscape); on iOS 26 (no Duo) a plain `HStackLayout` / `VStackLayout` with the same rule. `axes` = where the panes
  may sit side by side (`.horizontal` = only when wider than tall), `primaryRatio` = the primary's share
  (`splitArrangementLayoutRatio`). `PanePairRule.isSplit(wanted:axes:size:)` writes the system's rule down so the
  primary knows whether it is alone (test `testPanePairSplitsAlongItsAxes`). Used by:
  - the **Map** (`MapTab` in `MapArrangement.swift`): `showsSecondary` on regular width (or the `map-pane` store
    screenshot) unless `secondary_pane` is `none`, both axes; the pane is `SecondaryPaneView` in its own
    `NavigationStack`; it slides in and out (no animation with Reduce Motion);
  - **Home** (`HomeScreen` in `ScreenLayoutViews.swift`): regular width, `.horizontal`;
  - **My plan** (`PlanPageHost` in `AssistantView.swift`): regular width, `.horizontal`, `primaryRatio` 0.4; the
    secondary is `LastComponentPane` (the planning board, below); the composer, chips and working line sit in the
    chat column's bottom safe-area inset.
  - Places and Schedule keep `NavigationSplitView` (it adapts by itself; `ArrangementView` never goes inside it, a
    `List` or a `ScrollView`).
- **Reserved regions** (`FoldableLayout.swift`): `ReservedRegionReader.rects` / `folds` read
  `GeometryProxy.reservedRegions(kind:)` per kind (`.division` = the fold, active only while partly folded;
  `.occlusion` = camera housings; no "all" kind; frames include margins; read during layout, never cached).
  `FoldPosture.of(container:folds:)` (`DisplayLogic.swift`, test `DisplayLogicTests.testFoldPosture`) takes the
  `.division` rects. `ReservedRegionAvoiding` lays floating overlays (the plan / search button, map buttons, status
  pills, tab banners, the Undo toast) inside the part clear of both kinds, through `ReservedRegionLayout.insets`
  (`DisplayLogic.swift`, tests `DisplayLogicTests.testInsets_*`): a vertical strip confines overlays to one side
  (trailing when it is ≥ 280 pt wide or the wider side), a strip along the top or bottom edge pushes them below /
  above it, a horizontal strip across the middle is left alone. The regions are read by `ReservedRegionProbe`, an
  always-equal `EquatableView` in the background that re-runs only on geometry changes. The probe sits behind a
  `Color.clear` that takes exactly the space offered (the content is an overlay on it), so what it measures never
  depends on the insets it sets: behind the padded content, which grows past the offer when it doesn't fit, the
  insets fed back into the size and flipped on every layout pass (`DisplayLogicTests.testInsets_DependOnTheMeasuredContainer_…`;
  the build 214 watchdog kill on an iPhone Duo). It stores whole points (`Insets.rounded`) and `RegionUpdateGate`
  applies at most 6 changes a second; the next is held for the rest of the second and logged once as
  `ui.layout_loop` (warning, so production uploads it with its breadcrumbs). The chat doesn't use it (its
  composer is a system inset and the arrangement splits on the fold).
- **Detail columns**: `ScheduleItemDetailView` (`ScheduleView.swift`; two `List`s, 32 pt apart, both from the same
  top) and `LocationDetailView` (`LocationsView.swift`; one scroll view, two `VStack` columns 48 pt apart under the
  hero) call `DetailColumns.split` with their own width (`onGeometryChange`); otherwise one column, `maxWidth` 680
  from 700 pt. No title text in the bar (the header card shows it; the title stays for Back / VoiceOver).
- **Home**: `HomeScreen.columns` puts `leadingFirst` (header, urgent, countdown, now_next) plus `HomeColumns.split`'s
  leading list in the primary, the trailing list in the secondary; two `ScrollView`s with `.scrollPosition(id:
  $topSection, anchor: .top)` on the first (`scrollTargetLayout`), so the top section survives fold / unfold /
  tabletop. `carouselContained` makes carousels (`CarouselRow`, used by `CardCarousel`, Up Next in My Schedule and
  `Gallery`) size cards from their own measured width and clip to the column.
- **Tabletop**: `HomeScreen` reads `FoldPosture.of` from the `.division` regions; `TabletopGlanceView`
  (`DuoViews.swift`) is clipped to `foldMinY`, a spacer covers the fold, and the bottom half is the list (or At the
  Event mode, below). The glance carries Options' gear when Home is the Options tab. Next's countdown is
  `CountdownLabel` (`CountdownText`, attnd-web `docs/shared/screens.md` §5).
- **Undo toast**: `HeartButton` (`GlanceViews.swift`) records its window x in `AppState.lastTouchX`; the toast
  (`UndoToast.touchX`) is drawn by `UndoToastOverlay` (`ScreenLayoutViews.swift`) inside `UndoToastPane.span`, the
  fold being the reported `.division` and `windowMidX` the middle of a flat-open portrait inner display; it sits just
  above the floating button row (no phantom tab bar on the Duo), Undo in the event tint.
- **The Map tab**: no navigation bar (the map runs under the status bar and, unfolded, to the fold / pane edge;
  overlays keep to the safe area). Folded, its buttons (whole event, my location) and My plan / search are one row in
  the bottom-leading corner, away from the vertical tab bar and the camera island; on regular width they are a small
  vertical group at the map's trailing edge by the tab rail. The map is always the same view (one `MKMapView`); its
  selection, chips and time travel live in `MapUIState` (owned by `MapTab`); the camera comes back from
  `AppState.lastMapRegion` when a new map has no region (never the world camera). The schedule / Now & Next pane is a
  plain full-width list with a compact header row (title3 title, the filter inline, no navigation bar;
  `ScheduleChrome`). A category / My Schedule chip refits the camera to the pins left (`MapRegionMath.filterRegion`:
  one pin at street level, several fitted with padding); clearing it fits every pin.
- **Continuity**: Schedule / Places rely on `NavigationSplitView` keeping its sidebar list across collapse; the chat
  anchors to the bottom; sheets, pushed stacks, composer text and search text are app or controller state.
- Small maps (`MiniMap`, the place walk map, the flyer's map) draw no system map controls (`.mapControls { }`), so no
  stray Liquid Glass compass shows as an empty circle.

## iOS-only Duo screens (`DuoViews.swift`, rules in `DuoFeatures.swift`)

Pure rules and their tests are in `DuoFeaturesTests`.

1. **Time-travel map** (regular width, `TimeTravel`): a scrubber from now to the last end; dragging lights the pins
   of what's on then (accent) and dims the rest (grey); the Now playing strip follows the time; it snaps to set starts
   within 10 min with a selection haptic, reads "Now" within 1 min of now (else "Sat 7:30 PM" in the event's zone),
   and "Now" resets it. Docked at the map's bottom edge beside the button column, above Apple Maps' legal label
   (`MapOverlayMetrics.legalClearance`, 30 pt), one compact row across the map pane (`TimeTravelDock`), collapsed to
   a **Time** chip while a place card shows or the map is short.
2. **Linked panes, the schedule side** (`LinkedPanes.nextItem`): in the map's schedule pane a set is a button (not a
   push): the map flies to its stage, the stage becomes the selected pin and the row is highlighted; a pin tapped on
   the map scrolls the pane to that place's set on now or next (else its last); the places pane highlights and
   scrolls to the pin's row; hearts are one state.
3. **Tabletop At the Event mode**: the bottom half becomes big controls (Map, heart, Directions, What's next;
   `TabletopControls`). It is offered once (`TabletopOfferCard`, `pref.tabletopOffered`) the first time the phone is
   half-folded while the event is live (`TabletopGlance.isLive` / `shouldOffer`), and the choice is kept in
   `pref.tabletopAtEvent`; in the mode the glance's type is larger.
4. **Planning board**: My plan's second pane unfolded is "Your Day" (the plan's timeline with its walking route,
   else My schedule's day) plus "Coming Up" sets to drag onto the board or add with + (→
   `AssistantController.addToPlan`: the usual proposal card in the chat, Apply / Undo; applied, the day and route
   redraw), with a "Last Answer" segment for the newest component.
5. **Drag between panes** (`DragPayload`: `"attnd:item:12"` / `"attnd:place:5"` strings): schedule rows, item /
   place cards, the board's sets and the places pane's rows are draggable; drop on the map → it shows where; on Home's
   Up Next in My Schedule → added with the Undo toast; on the board → a plan proposal. `draggable(_)` and iOS 26's
   `dropDestination(for:isEnabled:action)` with its `DropSession` (`payloadDrop`; the `action:isTargeted:` variant
   is deprecated in the 27.3 SDK); the targeted highlight comes from `onDropSessionUpdated` (iOS 27.0+; iOS 26 drops
   work without it).
6. **Stage vs stage** (`StageCompare`): the Schedule tab's detail column, before anything is selected, shows two
   stages' line-ups side by side (each switchable; the stages with timed sets, busiest first; the second is the one
   whose upcoming sets clash most with the first, ties by order; clashing sets marked; tap → the detail, hearts
   inline).
7. **Flyer + map** (`FlyerView.swift`, `FlyerPlaces`): the Flyer tab unfolded and wider than tall puts the flyer on
   the leading half and a map on the trailing one, with chips for the places the flyer names (on-device text
   recognition of the cached flyer image; a place matches when its whole name of ≥ 4 characters appears word for
   word, accents and case folded; every place when none match or for a PDF) that fly the map there; Details → the
   place. A `PanePair` (`.horizontal`) with the flyer as the primary, so the flyer keeps its identity.

## Audit and debugging

- Debug / Dev builds draw the reserved regions (fold red, cameras orange) and every floating glass element's frame,
  labelled (plan / search button, map buttons, status pills, banners, toast, time travel, the mini map's corner icon)
  with `-AttndDebugRegions YES` (`ReservedRegionDebugOverlay`, `debugFloatingFrame`), so an unlabelled circle is the
  system's. Never in Release.
- The manual **Duo screenshots** workflow (`duo-screenshots.yml` → `scripts/ci/duo_audit.sh`, a Debug build in its
  normal mode with `-AttndAudit <home|schedule|map|locations|place|chat>`, `AppState.launchForAudit`) captures folded
  / unfolded / unfolded-wide / tabletop with a black-capture check (artifact `duo-audit`; manual workflows need the
  file on `main`). `FoldableLayout.swift` has previews for the outer, inner and inner-landscape displays.
- Unseen on hardware: the layouts are checked in the simulator only.

## Differences from the shared rules

- **Split rule**: `ArrangementView` decides, by size class and the container's aspect: Home and My plan split only
  on regular width when wider than tall (`.horizontal`; a tall inner display shows one pane, as Apple's guidance
  prefers for reading columns); the Map splits on regular width either way (beside or below). Android's scaffold
  splits by window width instead.
- **The fold exists only while partly folded** (`.division` is active then), so a horizontal fold is always tabletop;
  a flat-open inner display has no fold, which is why the Undo toast uses the window's middle there.
- **At the Event mode, its offer and the screens above** are iOS-only.
