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
            Text(now.formatted(time))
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
