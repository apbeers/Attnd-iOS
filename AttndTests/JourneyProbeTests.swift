// JourneyProbeTests.swift
// AttndTests
//
// The customer journey's probe (JourneyProbe.swift): the run's device ids and the state file the
// runner (scripts/ci/journey.py) reads.

import XCTest
@testable import Attnd

final class JourneyProbeTests: XCTestCase {

    func testPrefixMustBeTheRunsCIPrefix() {
        XCTAssertTrue(JourneyProbe.isValidPrefix("ci-journey-98d3210e6b82-"))
        XCTAssertFalse(JourneyProbe.isValidPrefix("ci-journey-98d3210e6b82"))   // no trailing dash
        XCTAssertFalse(JourneyProbe.isValidPrefix("ci-ios-1-"))                 // not a journey
        XCTAssertFalse(JourneyProbe.isValidPrefix("ci-journey-a b-"))
        XCTAssertFalse(JourneyProbe.isValidPrefix("ci-journey-" + String(repeating: "a", count: 40) + "-"))
    }

    func testDeviceIdKeepsAStoredJourneyIdAndOtherwiseMakesOne() {
        let prefix = "ci-journey-abc123-"
        XCTAssertEqual(JourneyProbe.deviceId(stored: "ci-journey-abc123-ios-1234abcd", prefix: prefix, appClip: false,
                                             make: { "X" }), "ci-journey-abc123-ios-1234abcd")
        XCTAssertEqual(JourneyProbe.deviceId(stored: "6F1C-REAL-PHONE", prefix: prefix, appClip: false,
                                             make: { "0A1B2C3D-4E5F-6789" }), "ci-journey-abc123-ios-0a1b2c3d")
        XCTAssertEqual(JourneyProbe.deviceId(stored: nil, prefix: prefix, appClip: true, make: { "FFEE-DDCC-BBAA" }),
                       "ci-journey-abc123-ios-clip-ffeeddcc")
    }

    func testStateUsesSnakeCaseKeys() throws {
        var state = JourneyProbe.State(reason: "bundle", writtenAt: "2026-12-08T12:00:00Z", launch: "3",
                                       deviceId: "ci-journey-abc123-ios-1", appClip: false)
        state.event = JourneyProbe.EventInfo(id: 7, code: "LANTERN", name: "Lantern Nights", timeZone: "America/Chicago")
        state.contentVersion = 12
        state.schedule = [JourneyProbe.item(ScheduleItem(id: 3, name: "Set", startTime: Date(timeIntervalSince1970: 0)))]
        state.notifications = [JourneyProbe.note(AppNotification(id: 4, title: "Gates", priority: .urgent))]
        state.myScheduleItems = [3]
        let json = try XCTUnwrap(JourneyProbe.encode(state).flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
        XCTAssertEqual(json["content_version"] as? Int, 12)
        XCTAssertEqual(json["device_id"] as? String, "ci-journey-abc123-ios-1")
        XCTAssertEqual((json["event"] as? [String: Any])?["code"] as? String, "LANTERN")
        XCTAssertEqual(((json["schedule"] as? [[String: Any]])?.first)?["start_time"] as? String, "1970-01-01T00:00:00Z")
        XCTAssertEqual(((json["notifications"] as? [[String: Any]])?.first)?["priority"] as? String, "urgent")
        XCTAssertEqual(json["my_schedule_items"] as? [Int], [3])
    }

    func testCommandNeedsAnIdAndAScreen() {
        XCTAssertEqual(JourneyProbe.command(from: Data(#"{"id":"3","screen":"places"}"#.utf8)),
                       JourneyProbe.Command(id: "3", screen: "places"))
        XCTAssertNil(JourneyProbe.command(from: Data(#"{"id":"","screen":"places"}"#.utf8)))
        XCTAssertNil(JourneyProbe.command(from: Data(#"{"id":"3"}"#.utf8)))
        XCTAssertNil(JourneyProbe.command(from: Data("{\"id\":\"3\",\"scr".utf8)))  // mid-write
        var state = JourneyProbe.State(reason: "command", writtenAt: "", launch: nil, deviceId: "d", appClip: false)
        state.command = "3"
        let json = JourneyProbe.encode(state).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        XCTAssertEqual(json?["command"] as? String, "3")
    }

    func testPushesKeepTheNewestTwenty() {
        var notes = JourneyProbe.Notes()
        for i in 0..<25 { notes.note(JourneyProbe.Push(kind: "content_updated", eventId: 1, contentVersion: i, at: "")) }
        XCTAssertEqual(notes.pushes.count, 20)
        XCTAssertEqual(notes.pushes.first?.contentVersion, 5)
    }
}
