// LiveActivityScreenshotView.swift
// Attnd (app and App Clip; screenshot mode only)
//
// The `live-activity-preview` App Store screenshot (ScreenshotMode): the Live Activity's own Lock
// Screen view (LiveActivityViews.swift, the same view the widget extension draws) with the content
// the real activity would have, on a Lock Screen–style background: a wallpaper gradient, the time
// and date in the event's time zone, and the activity on a frosted platter. It is the fallback
// for when the capture script can't lock the simulator to capture the real Lock Screen
// (scripts/ci/screenshots.sh). Light appearance; no status bar (the Lock Screen shows no clock
// there, and the simulator's is overridden to 9:41).

import SwiftUI
import UIKit

struct LiveActivityScreenshotView: View {
    let activity: LiveActivityViewContext

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    clock(context.date)
                        .padding(.top, max(proxy.safeAreaInsets.top, 20) + 28)
                    LockScreenActivityView(context: activity)
                        .frame(maxWidth: 420)
                        .background(.regularMaterial, in: .rect(cornerRadius: 24))
                        // graph: reads live_activity.follows, live_activity.location_id, live_activity.stale_text, schedule[].name, schedule[].start_time, locations[].name
                        .storyElement("live.activity")
                        .padding(.horizontal, 16)
                        .padding(.top, 44)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background { wallpaper.ignoresSafeArea() }
        }
        .environment(\.colorScheme, .light)
        .statusBarHidden(true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lock Screen with the Live Activity")
    }

    /// The date over the large time, in the event's time zone.
    private func clock(_ now: Date) -> some View {
        let zone = TimeZone(identifier: activity.attributes.timeZoneIdentifier) ?? .current
        var date = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        date.timeZone = zone
        var time = Date.FormatStyle.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()
        time.timeZone = zone
        return VStack(spacing: 0) {
            Text(now.formatted(date))
                .font(.title3.weight(.semibold))
            Text(ClockText.unpadded(now.formatted(time), locale: .current))
                .font(.system(size: 96, weight: .bold, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }

    /// A soft wallpaper in the brand's purples and a warm evening tone.
    private var wallpaper: some View {
        LinearGradient(
            colors: [
                Color(red: 0.26, green: 0.12, blue: 0.53),
                Color(red: 0.48, green: 0.31, blue: 0.84),
                Color(red: 0.93, green: 0.55, blue: 0.47),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

// MARK: - Story element boxes ("See it work")

/// The frames of the views tagged with `storyElement(_:)` in screenshot mode, written next to the ready
/// marker as `Documents/attnd-story-elements.json`: `[{"id", "x", "y", "w", "h"}]` in percent of the key
/// window (the capture's coordinates; attnd-web docs/web/see-it-work-story.md). The capture script copies
/// it beside the screenshot; the story's highlight boxes come from it.
@MainActor
final class StoryElements {
    static let shared = StoryElements()
    private var frames: [String: CGRect] = [:]

    func set(_ id: String, _ frame: CGRect) {
        frames[id] = frame
    }

    /// Writes the visible frames (in the window, not empty), or nothing outside screenshot mode.
    func write() {
        guard ScreenshotMode.isActive,
              let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
                .appendingPathComponent("attnd-story-elements.json") else { return }
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let bounds = window?.bounds, bounds.width > 0, bounds.height > 0 else { return }
        let rows: [[String: Any]] = frames.sorted { $0.key < $1.key }.compactMap { id, frame in
            let visible = frame.intersection(bounds)
            guard !visible.isNull, visible.width > 1, visible.height > 1 else { return nil }
            func percent(_ value: CGFloat, _ total: CGFloat) -> Double { (Double(value / total) * 10_000).rounded() / 100 }
            return ["id": id, "x": percent(visible.minX, bounds.width), "y": percent(visible.minY, bounds.height),
                    "w": percent(visible.width, bounds.width), "h": percent(visible.height, bounds.height)]
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
        } catch {
            AppLog.caught(error, .ui, "story_elements_write", level: .notice)
        }
    }
}

extension View {
    /// "See it work": reports this view's frame for the story's highlight boxes (`StoryElements`);
    /// nothing outside screenshot mode.
    func storyElement(_ id: String) -> some View {
        modifier(StoryElementModifier(id: id, active: true))
    }

    /// The same for one view of many that share an id (a list's first row): only where `when` is true.
    func storyElement(_ id: String, when active: Bool) -> some View {
        modifier(StoryElementModifier(id: id, active: active))
    }
}

private struct StoryElementModifier: ViewModifier {
    let id: String
    let active: Bool

    func body(content: Content) -> some View {
        if active, ScreenshotMode.isActive {
            content.onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                StoryElements.shared.set(id, frame)
            }
        } else {
            content
        }
    }
}
