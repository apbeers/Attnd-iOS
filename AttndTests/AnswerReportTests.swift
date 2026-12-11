// AnswerReportTests.swift
// AttndTests
//
// API-033 "Report this answer" (AnswerReport.swift): the answer's visible text and the request body
// (attnd-web docs/shared/assistant.md §14a, API_V2.md → Ask Attnd answer reports).

import XCTest
@testable import Attnd

final class AnswerReportTests: XCTestCase {

    private let names: [String: String] = ["s1": "Opening set", "s2": "Taco tasting", "l7": "Taco Row", "u3": "Gates open"]
    private func name(_ ref: EntityRef) -> String? { names[ref.code] }

    func testAnswerTextIsWhatTheChatShows() {
        let blocks: [AssistantBlock] = [
            .text("**Taco Row** is by the north gate."),
            .placeCard(id: 7),
            .list(ids: [EntityRef(kind: .schedule, id: 1), EntityRef(kind: .schedule, id: 2)], title: "Coming up"),
            .chips([AssistantChip(label: "Liked", action: AssistantAction(name: .liked))]),
            .updateCard(id: 3),
            .itemCard(id: 99),   // unknown id: nothing shown, nothing sent
        ]
        XCTAssertEqual(AnswerReport.answerText(blocks, name: name),
                       "Taco Row is by the north gate.\nTaco Row\nComing up\nOpening set\nTaco tasting\nGates open")
    }

    func testControlsAloneAreNothingToReport() {
        XCTAssertEqual(AnswerReport.answerText([.chips([]), .setting("reminders"), .share("plan")], name: name), "")
        XCTAssertNil(AnswerReport.request(answer: "  ", question: "q", reason: .wrong, note: "", deviceId: "d", appVersion: "2.0"))
    }

    func testRequestTrimsAndLeavesOutWhatIsEmpty() throws {
        let request = try XCTUnwrap(AnswerReport.request(answer: " Taco Row is by the north gate. ", question: " where are the tacos ",
                                                         reason: .wrong, note: "  It's next to the main stage ",
                                                         deviceId: "uuid", appVersion: "2.0.190"))
        XCTAssertEqual(request.answer, "Taco Row is by the north gate.")
        XCTAssertEqual(request.question, "where are the tacos")
        XCTAssertEqual(request.reason, "wrong")
        XCTAssertEqual(request.note, "It's next to the main stage")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: String]
        XCTAssertEqual(json, ["answer": "Taco Row is by the north gate.", "question": "where are the tacos", "reason": "wrong",
                              "note": "It's next to the main stage", "device_id": "uuid", "platform": "ios", "app_version": "2.0.190"])

        let bare = try XCTUnwrap(AnswerReport.request(answer: "x", question: nil, reason: nil, note: " ", deviceId: nil, appVersion: nil))
        let bareJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(bare)) as? [String: String]
        XCTAssertEqual(bareJSON, ["answer": "x", "platform": "ios"])
    }

    func testNoteIsCutAtOneThousand() throws {
        let request = try XCTUnwrap(AnswerReport.request(answer: "x", question: nil, reason: .other,
                                                         note: String(repeating: "n", count: 1500), deviceId: nil, appVersion: nil))
        XCTAssertEqual(request.note?.count, 1000)
    }

    func testReasonsInTheSheetsOrder() {
        XCTAssertEqual(AnswerReportReason.allCases.map(\.rawValue), ["wrong", "harmful", "inappropriate", "other"])
        XCTAssertEqual(AnswerReportReason.allCases.map(\.title),
                       ["Wrong or made up", "Harmful or dangerous", "Offensive or inappropriate", "Something else"])
    }
}
