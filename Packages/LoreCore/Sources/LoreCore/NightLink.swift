import Foundation

/// The link to one night: builds it, and reads the night's id back out of it.
/// The format and its privacy rules are in docs/night-link.md. The public page (invite.html)
/// reads the same format, so a change here needs the same change there.
public enum NightLink {
    public static let maxStops = 12
    public static let maxNames = 8
    /// The most characters in the title, a name or a stop's name.
    public static let maxText = 60

    /// Someone tagged on the night. Pass the profile as it is: the builder takes the first name
    /// out of `displayName`, and uses `username` only to make sure it never goes in the link.
    public struct Person: Equatable {
        public let id: String
        public let displayName: String?
        public let username: String?

        public init(id: String, displayName: String?, username: String?) {
            self.id = id
            self.displayName = displayName
            self.username = username
        }
    }

    public struct Stop: Equatable {
        public let name: String
        /// Minutes since midnight, local time.
        public let timeMinutes: Int?
        public let latitude: Double?
        public let longitude: Double?
        /// A house party and the like (`stops.place_kind` "private"): the link says
        /// "A private place", with no name, area or coordinates.
        public let isPrivatePlace: Bool

        public init(name: String, timeMinutes: Int? = nil, latitude: Double? = nil,
                    longitude: Double? = nil, isPrivatePlace: Bool = false) {
            self.name = name
            self.timeMinutes = timeMinutes
            self.latitude = latitude
            self.longitude = longitude
            self.isPrivatePlace = isPrivatePlace
        }
    }

    /// What a link is built from.
    public struct Night: Equatable {
        /// The server's night id (a uuid).
        public let id: String
        public let title: String
        /// The stored date, yyyy-MM-dd.
        public let date: String
        /// "Only me". No default: when you can't tell, pass true.
        public let isPrivate: Bool
        /// Titles Lore makes up start with it ("maya_b's Friday night"), so it is taken out.
        public let ownerUsername: String?
        /// The people tagged on the night, without its owner.
        public let people: [Person]
        /// In the night's order.
        public let stops: [Stop]

        public init(id: String, title: String, date: String, isPrivate: Bool, ownerUsername: String?,
                    people: [Person], stops: [Stop]) {
            self.id = id
            self.title = title
            self.date = date
            self.isPrivate = isPrivate
            self.ownerUsername = ownerUsername
            self.people = people
            self.stops = stops
        }
    }

    /// The link to share a night with anyone, on Lore or not:
    ///
    ///     https://…/invite.html?night=<id>#title=…&when=2026-12-12&with=Maya&stop=Corner%20Bar~21:30~40.7306,-73.9866
    ///
    /// Nil for a private night, and for a night that isn't on the server (its id isn't a uuid).
    /// People are first names only (`firstName`); anyone in `blockedIds` is left out. The server
    /// already hides people who blocked the signed-in user, so build `people` from a fresh read
    /// of the night's tags, never from names kept on the phone.
    ///
    /// Everything after the # stays in the browser: it is never sent to a server.
    public static func url(for night: Night, blockedIds: Set<String>) -> URL? {
        guard !night.isPrivate, let id = UUID(uuidString: night.id) else { return nil }
        let blocked = Set(blockedIds.map { $0.lowercased() })
        var seen = Set<String>()
        let names = night.people
            .filter { !blocked.contains($0.id.lowercased()) && seen.insert($0.id.lowercased()).inserted }
            .compactMap { firstName($0.displayName, username: $0.username) }

        var parts: [String] = []
        let title = capped(titleWithoutUsername(oneLine(night.title), username: night.ownerUsername))
        if !title.isEmpty { parts.append("title=" + encoded(title)) }
        let day = String(night.date.prefix(10))
        if statDay(day) != nil { parts.append("when=" + encoded(day)) }
        parts += names.prefix(maxNames).map { "with=" + encoded($0) }
        parts += night.stops.compactMap(stopValue).prefix(maxStops).map { "stop=" + $0 }

        let link = "\(Invite.baseURL)?night=\(id.uuidString.lowercased())"
        return URL(string: parts.isEmpty ? link : link + "#" + parts.joined(separator: "&"))
    }

