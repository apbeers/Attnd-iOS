// EventLinks.swift
// Attnd (app and App Clip; pure, unit tested in EventLinksTests)
//
// API-036, links for everyone involved (attnd-web API_V2.md → Context, docs/shared/screens.md): what a link
// is (`kind`, from the bundle; unknown or missing → website), its icon and default title, and what a tap
// counts and logs: usage `link_tap` with detail `<target>.<first 8 hex of SHA-256 of the URL as sent>`
// (`e` the event's links and `involved`, `l<location id>`, `s<schedule item id>`) and `ui.link_tap`
// (target, kind, id, host; never the full URL).
// API-035, Home's About collapsed to `event.about_summary` (`AboutCardText`).

import Foundation
#if canImport(CryptoKit)
    import CryptoKit
#endif

/// What a link is. Unknown or missing (older servers) → `website`.
enum LinkKind: String, Hashable, Sendable, CaseIterable {
    case website, instagram, facebook, tiktok, x, youtube, spotify
    case appleMusic = "apple_music"
    case bandcamp, soundcloud, linkedin, threads, bluesky, linktree, tickets

    init(wire: String?) {
        self = wire.flatMap { LinkKind(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) } ?? .website
    }

    /// The server's host table (attnd-web `events/context.py` LINK_KINDS), for a place's own `website`,
    /// which carries no kind. Subdomains count; `www.` is ignored.
    static func of(host: String?) -> LinkKind {
        guard var host = host?.lowercased(), !host.isEmpty else { return .website }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let table: [(LinkKind, [String])] = [
            (.instagram, ["instagram.com"]), (.facebook, ["facebook.com", "fb.com", "fb.me"]), (.tiktok, ["tiktok.com"]),
            (.x, ["x.com", "twitter.com"]), (.youtube, ["youtube.com", "youtu.be"]), (.spotify, ["spotify.com"]),
            (.appleMusic, ["music.apple.com"]), (.bandcamp, ["bandcamp.com"]), (.soundcloud, ["soundcloud.com"]),
            (.linkedin, ["linkedin.com"]), (.threads, ["threads.net"]), (.bluesky, ["bsky.app"]), (.linktree, ["linktr.ee"]),
            (.tickets, ["eventbrite.com", "ticketmaster.com", "dice.fm", "axs.com", "seetickets.us", "universe.com", "tixr.com", "etix.com"]),
        ]
        for (kind, hosts) in table where hosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return kind
        }
        return .website
    }

    /// The title of a link sent without one ("Instagram"); nil for `website` (the host instead).
    var defaultTitle: String? {
        switch self {
        case .website: return nil
        case .instagram: return "Instagram"
        case .facebook: return "Facebook"
        case .tiktok: return "TikTok"
        case .x: return "X"
        case .youtube: return "YouTube"
        case .spotify: return "Spotify"
        case .appleMusic: return "Apple Music"
        case .bandcamp: return "Bandcamp"
        case .soundcloud: return "SoundCloud"
        case .linkedin: return "LinkedIn"
        case .threads: return "Threads"
        case .bluesky: return "Bluesky"
        case .linktree: return "Linktree"
        case .tickets: return "Tickets"
        }
    }

    /// The row's icon (SF Symbols have no brand logos: the closest generic glyph; a globe for websites).
    var systemImage: String {
        switch self {
        case .website: return "globe"
        case .instagram: return "camera"
        case .facebook: return "person.2"
        case .tiktok: return "music.note.tv"
        case .x: return "bubble.left"
        case .youtube: return "play.rectangle"
        case .spotify, .appleMusic: return "music.note"
        case .bandcamp: return "music.note.list"
        case .soundcloud: return "waveform"
        case .linkedin: return "briefcase"
        case .threads: return "at"
        case .bluesky: return "cloud"
        case .linktree: return "link"
        case .tickets: return "ticket"
        }
    }
}

