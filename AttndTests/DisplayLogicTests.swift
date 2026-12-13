// DisplayLogicTests.swift
// AttndTests
//
// The pure logic behind the server-driven display config: schedule grouping
// (by day in the event's time zone, by location, now/next), location grouping,
// search, map clustering and framing, fold-avoiding overlay insets, and the
// offline media cache rules (API-007: file names, prefetch set, pruning, sniffing).

import XCTest
@testable import Attnd

final class DisplayLogicTests: XCTestCase {

    private func date(_ iso: String) -> Date {
        guard let d = ISODate.parse(iso) else { fatalError("bad fixture date \(iso)") }
        return d
    }

    private func item(_ id: Int, _ start: String?, end: String? = nil, location: Int? = nil,
                      locationName: String? = nil, tags: [String] = []) -> ScheduleItem {
        ScheduleItem(
            id: id, name: "Item \(id)",
            startTime: start.map(date), endTime: end.map(date),
            locationId: location, locationName: locationName, tags: tags
        )
    }

    private let chicago = TimeZone(identifier: "America/Chicago")!
    private let utc = TimeZone(identifier: "UTC")!

    // MARK: - By day

    func testByDay_GroupsInEventTimeZone() {
        // 23:30 Chicago on the 14th is the 15th in UTC.
        let items = [
            item(1, "2026-11-14T23:30:00-06:00"),
            item(2, "2026-11-15T01:00:00-06:00"),
            item(3, "2026-11-15T10:00:00-06:00"),
        ]
        let chicagoDays = ScheduleGrouping.byDay(items, timeZone: chicago)
        XCTAssertEqual(chicagoDays.map { $0.items.map(\.id) }, [[1], [2, 3]])

        // In UTC all three are on the 15th (05:30Z, 07:00Z, 16:00Z).
        let utcDays = ScheduleGrouping.byDay(items, timeZone: utc)
        XCTAssertEqual(utcDays.map { $0.items.map(\.id) }, [[1, 2, 3]])
    }

    func testByDay_SortsDaysAndPutsUndatedLast() {
        let items = [
            item(1, "2026-11-15T10:00:00-06:00"),
            item(2, nil),
            item(3, "2026-11-14T10:00:00-06:00"),
        ]
        let sections = ScheduleGrouping.byDay(items, timeZone: chicago)
        XCTAssertEqual(sections.map { $0.items.map(\.id) }, [[3], [1], [2]])
        XCTAssertEqual(sections.last?.id, "day-tba")
        XCTAssertEqual(Set(sections.map(\.id)).count, sections.count, "section ids are unique")
    }

    // MARK: - Timeline

