import Foundation

/// SevenRooms' confirmations and links (docs/universe/reservations.md, section 8). Its mail often
/// comes "on behalf of" the venue, with the venue's name as the sender's and the details as a block
/// of labels. A pure parser: it reads characters and never fetches anything (decision D7).
///
/// The shapes in the table are modelled from memory of SevenRooms' mail and are not verified against
/// today's. A wording change is a one-line fix in the table, with a new fixture under
/// `Tests/LoreCoreTests/Resources/Reservations/sevenrooms/`.
public struct SevenRoomsConnector: ReservationConnector {
    public init() {}

    public var provider: ReservationProvider { .sevenRooms }

    static let format = ReservationSiteFormat(
        provider: .sevenRooms,
        names: [#"\bseven\s?rooms\b"#, #"\b7rooms\b"#],
        subjects: [
            // "Your reservation has been cancelled", "Your reservation at Dante has been cancelled"
            .init(#"^your reservation(?: at (.+?))? (?:has been|was|is) cancell?ed"#, .cancelled),
            .init(#"^reservation cancell?(?:ed|ation)(?: (?:for|at) (.+?))?$"#, .cancelled),
            // "Your reservation has been updated"
            .init(#"^your reservation(?: at (.+?))? (?:has been|was) (?:updated|changed|modified)"#, .changed),
            .init(#"^reservation (?:updated?|changed?)(?: (?:for|at) (.+?))?$"#, .changed),
            // "Reminder: your reservation at Dante", "Reservation Reminder for Dante"
            .init(#"^reminder:? your reservation at (.+?)"# + ReservationSiteReader.onADay + "$", .reminder),
            .init(#"^reservation reminder (?:for|at) (.+?)"# + ReservationSiteReader.onADay + "$", .reminder),
            // "Your reservation at Dante is confirmed", "Reservation Confirmation for Dante"
            .init(#"^your reservation at (.+?) is confirmed"#, .confirmed),
            .init(#"^reservation confirm(?:ation|ed) (?:for|at) (.+?)"# + ReservationSiteReader.onADay + "$", .confirmed),
        ],
        seatingLabels: ["Seating area", "Seating", "Table type", "Experience"],
        nameLabels: ["Reservation Name", "Name on reservation", "Guest Name", "Booked under"],
        notesLabels: ["Special requests", "Special request", "Your note", "Occasion", "Notes"],
        senderIsVenue: true,
        // A booking's own link carries its token after the venue. The booking page stops at the venue.
        manageLinks: [#"/(?:manage|modify|cancel|update)\b"#, #"^/reservations/[^/?]+/[^/?]+"#,
                      #"^/explore/[^/?]+/reservations/(?!create\b)[^/?]+"#],
        // https://www.sevenrooms.com/reservations/<venue-slug>?date=2027-01-16&party_size=6
        dayKeys: ["date"], timeKeys: ["time", "start_time"], partyKeys: ["party_size", "guests"])

    static let reader = ReservationSiteReader(format: format, slug: { path in
        // /reservations/<venue-slug> and /explore/<venue-slug>/reservations/...
        guard path.count >= 2, ["reservations", "explore"].contains(path[0].lowercased()) else { return nil }
        return (path[1], nil)
    })

    public func recognizes(_ source: ReservationSource) -> ReservationMatch { Self.reader.recognizes(source) }

    public func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation? {
        Self.reader.parse(source, calendar: calendar)
    }

    public func parse(link: URL) -> ParsedReservation? { Self.reader.parse(link: link) }
}
