// EventSearchTests.swift
// AttndTests
//
// Local event search (EventSearch): the cases shared with the Android app. A fixed `now`
// (Saturday Nov 14, 2026, 2:00 PM in America/Chicago) and an event in America/Chicago.

import XCTest
@testable import Attnd

private func date(_ iso: String) -> Date {
    guard let d = ISODate.parse(iso) else { fatalError("bad fixture date \(iso)") }
    return d
}

final class EventSearchTests: XCTestCase {

    /// Saturday, Nov 14, 2026, 2:00 PM CST.
    private let now = date("2026-11-14T14:00:00-06:00")

    private let bundle: EventBundle = {
        let event = Event(
            id: 7, name: "Fall Fest", eventCode: "FALL26",
            description: "Music, food and fun by the river.",
            address: "100 Main St, Chicago",
            startTime: date("2026-11-14T08:00:00-06:00"),
            endTime: date("2026-11-15T18:00:00-06:00"),
            timeZoneIdentifier: "America/Chicago"
        )
        let locations = [
            Location(id: 1, name: "Main Stage", snippet: "Live music all day", category: "Stages",
                     latitude: 41.88, longitude: -87.63),
            Location(id: 2, name: "Food Court", snippet: "Tacos & more", category: "Food",
                     latitude: 41.881, longitude: -87.631),
            // No coordinates: never on the map, still searchable.
            Location(id: 3, name: "Café Lumière", snippet: "Coffee and pastries", category: "Food"),
            Location(id: 4, name: "Plaza", latitude: 41.882, longitude: -87.632),
        ]
        let schedule = [
            // Happening now (1:30–3:00 PM).
            ScheduleItem(id: 1, name: "Roaming Mariachi", description: "Strolling band",
                         startTime: date("2026-11-14T13:30:00-06:00"), endTime: date("2026-11-14T15:00:00-06:00"),
                         locationId: 4, locationName: "Plaza", tags: ["music"]),
            // Next (3:00–4:00 PM).
            ScheduleItem(id: 2, name: "Taco Tasting",
                         startTime: date("2026-11-14T15:00:00-06:00"), endTime: date("2026-11-14T16:00:00-06:00"),
                         locationId: 2, locationName: "Food Court"),
            // Tonight, later (7:00–9:00 PM).
            ScheduleItem(id: 3, name: "Evening Concert",
                         startTime: date("2026-11-14T19:00:00-06:00"), endTime: date("2026-11-14T21:00:00-06:00"),
                         locationId: 1, locationName: "Main Stage", tags: ["music"]),
            // Ended this morning.
            ScheduleItem(id: 4, name: "Morning Yoga",
                         startTime: date("2026-11-14T08:00:00-06:00"), endTime: date("2026-11-14T09:00:00-06:00"),
                         locationId: 4, locationName: "Plaza"),
            // Tomorrow, no location ("General").
            ScheduleItem(id: 5, name: "Sunday Brunch",
                         startTime: date("2026-11-15T10:00:00-06:00"), endTime: date("2026-11-15T11:30:00-06:00")),
            // Tonight, no end time (assumed 1 h).
            ScheduleItem(id: 6, name: "Late Show", startTime: date("2026-11-14T20:30:00-06:00"),
                         locationId: 1, locationName: "Main Stage"),
        ]
        let notifications = [
            AppNotification(id: 1, title: "Gates open", body: "The north entrance is open now.",
                            sendTime: date("2026-11-14T08:00:00-06:00")),
            AppNotification(id: 2, title: "Rain plan", body: "The concert moves to the big tent.",
                            sendTime: date("2026-11-14T12:00:00-06:00")),
        ]
        return EventBundle(event: event, categories: ["Stages", "Food"], locations: locations,
                           schedule: schedule, notifications: notifications)
    }()

    private func search(_ query: String) -> [EventSearchResult] {
        EventSearch.search(bundle, query: query, now: now)
    }

    private func targets(_ query: String) -> [SearchTarget] {
        search(query).map(\.target)
    }

    // MARK: - Rich context (API-018)

