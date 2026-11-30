---
kind: reference
summary: The search sheet, who gets Ask Attnd, jumps to items, no AI in the search sheet.
read-when: changing search, the search sheet or jumps to items
owns:
  - "Attnd/EventSearch.swift"
  - "Attnd/EventSearchView.swift"
  - "AttndTests/EventSearchTests.swift"
shared:
  - shared/search.md
  - shared/assistant.md
---
# Search and Ask Attnd entry

The rules (matching, weights, time words, ranking, rows, the My Schedule list, jumps, usage) are shared with
Android: [`../Attnd-Web/docs/shared/search.md`](../../../Attnd-Web/docs/shared/search.md). iOS is their reference
implementation. This doc says how iOS builds them.

Siri, Shortcuts, Spotlight and on-screen awareness don't exist (App Intents can't run in an App Clip, and the app
and the clip are the same); only the Live Activity's buttons are App Intents.

## Who gets search, who gets Ask Attnd

- One flag: `AppState.hasAssistant` for views (observable) and the static `AppState.modelReady` for everything
  else, the app and the App Clip alike, never in screenshot mode. `refreshOnDeviceModel` checks
  `SystemLanguageModel.default.isAvailable` at launch and on every scene activation: a model that finished
  downloading shows Ask Attnd, one that went away closes its page.
- With the model the floating button is `FloatingPlanButton` and opens the Ask Attnd page (`openPlanPage`, a
  full-screen cover; `openSearch` forwards there too). The chat is in [`assistant.md`](assistant.md); questions
  go to `EventAssistant.assistantTurn`.
- Without it (or in screenshot mode): `FloatingSearchButton` and the search sheet. Both come from
  `FloatingTabButton` / `floatingActionButton()` in `ContentView.swift`.

## The floating search button

A Liquid Glass magnifying-glass button (accessibility label "Search", 48 pt, `FloatingSearchButtonMetrics`) in the
bottom-trailing corner of every tab, above the content and the tab bar: `floatingSearchButton` in `ContentView.swift`
is an overlay through `ReservedRegionAvoiding`, plus `safeAreaPadding(.bottom)` of its height so lists scroll clear
of it. On the Map tab without a side pane it is instead the last element of the map's own overlay column
(`FloatingTabButton` under the map buttons and the selected-location card), because the map's overlay doesn't
receive the extra safe area and the two overlapped; with the side pane it floats over the arrangement. Per-tab
search fields (`SearchableIf`, gated by `display.enable_search`) are pinned to `.navigationBarDrawer`, so nothing
else uses that corner.

## The sheet (`EventSearchView.swift`)

