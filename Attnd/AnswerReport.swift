// AnswerReport.swift
// Attnd (app and App Clip; Foundation only; unit tested in AnswerReportTests)
//
// API-033 "Report this answer" (attnd-web docs/shared/assistant.md §14a, API_V2.md → Ask Attnd answer reports):
// the reasons, the answer's visible text and the request body. AssistantController sends it; the sheet is
// `AnswerReportSheet` in AssistantView.swift.

import Foundation

/// The four reasons, in the sheet's order. None chosen is allowed (the reason is optional).
enum AnswerReportReason: String, CaseIterable, Identifiable, Sendable {
    case wrong, harmful, inappropriate, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wrong: return "Wrong or made up"
        case .harmful: return "Harmful or dangerous"
        case .inappropriate: return "Offensive or inappropriate"
        case .other: return "Something else"
        }
    }
}

/// `POST events/<id>/assistant/reports/`.
struct AnswerReportRequest: Encodable, Equatable, Sendable {
    var answer: String
    var question: String?
    var reason: String?
    var note: String?
    var deviceId: String?
    var platform = "ios"
    var appVersion: String?
    /// API-037: what the chat was opened from (`AssistantOpenContext.report`); left out when unknown.
    var context: AnswerReportContext? = nil

    enum CodingKeys: String, CodingKey {
        case answer, question, reason, note, platform, context
        case deviceId = "device_id"
        case appVersion = "app_version"
    }

    // Missing values are left out (not null).
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(answer, forKey: .answer)
        try c.encodeIfPresent(question, forKey: .question)
        try c.encodeIfPresent(reason, forKey: .reason)
        try c.encodeIfPresent(note, forKey: .note)
        try c.encodeIfPresent(deviceId, forKey: .deviceId)
        try c.encode(platform, forKey: .platform)
        try c.encodeIfPresent(appVersion, forKey: .appVersion)
        try c.encodeIfPresent(context, forKey: .context)
    }
}

enum AnswerReport {
    /// Shown once Send is tapped, whatever the result (never an error).
    static let thanks = "Thanks, the Attnd team will look at it."
    static let noteLimit = 1000

    /// The answer as the person saw it: each block's visible text in order (text without its `**` marks; a card,
    /// list or map as its title and the names it shows; a confirmation as its prompt). Chips, settings and
    /// other controls aren't part of the answer. `name` resolves an id to what the card shows (the bundle).
    static func answerText(_ blocks: [AssistantBlock], name: (EntityRef) -> String?) -> String {
        var lines: [String] = []
        func add(_ text: String?) {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            lines.append(text)
        }
        func names(_ refs: [EntityRef]) { refs.forEach { add(name($0)) } }
        for block in blocks {
            switch block {
            case .text(let text):
                add(text.replacingOccurrences(of: "**", with: ""))
            case .itemCard(let id, _), .countdown(let id):
                add(name(EntityRef(kind: .schedule, id: id)))
            case .placeCard(let id, _):
                add(name(EntityRef(kind: .location, id: id)))
            case .updateCard(let id):
                add(name(EntityRef(kind: .update, id: id)))
            case .list(let ids, let title, _), .carousel(let ids, let title):
                add(title)
                names(ids)
            case .timeline(let ids, _, let title):
                add(title)
                names(ids.map { EntityRef(kind: .schedule, id: $0) })
            case .map(let pins, _):
                names(pins.map { EntityRef(kind: .location, id: $0) })
            case .compare(let a, let b):
                names([a, b].compactMap { EntityRef.parse($0) })
            case .confirm(_, let prompt):
                add(prompt)
            case .component(let component):
                add(component.title)
                names(component.ids)
            case .gallery, .nowNext, .planDiff, .plan, .setting, .summary, .share, .chips:
                continue
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The request: nil when the answer has no visible text (nothing to report). The note is trimmed and cut
    /// at 1,000 characters; an empty one is left out.
    static func request(answer: String, question: String?, reason: AnswerReportReason?, note: String,
                        deviceId: String?, appVersion: String?, context: AnswerReportContext? = nil) -> AnswerReportRequest? {
        let answer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return nil }
        let note = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(noteLimit))
        let question = question?.trimmingCharacters(in: .whitespacesAndNewlines)
        return AnswerReportRequest(answer: answer, question: question?.isEmpty == false ? question : nil,
                                   reason: reason?.rawValue, note: note.isEmpty ? nil : note,
                                   deviceId: deviceId, appVersion: appVersion, context: context)
    }
}