    func testPerformerNamesAndGenresAreSearched() {
        var withContext = bundle
        withContext.schedule[2].context = ScheduleItemContext(
            about: "An evening of bluegrass.",
            performers: [Performer(name: "Hazel Creek", bio: "A fiddle band from Austin.", genres: ["bluegrass", "Americana"])]
        )
        let find: (String) -> [SearchTarget] = { EventSearch.search(withContext, query: $0, now: self.now).map(\.target) }
        XCTAssertEqual(find("hazel creek").first, .scheduleItem(3), "performer name")
        XCTAssertEqual(find("americana").first, .scheduleItem(3), "genre")
        XCTAssertEqual(find("fiddle").first, .scheduleItem(3), "bio")
        XCTAssertFalse(targets("hazel").contains(.scheduleItem(3)), "nothing without context")
    }

    // MARK: - Text matching

    func testAccentFolding_CafeFindsCafe() {
        XCTAssertEqual(targets("cafe").first, .location(3))
        XCTAssertEqual(targets("CAFÉ LUMIERE").first, .location(3))
    }

    func testPrefix_MariFindsRoamingMariachi() {
        let results = search("mari")
        XCTAssertEqual(results.first?.target, .scheduleItem(1))
        // "Mari" of "Roaming Mariachi" is emphasised.
        XCTAssertEqual(results.first?.titleHighlights, [8..<12])
    }

    func testAndAcrossFields_TacoFood() {
        let found = targets("taco food")
        XCTAssertTrue(found.contains(.scheduleItem(2)), "name + location name")
        XCTAssertTrue(found.contains(.location(2)), "name + snippet")
        XCTAssertFalse(found.contains(.location(3)), "Food category but no taco")
        XCTAssertFalse(found.contains(.scheduleItem(1)))
    }

    func testTypo_Mariachy() {
        XCTAssertEqual(targets("mariachy"), [.scheduleItem(1)])
        // Short tokens never match by typo.
        XCTAssertTrue(targets("tacx").isEmpty)
    }

    func testPunctuationAndAmpersandAreSpaces() {
        XCTAssertTrue(targets("tacos&more").contains(.location(2)))
        XCTAssertTrue(targets("food-court").contains(.location(2)))
    }

    // MARK: - Time words (America/Chicago)

    func testNow_OnlyItemsInProgress() {
        XCTAssertEqual(targets("now"), [.scheduleItem(1)])
        XCTAssertEqual(targets("happening now"), [.scheduleItem(1)])
    }

    func testNext_StartingWithinTwoHours() {
        XCTAssertEqual(targets("next"), [.scheduleItem(2)])
        XCTAssertEqual(targets("up next"), [.scheduleItem(2)])
        XCTAssertEqual(targets("soon"), [.scheduleItem(2)])
    }

    func testTonight() {
        XCTAssertEqual(Set(targets("tonight")), [.scheduleItem(3), .scheduleItem(6)])
    }

    func testTodayAndTomorrow() {
        XCTAssertEqual(Set(targets("today")), [.scheduleItem(1), .scheduleItem(2), .scheduleItem(3), .scheduleItem(4), .scheduleItem(6)])
        XCTAssertEqual(targets("tomorrow"), [.scheduleItem(5)])
    }

    func testClockTimes() {
        XCTAssertEqual(targets("7pm"), [.scheduleItem(3)])
        XCTAssertEqual(targets("7 pm"), [.scheduleItem(3)])
        XCTAssertEqual(targets("19:00"), [.scheduleItem(3)])
        // In progress at 3:30 PM (and nothing around 3:30 AM).
        XCTAssertEqual(targets("3:30"), [.scheduleItem(2)])
        // Starting within 30 minutes after it.
        XCTAssertEqual(Set(targets("8:15pm")), [.scheduleItem(3), .scheduleItem(6)])
        XCTAssertEqual(targets("noon"), [])
        XCTAssertEqual(targets("10am"), [.scheduleItem(5)])
    }

    func testWeekdays() {
        let saturday: Set<SearchTarget> = [.scheduleItem(1), .scheduleItem(2), .scheduleItem(3), .scheduleItem(4), .scheduleItem(6)]
        XCTAssertEqual(Set(targets("saturday")), saturday)
        XCTAssertEqual(Set(targets("sat")), saturday)
        XCTAssertEqual(targets("sunday"), [.scheduleItem(5)])
    }