    func testTimeline_SingleSectionInServerOrder() {
        let items = [item(2, "2026-11-14T10:00:00Z"), item(1, "2026-11-14T11:00:00Z")]
        let sections = ScheduleGrouping.timeline(items)
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].items.map(\.id), [2, 1])
        XCTAssertTrue(ScheduleGrouping.timeline([]).isEmpty)
    }

    // MARK: - By location

    func testByLocation_OrganizerOrder_UnknownThenGeneral() {
        let locations = [Location(id: 20, name: "Stage B"), Location(id: 10, name: "Stage A")]
        let items = [
            item(1, "2026-11-14T10:00:00Z", location: 10),
            item(2, "2026-11-14T11:00:00Z"),
            item(3, "2026-11-14T12:00:00Z", location: 20),
            item(4, "2026-11-14T13:00:00Z", location: 99, locationName: "Hidden tent"),
            item(5, "2026-11-14T14:00:00Z", location: 10),
        ]
        let sections = ScheduleGrouping.byLocation(items, locations: locations)
        XCTAssertEqual(sections.map(\.title), ["Stage B", "Stage A", "Hidden tent", "General"])
        XCTAssertEqual(sections[1].items.map(\.id), [1, 5])
        XCTAssertEqual(sections[3].items.map(\.id), [2])
    }

    // MARK: - Now / next

    func testNowNext_Buckets() {
        let now = date("2026-11-14T12:00:00Z")
        let items = [
            item(1, "2026-11-14T10:00:00Z", end: "2026-11-14T11:00:00Z"), // ended
            item(2, "2026-11-14T11:30:00Z", end: "2026-11-14T13:00:00Z"), // happening
            item(3, "2026-11-14T11:30:00Z"),                              // happening (default 1h)
            item(4, "2026-11-14T13:30:00Z"),                              // up next (< 2h)
            item(5, "2026-11-14T14:00:00Z"),                              // up next (exactly 2h)
            item(6, "2026-11-14T15:00:00Z"),                              // later
            item(7, nil),                                                 // later (TBA)
            item(8, "2026-11-14T10:30:00Z"),                              // ended (default 1h)
        ]
        let sections = ScheduleGrouping.nowNext(items, now: now)
        XCTAssertEqual(sections.map(\.id), ["now", "next", "later"])
        XCTAssertEqual(sections[0].items.map(\.id), [2, 3])
        XCTAssertEqual(sections[1].items.map(\.id), [4, 5])
        XCTAssertEqual(sections[2].items.map(\.id), [6, 7])
    }

    func testNowNext_OmitsEmptySections() {
        let now = date("2026-11-14T12:00:00Z")
        let sections = ScheduleGrouping.nowNext([item(1, "2026-11-14T20:00:00Z")], now: now)
        XCTAssertEqual(sections.map(\.id), ["later"])
        XCTAssertTrue(ScheduleGrouping.nowNext([], now: now).isEmpty)
    }

    func testSections_DispatchesOnStyle() {
        let items = [item(1, "2026-11-14T10:00:00Z", location: 1)]
        let locs = [Location(id: 1, name: "A")]
        let now = date("2026-11-14T09:00:00Z")
        XCTAssertEqual(ScheduleGrouping.sections(for: items, style: .timeline, now: now, timeZone: utc, locations: locs).first?.id, "timeline")
        XCTAssertEqual(ScheduleGrouping.sections(for: items, style: .byLocation, now: now, timeZone: utc, locations: locs).first?.id, "loc-1")
        XCTAssertEqual(ScheduleGrouping.sections(for: items, style: .nowNext, now: now, timeZone: utc, locations: locs).first?.id, "next")
    }

    // MARK: - Timing

    func testHasEnded_UsesEndTimeOrDefaultDuration() {
        let now = date("2026-11-14T12:00:00Z")
        XCTAssertTrue(ScheduleTiming.hasEnded(item(1, "2026-11-14T10:00:00Z"), at: now))
        XCTAssertFalse(ScheduleTiming.hasEnded(item(2, "2026-11-14T10:00:00Z", end: "2026-11-14T13:00:00Z"), at: now))
        XCTAssertFalse(ScheduleTiming.hasEnded(item(3, nil), at: now))
    }

    // MARK: - Locations

    func testLocationsByCategory() {
        let locations = [
            Location(id: 1, name: "Grill", category: "Food"),
            Location(id: 2, name: "Info"),
            Location(id: 3, name: "Main", category: "Stage"),
            Location(id: 4, name: "Tacos", category: "Food"),
            Location(id: 5, name: "Shop", category: "Merch"),
        ]
        let sections = LocationGrouping.byCategory(locations, categoryOrder: ["Stage", "Food"])
        XCTAssertEqual(sections.map(\.title), ["Stage", "Food", "Merch", "Other"])
        XCTAssertEqual(sections[1].locations.map(\.id), [1, 4])
        XCTAssertEqual(sections[3].locations.map(\.id), [2])
    }

    func testCategoriesAndFilter() {
        let locations = [Location(id: 1, name: "A", category: "Food"), Location(id: 2, name: "B", category: "Stage"),
                         Location(id: 3, name: "C", category: "Food")]
        XCTAssertEqual(LocationGrouping.categories([], locations: locations), ["Food", "Stage"])
        XCTAssertEqual(LocationGrouping.categories(["Stage"], locations: locations), ["Stage"])
        XCTAssertEqual(LocationGrouping.filter(locations, category: "Food").map(\.id), [1, 3])
        XCTAssertEqual(LocationGrouping.filter(locations, category: nil).count, 3)
    }

    // MARK: - Search

    func testSearch() {
        let loc = Location(id: 1, name: "Café Olé", snippet: "Coffee", category: "Food")
        XCTAssertTrue(SearchMatching.matches(loc, query: "cafe"))
        XCTAssertTrue(SearchMatching.matches(loc, query: "food"))
        XCTAssertTrue(SearchMatching.matches(loc, query: "  "))
        XCTAssertFalse(SearchMatching.matches(loc, query: "stage"))

        let it = item(1, nil, locationName: "Main Stage", tags: ["Music"])
        XCTAssertTrue(SearchMatching.matches(it, query: "music"))
        XCTAssertTrue(SearchMatching.matches(it, query: "main"))
        XCTAssertFalse(SearchMatching.matches(it, query: "food"))
    }

    // MARK: - Map

    func testClustering_GroupsNearbyAndSplitsWhenZoomedIn() {
        let locations = [
            Location(id: 1, name: "A", latitude: 32.7500, longitude: -97.3300),
            Location(id: 2, name: "B", latitude: 32.7501, longitude: -97.3301),
            Location(id: 3, name: "C", latitude: 32.9000, longitude: -97.1000),
            Location(id: 4, name: "No coords"),
            Location(id: 5, name: "Zero", latitude: 0, longitude: 0),
        ]
        let zoomedOut = MapClustering.clusters(for: locations, latitudeDelta: 1, longitudeDelta: 1)
        XCTAssertEqual(zoomedOut.reduce(0) { $0 + $1.locations.count }, 3, "no pin without a real coordinate")
        XCTAssertTrue(zoomedOut.contains { Set($0.locations.map(\.id)) == [1, 2] })

        let zoomedIn = MapClustering.clusters(for: locations, latitudeDelta: 0.0001, longitudeDelta: 0.0001)
        XCTAssertEqual(zoomedIn.count, 3)
        XCTAssertTrue(zoomedIn.allSatisfy(\.isSingle))
        XCTAssertEqual(Set(zoomedIn.map(\.id)).count, zoomedIn.count)

        XCTAssertEqual(MapClustering.unclustered(locations).map(\.id), ["loc-1", "loc-2", "loc-3"])
    }

    func testRegionFitting() throws {
        let coords = [Coordinate(latitude: 10, longitude: 20), Coordinate(latitude: 12, longitude: 24)]
        let region = try XCTUnwrap(MapRegionMath.fitting(coords))
        XCTAssertEqual(region.center, Coordinate(latitude: 11, longitude: 22))
        XCTAssertGreaterThanOrEqual(region.latitudeDelta, 2)
        XCTAssertGreaterThanOrEqual(region.longitudeDelta, 4)
        XCTAssertNil(MapRegionMath.fitting([]))

        let single = try XCTUnwrap(MapRegionMath.fitting([Coordinate(latitude: 1, longitude: 1)]))
        XCTAssertEqual(single.latitudeDelta, MapRegionMath.minimumDelta)
    }

    func testFilterRegionFramesWhatIsLeft() throws {
        XCTAssertNil(MapRegionMath.filterRegion([]))
        let one = Coordinate(latitude: 32.75, longitude: -97.33)
        let single = try XCTUnwrap(MapRegionMath.filterRegion([one]))
        XCTAssertEqual(single.center, one)
        XCTAssertEqual(single.latitudeDelta, MapRegionMath.streetLevelDelta)
        let two = try XCTUnwrap(MapRegionMath.filterRegion([one, Coordinate(latitude: 32.76, longitude: -97.32)]))
        XCTAssertEqual(two.latitudeDelta, 0.016, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(two.longitudeDelta, MapRegionMath.minimumDelta * 1.5)
    }

    func testInitialRegion_FitAllVersusStreetLevel() throws {
        let event = Coordinate(latitude: 32.75, longitude: -97.33)
        let pins = [Coordinate(latitude: 32.70, longitude: -97.40), Coordinate(latitude: 32.80, longitude: -97.20)]
        let fit = try XCTUnwrap(MapRegionMath.initialRegion(fitAll: true, event: event, locations: pins))
        XCTAssertGreaterThan(fit.latitudeDelta, 0.1)
        let street = try XCTUnwrap(MapRegionMath.initialRegion(fitAll: false, event: event, locations: pins))
        XCTAssertEqual(street.center, event)
        XCTAssertEqual(street.latitudeDelta, MapRegionMath.streetLevelDelta)
        // Each falls back to the other.
        XCTAssertEqual(MapRegionMath.initialRegion(fitAll: false, event: nil, locations: pins)?.center, fit.center)
        XCTAssertEqual(MapRegionMath.initialRegion(fitAll: true, event: event, locations: [])?.center, event)
        XCTAssertNil(MapRegionMath.initialRegion(fitAll: true, event: nil, locations: []))
    }

    // MARK: - Reserved regions

    func testInsets_NoReservedRegions() {
        let insets = ReservedRegionLayout.insets(container: CGSize(width: 800, height: 600), avoiding: [])
        XCTAssertEqual(insets, .init())
    }

    func testInsets_VerticalFold_UsesTrailingSide() {
        // Open wide: a 20pt hinge down the middle.
        let insets = ReservedRegionLayout.insets(
            container: CGSize(width: 800, height: 600),
            avoiding: [CGRect(x: 390, y: 0, width: 20, height: 600)]
        )
        XCTAssertEqual(insets.leading, 410)
        XCTAssertEqual(insets.trailing, 0)
        XCTAssertEqual(insets.top, 0)
    }

    func testInsets_VerticalStripNearTrailingEdge_UsesLeadingSide() {
        let insets = ReservedRegionLayout.insets(
            container: CGSize(width: 800, height: 400),
            avoiding: [CGRect(x: 760, y: 100, width: 40, height: 200)]
        )
        XCTAssertEqual(insets.leading, 0)
        XCTAssertEqual(insets.trailing, 40)
    }

    func testInsets_TopCameraHousing_PushesBelow() {
        let insets = ReservedRegionLayout.insets(
            container: CGSize(width: 400, height: 800),
            avoiding: [CGRect(x: 150, y: 0, width: 100, height: 30)]
        )
        XCTAssertEqual(insets.top, 30)
        XCTAssertEqual(insets.bottom, 0)
    }

    func testInsets_HorizontalFoldAcrossMiddle_IsIgnored() {
        // Open tall: overlays are anchored to the top and bottom edges and never cross it.
        let insets = ReservedRegionLayout.insets(
            container: CGSize(width: 400, height: 800),
            avoiding: [CGRect(x: 0, y: 390, width: 400, height: 20)]
        )
        XCTAssertEqual(insets, .init())
    }

    func testInsets_RegionOutsideContainer_IsIgnored() {
        let insets = ReservedRegionLayout.insets(
            container: CGSize(width: 400, height: 800),
            avoiding: [CGRect(x: 500, y: 0, width: 20, height: 800)]
        )
        XCTAssertEqual(insets, .init())
    }

    /// Why `ReservedRegionAvoiding` measures the space offered, never its padded content (the
    /// build 214 watchdog kill, Dec 10, 2026): an 80 pt overlay under a 30 pt camera housing gets
    /// a 30 pt top inset; padded, its content no longer fits, a container that grows to fit
    /// (centred, so the housing moves down in its coordinates) sees the housing across its middle
    /// and drops the inset, and the content fits again: the insets flip on every layout pass.
    func testInsets_DependOnTheMeasuredContainer_SoTheProbeMustMeasureTheProposal() {
        let proposed = ReservedRegionLayout.insets(
            container: CGSize(width: 400, height: 80),
            avoiding: [CGRect(x: 150, y: 0, width: 100, height: 30)]
        )
        XCTAssertEqual(proposed.top, 30)
        // Grown 60 pt to fit, centred: the housing sits 30 pt lower in its coordinates.
        let grown = ReservedRegionLayout.insets(
            container: CGSize(width: 400, height: 140),
            avoiding: [CGRect(x: 150, y: 30, width: 100, height: 30)]
        )
        XCTAssertEqual(grown, .init())
    }

    func testInsets_RoundedUpToWholePoints() {
        let insets = ReservedRegionLayout.Insets(top: 29.0000001, leading: 410.4, bottom: 0.004, trailing: 12)
        XCTAssertEqual(insets.rounded(), .init(top: 29, leading: 411, bottom: 0, trailing: 12))
    }

    func testRegionUpdateGate_AppliesUpToTheLimitThenTripsOnceThenHolds() {
        var gate = RegionUpdateGate()
        for i in 0..<RegionUpdateGate.maxChanges {
            XCTAssertEqual(gate.decide(at: 100 + Double(i) * 0.01), .apply)
        }
        XCTAssertEqual(gate.decide(at: 100.5), .trip)
        XCTAssertEqual(gate.decide(at: 100.6), .hold)
        XCTAssertEqual(gate.decide(at: 100.99), .hold)
        // A new window: changes apply again.
        XCTAssertEqual(gate.decide(at: 101.0), .apply)
    }

    func testRegionUpdateGate_NormalFoldAndRotationChangesAlwaysApply() {
        var gate = RegionUpdateGate()
        // Unfold, fold, rotate: a few changes seconds apart.
        for t in [10.0, 12.5, 13.6, 20.0, 20.9, 40.0] {
            XCTAssertEqual(gate.decide(at: t), .apply)
        }
    }

    func testRegionUpdateGate_ClockGoingBackStartsANewWindow() {
        var gate = RegionUpdateGate()
        for _ in 0..<RegionUpdateGate.maxChanges { _ = gate.decide(at: 50) }
        XCTAssertEqual(gate.decide(at: 50), .trip)
        XCTAssertEqual(gate.decide(at: 10), .apply)
    }


    // MARK: - Offline media cache (API-007)

    func testMediaFileName_StablePerURLWithSaneExtension() throws {
        let a = try XCTUnwrap(URL(string: "https://res.cloudinary.com/x/image/upload/v1/stage.JPG"))
        let name = MediaCache.fileName(for: a)
        XCTAssertEqual(name, MediaCache.fileName(for: a), "stable")
        XCTAssertTrue(name.hasSuffix(".jpg"))
        XCTAssertEqual(name.count, 64 + 4, "sha256 hex + extension")
        let b = try XCTUnwrap(URL(string: "https://example.com/image?id=5"))
        XCTAssertTrue(MediaCache.fileName(for: b).hasSuffix(".bin"))
        XCTAssertNotEqual(MediaCache.fileName(for: b), MediaCache.fileName(for: URL(string: "https://example.com/image?id=6")!))
        let weird = try XCTUnwrap(URL(string: "https://example.com/file.reallylongext"))
        XCTAssertTrue(MediaCache.fileName(for: weird).hasSuffix(".bin"))
    }

    func testMediaReferencedURLs_LogosImagesThenFlyer_Deduplicated() throws {
        let logo = URL(string: "https://attnd.app/media/logo.png")!
        let img = URL(string: "https://attnd.app/media/a.jpg")!
        let flyer = URL(string: "https://attnd.app/media/flyer.pdf")!
        var event = Event(id: 1, name: "E", eventCode: "E")
        event.logoUrl = logo
        event.flyerUrl = flyer
        var display = DisplayConfig.default
        display.logoUrl = logo
        let locations = [
            Location(id: 1, name: "A", imageUrl: img),
            Location(id: 2, name: "B"),
            Location(id: 3, name: "C", imageUrl: img),
            Location(id: 4, name: "D", imageUrl: URL(string: "file:///etc/passwd")),
        ]
        let bundle = EventBundle(event: event, display: display, locations: locations)
        XCTAssertEqual(MediaCache.referencedURLs(for: bundle), [logo, img, flyer])
        XCTAssertEqual(MediaCache.referencedURLs(event: nil, display: .default, locations: []), [])
    }

    func testMediaReferencedURLs_SkipLiveGooglePhotos_API031() {
        let live = URL(string: "https://attnd.app/img/places/9/")!
        let own = URL(string: "https://attnd.app/media/b.jpg")!
        let locations = [Location(id: 9, name: "A", imageUrl: live), Location(id: 10, name: "B", imageUrl: own)]
        XCTAssertEqual(MediaCache.referencedURLs(event: nil, display: .default, locations: locations), [own])
    }

    func testMediaNeedsDownload_MissingOrStale() {
        let now = date("2026-11-14T12:00:00Z")
        XCTAssertTrue(MediaCache.needsDownload(existing: nil, now: now))
        let fresh = MediaCache.CachedFile(name: "a", bytes: 1, modified: now.addingTimeInterval(-3600))
        XCTAssertFalse(MediaCache.needsDownload(existing: fresh, now: now))
        let stale = MediaCache.CachedFile(name: "a", bytes: 1, modified: now.addingTimeInterval(-2 * 86_400))
        XCTAssertTrue(MediaCache.needsDownload(existing: stale, now: now))
    }

    func testMediaPrune_UnreferencedFirstThenLargestOverBudget() {
        let t = date("2026-11-14T12:00:00Z")
        let files = [
            MediaCache.CachedFile(name: "old", bytes: 10, modified: t),
            MediaCache.CachedFile(name: "big", bytes: 60, modified: t),
            MediaCache.CachedFile(name: "mid", bytes: 30, modified: t),
            MediaCache.CachedFile(name: "small", bytes: 5, modified: t),
        ]
        let referenced: Set<String> = ["big", "mid", "small"]
        XCTAssertEqual(MediaCache.filesToDelete(files, referenced: referenced, maxTotalBytes: 1000), ["old"])
        XCTAssertEqual(MediaCache.filesToDelete(files, referenced: referenced, maxTotalBytes: 40), ["old", "big"])
        XCTAssertEqual(MediaCache.filesToDelete(files, referenced: referenced, maxTotalBytes: 4), ["old", "big", "mid", "small"])
        XCTAssertEqual(MediaCache.filesToDelete([], referenced: referenced), [])
    }

    func testMediaSniffMIMEType() {
        XCTAssertEqual(MediaCache.sniffMIMEType(Data("%PDF-1.7".utf8)), "application/pdf")
        XCTAssertEqual(MediaCache.sniffMIMEType(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])), "image/png")
        XCTAssertEqual(MediaCache.sniffMIMEType(Data([0xFF, 0xD8, 0xFF, 0xE0])), "image/jpeg")
        XCTAssertEqual(MediaCache.sniffMIMEType(Data("GIF89a".utf8)), "image/gif")
        XCTAssertEqual(MediaCache.sniffMIMEType(Data("RIFF\u{0}\u{0}\u{0}\u{0}WEBPVP8 ".utf8)), "image/webp")
        XCTAssertEqual(MediaCache.sniffMIMEType(Data([0, 0, 0, 0x18] + Array("ftypheic".utf8))), "image/heic")
        XCTAssertNil(MediaCache.sniffMIMEType(Data("<html>".utf8)))
        XCTAssertNil(MediaCache.sniffMIMEType(Data()))
    }

    // MARK: - A place's events (Places disclosure)

    func testPlaceEvents_UpcomingInStartOrder() {
        let now = date("2026-11-14T14:00:00-06:00")
        let schedule = [
            item(1, "2026-11-14T19:00:00-06:00", location: 5),
            item(2, "2026-11-14T10:00:00-06:00", end: "2026-11-14T11:00:00-06:00", location: 5), // ended
            item(3, "2026-11-14T13:30:00-06:00", end: "2026-11-14T15:00:00-06:00", location: 5), // now
            item(4, nil, location: 5),                                                            // no time
            item(5, "2026-11-14T15:00:00-06:00", location: 6),                                    // elsewhere
        ]
        let events = PlaceEvents.make(locationId: 5, schedule: schedule, now: now)
        XCTAssertEqual(events?.items.map(\.id), [3, 1, 4])
        XCTAssertEqual(events?.allEnded, false)
        XCTAssertEqual(events?.toggleTitle, "3 events")
        XCTAssertEqual(PlaceEvents.make(locationId: 6, schedule: schedule, now: now)?.toggleTitle, "1 event")
    }

    func testPlaceEvents_EndedOnlyWhenNothingIsAhead() {
        let now = date("2026-11-15T23:00:00-06:00")
        let schedule = [
            item(2, "2026-11-14T12:00:00-06:00", location: 5),
            item(1, "2026-11-14T10:00:00-06:00", location: 5),
        ]
        let events = PlaceEvents.make(locationId: 5, schedule: schedule, now: now)
        XCTAssertEqual(events?.items.map(\.id), [1, 2])
        XCTAssertEqual(events?.allEnded, true)
        XCTAssertEqual(events?.toggleTitle, "2 ended")
        XCTAssertNil(PlaceEvents.make(locationId: 9, schedule: schedule, now: now), "no items → no disclosure")
    }

    // MARK: - Walking map (place detail)

    func testPlaceWalkMap_OnlyWithinWalkingRange() {
        XCTAssertTrue(PlaceWalkMap.shows(distanceMeters: 600, screenshotMode: false))
        XCTAssertTrue(PlaceWalkMap.shows(distanceMeters: 8_000, screenshotMode: false))
        XCTAssertFalse(PlaceWalkMap.shows(distanceMeters: 8_001, screenshotMode: false), "farther: the button")
        XCTAssertFalse(PlaceWalkMap.shows(distanceMeters: 10, screenshotMode: false), "here: no walk")
        XCTAssertFalse(PlaceWalkMap.shows(distanceMeters: nil, screenshotMode: false), "no permission or fix")
        XCTAssertFalse(PlaceWalkMap.shows(distanceMeters: 600, screenshotMode: true))
    }

    func testPlaceWalkMap_FramesUserPlaceAndLine() {
        let user = Coordinate(latitude: 41.0, longitude: -87.0)
        let place = Coordinate(latitude: 41.01, longitude: -87.0)
        let bend = Coordinate(latitude: 41.005, longitude: -87.02)
        let region = PlaceWalkMap.region(user: user, destination: place, line: [user, bend, place])
        XCTAssertEqual(region?.center.latitude ?? 0, 41.005, accuracy: 1e-9)
        XCTAssertEqual(region?.center.longitude ?? 0, -87.01, accuracy: 1e-9)
        XCTAssertEqual(region?.latitudeDelta ?? 0, 0.016, accuracy: 1e-9)
        XCTAssertEqual(region?.longitudeDelta ?? 0, 0.032, accuracy: 1e-9)
    }

    // MARK: - Fold posture (iPhone Duo)

    func testFoldPosture() {
        let size = CGSize(width: 951, height: 669)
        XCTAssertEqual(FoldPosture.of(container: size, folds: []), .flat)
        // A horizontal fold across the middle: tabletop.
        XCTAssertEqual(FoldPosture.of(container: size, folds: [CGRect(x: 0, y: 320, width: 951, height: 24)]),
                       .tabletop(foldMinY: 320, foldMaxY: 344))
        // A vertical fold: book.
        let tall = CGSize(width: 669, height: 951)
        XCTAssertEqual(FoldPosture.of(container: tall, folds: [CGRect(x: 322, y: 0, width: 24, height: 951)]),
                       .book(foldMinX: 322, foldMaxX: 346))
        // A small strip at the edge (not a fold across the screen): flat.
        XCTAssertEqual(FoldPosture.of(container: size, folds: [CGRect(x: 0, y: 0, width: 951, height: 30)]), .flat)
    }

    func testOverlappingClusters_OnlyPinsThatTouch() {
        let near = [
            Location(id: 1, name: "A", latitude: 41.8800, longitude: -87.6300),
            Location(id: 2, name: "B", latitude: 41.8801, longitude: -87.6301),
            Location(id: 3, name: "C", latitude: 41.8850, longitude: -87.6300),
            Location(id: 4, name: "No pin"),
        ]
        // 0.02° tall over 700 pt: 24 pt ≈ 0.0007°, so A and B overlap, C doesn't.
        let clusters = MapClustering.overlapping(for: near, latitudeDelta: 0.02, longitudeDelta: 0.02)
        XCTAssertEqual(clusters.map { $0.locations.map(\.id) }, [[1, 2], [3]])
        // Zoomed in, nothing merges.
        XCTAssertEqual(MapClustering.overlapping(for: near, latitudeDelta: 0.001, longitudeDelta: 0.001).count, 3)
    }

    func testRoutePulse() {
        let line = [Coordinate(latitude: 0, longitude: 0), Coordinate(latitude: 0, longitude: 1), Coordinate(latitude: 1, longitude: 1)]
        XCTAssertEqual(RoutePulse.point(along: line, fraction: 0), line[0])
        XCTAssertEqual(RoutePulse.point(along: line, fraction: 0.5)?.longitude ?? 0, 1, accuracy: 0.01)
        XCTAssertEqual(RoutePulse.point(along: line, fraction: 1), line[2])
        XCTAssertNil(RoutePulse.point(along: [], fraction: 0.5))
        XCTAssertEqual(RoutePulse.fraction(elapsed: 3), 0.5, accuracy: 0.0001)
        XCTAssertEqual(RoutePulse.opacity(0), 0)
        XCTAssertEqual(RoutePulse.opacity(0.5), 1)
    }

    func testSwipeDismissRule() {
        XCTAssertEqual(SwipeDismissRule.offset(for: -30), -30)
        XCTAssertEqual(SwipeDismissRule.offset(for: 50), 10)
        XCTAssertEqual(SwipeDismissRule.offset(for: 500), 24)
        XCTAssertTrue(SwipeDismissRule.dismisses(translation: -20, predicted: -20, height: 60))
        XCTAssertFalse(SwipeDismissRule.dismisses(translation: -10, predicted: -20, height: 60))
        XCTAssertTrue(SwipeDismissRule.dismisses(translation: -5, predicted: -90, height: 60), "a fast flick")
        XCTAssertFalse(SwipeDismissRule.dismisses(translation: 20, predicted: 40, height: 60))
    }

    // MARK: Screenshot mode

    func testScreenshotSeedPicksNowThenLaterSetsElsewhere() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func item(_ id: Int, _ start: Double, _ minutes: Double, place: Int?) -> ScheduleItem {
            ScheduleItem(id: id, name: "Set \(id)", startTime: now.addingTimeInterval(start * 60),
                         endTime: now.addingTimeInterval((start + minutes) * 60), locationId: place)
        }
        let schedule = [
            item(1, -30, 60, place: 10),   // on now
            item(2, 10, 30, place: 11),    // starts before 1 ends: skipped
            item(3, 30, 30, place: 10),    // same place as 1: skipped
            item(4, 40, 30, place: 12),
            item(5, 80, 30, place: nil),   // no place: skipped
            item(6, 90, 30, place: 10),
            item(7, 130, 30, place: 11),
            item(8, 170, 30, place: 12),   // a fifth: over the limit
            ScheduleItem(id: 9, name: "No time", locationId: 12),
        ]
        let locations = [Location(id: 10, name: "A", imageUrl: URL(string: "https://example.org/a.jpg")),
                         Location(id: 13, name: "D"),
                         Location(id: 14, name: "E", imageUrl: URL(string: "https://example.org/e.jpg"))]
        let seed = ScreenshotMode.seed(schedule: schedule, locations: locations, now: now)
        XCTAssertEqual(seed.items, [1, 4, 6, 7])
        XCTAssertEqual(seed.place, 14, "a place with a photo that none of the sets is at")
        // After the event: nothing on now or later.
        XCTAssertEqual(ScreenshotMode.seed(schedule: schedule, locations: [], now: now.addingTimeInterval(86_400)).items, [])
    }

    func testScreenshotScreens() {
        let mode = ScreenshotMode(arguments: ["AttndScreenshotMode": "YES", "AttndScreen": "live-activity"], environment: [:])
        XCTAssertEqual(mode?.screen, .liveActivity)
        XCTAssertEqual(ScreenshotMode.Screen.home.tab, .home)
        XCTAssertEqual(ScreenshotMode.Screen.assistant.tab, .home)
        XCTAssertTrue(ScreenshotMode.Screen.assistant.seedsMySchedule)
        XCTAssertFalse(ScreenshotMode.Screen.schedule.seedsMySchedule, "the existing screens stay as they were")
        XCTAssertEqual(ScreenshotMode.Screen(rawValue: "live-activity-preview"), .liveActivityPreview)
        // "See it work" story states.
        XCTAssertEqual(ScreenshotMode.Screen.walk.tab, .map)
        XCTAssertTrue(ScreenshotMode.Screen.walk.showsPosition)
        XCTAssertFalse(ScreenshotMode.Screen.map.showsPosition)
        XCTAssertEqual(ScreenshotMode.Screen.heart.tab, .schedule)
        XCTAssertTrue(ScreenshotMode.Screen.wrap.drawsLockScreen)
        XCTAssertEqual(ScreenshotMode.turns(for: .ask), ["Tacos near the main stage"])
        let story = ScreenshotMode(arguments: ["AttndScreenshotMode": "YES", "AttndScreen": "urgent",
                                               "AttndStoryClock": "15:00", "AttndStoryOpens": "10:30"], environment: [:])
        XCTAssertEqual(story?.storyClock, StoryClock(clockMinutes: 900, opensMinutes: 630))
        XCTAssertNil(mode?.storyClock, "no clock: the store screenshots")
    }

    // MARK: Story clock (the same cases as Android's StoryClockTest)

    func testStoryClockParsesMinutes() {
        XCTAssertEqual(StoryClock.minutes("13:05"), 785)
        XCTAssertEqual(StoryClock.minutes("9:30"), 570)
        XCTAssertNil(StoryClock.minutes("24:00"))
        XCTAssertNil(StoryClock.minutes("13:5"))
        XCTAssertNil(StoryClock.minutes(nil))
        XCTAssertNil(StoryClock(clock: "nope", opens: "10:30"))
        XCTAssertEqual(StoryClock(clock: "13:00", opens: nil)?.opens, 600)
    }

    func testStoryClockShift() {
        let chicago = TimeZone(identifier: "America/Chicago")!
        let start = Date(timeIntervalSince1970: 1_796_180_400)  // Dec 2, 2026 03:00 UTC = Dec 1 21:00 in Chicago
        let clock = StoryClock(clockMinutes: 780, opensMinutes: 630)  // 13:00, opens 10:30
        // A day later than the event's day: the shown date moves a day; -5:20 shows "now" as 13:00.
        XCTAssertEqual(clock.shift(eventStart: start, timeZone: chicago, now: Date(timeIntervalSince1970: 1_796_235_600)),
                       StoryClock.Shift(delta: 46_200, secondsFromGMT: -19_200))
        // The same day, seconds past the minute: rounded so "now" never reads a minute early.
        XCTAssertEqual(clock.shift(eventStart: start, timeZone: chicago, now: Date(timeIntervalSince1970: 1_796_155_651)),
                       StoryClock.Shift(delta: -33_780, secondsFromGMT: -25_620))
        // An offset beyond ±18 h: no shift.
        let kiritimati = TimeZone(identifier: "Pacific/Kiritimati")!
        let late = StoryClock(clockMinutes: 1320, opensMinutes: 600)
        XCTAssertNil(late.shift(eventStart: Date(timeIntervalSince1970: 1_796_241_600), timeZone: kiritimati,
                                now: Date(timeIntervalSince1970: 1_796_266_800)))
    }

    func testStoryClockRebasesTheBundle() {
        let start = Date(timeIntervalSince1970: 1_796_180_400)
        let now = Date(timeIntervalSince1970: 1_796_235_600)
        let bundle = EventBundle(
            event: Event(id: 1, name: "Fest", eventCode: "FEST", startTime: start, endTime: start.addingTimeInterval(36_000),
                         timeZoneIdentifier: "America/Chicago"),
            schedule: [ScheduleItem(id: 1, name: "Set", startTime: start.addingTimeInterval(7200),
                                    endTime: start.addingTimeInterval(11_700), locationId: 3)],
            notifications: [AppNotification(id: 1, title: "Welcome", sendTime: start.addingTimeInterval(300)),
                            AppNotification(id: 2, title: "Later", sendTime: start.addingTimeInterval(19_200))]
        )
        let rebased = StoryClock(clockMinutes: 780, opensMinutes: 630).apply(to: bundle, now: now)
        let zone = rebased.event.timeZone
        XCTAssertEqual(zone.secondsFromGMT(), -19_200)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func clock(_ date: Date?) -> String {
            let c = calendar.dateComponents([.hour, .minute], from: date!)
            return String(format: "%02d:%02d", c.hour!, c.minute!)
        }
        XCTAssertEqual(clock(rebased.event.startTime), "10:30")
        XCTAssertEqual(clock(rebased.schedule[0].startTime), "12:30")
        XCTAssertEqual(clock(rebased.schedule[0].endTime), "13:45")
        XCTAssertEqual(clock(now), "13:00")
        XCTAssertEqual(rebased.notifications.map(\.id), [1], "not sent yet at the story time")
    }

    func testWrapSeedPicksTheDaysLastSets() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func item(_ id: Int, _ start: Double, _ minutes: Double, place: Int?) -> ScheduleItem {
            ScheduleItem(id: id, name: "Set \(id)", startTime: now.addingTimeInterval(start * 60),
                         endTime: now.addingTimeInterval((start + minutes) * 60), locationId: place)
        }
        let schedule = [
            item(1, -15, 30, place: 10),    // still on: not ended
            item(2, -90, 75, place: 11),    // ends 15 min ago: the last
            item(3, -120, 75, place: 12),   // overlaps 2: skipped
            item(4, -180, 75, place: 11),   // same place as 2: skipped
            item(5, -200, 75, place: 10),
            item(6, -300, 75, place: 12),
            item(7, -400, 75, place: 13),   // a fourth: over the limit
            item(8, -60, 30, place: nil),   // no place: skipped
        ]
        XCTAssertEqual(ScreenshotMode.wrapSeed(schedule: schedule, now: now), [6, 5, 2])
    }
}
