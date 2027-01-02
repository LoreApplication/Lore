import Foundation

/// Resy's confirmations and links (docs/universe/reservations.md, section 8). A pure parser: it reads
/// characters and never fetches anything (decision D7).
///
/// The shapes in the table are modelled from memory of Resy's mail and are not verified against
/// today's. A wording change is a one-line fix in the table, with a new fixture under
/// `Tests/LoreCoreTests/Resources/Reservations/resy/`.
public struct ResyConnector: ReservationConnector {
    public init() {}

    public var provider: ReservationProvider { .resy }

    static let format = ReservationSiteFormat(
        provider: .resy,
        names: [#"\bresy\b"#],
        subjects: [
            // "Your reservation at Carbone has been canceled"
            .init(#"^your reservation at (.+?) (?:has been|was|is) cancell?ed"#, .cancelled),
            // "Your reservation at Carbone has been updated"
            .init(#"^your reservation at (.+?) (?:has been|was) (?:updated|changed|modified)"#, .changed),
            // "Reminder: your reservation at Carbone", "...at Carbone is tomorrow", "...at Carbone on Thu, Jan 14"
            .init(#"^reminder:? your reservation at (.+?)(?: is (?:coming up|tomorrow|tonight|today))?"# + ReservationSiteReader.onADay + "$", .reminder),
            // "Your reservation at Carbone is confirmed"
            .init(#"^your reservation at (.+?) is (?:confirmed|booked)"#, .confirmed),
            .init(#"^you['\x{2019}]re (?:booked|confirmed|all set) at (.+?)$"#, .confirmed),
        ],
        seatingLabels: ["Seating type", "Seating", "Table type"],
        // Resy writes the seating type on a line of its own.
        seatings: ["Dining Room", "Main Dining Room", "Bar", "Bar Seating", "Bar Counter", "Counter", "Chef's Counter",
                   "Patio", "Outdoor", "Outdoors", "Indoor", "Indoors", "Garden", "Terrace", "Rooftop", "Lounge", "Booth",
                   "High Top", "Communal Table", "Window", "Sidewalk", "Private Dining Room"],
        nameLabels: ["Reservation name", "Name on reservation", "Booked under", "Reserved for"],
        notesLabels: ["Special requests", "Special request", "Your note", "Note to the restaurant", "Occasion"],
        // "Manage reservation" goes to the account pages, or carries the booking's own token.
        manageLinks: [#"^/account\b"#, #"^/resy\b"#, #"resy_token="#, #"/(?:manage|modify|cancel)\b"#],
        // https://resy.com/cities/<city>/<venue-slug>?date=2027-01-14&seats=4
        dayKeys: ["date"], timeKeys: ["time"], partyKeys: ["seats"])

    static let reader = ReservationSiteReader(format: format, slug: { path in
        // /cities/<city>/<venue-slug> and /cities/<city>/venues/<venue-slug>
        guard path.count >= 3, path[0].lowercased() == "cities" else { return nil }
        if path[2].lowercased() == "venues" { return path.count >= 4 ? (path[3], nil) : nil }
        return (path[2], nil)
    })

    public func recognizes(_ source: ReservationSource) -> ReservationMatch { Self.reader.recognizes(source) }

    public func parse(_ source: ReservationSource, calendar: Calendar) -> ParsedReservation? {
        Self.reader.parse(source, calendar: calendar)
    }

    public func parse(link: URL) -> ParsedReservation? { Self.reader.parse(link: link) }
}
