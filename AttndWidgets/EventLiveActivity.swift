// EventLiveActivity.swift
// AttndWidgets, AttndClipWidgets (widget extensions)
//
// "Follow on Lock Screen": the event's Live Activity (shared spec §8). The app starts and
// updates it (LiveFollowController); the server only pushes urgent announcements (API-011).
//
// Now and Next are always shown together (owner, Nov 21, 2026): Now = My schedule's entry in
// progress, else what's on at the event ("At the event"); Next = My schedule's next entry, else
// the event's. Between entries "Free until 3:00 · Next: X at Y"; before the gates "Gates open
// 10:00 · First: X". An urgent announcement always comes first.
//
//   - Lock Screen (and StandBy): urgent block, Now (progress that ticks by itself), Next
//     (place, start time, live countdown, "↗ 0.4 mi · 8 min walk" from the last position, which
//     the app computed: the activity can't read location), "Then: X", buttons Skip and Map.
//     No Add / heart button (owner).
//   - Dynamic Island: compact leading = Now's name (short), trailing = Next's countdown (or its
//     clock time where the island is narrow, iPhone Duo's vertical island); minimal = a progress
//     ring; expanded = Now on top, Next with countdown, direction and walk, then the buttons.
//     The compact trailing region is never empty (iOS 27–27.2 layout bug on iPhone Duo).
//   - Apple Watch Smart Stack and CarPlay: the small family, two lines (Now / Next).
//
// Colours (API-023, `attributes.theme`): primary for progress, buttons and the island's tint,
// secondary for soft backgrounds, tertiary for highlights (the "Now" label, the countdown), each
// with its light and dark variant; without a theme the event's accent, else the brand purple.
// Urgent stays red.
//
// Countdowns and progress use `Text(timerInterval:)` / `ProgressView(timerInterval:)`, so they
// keep ticking between updates. Links (`widgetURL`, `Link`) are `attnd-live://event/<id>/…`
// (LiveActivityLink), routed by the app. Buttons are LiveActivityIntents that run in the app.
// Times are shown in the EVENT's time zone.
//
// The views themselves are in Attnd/LiveActivityViews.swift (shared with the app, which draws the
// Lock Screen view for the store screenshot's fallback); they read `LiveActivityViewContext`.

import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct EventLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: EventActivityAttributes.self) { context in
            LockScreenActivityView(context: .init(context))
                .activitySystemActionForegroundColor(ActivityPalette(context.attributes, dark: false).primary)
                .widgetURL(ActivityStyle.primaryURL(.init(context)))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ExpandedLeadingView(context: .init(context))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ExpandedTrailingView(context: .init(context))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedBottomView(context: .init(context))
                }
            } compactLeading: {
                CompactLeadingSelector(context: .init(context))
            } compactTrailing: {
                CompactTrailingSelector(context: .init(context))
            } minimal: {
                MinimalView(context: .init(context))
            }
            .widgetURL(ActivityStyle.primaryURL(.init(context)))
            // The island is always dark.
            .keylineTint(ActivityPalette(context.attributes, dark: true).primary)
        }
        // Apple Watch Smart Stack and CarPlay use the small family.
        .supplementalActivityFamilies([.small])
    }
}

extension LiveActivityViewContext {
    init(_ context: ActivityViewContext<EventActivityAttributes>) {
        self.init(attributes: context.attributes, state: context.state, isStale: context.isStale)
    }
}

#if DEBUG
// Previews: Lock Screen and the island's presentations, with and without a theme.
private let previewAttributes = EventActivityAttributes(
    eventId: 1, eventName: "Prairie Fest", accentHex: "#431F86",
    timeZoneIdentifier: "America/Chicago", dayStart: .now,
    theme: .init(light: .init(primary: "#0B6E4F", secondary: "#CDEBDD", tertiary: "#C4471B"),
                 dark: .init(primary: "#5FD3A6", secondary: "#173B2E", tertiary: "#FF9A6B"))
)

private let previewState = EventActivityAttributes.ContentState(
    current: .init(id: 2, name: "Juniper Lane", location: "Main Stage", locationId: 10,
                   start: .now.addingTimeInterval(-1200), end: .now.addingTimeInterval(1800)),
    next: .init(id: 4, name: "Midnight Choir", location: "Barn Stage", locationId: 11,
                start: .now.addingTimeInterval(2400), end: .now.addingTimeInterval(6000)),
    after: .init(id: 5, name: "Late Set", start: .now.addingTimeInterval(9000)),
    walkMinutesToNext: 8, nowSource: "event", nextSource: "schedule",
    nextPoint: 1, nextDistance: "0.4 mi", nextDirectionLabel: "Northeast, 0.4 miles"
)

// Every Lock Screen state, to check the 160 pt limit (also at larger Dynamic Type in the canvas).
private let previewGap = EventActivityAttributes.ContentState(
    next: .init(id: 7, name: "Hot sauce contest", location: "Taco Loco", locationId: 12,
                start: .now.addingTimeInterval(1860), end: .now.addingTimeInterval(5400)),
    after: .init(id: 8, name: "Band: The Crossroads", start: .now.addingTimeInterval(12_600)),
    walkMinutesToNext: 8, followsHearts: true, nextSource: "schedule", freeUntil: .now.addingTimeInterval(1860),
    nextPoint: 1, nextDistance: "0.4 mi", nextDirectionLabel: "Northeast, 0.4 miles"
)

private let previewGates = EventActivityAttributes.ContentState(
    next: .init(id: 1, name: "Gates open", start: .now.addingTimeInterval(3600)),
    after: .init(id: 2, name: "Juniper Lane", start: .now.addingTimeInterval(7200)),
    opensAt: .now.addingTimeInterval(3600)
)

private var previewUrgent: EventActivityAttributes.ContentState {
    var state = previewState
    state.urgent = .init(id: 9, title: "Main Stage closed: storm on the way",
                         body: "Head to the Barn Stage; sets move there from 3 PM. Stay away from the trees.",
                         sentAt: "2026-11-21T19:40:00Z")
    return state
}

private let previewWrap = EventActivityAttributes.ContentState(dayComplete: true, completedCount: 6)

/// Started on join, two days ahead, nothing in My schedule yet (batch 7).
private var previewJoined: EventActivityAttributes.ContentState {
    var state = EventActivityAttributes.ContentState(
        next: .init(id: 1, name: "Juniper Lane", location: "Main Stage", start: .now.addingTimeInterval(2 * 86_400)),
        nextSource: "event"
    )
    state.hint = "Tap ♥ on anything and it shows here"
    return state
}

#Preview("Lock Screen", as: .content, using: previewAttributes) {
    EventLiveActivity()
} contentStates: {
    previewState
    previewGap
    previewGates
    previewUrgent
    previewWrap
    previewJoined
}

#Preview("Compact", as: .dynamicIsland(.compact), using: previewAttributes) {
    EventLiveActivity()
} contentStates: {
    previewState
}

#Preview("Expanded", as: .dynamicIsland(.expanded), using: previewAttributes) {
    EventLiveActivity()
} contentStates: {
    previewState
}
#endif
