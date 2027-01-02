import Foundation

/// Tock's confirmations and links (docs/universe/reservations.md, section 8). A Tock booking is for an
/// experience ("Chef's Counter Tasting Menu") and is often paid for ahead: the receipt says "Prepaid"
/// and is otherwise ignored (decision D8). A pure parser: it reads characters and never fetches
/// anything (decision D7).
///
/// The shapes in the table are modelled from memory of Tock's mail and are not verified against
/// today's. A wording change is a one-line fix in the table, with a new fixture under
/// `Tests/LoreCoreTests/Resources/Reservations/tock/`.
public struct TockConnector: ReservationConnector {
    public init() {}

    public var provider: ReservationProvider { .tock }

    static let format = ReservationSiteFormat(
        provider: .tock,
        names: [#"\btock\b"#, #"\bexploretock\b"#],
        subjects: [
            // "Your reservation has been canceled", "Your reservation at Atomix has been canceled"
            .init(#"^your reservation(?: at (.+?))? (?:has been|was|is) cancell?ed"#, .cancelled),
            // "Your reservation has been changed"
            .init(#"^your reservation(?: at (.+?))? (?:has been|was) (?:changed|updated|modified)"#, .changed),
            // "Reminder: your reservation at Atomix", "Reminder: Chef's Counter Tasting Menu at Atomix"
            .init(#"^reminder:? (?:your (?:reservation|booking|table) )?at (.+?)"# + ReservationSiteReader.onADay + "$", .reminder),
            .init(#"^reminder:? .+? at (.+?)"# + ReservationSiteReader.onADay + "$", .reminder),
            // "Your reservation at Atomix is confirmed"
            .init(#"^your reservation at (.+?) is (?:confirmed|booked)"#, .confirmed),
        ],
        seatingLabels: ["Experience", "Seating", "Table type"],
        nameLabels: ["Reservation name", "Name on reservation", "Booked under", "Guest name"],
        notesLabels: ["Special requests", "Special request", "Your note", "Note to the restaurant", "Occasion", "Dietary notes"],
        manageLinks: [#"/(?:receipt|confirmation|manage|modify|cancel|purchase)\b"#, #"^/profile\b"#, #"purchaseid="#],
        prepaid: [#"\bprepaid\b"#, #"\bpre-paid\b"#, #"\bpaid in full\b"#, #"\bpayment received\b"#, #"\b(?:total|amount) paid\b"#,
                  #"^(?:your )?receipt\s*:?$"#],
        // https://www.exploretock.com/<venue-slug>?date=2027-01-23&size=2&time=18:00
        dayKeys: ["date"], timeKeys: ["time"], partyKeys: ["size"])

    /// First words of a path that are Tock's own pages, not a venue's.
    private static let pages: Set<String> = ["login", "signup", "join", "profile", "city", "search", "discover", "receipt",
                                             "confirmation", "checkout", "app", "terms", "privacy", "help", "about", "tock",
                                             "gift-cards", "events", "to-go", "wine", "careers", "press", "images", "static",
                                             "assets", "api", "email"]

    static let reader = ReservationSiteReader(
        format: format,
        slug: { path in
            // /<venue-slug> and /<venue-slug>/experience/<id>/<name>
            guard let venue = path.first, !pages.contains(venue.lowercased()) else { return nil }
            let named = path.count >= 4 && path[1].lowercased() == "experience"
            return (venue, named ? path[3] : nil)
        },
        experience: { lines, venue, dayLine in experience(in: lines, venue: venue, dayLine: dayLine) })

    /// Tock writes the experience between the venue and the day:
    ///
    ///     Atomix
    ///     Chef's Counter Tasting Menu
    ///     Sat, Jan 23, 2027 at 6:00 PM
    ///
    /// So it is the line just above the day, when that line reads like a name and isn't the venue's.
    static func experience(in lines: [String], venue: String?, dayLine: Int?) -> String? {
        guard let dayLine, let above = lines[..<dayLine].last(where: { !$0.isEmpty }) else { return nil }
        if let venue, above.caseInsensitiveCompare(venue) == .orderedSame { return nil }
        return reader.isNameLike(above) ? above : nil
    }

    public func recognizes(_ source: ReservationSource) -> ReservationMatch { Self.reader.recognizes(source) }

    public func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation? {
        Self.reader.parse(source, calendar: calendar)
    }

    public func parse(link: URL) -> ParsedReservation? { Self.reader.parse(link: link) }
}