- `EventSearchSheet`: a `.large` sheet with its own `NavigationStack` on `AppState.searchPath` and a Close button
  (`presentedSheet = .search`). Destinations: `SearchTarget` → `SearchDestinationView` (location / schedule item
  detail, `NotificationsView(focusId:)`, `EventInfoView`; "No Longer Listed" for a removed item), `Location` (from
  a schedule item's detail), `HeartedListRoute` → `HeartedListView`.
- `EventSearchView`: `.searchable(text: $appState.searchText, isPresented:, placement:
  .navigationBarDrawer(displayMode: .always), prompt: "Schedule, places, updates")` with `isPresented = true` plus
  `.searchFocused` in a `.task` (retried once after 450 ms while the sheet animates in). The bottom-bar search
  field ignores programmatic focus on iOS 26 (FB20068224), so keep the drawer placement. `focusesSearchField:
  false` when a link or notification opened the sheet on an item.
- Results are recomputed in a `TimelineView(.periodic(by: 60))`, so Now / Next / Ended stay current; at most 100
  rows. The keyword retry shows under a "Results for “…”" header, and only when the keywords normalise to
  something other than the query. Nothing found: `ContentUnavailableView.search(text:)`; before the index exists:
  "Nothing to Search Yet".
- Empty query: a "Suggestions" section (`EventSearch.suggestions(_:now:)`: Happening now / Up next only while
  something is, then `usedCategories`; SF Symbols `dot.radiowaves.left.and.right`,
  `clock`, `tag`) with the My Schedule row first (`MyScheduleText.title`, `calendar`, when `appState.hasHearts`)
  and the footer "Search the schedule, locations, updates and event info. Try “music tonight” or “food 6pm”."
- The sheet uses `.usesUserLocation(heading: true)` for the rows' distance badges.

## Search logic (`EventSearch.swift`)

- `EventSearchIndex(bundle)` normalises the bundle once; `AppState.searchIndex` holds it, rebuilt in a background
  `Task` (`searchIndexTask`) whenever a bundle is applied and cleared on leave. `search(_:now:)` scores;
  `result(for:now:)` builds a row without a query (the My Schedule list, assistant citations).
- `EventSearch.parse` → `ParsedSearchQuery` (tokens + `SearchTimeFilter` cases `.now`, `.next`, `.today`,
  `.tonight`, `.tomorrow`, `.weekday(1…7)`, `.clock([minutes])`); `clockMinutes(_:suffix:)` reads clock times
  (also `3p` / `3a`, dotted "3p.m" and a following "p.m"; `noon`, `midnight`); a weekday abbreviation is a day word only
  when it is not in the index's `vocabulary`. `matches(_:_:now:calendar:eventDays:)` applies one filter, its
  `[SearchTimeFilter]` overload a query's: filters of one kind (now / next, day words, clock times) any, every
  kind all (`tonight` its own). Event days are the event's date range plus every day a schedule item starts on.
- Constants: `nextWindow` (= `ScheduleTiming.upNextWindow`, 2 h), `clockWindow` 30 min (start inside
  `[time, time + 30 min)`), `tonightHour` 17, `typoMinimumLength` 5, qualities 4 / 3 / 2 / 1, `nowBoost` 8,
  `nextBoost` 4, `endedPenalty` 1000. Items without an end use `ScheduleTiming.defaultDuration` (1 h).
- Normalising: `fold` (case, diacritic and width insensitive), `words`, `normalise`. Highlights are character
  offsets into the original title (`titleWords` keeps each folded character's source offset; `merged` joins
  overlaps).
- Ties sort by `SearchResultKind` raw value, the normalised title, then `SearchTarget.itemId` (a number).
- `keywords(fromQuestion:)` drops a fixed stop-word list and keeps edge punctuation ("When is the Mariachi?" →
  "mariachi?"); `looksLikeQuestion` (ends in "?", or starts with a question word and has 3+ words) is for the
  assistant.
- The assistant does not use this index: `AssistantSearch.swift` is a 1:1 port of Android's search for the
  rule-based router (see [`assistant.md`](assistant.md)).

## Rows and the My Schedule list

- `SearchResultRow`: kind icon (`calendar`, `mappin.and.ellipse`, `bell`, `ticket`, tinted), the title with matches
  `.stronglyEmphasized`, the Now / Next label in the tint and Ended in secondary as a trailing caption, the
  subtitle on one line, the kind's name ("Schedule", "Location", "Update", "Event") as the accessibility hint.
  Times come from `EventSearch.dayTimeRange` / `dateRange` (`Date.IntervalFormatStyle` in the event's zone, e.g.
  "Sat 7:30 – 8:30 PM") and `EventTimeFormat.shortDayTime`.
- `HeartableResultRow` adds `DistanceBadge` for locations and `HeartButton` for locations and schedule items.
- `HeartedListView` (`GlanceViews.swift`) lists `EventPersonalState.heartedTargets(in:)` (items by start, then id;
  places in bundle order) as `HeartableResultRow`s; `savedPlacesOnly` shows only My schedule's saved places (Home's
  saved-places row, `ScreenLayoutViews.swift`). Empty: "Nothing in Your Schedule".

## Jumps

- A result pushes its detail on `AppState.searchPath`.
- Links, notification taps, Live Activity links and Show on Map use `AppState.navigate(to:)` / `select(_:)` /
  `showOnMap`: an open Ask Attnd page closes first (450 ms), then the item's own tab (Schedule / Places / Map) when
  visible, closing any sheet (`focusRequest`, consumed by `LocationsTab` / `ScheduleTab` selection;
  `NotificationsView` scrolls and highlights for 2 s; the event opens the Options sheet), otherwise the search
  sheet with the item pushed. This is how the sheet appears with the model: only for items of hidden tabs.
- Location details have **Show on Map** (toolbar, `AppState.showOnMap`, which also closes the search sheet) when
  the Map tab is visible; on a detail pushed over the map itself it pops back to the map (`MapNavigation.showOnMap`;
  the Map tab's stack is `AppState.mapNavigation.path`) and selects the pin, with its card and walking route.

## Usage

`SearchUsageCounting` (`LocationsView.swift`, `source` "sheet" here, "tab" in `SearchableIf`) counts
`appState.track(.search)` on submit or after 1.5 s, once per trimmed query, and logs `search.query` with `results`,
`ms`, `source` and `time_words` (the text only where `LogRedaction` allows). The search sheet has no `tab_view`
(`EventSheet.search.usageDetail` is nil); see [`docs/architecture.md`](../architecture.md).

## Tests

`AttndTests/EventSearchTests.swift` (`EventSearchTests`): the shared cases, with a fixed `now` of Sat Nov 14, 2026,
2:00 PM and the "Fall Fest" fixture in America/Chicago; plus `testClockMinutes`, `testEditDistance`,
`testKeywordsFromQuestion`, `testSearchTargetReferences`, `testPerformerNamesAndGenresAreSearched` and
`testLocationTagsWeighTwo`. The `testShared…` cases use the same "Night Fest" fixture and assertions as Android's
`shared…`. The Linux harness runs them with `HARNESS_TESTS=EventSearchTests scripts/linux_harness.sh EventSearchTests`.

## Differences from the shared rules

None: iOS is the reference. Android's differences are listed in its doc.
