import Foundation

// MARK: - The night an invite link carries, at sign-up
//
// An invite for someone added to a night carries a short preview after its `#`
// (`InviteNightPreview.fragment`): `from=Noah&title=…&when=…&stop=Dante&stop=…`. When Lore is
// opened from such a link, or one is pasted into sign-up's Invite code box, sign-up shows it:
// "Noah added you to WV Holiday Bar Crawl · Dante → Bar Pisellino → Employees Only".
//
// It shows only what the link already carries, under the same rules (`InviteNightPreview`):
// the sender's first name, the title and named stops, each capped. Nobody else is named.

public struct InvitedNight: Equatable {
    /// The sender's first name, if the link has a safe one.
    public let from: String?
    /// The night's title, if the link carries one (a public night only).
    public let title: String?
    /// The stops the link names, in order, at most `InviteNightPreview.maxStopsInLink`.
    public let stops: [String]

    public init(from: String?, title: String?, stops: [String]) {
        self.from = from
        self.title = title
        self.stops = stops
    }

    /// The night in an invite link's `#`, or nil when it carries no title (a private night, a
    /// plain invite, or no `#` at all) or holds no spot (no claim token): then sign-up shows no
    /// preview. Reads `lore://invite/…`, the invite page's address and its Universal Link alike.
    public static func from(url: URL) -> InvitedNight? {
        guard Invite.claimToken(from: url) != nil,
              let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment,
              !fragment.isEmpty else { return nil }
        var from: String?, title: String?, stops: [String] = []
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let raw = String(parts[1]).replacingOccurrences(of: "+", with: " ")
            let value = InviteNightPreview.capped(whoSpaced(raw.removingPercentEncoding ?? ""))
            guard !value.isEmpty else { continue }
            switch parts[0] {
            case "from" where from == nil: from = InviteNightPreview.senderFirstName(value)
            case "title" where title == nil: title = value
            case "stop" where stops.count < InviteNightPreview.maxStopsInLink: stops.append(value)
            default: break
            }
        }
        guard let title else { return nil }
        return InvitedNight(from: from, title: title, stops: stops)
    }

    /// The night in an invite link pasted into sign-up, or nil. Reads every form the Invite code
    /// box takes (`PastedInviteHandler`: `Invite.pasted` and `InviteLink.parse(pasted:)`),
    /// including a link wrapped in brackets or quotes and the `/Lore/invite` address: otherwise
    /// the box held the spot ("Sign up and get the night") with no card saying which night.
    public static func pasted(_ text: String) -> InvitedNight? {
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            let raw = String(word)
            for candidate in [raw, raw.trimmingCharacters(in: InviteLink.wrapping)] {
                guard let url = URL(string: candidate),
                      Invite.pasted(candidate) != nil || InviteLink.parse(url) != nil,
                      let night = from(url: url) else { continue }
                return night
            }
        }
        return nil
    }

    /// "Noah added you to", or "You were added to" with no name.
    public var lead: String {
        from.map { "\($0) added you to" } ?? "You were added to"
    }

    /// "Dante → Bar Pisellino → Employees Only", "… + 2 more", or nil with no stops.
    public var routeLine: String? {
        guard !stops.isEmpty else { return nil }
        let shown = stops.prefix(InviteNightPreview.maxStopsInText).joined(separator: " → ")
        let more = stops.count - InviteNightPreview.maxStopsInText
        return more > 0 ? "\(shown) + \(more) more" : shown
    }

    /// What VoiceOver reads: "Noah added you to WV Holiday Bar Crawl. Dante, Bar Pisellino,
    /// Employees Only."
    public var spoken: String {
        var line = "\(lead) \(title ?? "a night")."
        if !stops.isEmpty { line += " " + stops.prefix(InviteNightPreview.maxStopsInText).joined(separator: ", ") + "." }
        return line
    }
}
