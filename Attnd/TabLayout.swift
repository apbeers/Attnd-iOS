// TabLayout.swift
// Attnd (app and App Clip; pure, unit tested in TabLayoutTests)
//
// The tab bar (Nov 16, 2026: iOS went back to the event's own tabs; Android keeps the shared plan
// tab spec's My plan + Explore tabs for now):
//   - The tabs `display.tabs` lists, in its order (Map, Places, Schedule, Flyer, Updates; Flyer only
//     when listed or, by default, when the event has a flyer), at most `DisplayConfig.maxTabs` (5),
//     so never a More tab. No My plan tab and no Explore tab: the plan is the plan page, a
//     full-screen cover opened by the floating "My plan" button on every tab (AssistantView.swift).
//   - The tab selected after joining: `default_tab` when listed, else Map, else the first.
//   - No Map tab when the event has no map (API-034, `EventBundle.hasMap`: `display.map`, else any
//     place with a valid coordinate), even when listed or by default.
//   - Home (API-024): always on, first and the default tab (owner, Nov 21, 2026; `withHome`), the
//     event's `home` layout sections (`HomeTab` in ScreenLayoutViews.swift). Screenshot mode has
//     the same tabs (Home included since Nov 30, 2026: the store screenshots start with Home) and
//     opens the tab of its screen (`opening`).
//   - The Locations tab is titled "Places" (the app's word for locations), in screenshots too.
//   - Options (the gear) is on one tab's root screen only: Home's header row (so Updates is
//     optional), else Updates, else the first tab (`optionsTab`), so it is always reachable.
//   - `MapNavigation`: the Map tab's stack of pushed place details and its pending pin focus
//     ("Show on Map" pops back to the map and selects the pin).

import Foundation

struct TabLayout: Hashable, Sendable {
    var tabs: [EventTab]
    /// The tab selected after joining.
    var defaultTab: EventTab

    /// The app's tabs. `withHome: false` gives the event's own tabs before the Home rule (Home
    /// dropped), only to test the base rules. `hasMap: false` (API-034, a schedule-only event:
    /// `EventBundle.hasMap`) leaves out the Map tab, listed or default.
    static func resolve(_ display: DisplayConfig, hasFlyer: Bool, hasMap: Bool = true, withHome: Bool = true) -> TabLayout {
        var display = display
        if !hasMap {
            let listed = (display.tabs?.isEmpty == false ? display.tabs! : display.resolvedTabs(hasFlyer: hasFlyer)).filter { $0 != .map }
            // Nothing left (only the Map was listed): Home (added below) and the Schedule.
            display.tabs = listed.filter { $0 != .home }.isEmpty ? listed + [.schedule] : listed
            if display.defaultTab == .map { display.defaultTab = nil }
        }
        if !withHome, let tabs = display.tabs {
            display.tabs = tabs.filter { $0 != .home }
            if display.defaultTab == .home { display.defaultTab = nil }
        }
        let layout = TabLayout(tabs: display.resolvedTabs(hasFlyer: hasFlyer), defaultTab: display.resolvedDefaultTab(hasFlyer: hasFlyer))
        if !withHome { return layout }
        // Home's rule sees the whole list, so the five-tab cut drops Flyer / Places, never a tab
        // that happens to be listed sixth (Schedule added back last, batch 7).
        if let listed = display.tabs, !listed.isEmpty {
            var seen = Set<EventTab>()
            return TabLayout(tabs: listed.filter { seen.insert($0).inserted }, defaultTab: layout.defaultTab).withHome()
        }
        return layout.withHome()
    }

    /// Home is always on, first and the default tab (owner, Nov 21, 2026), whatever the bundle
    /// lists, so a cached or older bundle without it can't make it come and go. Over five tabs
    /// the server's rule drops Flyer first, then Places when the Map is there, then the last tab
    /// that isn't Updates.
    func withHome() -> TabLayout {
        var tabs = [EventTab.home] + self.tabs.filter { $0 != .home }
        while tabs.count > DisplayConfig.maxTabs {
            if let i = tabs.firstIndex(of: .flyer) {
                tabs.remove(at: i)
            } else if tabs.contains(.map), let i = tabs.firstIndex(of: .locations) {
                tabs.remove(at: i)
            } else if let i = tabs.lastIndex(where: { $0 != .notifications && $0 != .home }) {
                tabs.remove(at: i)
            } else {
                break
            }
        }
        return TabLayout(tabs: tabs, defaultTab: .home)
    }

    /// Screenshot mode: the same tabs, opened on `tab` (the screen's) when it is one of them.
    func opening(_ tab: EventTab) -> TabLayout {
        guard tabs.contains(tab) else { return self }
        return TabLayout(tabs: tabs, defaultTab: tab)
    }

    /// The tab bar's (and the tab's navigation) title.
    static func title(_ tab: EventTab) -> String {
        tab == .locations ? "Places" : tab.title
    }

    func contains(_ tab: EventTab) -> Bool { tabs.contains(tab) }

    /// The tab whose root screen has the Options button: Home (its header row's gear), else
    /// Updates, else the first tab.
    var optionsTab: EventTab? {
        if tabs.contains(.home) { return .home }
        return tabs.contains(.notifications) ? .notifications : tabs.first
    }
}

/// The Map tab's navigation: place details pushed over the map (by location id) and the pin to
/// focus next. "Show on Map" (from any detail, including one pushed over the map itself) pops
/// back to the map and focuses the pin, so the selected-location card and walking route show.
struct MapNavigation: Hashable, Sendable {
    /// Location ids of the place details pushed on the Map tab's stack.
    var path: [Int] = []
    /// The pin to select and frame once the map is on screen (consumed by the map).
    var focusLocationId: Int?

    /// A pin's card tapped: its detail over the map.
    mutating func open(_ locationId: Int) {
        path.append(locationId)
    }

    /// Back to the map (every pushed detail pops) with `locationId` focused.
    mutating func showOnMap(_ locationId: Int) {
        path = []
        focusLocationId = locationId
    }

    /// The pending focus, cleared.
    mutating func takeFocus() -> Int? {
        defer { focusLocationId = nil }
        return focusLocationId
    }

    mutating func reset() {
        path = []
        focusLocationId = nil
    }
}