    func testTimeWordsOnly_ExcludeOtherKinds() {
        // "now" is also in a notification's body, but a time-only query lists schedule items only.
        XCTAssertFalse(targets("now").contains(.notification(1)))
    }

    func testMixed_MusicTonight() {
        // Time words filter schedule items; other kinds still match the words.
        let musicTonight = targets("music tonight")
        XCTAssertEqual(musicTonight.first, .scheduleItem(3))
        XCTAssertEqual(musicTonight.filter { $0.kind == .scheduleItem }, [.scheduleItem(3)])
        XCTAssertEqual(targets("food 3pm"), [.scheduleItem(2), .location(2), .location(3), .event(7)])
    }

    // MARK: - Ranking

    func testRanking_NowNextLaterEnded() {
        var shuffled = bundle
        shuffled.schedule = [
            ScheduleItem(id: 13, name: "Drum Show", startTime: date("2026-11-14T09:00:00-06:00"), endTime: date("2026-11-14T10:00:00-06:00")),
            ScheduleItem(id: 12, name: "Drum Show", startTime: date("2026-11-14T19:00:00-06:00"), endTime: date("2026-11-14T20:00:00-06:00")),
            ScheduleItem(id: 11, name: "Drum Show", startTime: date("2026-11-14T15:00:00-06:00"), endTime: date("2026-11-14T16:00:00-06:00")),
            ScheduleItem(id: 10, name: "Drum Show", startTime: date("2026-11-14T13:00:00-06:00"), endTime: date("2026-11-14T15:00:00-06:00")),
        ]
        let results = EventSearch.search(shuffled, query: "drum", now: now)
        XCTAssertEqual(results.map(\.target), [.scheduleItem(10), .scheduleItem(11), .scheduleItem(12), .scheduleItem(13)])
        XCTAssertEqual(results.map(\.timeLabel), [.now, .next, nil, .ended])
    }

    func testRanking_ExactNameBeforeDescriptionMatch() {
        // The location named "Main Stage" before the items held there.
        let found = targets("main stage")
        XCTAssertEqual(found.first, .location(1))
        XCTAssertTrue(found.contains(.scheduleItem(3)))
    }

    func testTieBreak_KindOrderThenTitle() {
        // "music": two schedule items (tag) and Main Stage (snippet); schedule items come first.
        let found = targets("music")
        XCTAssertEqual(Array(found.prefix(2)).map(\.kind), [.scheduleItem, .scheduleItem])
        XCTAssertTrue(found.contains(.location(1)))
    }

    // MARK: - Edge cases

    func testEmptyQuery_NoResults() {
        XCTAssertTrue(search("").isEmpty)
        XCTAssertTrue(search("   ").isEmpty)
        XCTAssertTrue(search("&-!").isEmpty)
    }

    func testItemWithoutLocation_General() {
        let result = search("brunch").first
        XCTAssertEqual(result?.target, .scheduleItem(5))
        XCTAssertTrue(result?.subtitle.hasSuffix("· General") ?? false, result?.subtitle ?? "")
    }

    func testLocationWithoutCoordinates_IsFound() {
        XCTAssertEqual(targets("lumiere"), [.location(3)])
    }

    func testNotificationBodyMatch() {
        XCTAssertEqual(targets("entrance"), [.notification(1)])
        XCTAssertEqual(targets("rain").first, .notification(2))
    }

    func testEventByCode() {
        XCTAssertEqual(targets("fall26"), [.event(7)])
    }

    func testSubtitles() {
        XCTAssertEqual(search("taco tasting").first?.subtitle.hasSuffix("· Food Court"), true)
        XCTAssertEqual(search("food court").first?.subtitle, "Food · Tacos & more")
        XCTAssertTrue(search("gates").first?.subtitle.contains("The north entrance") ?? false)
    }

    // MARK: - Parsing helpers