    /// The night a link points at (its id, lowercased), or nil when it isn't a night link. Reads
    /// `lore://night/<id>` and the web link `…/invite.html?night=<id>`. Only the id is used: the
    /// app loads the night itself, so nothing else in a link can put words on the screen.
    public static func nightId(from url: URL) -> String? {
        let raw: String?
        switch url.scheme?.lowercased() {
        case "lore":
            let path = url.pathComponents.filter { $0 != "/" }
            raw = url.host?.lowercased() == "night" && path.count == 1 ? path[0] : nil
        case "https", "http":
            raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name.lowercased() == "night" }?.value
        default:
            raw = nil
        }
        return raw.flatMap(UUID.init(uuidString:))?.uuidString.lowercased()
    }

    /// The first name in someone's display name, or nil when there isn't one that is safe to show
    /// to people who don't know them: no display name, a handle, an email, a phone number, or
    /// "Last, First". Never falls back to the username.
    public static func firstName(_ displayName: String?, username: String?) -> String? {
        let name = oneLine(displayName ?? "")
        guard let first = name.split(separator: " ").first.map(String.init),
              !name.contains(","), name != oneLine(username ?? ""),
              first.contains(where: \.isLetter),
              !first.contains(where: { $0.isNumber || "_@/:".contains($0) }),
              // "maya.fields" is a handle (and a last name). "J.R." is a name.
              first.range(of: #"\p{L}{2,}\.\p{L}"#, options: .regularExpression) == nil else { return nil }
        return capped(first)
    }

    // MARK: Pieces

    /// `<name>~<HH:MM>~<lat>,<lng>`. Pieces missing at the end are left off; a missing time
    /// before coordinates leaves an empty piece. Nil when the stop has no name.
    private static func stopValue(_ stop: Stop) -> String? {
        let name = stop.isPrivatePlace ? privatePlaceLabel(area: nil) : capped(oneLine(stop.name))
        guard !name.isEmpty else { return nil }
        var pieces = [encoded(name), "", ""]
        if let m = stop.timeMinutes, m >= 0 {
            pieces[1] = String(format: "%02d:%02d", (m / 60) % 24, m % 60)
        }
        if !stop.isPrivatePlace, let lat = stop.latitude, let lng = stop.longitude,
           (-90...90).contains(lat), (-180...180).contains(lng) {
            pieces[2] = String(format: "%.4f,%.4f", lat, lng)
        }
        while pieces.last == "" { pieces.removeLast() }
        return pieces.joined(separator: "~")
    }

    /// "maya_b's Friday night" → "Friday night".
    private static func titleWithoutUsername(_ title: String, username: String?) -> String {
        let name = oneLine(username ?? "")
        guard !name.isEmpty else { return title }
        for owner in ["\(name)'s ", "\(name)' ", "\(name)’s ", "\(name)’ "] {
            if let r = title.range(of: owner, options: [.anchored, .caseInsensitive]) {
                return String(title[r.upperBound...])
            }
        }
        return title
    }

    /// One line of plain text: runs of spaces, line breaks and control characters become one
    /// space, and invisible characters (text direction, zero width) go. The joiners stay: emoji
    /// and some scripts need them.
    private static func oneLine(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        for s in text.unicodeScalars {
            switch s.properties.generalCategory {
            case .control: out.append(" ")
            case .format where s.value != 0x200C && s.value != 0x200D: continue
            default: out.append(s)
            }
        }
        return String(out).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// At most `maxText` characters, counted as the page counts them (Unicode code points),
    /// without cutting an emoji in half.
    private static func capped(_ text: String) -> String {
        var out = "", count = 0
        for c in text {
            count += c.unicodeScalars.count
            guard count <= maxText else { break }
            out.append(c)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// Everything but letters, digits, "-", "." and "_" is percent-encoded. That includes "~",
    /// which separates a stop's pieces, and "+", which the page would read as a space.
    private static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    private static let allowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._")
}
