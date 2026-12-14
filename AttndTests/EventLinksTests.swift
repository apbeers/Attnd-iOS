// EventLinksTests.swift
// AttndTests
//
// API-036 links for everyone involved (kinds, involved, performers' links, link_tap details) and
// API-035 Home's About summary (decoding and the collapsed / expanded rules). Pure; runs in XCTest
// and the Linux harness (scripts/linux_harness.sh).

import XCTest
@testable import Attnd

final class EventLinksTests: XCTestCase {

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: Decoding

    func testLinkKindsDecodeLeniently() throws {
        let context = try decode(LocationContext.self, """
        {"links": [
          {"title": "Insta", "url": "https://www.instagram.com/taco_row/", "kind": "instagram"},
          {"url": "https://bsky.app/profile/x", "kind": "bluesky"},
          {"title": "Old server", "url": "https://example.com/"},
          {"title": "New kind", "url": "https://example.org/", "kind": "myspace"},
          {"title": "Not https", "url": "http://example.com/", "kind": "website"}
        ]}
        """)
        XCTAssertEqual(context.links.map(\.kind), [.instagram, .bluesky, .website, .website])
        XCTAssertEqual(context.links.map(\.title), ["Insta", "Bluesky", "Old server", "New kind"])
        XCTAssertEqual(context.links[0].sent, "https://www.instagram.com/taco_row/")
        XCTAssertEqual(LinkKind.allCases.map(\.rawValue), [
            "website", "instagram", "facebook", "tiktok", "x", "youtube", "spotify", "apple_music", "bandcamp",
            "soundcloud", "linkedin", "threads", "bluesky", "linktree", "tickets",
        ])
    }

