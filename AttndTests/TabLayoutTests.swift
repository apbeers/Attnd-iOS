// TabLayoutTests.swift
// AttndTests
//
// The tab bar (iOS, Nov 16, 2026): the event's own tabs again, no My plan / Explore tab.

import XCTest
@testable import Attnd

final class TabLayoutTests: XCTestCase {

    /// The event's own tabs before the Home rule unless `home` (the app always has Home).
    private func layout(_ tabs: [EventTab]?, default tab: EventTab? = nil, flyer: Bool = false, home: Bool = false) -> TabLayout {
        var display = DisplayConfig()
        display.tabs = tabs
        display.defaultTab = tab
        return TabLayout.resolve(display, hasFlyer: flyer, withHome: home)
    }

    func testServerTabRules_API_V2() {
        // API_V2.md tab rules (Nov 22, 2026): Home first and the default; Home alone when that's all.
        XCTAssertEqual(layout([.home], home: true).tabs, [.home])
        XCTAssertEqual(layout([.home, .map, .schedule], default: .map, home: true).defaultTab, .home)
        // Home plus five: the flyer is left out first.
        XCTAssertEqual(layout([.home, .map, .locations, .schedule, .flyer, .notifications], home: true).tabs,
                       [.home, .map, .locations, .schedule, .notifications])
    }

    func testRemoveThenReAddATab() {
        // The preview phone (batch 7 report): Schedule removed in the console, then added back.
        let full = layout([.home, .map, .locations, .schedule, .notifications], home: true)
        XCTAssertEqual(full.tabs, [.home, .map, .locations, .schedule, .notifications])
        let removed = layout([.home, .map, .locations, .notifications], home: true)
        XCTAssertFalse(removed.tabs.contains(.schedule))
        let readded = layout([.home, .map, .locations, .notifications, .schedule], home: true)
        XCTAssertTrue(readded.tabs.contains(.schedule), "a tab added back shows again, wherever it is listed")
        // Five tabs without Home listed: Home is added and Flyer, not Schedule, makes room.
        let withFlyer = layout([.map, .schedule, .locations, .flyer, .notifications], home: true)
        XCTAssertEqual(withFlyer.tabs, [.home, .map, .schedule, .locations, .notifications])
        // Six listed: Home's rule cuts Flyer, so Schedule listed last stays.
        XCTAssertEqual(layout([.home, .map, .locations, .flyer, .notifications, .schedule], home: true).tabs,
                       [.home, .map, .locations, .notifications, .schedule])
    }

    func testHomeAlwaysFirstAndDefault() {
        // A bundle without Home (older catalogue, organizer's list) still gets it: Home doesn't come and go.
        let l = layout([.map, .locations, .schedule, .notifications], default: .schedule, home: true)
        XCTAssertEqual(l.tabs, [.home, .map, .locations, .schedule, .notifications])
        XCTAssertEqual(l.defaultTab, .home)
        XCTAssertEqual(l.optionsTab, .home, "the gear is on Home, so Updates is optional")
        XCTAssertEqual(layout([.schedule, .home, .map], home: true).tabs, [.home, .schedule, .map])
        // Five at most: Flyer goes first, then Places when the Map is there.
        XCTAssertEqual(layout([.map, .locations, .schedule, .flyer, .notifications], home: true).tabs,
                       [.home, .map, .locations, .schedule, .notifications])
        XCTAssertEqual(layout(nil, home: true).tabs, [.home, .map, .locations, .schedule, .notifications])
        // The base rules (before Home is added) drop a listed Home.
        XCTAssertFalse(layout([.home, .map]).tabs.contains(.home))
    }

    func testListedTabsInOrder() {
        let l = layout([.schedule, .map, .flyer, .notifications])
        XCTAssertEqual(l.tabs, [.schedule, .map, .flyer, .notifications])
        XCTAssertEqual(l.defaultTab, .map, "no default_tab → Map when listed")
    }

    func testDefaults() {
        XCTAssertEqual(layout(nil).tabs, [.map, .locations, .schedule, .notifications])
        XCTAssertEqual(layout([]).tabs, [.map, .locations, .schedule, .notifications])
        XCTAssertEqual(layout(nil, flyer: true).tabs, [.map, .locations, .schedule, .flyer, .notifications])
        XCTAssertEqual(layout(nil).defaultTab, .map)
    }

    func testDefaultTab() {
        XCTAssertEqual(layout([.map, .schedule, .notifications], default: .schedule).defaultTab, .schedule)
        XCTAssertEqual(layout([.map, .notifications], default: .schedule).defaultTab, .map, "an unlisted default_tab is ignored")
        XCTAssertEqual(layout([.flyer, .notifications]).defaultTab, .flyer, "no Map → the first tab")
    }

    func testAtMostFiveTabs() {
        let l = layout([.map, .locations, .schedule, .flyer, .notifications, .map])
        XCTAssertEqual(l.tabs.count, DisplayConfig.maxTabs)
    }