    func testClockMinutes() {
        XCTAssertEqual(EventSearch.clockMinutes("3pm", suffix: nil), [15 * 60])
        XCTAssertEqual(EventSearch.clockMinutes("12am", suffix: nil), [0])
        XCTAssertEqual(EventSearch.clockMinutes("12pm", suffix: nil), [12 * 60])
        XCTAssertEqual(EventSearch.clockMinutes("3:30", suffix: nil), [3 * 60 + 30, 15 * 60 + 30])
        XCTAssertEqual(EventSearch.clockMinutes("12:30", suffix: nil), [30, 12 * 60 + 30])
        XCTAssertEqual(EventSearch.clockMinutes("3p.m", suffix: nil), [15 * 60])
        XCTAssertEqual(EventSearch.clockMinutes("3", suffix: "p.m"), [15 * 60])
        XCTAssertEqual(EventSearch.clockMinutes("3p", suffix: nil), [15 * 60])
        XCTAssertEqual(EventSearch.clockMinutes("15:00", suffix: nil), [15 * 60])
        XCTAssertEqual(EventSearch.clockMinutes("3", suffix: "pm"), [15 * 60])
        XCTAssertNil(EventSearch.clockMinutes("3", suffix: nil), "a bare number is not a time")
        XCTAssertNil(EventSearch.clockMinutes("pizza", suffix: nil))
        XCTAssertNil(EventSearch.clockMinutes("25:00", suffix: nil))
    }

    func testEditDistance() {
        XCTAssertTrue(EventSearch.isWithinOneEdit("mariachy", "mariachi"))
        XCTAssertTrue(EventSearch.isWithinOneEdit("concrt", "concert"))
        XCTAssertTrue(EventSearch.isWithinOneEdit("concerts", "concert"))
        XCTAssertFalse(EventSearch.isWithinOneEdit("concret", "concert"), "a transposition is two edits")
    }

    func testKeywordsFromQuestion() {
        XCTAssertEqual(EventSearch.keywords(fromQuestion: "When is the Mariachi?"), "mariachi?")
        XCTAssertEqual(EventSearch.keywords(fromQuestion: "What's on tonight"), "tonight")
        XCTAssertTrue(EventSearch.looksLikeQuestion("where can I get tacos"))
        XCTAssertFalse(EventSearch.looksLikeQuestion("tacos"))
    }

    func testSearchTargetReferences() {
        XCTAssertEqual(SearchTarget.scheduleItem(12).reference, "s12")
        XCTAssertEqual(SearchTarget.notification(5).reference, "n5")
    }

    // MARK: - Shared cases: the same fixture and assertions as Android `EventSearchTest` (shared…)

    /// "Night Fest", Sat Nov 14 10:00 – Sun Nov 15 22:00 in America/Chicago; now Sat 1:00 PM.
    private let sharedNow = date("2026-11-14T13:00:00-06:00")

    private let shared: EventBundle = {
        let event = Event(
            id: 50, name: "Night Fest", eventCode: "NF26", description: "", address: "",
            startTime: date("2026-11-14T10:00:00-06:00"),
            endTime: date("2026-11-15T22:00:00-06:00"),
            timeZoneIdentifier: "America/Chicago"
        )
        func item(_ id: Int, _ name: String, _ start: String, _ end: String, location: Int? = nil, locationName: String? = nil) -> ScheduleItem {
            ScheduleItem(id: id, name: name, startTime: date(start), endTime: date(end), locationId: location, locationName: locationName)
        }
        let schedule = [
            item(101, "Sun Stage Warmup", "2026-11-14T12:00:00-06:00", "2026-11-14T14:00:00-06:00", location: 201, locationName: "Sun Stage"),  // now
            item(102, "Early Set", "2026-11-14T14:00:00-06:00", "2026-11-14T15:00:00-06:00"),  // next
            item(103, "Night Owl Set", "2026-11-14T23:30:00-06:00", "2026-11-15T00:45:00-06:00"),  // across midnight
            item(104, "Brunch", "2026-11-15T12:30:00-06:00", "2026-11-15T13:30:00-06:00"),
            item(105, "Éclair Talk", "2026-11-15T18:00:00-06:00", "2026-11-15T19:00:00-06:00"),
            item(106, "Eclipse Talk", "2026-11-15T18:00:00-06:00", "2026-11-15T19:00:00-06:00"),
            item(10, "Zed", "2026-11-15T20:00:00-06:00", "2026-11-15T21:00:00-06:00"),
            item(9, "Zed", "2026-11-15T20:00:00-06:00", "2026-11-15T21:00:00-06:00"),
            // After the event's end date: its day is searched for clock times too.
            item(111, "Afterparty", "2026-11-16T01:00:00-06:00", "2026-11-16T02:00:00-06:00"),
        ]
        return EventBundle(event: event, categories: ["Food", "Stages"],
                           locations: [Location(id: 201, name: "Sun Stage", snippet: "", category: "Stages")],
                           schedule: schedule, notifications: [])
    }()

