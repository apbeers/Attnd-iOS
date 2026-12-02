// CountdownTextTests.swift
// AttndTests
//
// Countdowns (CountdownText.swift): attnd-web docs/shared/screens.md §5, the same cases as Android's
// `CountdownTextTest`.

import XCTest
@testable import Attnd

final class CountdownTextTests: XCTestCase {

    private func check(_ seconds: Int, _ text: String?, _ spoken: String?, line: UInt = #line) {
        XCTAssertEqual(CountdownText.format(seconds: seconds), text, line: line)
        XCTAssertEqual(CountdownText.accessibilityLabel(seconds: seconds), spoken, line: line)
    }

    func testFormatAndSpokenLabel() {
        check(0, nil, nil)
        check(-5, nil, nil)
        check(1, "0:01", "1 second")
        check(59, "0:59", "59 seconds")
        check(845, "14:05", "14 minutes 5 seconds")
        check(3_600, "1:00:00", "1 hour")
        check(8_045, "2:14:05", "2 hours 14 minutes 5 seconds")
        check(86_399, "23:59:59", "23 hours 59 minutes 59 seconds")
        check(86_400, "1d 0h 0m", "1 day")
        check(86_460, "1d 0h 1m", "1 day 1 minute")
        check(274_350, "3d 4h 12m", "3 days 4 hours 12 minutes")
        check(604_740, "6d 23h 59m", "6 days 23 hours 59 minutes")
        check(604_800, "7 days", "7 days")
        check(3_896_340, "45 days", "45 days")
        check(34_560_000, "400 days", "400 days")
    }

    func testSecondsRoundUp() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(CountdownText.seconds(from: now, to: now.addingTimeInterval(0.3)), 1)
        XCTAssertEqual(CountdownText.seconds(from: now, to: now.addingTimeInterval(10)), 10)
        XCTAssertEqual(CountdownText.seconds(from: now, to: now.addingTimeInterval(-0.5)), 0)
    }

    func testNextTick() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func tick(_ left: TimeInterval) -> TimeInterval? {
            CountdownText.nextTick(from: now, to: now.addingTimeInterval(left))?.timeIntervalSince(now)
        }
        XCTAssertEqual(tick(8_045.5)!, 0.5, accuracy: 0.001)
        XCTAssertEqual(tick(274_350)!, 31, accuracy: 0.001)
        XCTAssertEqual(tick(3_896_340)!, 8_341, accuracy: 0.001)
        XCTAssertEqual(tick(86_400)!, 1, accuracy: 0.001)
        XCTAssertNil(tick(0))
    }
}
