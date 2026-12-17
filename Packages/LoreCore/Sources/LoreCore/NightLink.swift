import Foundation

/// The link to one night: builds it, and reads the night's id back out of it.
/// The format and its privacy rules are in docs/night-link.md. The public page (invite.html)
/// reads the same format, so a change here needs the same change there.
public enum NightLink {
    public static let maxStops = 12
    public static let maxNames = 8
    /// The most characters in the title, a name or a stop's name.
    public static let maxText = 60

    /// Someone who was there (the owner or someone tagged). Pass the profile as it is: the
    /// builder takes the first name out of `displayName`, and falls back to `username` only when
    /// there isn't one (`shownName`).
    public struct Person: Equatable {
        public let id: String
        public let displayName: String?
        public let username: String?
        /// Their account is private: they are counted ("and 1 other"), never named, to anyone
        /// who isn't tagged on the night or following its owner. No default: when you can't
        /// tell, pass true.
        public let isPrivate: Bool

        public init(id: String, displayName: String?, username: String?, isPrivate: Bool) {
            self.id = id
            self.displayName = displayName
            self.username = username
            self.isPrivate = isPrivate
        }
    }

    /// Who was there, as people who don't know them see it: the names of people with public
    /// accounts, and how many others (private accounts, and anyone with no name at all).
    public struct People: Equatable {
        public let names: [String]
        public let others: Int

        public init(names: [String], others: Int) {
            self.names = names
            self.others = others
        }

        public var isEmpty: Bool { names.isEmpty && others == 0 }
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
        /// Everyone who was there: the owner, as one of them, and the people tagged. Nobody is
        /// marked as the owner.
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
    ///     https://…/invite.html?night=<id>#title=…&when=2026-12-12&with=Maya&others=1&stop=Corner%20Bar~21:30~40.7306,-73.9866
    ///
    /// Nil for a private night, and for a night that isn't on the server (its id isn't a uuid).
    /// People follow `publicPeople`: a public account by first name (else username), a private
    /// one only counted in `others`, so the link never carries a private person's name. Anyone
    /// in `blockedIds` is left out and not counted. The server already hides people who blocked
    /// the signed-in user, so build `people` from a fresh read of the night's tags, never from
    /// names kept on the phone.
    ///
    /// Everything after the # stays in the browser: it is never sent to a server.
    public static func url(for night: Night, blockedIds: Set<String>) -> URL? {
        guard !night.isPrivate, let id = UUID(uuidString: night.id) else { return nil }
        let people = publicPeople(night.people, blockedIds: blockedIds, maxNames: maxNames)

        var parts: [String] = []
        let title = publicTitle(night.title, ownerUsername: night.ownerUsername)
        if !title.isEmpty { parts.append("title=" + encoded(title)) }
        let day = String(night.date.prefix(10))
        if statDay(day) != nil { parts.append("when=" + encoded(day)) }
        parts += people.names.map { "with=" + encoded($0) }
        if people.others > 0 { parts.append("others=\(people.others)") }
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

    // MARK: Who was there

    /// The name to show for someone: the first name in their display name, else their username
    /// (someone with no display name is shown by username, never left out). Nil only when there
    /// is neither.
    public static func shownName(_ person: Person) -> String? {
        if let first = firstName(person.displayName, username: person.username) { return first }
        let username = capped(oneLine(person.username ?? ""))
        return username.isEmpty ? nil : username
    }

    /// Who was there, for anyone who isn't tagged on the night or following its owner (the
    /// link, the public page and the app's public view). Each person once, in the order given;
    /// anyone in `blockedIds` is left out and not counted. A public account is named
    /// (`shownName`); a private one is only counted, and so is anyone with no name at all.
    /// Names past `maxNames` are counted too.
    public static func publicPeople(_ people: [Person], blockedIds: Set<String>,
                                    maxNames: Int = .max) -> People {
        let blocked = Set(blockedIds.map { $0.lowercased() })
        var seen = Set<String>()
        var names: [String] = []
        var others = 0
        for person in people where !blocked.contains(person.id.lowercased())
            && seen.insert(person.id.lowercased()).inserted {
            if !person.isPrivate, names.count < maxNames, let name = shownName(person) {
                names.append(name)
            } else {
                others += 1
            }
        }
        return People(names: names, others: others)
    }

    /// "Maya, Leo and 1 other". Nil when there's nobody.
    public static func list(_ people: People) -> String? {
        var items = people.names
        if people.others > 0 {
            let count = people.others
            items.append(people.names.isEmpty
                ? "\(count) \(count == 1 ? "person" : "people")"
                : "\(count) \(count == 1 ? "other" : "others")")
        }
        guard let last = items.popLast() else { return nil }
        return items.isEmpty ? last : items.joined(separator: ", ") + " and " + last
    }

    /// "With Maya, Leo and 1 other": the line the public page and the app's public view show.
    /// Nil when there's nobody.
    public static func withLine(_ people: People) -> String? {
        list(people).map { "With " + $0 }
    }

    /// The title as the link carries it: one line, without the owner's username in front
    /// ("maya_b's Friday night" → "Friday night"), at most `maxText` characters.
    public static func publicTitle(_ title: String, ownerUsername: String?) -> String {
        capped(titleWithoutUsername(oneLine(title), username: ownerUsername))
    }

    /// A stop's name as the link carries it: "A private place" for a private place.
    public static func publicStopName(_ name: String, isPrivatePlace: Bool) -> String {
        isPrivatePlace ? privatePlaceLabel(area: nil) : capped(oneLine(name))
    }

    /// The first name in someone's display name, or nil when there isn't one that is safe to show
    /// to people who don't know them: no display name, a handle, an email, a phone number, or
    /// "Last, First". `shownName` falls back to the username; this doesn't.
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
        let name = publicStopName(stop.name, isPrivatePlace: stop.isPrivatePlace)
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