    private func sharedTargets(_ query: String) -> [SearchTarget] {
        EventSearch.search(shared, query: query, now: sharedNow).map(\.target)
    }

    private func sharedItems(_ query: String) -> Set<Int> {
        Set(sharedTargets(query).compactMap { if case .scheduleItem(let id) = $0 { return id } else { return nil } })
    }

    func testSharedWeekdayAbbreviationThatIsAWord() {
        // "sun" is a word in the content (Sun Stage), so it is text here, not Sunday.
        XCTAssertEqual(sharedTargets("sun stage"), [.scheduleItem(101), .location(201)])
        XCTAssertEqual(sharedItems("sunday"), [104, 105, 106, 9, 10])
    }

    func testSharedDayWordsMatchTheStartDay() {
        // The set across midnight starts on Saturday: it is Saturday's and tonight's, not Sunday's.
        XCTAssertEqual(sharedItems("saturday"), [101, 102, 103])
        XCTAssertEqual(sharedItems("tonight"), [103])
        XCTAssertEqual(sharedItems("sunday 12:30am"), [])
        XCTAssertEqual(sharedItems("saturday 11:30pm"), [103])
    }

    func testSharedTimeWordsOfOneKindAreAlternatives() {
        XCTAssertEqual(sharedItems("now next"), [101, 102])
        XCTAssertEqual(sharedItems("saturday sunday"), [101, 102, 103, 104, 105, 106, 9, 10])
        XCTAssertEqual(sharedItems("12:30pm 6pm"), [101, 104, 105, 106])
    }

    func testSharedClockTimes() {
        XCTAssertEqual(sharedItems("midnight"), [103])
        // 12:30 without am/pm is 00:30 and 12:30.
        XCTAssertEqual(sharedItems("12:30"), [101, 103, 104])
        XCTAssertEqual(sharedItems("12:30pm"), [101, 104])
        XCTAssertEqual(sharedItems("2p"), [102])
        XCTAssertEqual(sharedItems("2 p.m."), [102])
        XCTAssertEqual(sharedItems("2 pm"), [102])
        // The window is [time, time + 30 min): Early Set starts at 2:00, outside 1:30's.
        XCTAssertEqual(sharedItems("1:30pm"), [101])
        // The days a schedule item starts on count as event days.
        XCTAssertEqual(sharedItems("1am"), [111])
    }

    func testSharedTieBreakKindThenNormalisedTitleThenId() {
        XCTAssertEqual(sharedTargets("talk"), [.scheduleItem(105), .scheduleItem(106)])
        XCTAssertEqual(sharedTargets("zed"), [.scheduleItem(9), .scheduleItem(10)])
    }

    func testSharedEventCodeWeighsLikeTheName() {
        let results = EventSearch.search(shared, query: "nf26", now: sharedNow)
        XCTAssertEqual(results.map(\.target), [.event(50)])
        XCTAssertEqual(results.first?.score, 12)
    }

    func testSharedSuggestions() {
        // Happening now / Up next only while something is; categories the locations use.
        XCTAssertEqual(EventSearch.suggestions(shared, now: sharedNow).map(\.query), ["now", "next", "Stages"])
        XCTAssertEqual(EventSearch.suggestions(shared, now: date("2026-11-17T06:00:00-06:00")).map(\.query), ["Stages"])
    }

    func testLocationTagsWeighTwo() {
        var tagged = bundle
        tagged.locations[1].tags = ["bbq", "kid-friendly"]
        let results = EventSearch.search(tagged, query: "kid friendly", now: now)
        XCTAssertEqual(results.map(\.target), [.location(2)])
        // Tag weight 2 × exact 4 per token.
        XCTAssertEqual(results.first?.score, 16)
    }
}