/// Whose link was tapped.
enum LinkTarget: Hashable, Sendable {
    /// The event's own links (`event.context.links`).
    case event
    /// A link of someone in `event.context.involved` (counted with the event's).
    case involved
    case location(Int)
    case scheduleItem(Int)
    /// A performer's links or Apple Music link (counted with their schedule item).
    case performer(scheduleItem: Int)

    /// `e`, `l42`, `s1001`.
    var usagePrefix: String {
        switch self {
        case .event, .involved: return "e"
        case .location(let id): return "l\(id)"
        case .scheduleItem(let id), .performer(let id): return "s\(id)"
        }
    }

    /// `ui.link_tap` `target`.
    var logName: String {
        switch self {
        case .event: return "event"
        case .involved: return "involved"
        case .location: return "location"
        case .scheduleItem: return "schedule_item"
        case .performer: return "performer"
        }
    }

    /// `ui.link_tap` `id`: the location or schedule item.
    var id: Int? {
        switch self {
        case .event, .involved: return nil
        case .location(let id), .scheduleItem(let id), .performer(let id): return id
        }
    }
}

enum LinkTap {
    /// SHA-256 of `text` (UTF-8) as lower-case hex.
    static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Usage `link_tap` detail: `l42.1a2b3c4d` (the URL exactly as the bundle sent it).
    static func detail(_ target: LinkTarget, url: String) -> String {
        "\(target.usagePrefix).\(sha256Hex(url).prefix(8))"
    }

    /// The link's host, lower case ("instagram.com"), never the path.
    static func host(_ url: String) -> String? {
        URL(string: url)?.host?.lowercased()
    }

    /// `ui.link_tap` fields: target, kind, id (location / item), host.
    static func logFields(_ target: LinkTarget, kind: LinkKind, url: String) -> [String: String] {
        var fields = ["target": target.logName, "kind": kind.rawValue]
        if let id = target.id { fields["id"] = String(id) }
        if let host = host(url) { fields["host"] = host }
        return fields
    }
}

extension Location {
    /// The place's own `website` as a link ("Website", kind from its host) when it is https.
    var websiteLink: ContextLink? {
        guard let website, website.scheme?.lowercased() == "https", website.host != nil else { return nil }
        return ContextLink(title: "Website", url: website, kind: LinkKind.of(host: website.host), raw: websiteRaw)
    }
}

extension Performer {
    /// The Apple Music link (API-030) as a link for counting taps (kind `apple_music`).
    var appleMusicLink: ContextLink? {
        appleMusicURL.map { ContextLink(title: "Apple Music", url: $0, kind: .appleMusic, raw: appleMusicRaw) }
    }
}

// MARK: - Home's About (API-035)

/// Home's About card: collapsed shows `event.about_summary`, expanded the full merged About text exactly;
/// no toggle when they are the same (trimmed, whitespace collapsed). Without a summary (older servers, null),
/// the full text cut to 4 lines with the same toggle. Expanded is per event and per launch (not stored).
enum AboutCardText {
    static let collapsedLines = 4
    static let showMore = "Show more"
    static let showLess = "Show less"
    /// VoiceOver for Show more.
    static let showMoreLabel = "Show the full About text"

    struct Display: Hashable, Sendable {
        /// What the collapsed card shows.
        var collapsed: String
        /// The full text (expanded).
        var full: String
        /// Collapsed line limit (the full text without a summary), nil for the summary.
        var lineLimit: Int?
        /// Show more / Show less (with `lineLimit`, only once the text is actually cut).
        var toggles: Bool
    }

    /// nil when there is no About text.
    static func display(summary: String?, full: String) -> Display? {
        let full = full.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !full.isEmpty else { return nil }
        if let summary = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            if squashed(summary) == squashed(full) { return Display(collapsed: full, full: full, lineLimit: nil, toggles: false) }
            return Display(collapsed: summary, full: full, lineLimit: nil, toggles: true)
        }
        return Display(collapsed: full, full: full, lineLimit: collapsedLines, toggles: true)
    }

    static func squashed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
