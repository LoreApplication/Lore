import Foundation

// MARK: - The night, as a "you were there" invite shows it
//
// Someone added to a night who isn't on Lore gets a text with their own invite link
// (`pendingInviteAction`). With a preview, the text names the night's route, and the link carries
// a short preview of the night after its `#`, so the invite page can show the night before they
// join. Format and privacy rules: docs/night-link.md, "Invite links".
//
// Privacy (the same rules as a night link, kept even tighter):
//   * Only a night known to be public shows anything. A night that is private, or whose privacy
//     isn't known, shows no title, no date and no stops.
//   * Stops are names only: no times, no coordinates, no area. A stop shows only when it is a
//     place on the map (it has a map spot). A name typed by hand that never matched a place
//     ("Jake's apartment") and someone's place (a house party, #290) never show.
//   * The only person named is the sender, by first name. Nobody else on the night is named,
//     so the text never tells anyone who else was there (docs/emotion-guardrails.md).
//   * Everything after the `#` stays in the browser: it is never sent to a server.

public struct InviteNightPreview: Equatable {
    public struct Stop: Equatable {
        public let name: String
        /// The stop's subtype. "Someone's place" marks a friend's home or a house party.
        public let subtype: String?
        public let latitude: Double?
        public let longitude: Double?

        public init(name: String, subtype: String? = nil, latitude: Double? = nil, longitude: Double? = nil) {
            self.name = name
            self.subtype = subtype
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// The night's title as saved.
    public let title: String
    /// The stored date, yyyy-MM-dd.
    public let date: String
    /// "Only me". Nil when it isn't known, which counts as private.
    public let isPrivate: Bool?
    /// In the night's order.
    public let stops: [Stop]
    /// How many photos you've put on the night, as the server has it. Nil when it isn't known.
    public let photoCount: Int?

    public init(title: String, date: String, isPrivate: Bool?, stops: [Stop], photoCount: Int? = nil) {
        self.title = title
        self.date = date
        self.isPrivate = isPrivate
        self.stops = stops
        self.photoCount = photoCount
    }

    /// Stops named in the text: "Dante → Bar Pisellino → Employees Only + 2 more".
    public static let maxStopsInText = 3
    /// Stops carried in the link. Fewer than a night link's 12, so the text stays short.
    public static let maxStopsInLink = 6
    /// The most characters in the title or a stop's name, as on a night link.
    public static let maxText = NightLink.maxText

    /// The subtype that marks someone's place (`PrivatePlace.subtype` on #290).
    public static let someonesPlaceSubtype = "Someone's place"

    /// Whether anything about the night may show: only when it is known to be public.
    public var isShareable: Bool { isPrivate == false }

    /// The title to show, or nil: none for a private or unknown night, an empty title, or one
    /// Lore made up ("Noah's Friday night").
    public var shownTitle: String? {
        guard isShareable else { return nil }
        let t = Self.capped(whoSpaced(title))
        return t.isEmpty || isAutoNightTitle(t) ? nil : t
    }

    /// The title for the text you send (`invitedNightName`). Nil for a private or unknown night.
    public var textTitle: String? {
        guard isShareable else { return nil }
        let t = Self.capped(whoSpaced(title))
        return t.isEmpty ? nil : t
    }

    /// The date to carry (yyyy-MM-dd), or nil.
    public var shownDate: String? {
        guard isShareable else { return nil }
        let day = String(date.prefix(10))
        // Read and written back, so a day that doesn't exist ("2026-02-30") never goes out.
        let f = storedDayFormatter(timeZone: .gmt)
        guard day.count == 10, let parsed = f.date(from: day), f.string(from: parsed) == day else { return nil }
        return day
    }

    /// The stops that may be named, in order (see the privacy rules above).
    public var shownStops: [String] {
        guard isShareable else { return [] }
        return stops.compactMap { stop in
            guard Self.isNamedPlace(stop) else { return nil }
            let name = Self.capped(whoSpaced(stop.name))
            return name.isEmpty ? nil : name
        }
    }

    /// A stop that may be named: a place on the map, and not someone's place.
    public static func isNamedPlace(_ stop: Stop) -> Bool {
        guard stop.subtype != someonesPlaceSubtype,
              let lat = stop.latitude, let lng = stop.longitude,
              (-90...90).contains(lat), (-180...180).contains(lng),
              !(lat == 0 && lng == 0) else { return false }
        return true
    }

    /// "Dante → Bar Pisellino → Employees Only", "… + 2 more", or nil with no stop to name.
    public var routeLine: String? {
        let names = shownStops
        guard !names.isEmpty else { return nil }
        let shown = names.prefix(Self.maxStopsInText).joined(separator: " → ")
        let more = names.count - Self.maxStopsInText
        return more > 0 ? "\(shown) + \(more) more" : shown
    }

    /// What goes after the link's `#`: `from=Noah&title=…&when=2026-12-12&stop=Dante&stop=…`.
    /// `from` is the sender's first name (left out when there is none). A private or unknown
    /// night carries `from` alone. Empty when there is nothing to carry.
    public func fragment(senderName: String?) -> String {
        var parts: [String] = []
        if let from = Self.senderFirstName(senderName) { parts.append("from=" + Self.encoded(from)) }
        if let title = shownTitle { parts.append("title=" + Self.encoded(title)) }
        if let day = shownDate { parts.append("when=" + Self.encoded(day)) }
        parts += shownStops.prefix(Self.maxStopsInLink).map { "stop=" + Self.encoded($0) }
        return parts.joined(separator: "&")
    }

    /// The sender's first name for the link, as the text signs it, or nil when there isn't a
    /// safe one (no display name, or one that looks like a handle, an email or a number).
    static func senderFirstName(_ displayName: String?) -> String? {
        guard let raw = displayName, !whoSpaced(raw).isEmpty else { return nil }
        return NightLink.firstName(raw, username: nil)
    }

    /// At most `maxText` characters, counted as the page counts them (code points), without
    /// cutting an emoji in half.
    static func capped(_ text: String) -> String {
        var out = "", count = 0
        for c in text {
            count += c.unicodeScalars.count
            guard count <= maxText else { break }
            out.append(c)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Everything but letters, digits, "-", "." and "_" is percent-encoded, as on a night link.
    static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._")
}

// MARK: - The link and the text

extension Invite {
    /// The invite link for someone added to a night: invite.html?code=CODE&t=TOKEN, then the
    /// night's preview after a `#`. Without a claim token there is no preview: the page only
    /// shows a night when the link holds the person's spot on it.
    public static func link(code: String?, claimToken: String?, preview: InviteNightPreview?,
                            senderName: String?) -> String {
        let base = link(code: code, claimToken: claimToken)
        guard let preview, claimToken.flatMap(normalizedClaimToken) != nil else { return base }
        let fragment = preview.fragment(senderName: senderName)
        return fragment.isEmpty ? base : base + "#" + fragment
    }
}

/// The text someone added to a night gets, with the night's preview (`nightInviteMessage`). The title,
/// the route and the photos show only for a public night, and only places on the map are named. The
/// photos also need their spot: that's what lets them see the night once they join.
public func nightInviteMessage(senderName: String?, preview: InviteNightPreview, link: String,
                               holdsSpot: Bool, oneButton: Bool = LaunchFlags.inviteIsTheNight) -> String {
    nightInviteMessage(senderName: senderName, nightTitle: (oneButton ? preview.textTitle : preview.shownTitle) ?? "",
                       photos: preview.isShareable && holdsSpot ? preview.photoCount : nil,
                       route: preview.routeLine, link: link, holdsSpot: holdsSpot, oneButton: oneButton)
}

/// `pendingInviteAction` with the night's preview: the route in the text, and the night on the
/// invite page. Fails with no invite code, as every invite does.
public func pendingInviteAction(code: String?, senderName: String?, preview: InviteNightPreview,
                                claimToken: String?) -> InviteShareAction {
    guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
        return .failed(inviteCodeMissingMessage)
    }
    let token = claimToken.flatMap(Invite.normalizedClaimToken)
    let link = Invite.link(code: code, claimToken: token, preview: preview, senderName: senderName)
    return .share(message: nightInviteMessage(senderName: senderName, preview: preview, link: link,
                                              holdsSpot: token != nil))
}

/// What every "send the night" button sends: with the night's preview when there is one, else
/// the night's text as before (`pendingInviteAction(code:senderName:nightTitle:claimToken:)`).
public func pendingInviteAction(code: String?, senderName: String?, nightTitle: String,
                                preview: InviteNightPreview?, claimToken: String?) -> InviteShareAction {
    guard let preview else {
        return pendingInviteAction(code: code, senderName: senderName, nightTitle: nightTitle, claimToken: claimToken)
    }
    return pendingInviteAction(code: code, senderName: senderName, preview: preview, claimToken: claimToken)
}

// MARK: - An invite link pasted into sign-up

/// What an invite link pasted into sign-up's Invite code box holds.
public struct PastedInvite: Equatable {
    public let code: String?
    public let claimToken: String?

    public init(code: String?, claimToken: String?) {
        self.code = code
        self.claimToken = claimToken
    }
}

extension Invite {
    /// Reads an invite link pasted where the code goes (the invite page's "Copy invite" copies
    /// the whole link, so the night's claim token survives installing the app). Nil for anything
    /// that isn't an invite link, a plain code included: then the box keeps what was typed.
    /// Reads `lore://invite/CODE?t=TOKEN` and `https://…/invite.html?code=CODE&t=TOKEN`, also with
    /// text around it.
    public static func pasted(_ text: String) -> PastedInvite? {
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            guard let url = URL(string: String(word)), let scheme = url.scheme?.lowercased() else { continue }
            let isInvite: Bool
            switch scheme {
            case "lore":
                isInvite = url.host?.lowercased() == "invite"
            case "https", "http":
                isInvite = url.path.lowercased().hasSuffix("/invite.html")
            default:
                isInvite = false
            }
            guard isInvite else { continue }
            let found = PastedInvite(code: code(from: url).flatMap(validCode), claimToken: claimToken(from: url))
            if found.code != nil || found.claimToken != nil { return found }
        }
        return nil
    }

    /// The code as the invite page accepts it: letters, digits and dashes, at most 40.
    static func validCode(_ code: String) -> String? {
        guard (1...40).contains(code.count),
              code.allSatisfy({ ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }) else { return nil }
        return code
    }
}
