import Foundation

/// Every word the reservations feature says (docs/universe/reservations.md, section 17). Kept here so
/// `CopyLintTests` reads all of it. The feeling is anticipation: an idea, never pressure. Never a count
/// of who is in, never who has or hasn't answered or seen, and a bar that can't take a table "can't do
/// 10:30 PM": it is never a refusal aimed at the person.
///
/// Part 1 holds the site names and the lines every part shares. Each later part adds its own.
public enum ReservationCopy {

    // MARK: The sites

    public static func name(of provider: ReservationProvider) -> String {
        switch provider {
        case .resy: return "Resy"
        case .openTable: return "OpenTable"
        case .sevenRooms: return "SevenRooms"
        case .tock: return "Tock"
        case .lore: return "Lore"
        }
    }

    // MARK: The table

    /// "Table for 4". The booking's size, said as the booking's size: it is never compared with who is
    /// in (decision D4).
    public static func table(for partySize: Int) -> String { "Table for \(partySize)" }

    /// "Table for 4 at Carbone".
    public static func table(for partySize: Int, at venue: String) -> String { "\(table(for: partySize)) at \(venue)" }

    /// "Thu, Jan 14 · 8 PM".
    public static func when(_ startsAt: Date, calendar: Calendar) -> String {
        PlanTime.day(startsAt, calendar) + " \u{00B7} " + PlanTime.label(startsAt, calendar)
    }

    /// A fact from the confirmation. Lore shows no totals and takes no payment (decision D8).
    public static let prepaid = "Prepaid"

    // MARK: Who booked it

    /// "You booked it on Resy", "Noah booked it on SevenRooms", "Noah booked it". A table asked for
    /// through Lore has no site to name.
    public static func booked(by name: String?, isYou: Bool, on provider: ReservationProvider) -> String {
        let who = isYou ? "You" : (name?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0 }
        let site = provider == .lore ? "" : " on \(provider.name)"
        guard let who else { return "Booked\(site)" }
        return "\(who) booked it\(site)"
    }

    // MARK: What changed

    /// "Moved to 8:30 PM".
    public static func moved(to startsAt: Date, calendar: Calendar) -> String {
        "Moved to \(PlanTime.label(startsAt, calendar))"
    }

    /// "Now a table for 6".
    public static func nowFor(_ partySize: Int) -> String { "Now a table for \(partySize)" }

    public static let cancelled = "Cancelled"

    /// The line for a reservation's last change, or nil when nothing has changed.
    public static func changeLine(_ change: ReservationChange?, calendar: Calendar) -> String? {
        guard let change else { return nil }
        switch change.kind {
        case .time: return change.to.map { moved(to: $0, calendar: calendar) }
        case .partySize: return change.toParty.map(nowFor)
        case .cancelled: return cancelled
        }
    }
}