    func testInvolvedAndPerformerLinks() throws {
        let event = try decode(EventContext.self, """
        {"involved": [
          {"name": "Near Southside Inc.", "role": "organizer", "note": "Runs the street festival",
           "links": [{"title": "Website", "url": "https://nearsouthside.org/", "kind": "website"},
                     {"title": "Instagram", "url": "https://instagram.com/nearsouthside", "kind": "instagram"}]},
          {"name": "Big Sponsor", "role": "SPONSOR"},
          {"name": "Someone", "role": "patron"},
          {"role": "sponsor"}
        ]}
        """)
        XCTAssertEqual(event.involved.map(\.name), ["Near Southside Inc.", "Big Sponsor", "Someone"])
        XCTAssertEqual(event.involved.map(\.role), [.organizer, .sponsor, .other])
        XCTAssertEqual(event.involved[0].role.label, "Organizer")
        XCTAssertNil(event.involved[2].role.label)
        XCTAssertEqual(event.involved[0].note, "Runs the street festival")
        XCTAssertEqual(event.involved[0].links.map(\.kind), [.website, .instagram])
        XCTAssertFalse(event.isEmpty)

        let item = try decode(ScheduleItemContext.self, """
        {"performers": [{"name": "Juniper Lane", "apple_music_url": "https://music.apple.com/us/search?term=Juniper%20Lane",
                         "links": [{"url": "https://juniperlane.band/"}, {"url": "https://youtube.com/@juniper", "kind": "youtube"}]},
                        {"name": "Old Server Band"}]}
        """)
        XCTAssertEqual(item.performers[0].links.map(\.kind), [.website, .youtube])
        XCTAssertEqual(item.performers[0].links[1].title, "YouTube")
        XCTAssertEqual(item.performers[0].appleMusicLink?.sent, "https://music.apple.com/us/search?term=Juniper%20Lane")
        XCTAssertEqual(item.performers[1].links, [])
        // Older servers: no involved, no performer links → nothing.
        XCTAssertEqual(try decode(EventContext.self, #"{"about": "Hi"}"#).involved, [])
    }

    func testPlaceWebsiteIsALink() throws {
        let place = try decode(Location.self, #"{"id": 42, "name": "Taco Row", "website": "https://www.instagram.com/taco_row/"}"#)
        XCTAssertEqual(place.websiteLink?.kind, .instagram)
        XCTAssertEqual(place.websiteLink?.sent, "https://www.instagram.com/taco_row/")
        let http = try decode(Location.self, #"{"id": 42, "name": "Taco Row", "website": "http://tacorow.com/"}"#)
        XCTAssertNil(http.websiteLink)
        XCTAssertEqual(LinkKind.of(host: "open.spotify.com"), .spotify)
        XCTAssertEqual(LinkKind.of(host: "www.eventbrite.com"), .tickets)
        XCTAssertEqual(LinkKind.of(host: "example.com"), .website)
    }

    // MARK: Taps

    func testLinkTapDetails() {
        XCTAssertEqual(LinkTap.sha256Hex(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(LinkTap.detail(.location(42), url: "https://www.instagram.com/taco_row/"), "l42.844b3729")
        XCTAssertEqual(LinkTap.detail(.event, url: "https://example.com/"), "e.0f115db0")
        XCTAssertEqual(LinkTap.detail(.involved, url: "https://example.com/"), "e.0f115db0")
        XCTAssertEqual(LinkTap.detail(.scheduleItem(1017), url: "https://example.com/"), "s1017.0f115db0")
        XCTAssertEqual(LinkTap.detail(.performer(scheduleItem: 1017), url: "https://music.apple.com/us/search?term=Juniper%20Lane"),
                       "s1017.79e721c6")
        XCTAssertEqual(LinkTap.logFields(.performer(scheduleItem: 1017), kind: .appleMusic, url: "https://music.apple.com/us/x"),
                       ["target": "performer", "kind": "apple_music", "id": "1017", "host": "music.apple.com"])
        XCTAssertEqual(LinkTap.logFields(.involved, kind: .website, url: "https://Example.com/a/b?c=d"),
                       ["target": "involved", "kind": "website", "host": "example.com"])
        XCTAssertEqual(UsageMetric.linkTap.rawValue, "link_tap")
    }

    // MARK: Home's About (API-035)

    func testAboutSummaryDecodes() throws {
        let event = try decode(Event.self, #"{"id": 1, "about_summary": "  Free street festival Sat 10–6.  "}"#)
        XCTAssertEqual(event.aboutSummary, "Free street festival Sat 10–6.")
        XCTAssertNil(try decode(Event.self, #"{"id": 1, "about_summary": null}"#).aboutSummary)
        XCTAssertNil(try decode(Event.self, #"{"id": 1}"#).aboutSummary)
        XCTAssertNil(try decode(Event.self, #"{"id": 1, "about_summary": 5}"#).aboutSummary)
    }

    func testAboutCardCollapsedAndExpanded() {
        let full = "Third Thursday is a free art walk.\n\nGalleries stay open late with music and food trucks."
        let summary = AboutCardText.display(summary: "A free art walk with late galleries.", full: full)
        XCTAssertEqual(summary, AboutCardText.Display(collapsed: "A free art walk with late galleries.", full: full, lineLimit: nil, toggles: true))
        // The same text (whitespace aside): no toggle.
        let same = AboutCardText.display(summary: "Third Thursday is a free art walk. Galleries stay open late with music and food trucks.", full: full)
        XCTAssertEqual(same?.toggles, false)
        XCTAssertEqual(same?.collapsed, full)
        // Missing / null / blank summary: the full text, 4 lines, the same toggle.
        for missing in [nil, "", "   "] as [String?] {
            XCTAssertEqual(AboutCardText.display(summary: missing, full: full),
                           AboutCardText.Display(collapsed: full, full: full, lineLimit: 4, toggles: true))
        }
        XCTAssertNil(AboutCardText.display(summary: "x", full: "  "))
        XCTAssertEqual(AboutCardText.showMoreLabel, "Show the full About text")
    }
}