    func testTitles() {
        XCTAssertEqual(TabLayout.title(.locations), "Places")
        XCTAssertEqual(TabLayout.title(.notifications), "Updates")
        XCTAssertEqual(TabLayout.title(.map), "Map")
    }

    func testIconsAreDistinct() {
        let l = layout(nil, flyer: true)
        XCTAssertEqual(Set(l.tabs.map(\.systemImage)).count, l.tabs.count)
        XCTAssertEqual(EventTab.locations.systemImage, "list.bullet")
    }

    func testOptionsTab() {
        XCTAssertEqual(layout(nil).optionsTab, .notifications, "Options lives on Updates")
        XCTAssertEqual(layout([.schedule, .map, .notifications]).optionsTab, .notifications)
        XCTAssertEqual(layout([.schedule, .map]).optionsTab, .schedule, "no Updates → the first tab")
        XCTAssertEqual(layout([.flyer]).optionsTab, .flyer)
    }

    func testShowOnMapPopsBackToTheMap() {
        var nav = MapNavigation()
        nav.open(12)
        XCTAssertEqual(nav.path, [12])
        // Show on Map from the detail pushed over the map: back to the map, the pin focused.
        nav.showOnMap(12)
        XCTAssertEqual(nav.path, [])
        XCTAssertEqual(nav.focusLocationId, 12)
        XCTAssertEqual(nav.takeFocus(), 12)
        XCTAssertNil(nav.focusLocationId)
        XCTAssertNil(nav.takeFocus())
        // From another tab (nothing pushed) it only focuses.
        nav.showOnMap(5)
        XCTAssertEqual(nav, MapNavigation(path: [], focusLocationId: 5))
        nav.open(3); nav.open(4)
        nav.reset()
        XCTAssertEqual(nav, MapNavigation())
    }

    // MARK: - Schedule-only events (API-034): `display.map`, `EventBundle.hasMap`, no Map tab

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }


    func testDisplay_Map_API034() throws {
        XCTAssertEqual(try decode(DisplayConfig.self, #"{"map":false}"#).map, false)
        XCTAssertEqual(try decode(DisplayConfig.self, #"{"map":true}"#).map, true)
        XCTAssertNil(try decode(DisplayConfig.self, "{}").map, "missing: not sent")
        XCTAssertNil(try decode(DisplayConfig.self, #"{"map":"no"}"#).map, "a wrong type is not sent")
    }

    func testBundle_HasMap_API034() throws {
        let pinned = #"[{"id":5,"name":"Grill","latitude":32.74,"longitude":-97.36}]"#
        let unpinned = #"[{"id":5,"name":"Grill","latitude":null,"longitude":null},{"id":6,"name":"Tent","latitude":0,"longitude":0}]"#
        func bundle(_ display: String, _ locations: String) throws -> EventBundle {
            try decode(EventBundle.self, #"{"event":{"id":1},"display":\#(display),"locations":\#(locations)}"#)
        }
        // Sent: the server's word, whatever the coordinates.
        XCTAssertFalse(try bundle(#"{"map":false}"#, pinned).hasMap)
        XCTAssertTrue(try bundle(#"{"map":true}"#, unpinned).hasMap)
        // Missing: any place with a valid coordinate (null and 0,0 aren't).
        XCTAssertTrue(try bundle("{}", pinned).hasMap)
        XCTAssertFalse(try bundle("{}", unpinned).hasMap)
        XCTAssertFalse(try bundle("{}", "[]").hasMap)
        // No map: no Map tab, listed or default; a Map-only list keeps Home and the Schedule.
        let noMap = try bundle(#"{"tabs":["map","schedule","notifications"],"default_tab":"map"}"#, unpinned)
        XCTAssertEqual(noMap.tabLayout.tabs, [.home, .schedule, .notifications])
        XCTAssertEqual(noMap.tabLayout.defaultTab, .home)
        XCTAssertFalse(noMap.showsMapTab)
        XCTAssertFalse(noMap.canShowOnMap(5))
        XCTAssertEqual(try bundle("{}", unpinned).tabLayout.tabs, [.home, .locations, .schedule, .notifications])
        XCTAssertEqual(try bundle(#"{"tabs":["map"]}"#, unpinned).tabLayout.tabs, [.home, .schedule])
        let withMap = try bundle("{}", pinned)
        XCTAssertEqual(withMap.tabLayout.tabs, [.home, .map, .locations, .schedule, .notifications])
        XCTAssertTrue(withMap.canShowOnMap(5))
        XCTAssertFalse(withMap.canShowOnMap(6), "not a place")
        // A map, but the organizer's tabs leave out the Map tab: nothing opens on it.
        XCTAssertFalse(try bundle(#"{"tabs":["schedule"]}"#, pinned).canShowOnMap(5))
    }
}
