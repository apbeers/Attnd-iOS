// CountdownText.swift
// Attnd (app + App Clip)
//
// Pure, unit-tested countdown text (attnd-web docs/shared/screens.md §5, the same cases as Android's
// `CountdownText`, tests `CountdownTextTests`): "14:05" / "2:14:05" under a day, "3d 4h 12m" up to 7 days,
// "45 days" after; the spoken label with the units spelled out; and when the text next changes, so the
// views (`CountdownLabel` in Components/AssistantCards.swift) redraw only then. Foundation only (the Linux
// harness runs it).

import Foundation

enum CountdownText {
    static let day = 86_400
    static let week = 7 * 86_400

    /// The time left rounded up to whole seconds (≤ 0 once `target` is reached). A microsecond of slack so a
    /// tick that lands on a whole second isn't pushed up by floating-point error.
    static func seconds(from now: Date, to target: Date) -> Int {
        Int((target.timeIntervalSince(now) - 0.000_001).rounded(.up))
    }

    /// "0:59", "14:05", "2:14:05" under a day; "3d 4h 12m" up to 7 days; "45 days" after; nil at 0 or less.
    static func format(seconds: Int) -> String? {
        guard seconds > 0 else { return nil }
        let (d, h, m, s) = parts(seconds)
        if seconds >= week { return "\(d) days" }
        if seconds >= day { return "\(d)d \(h)h \(m)m" }
        let ss = s < 10 ? "0\(s)" : "\(s)"
        if h > 0 { return "\(h):\(m < 10 ? "0\(m)" : "\(m)"):\(ss)" }
        return "\(m):\(ss)"
    }

    /// The units spelled out, zeros left out: "45 days", "3 days 4 hours 12 minutes", "2 hours 14 minutes
    /// 5 seconds", "1 day"; nil at 0 or less.
    static func accessibilityLabel(seconds: Int) -> String? {
        guard seconds > 0 else { return nil }
        let (d, h, m, s) = parts(seconds)
        let units: [(Int, String)]
        if seconds >= week {
            units = [(d, "day")]
        } else if seconds >= day {
            units = [(d, "day"), (h, "hour"), (m, "minute")]
        } else {
            units = [(h, "hour"), (m, "minute"), (s, "second")]
        }
        return units.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }.joined(separator: " ")
    }

    /// When the text next changes (each second under a day, each minute up to 7 days, each day after); nil
    /// once `target` is reached.
    static func nextTick(from now: Date, to target: Date) -> Date? {
        let s = seconds(from: now, to: target)
        guard s > 0 else { return nil }
        let next: Int
        if s >= week {
            next = s / day * day - 1
        } else if s >= day {
            next = s / 60 * 60 - 1
        } else {
            next = s - 1
        }
        return target.addingTimeInterval(-TimeInterval(next))
    }

    private static func parts(_ seconds: Int) -> (Int, Int, Int, Int) {
        (seconds / day, seconds % day / 3600, seconds % 3600 / 60, seconds % 60)
    }
}
