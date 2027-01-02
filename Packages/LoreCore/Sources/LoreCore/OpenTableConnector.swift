import Foundation

/// OpenTable's confirmations and links (docs/universe/reservations.md, section 8), on opentable.com
/// and its regional hosts. A pure parser: it reads characters and never fetches anything (decision D7).
///
/// The shapes in the table are modelled from memory of OpenTable's mail and are not verified against
/// today's. A wording change is a one-line fix in the table, with a new fixture under
/// `Tests/LoreCoreTests/Resources/Reservations/opentable/`.
public struct OpenTableConnector: ReservationConnector {
    public init() {}

    public var provider: ReservationProvider { .openTable }

    static let format = ReservationSiteFormat(
        provider: .openTable,
        names: [#"\bopen\s?table\b"#],
        subjects: [
            // "Your reservation at Gramercy Tavern has been cancelled"
            .init(#"^your reservation (?:at|for) (.+?) (?:has been|was|is) cancell?ed"#, .cancelled),
            .init(#"^(?:your )?reservation cancell?(?:ed|ation)(?: confirmation)? (?:for|at) (.+?)$"#, .cancelled),
            // "Your reservation at Gramercy Tavern has been modified"
            .init(#"^your reservation (?:at|for) (.+?) (?:has been|was) (?:modified|updated|changed)"#, .changed),
            // "Reservation reminder for Gramercy Tavern"
            .init(#"^(?:your )?reservation reminder (?:for|at) (.+?)"# + ReservationSiteReader.onADay + "$", .reminder),
            .init(#"^reminder:? your reservation (?:at|for) (.+?)"# + ReservationSiteReader.onADay + "$", .reminder),
            // "Your reservation confirmation for Gramercy Tavern"
            .init(#"^your reservation confirmation (?:for|at) (.+?)"# + ReservationSiteReader.onADay + "$", .confirmed),
            .init(#"^your reservation (?:at|for) (.+?) is confirmed"#, .confirmed),
        ],
        seatingLabels: ["Seating option", "Seating", "Table type", "Experience"],
        nameLabels: ["Reservation name", "Name on reservation", "Diner name", "Diner", "Booked under"],
        notesLabels: ["Special requests", "Special request", "Your request", "Occasion"],
        // /booking/view?...confnumber=... is the booker's own link.
        manageLinks: [#"^/(?:booking|book)/"#, #"confnumber="#, #"/(?:modify|cancel)\b"#],
        // https://www.opentable.com/r/<venue-slug>?dateTime=2027-01-15T19:30&covers=2
        dayKeys: ["date"], timeKeys: ["time"], dateTimeKeys: ["dateTime"], partyKeys: ["covers", "partySize"])

    /// First words of a path that are OpenTable's own pages, not a restaurant's.
    private static let pages: Set<String> = ["booking", "book", "restaurant", "my", "s", "start", "nearby", "region", "about",
                                             "help", "legal", "login", "user", "gift", "m", "landmark", "neighborhood",
                                             "cuisine", "lists", "metro", "c", "n", "g", "r", "restref", "dining-rewards",
                                             "blog", "promo", "experiences"]

    static let reader = ReservationSiteReader(format: format, slug: { path in
        // /r/<venue-slug>, and the older /<venue-slug>
        if path.count >= 2, path[0].lowercased() == "r" { return (path[1], nil) }
        if path.count == 1, !pages.contains(path[0].lowercased()) { return (path[0], nil) }
        return nil
    })

    public func recognizes(_ source: ReservationSource) -> ReservationMatch { Self.reader.recognizes(source) }

    public func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation? {
        Self.reader.parse(source, calendar: calendar)
    }

    public func parse(link: URL) -> ParsedReservation? { Self.reader.parse(link: link) }
}
