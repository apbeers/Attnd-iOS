// AssistantOpen.swift
// Attnd (app and App Clip; pure, unit tested in AssistantOpenTests)
//
// API-037, Ask Attnd knows what's open (attnd-web docs/shared/assistant-open.md): when the floating button
// opens the chat, the app records what was on screen: the item detail → `schedule_item`, the place detail or
// an open map pin card → `location`, an update → `update`, otherwise `tab` with the selected tab. On a wide
// window the detail beside the list counts. An id that is no longer in the bundle is ignored (as `tab`).
// The item / place / update becomes the conversation memory's focus (`ConversationContext.opened`), the
// chip "Asking about <name>" shows while it is current, the model's prompt gets an `OPEN:` line (≤ 160
// characters, kept when trimming), a reported answer sends the same object as `context`, and
// `assistant.turn` logs `opened` (the type only).

import Foundation

struct AssistantOpenContext: Hashable, Sendable {
    enum Kind: String, Hashable, Sendable, CaseIterable {
        case scheduleItem = "schedule_item", location, update, tab
    }

    var kind: Kind
    /// The item / place / update id (nil for `tab`).
    var id: Int? = nil
    /// The selected tab: home, map, locations, schedule, notifications, flyer, options.
    var tab: String

    static let tabs: [String] = ["home", "map", "locations", "schedule", "notifications", "flyer", "options"]
    static let maxLine = 160
    static let openSuffix = " Questions without a subject are about it."

    /// The entity it names (nil for `tab`).
    var ref: EntityRef? {
        guard let id else { return nil }
        switch kind {
        case .scheduleItem: return EntityRef(kind: .schedule, id: id)
        case .location: return EntityRef(kind: .location, id: id)
        case .update: return EntityRef(kind: .update, id: id)
        case .tab: return nil
        }
    }

    /// What was on screen: the most recently shown detail still in the bundle, else the map's open pin card
    /// (on the Map tab), else the tab. `visible` is in the order the details appeared.
    static func of(visible: [EntityRef], mapPin: Int?, tab: String, _ bundle: EventBundle?) -> AssistantOpenContext {
        let tab = tabs.contains(tab) ? tab : "home"
        if let bundle {
            for ref in visible.reversed() where ref.exists(bundle) {
                switch ref.kind {
                case .schedule: return AssistantOpenContext(kind: .scheduleItem, id: ref.id, tab: tab)
                case .location: return AssistantOpenContext(kind: .location, id: ref.id, tab: tab)
                case .update: return AssistantOpenContext(kind: .update, id: ref.id, tab: tab)
                }
            }
            if tab == "map", let pin = mapPin, bundle.location(pin) != nil {
                return AssistantOpenContext(kind: .location, id: pin, tab: tab)
            }
        }
        return AssistantOpenContext(kind: .tab, tab: tab)
    }

    /// The item or place name (an update's title); nil for `tab` or an id that's gone.
    func name(_ bundle: EventBundle) -> String? {
        ref?.name(bundle)
    }

    /// "Asking about Juniper Lane".
    static func chipText(_ name: String) -> String { "Asking about \(name)" }
    /// The chip's close button for VoiceOver: "Stop asking about Juniper Lane".
    static func closeLabel(_ name: String) -> String { "Stop asking about \(name)" }

    /// The answer report's `context` (`API_V2.md` → assistant/reports/).
    var report: AnswerReportContext {
        AnswerReportContext(type: kind.rawValue, id: id, tab: tab)
    }

    /// The model prompt's line after NOW, ≤ 160 characters:
    /// `OPEN: Juniper Lane (s1001), Sat 7:00 PM–8:00 PM, Panther Island Pavilion. Questions without a subject are about it.`,
    /// `OPEN: Taco Row (l5), Food. …`, an update with its time, `OPEN: the Schedule tab.`
    func openLine(_ bundle: EventBundle, locale: Locale) -> String {
        let zone = bundle.event.timeZone
        func time(_ date: Date) -> String { AssistantText.format(date, "EEE h:mm a", zone, locale) }
        var name: String?
        var details: [String] = []
        switch kind {
        case .tab:
            let title = EventTab(rawValue: tab)?.title ?? "Options"
            return "OPEN: the \(title) tab."
        case .scheduleItem:
            guard let item = bundle.scheduleItem(id) else { return Self.tabLine(tab) }
            name = item.name
            if let start = item.startTime {
                var span = time(start)
                if let end = item.endTime, end > start { span += "–" + AssistantText.format(end, "h:mm a", zone, locale) }
                details.append(span)
            }
            if let place = bundle.location(item.locationId)?.name ?? item.locationName { details.append(place) }
        case .location:
            guard let location = bundle.location(id) else { return Self.tabLine(tab) }
            name = location.name
            if let category = location.category, !category.isEmpty { details.append(category) }
        case .update:
            guard let update = bundle.notifications.first(where: { $0.id == id }) else { return Self.tabLine(tab) }
            name = update.title
            if let sent = update.sendTime { details.append(time(sent)) }
        }
        let code = ref.map { " (\($0.code))" } ?? ""
        func line(_ name: String, _ details: [String]) -> String {
            "OPEN: " + Self.oneLine(name) + code + details.map { ", " + Self.oneLine($0) }.joined() + "." + Self.openSuffix
        }
        var text = line(name ?? "", details)
        // Too long: the details go from the end, then the name is cut.
        while text.count > Self.maxLine, !details.isEmpty {
            details.removeLast()
            text = line(name ?? "", details)
        }
        if text.count > Self.maxLine, let full = name.map(Self.oneLine) {
            let room = max(1, full.count - (text.count - Self.maxLine) - 1)
            text = line(String(full.prefix(room)) + "…", [])
        }
        return String(text.prefix(Self.maxLine))
    }

    private static func tabLine(_ tab: String) -> String {
        "OPEN: the \(EventTab(rawValue: tab)?.title ?? "Options") tab."
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}

/// `context` of `POST events/<id>/assistant/reports/` (API-037): `{"type", "id", "tab"}`; `id` left out for a tab.
struct AnswerReportContext: Encodable, Hashable, Sendable {
    var type: String
    var id: Int?
    var tab: String

    enum CodingKeys: String, CodingKey { case type, id, tab }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(id, forKey: .id)
        try c.encode(tab, forKey: .tab)
    }
}
