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

    // MARK: Adding one (Part 3: share or paste, review, keep)

    /// The row under "Plan a night" in Your plans.
    public static let add = "Add a reservation"
    public static let addLine = "Paste a confirmation and plan the night around it"

    /// The paste page's heading. Short words: the title is large, and at the biggest text sizes a long
    /// word would break in two.
    public static let pasteKicker = "add a reservation"
    public static let pasteTitle = "Paste it here"
    /// "Resy, OpenTable, SevenRooms or Tock".
    public static var sites: String {
        let names = ReservationProvider.allCases.filter { $0 != .lore }.map(\.name)
        return names.dropLast().joined(separator: ", ") + " or " + (names.last ?? "")
    }
    public static var pasteLine: String {
        "Copy the confirmation from \(sites). Lore reads it on this phone."
    }
    public static let pastePlaceholder = "The confirmation, or a link to the booking"
    public static let read = "Read it"
    public static let typeItIn = "Type it in"

    /// Said plainly when nothing could be read: what to try, never whose fault.
    public static func notRead(from provider: ReservationProvider?) -> String {
        guard let provider else { return "Lore couldn't find a table in that. Try the whole confirmation." }
        return "That looks like \(provider.name), but Lore couldn't find the table in it. Paste the whole confirmation, or type it in."
    }

    // MARK: The review page

    /// "from resy", over the venue's name.
    public static func reviewKicker(_ provider: ReservationProvider) -> String { "from \(provider.name)".lowercased() }
    /// The page's title while the venue is still to ask for.
    public static let reviewTitle = "A reservation"

    /// What is asked for when it couldn't be read. A plain question, never an error.
    public static func ask(_ field: ParsedReservation.Field) -> String {
        switch field {
        case .venue: return "Where is it?"
        case .day: return "What day?"
        case .time: return "What time?"
        case .partySize: return "How many?"
        }
    }

    public static func label(_ field: ParsedReservation.Field) -> String {
        switch field {
        case .venue: return "where"
        case .day: return "day"
        case .time: return "time"
        case .partySize: return "table"
        }
    }

    /// Over a kept reservation's day and time together.
    public static let whenLabel = "when"
    public static let notesLabel = "notes"
    public static let notesPlaceholder = "Anything to remember"
    public static let confirmationLabel = "confirmation"
    /// Under the confirmation number: it is on the booker's phone and nowhere else (decision D3).
    public static let onlyYou = "Only you see this."
    /// Under a venue's name that was made from a link.
    public static let checkName = "Read from the link. Is the name right?"

    /// "Thu, Jan 14".
    public static func day(_ date: Date, calendar: Calendar) -> String { PlanTime.day(date, calendar) }
    /// "8 PM", "8:30 PM".
    public static func time(_ date: Date, calendar: Calendar) -> String { PlanTime.label(date, calendar) }

    public static let planThisNight = "Plan this night"
    public static let keep = "Keep it"
    public static let keepFine = "Kept on this phone, under Your plans. It can become a plan later."
    public static let update = "Update it"
    public static let takeOff = "Take it off"
    public static let notNow = "Not now"
    public static let done = "Done"

    /// "Add to “One before New Year's”".
    public static func addTo(_ planTitle: String) -> String { "Add to \u{201C}\(planTitle)\u{201D}" }

    /// A table too far ahead for a plan: "It can become a plan from Mon, Mar 1."
    public static func planLater(from date: Date, calendar: Calendar) -> String {
        "It can become a plan from \(PlanTime.day(date, calendar))."
    }

    /// Why it can't be kept yet. Nothing is said about what is merely still to answer.
    public static func line(for problem: ReservationEdits.Problem?) -> String? {
        switch problem {
        case .past: return "That evening has been."
        case .tooFar: return "That's more than a year away."
        case .missing, .none: return nil
        }
    }

    /// "Carbone moved to 8:30 PM. Update it?", "Carbone moved to Fri, Jan 15 · 8:30 PM. Update it?",
    /// "Carbone is now a table for 6. Update it?"
    public static func changeAsk(venue: String, from: Date, to: Date?, partySize: Int?, calendar: Calendar) -> String {
        var parts: [String] = []
        if let to {
            let sameDay = PlanTime.day(from, calendar) == PlanTime.day(to, calendar)
            parts.append("moved to " + (sameDay ? PlanTime.label(to, calendar) : when(to, calendar: calendar)))
        }
        if let partySize { parts.append(parts.isEmpty ? "is now a table for \(partySize)" : "now a table for \(partySize)") }
        return "\(venue) \(parts.joined(separator: ", ")). Update it?"
    }

    /// "Cancelled. Take it off the plan?"
    public static func cancelAsk(onPlan: Bool) -> String {
        onPlan ? "\(cancelled). Take it off the plan?" : "\(cancelled). Take it off?"
    }

    /// Taking a kept reservation off Lore is not cancelling the table, and the page says so.
    public static let takeOffTitle = "Take it off Lore?"
    public static func takeOffLine(_ provider: ReservationProvider) -> String {
        provider == .lore ? "It comes off your plans." : "The table itself stays booked on \(provider.name)."
    }

    public static let already = "You already have this one."
    public static let nothingToCancel = "This table was cancelled. There's nothing to keep."

    public static let keepFailed = "Couldn't keep that. Try again."
    public static let addFailed = "It's kept, but it couldn't go on the plan. Try again from Your plans."
    public static let changeFailed = "Couldn't update that. Try again."

    // MARK: A kept reservation's row

    /// "fri, jan 15 · 7:30 pm", as a plan's row says when.
    public static func rowWhen(_ startsAt: Date, calendar: Calendar) -> String { when(startsAt, calendar: calendar).lowercased() }

    /// "Table for 2 · OpenTable".
    public static func rowLine(_ reservation: Reservation) -> String {
        let site = reservation.provider == .lore ? nil : reservation.provider.name
        return [table(for: reservation.partySize), site].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    // MARK: The share sheet

    /// Shared to Lore, and neither a place from Maps nor a reservation.
    public static let notSharedTitle = "Nothing to save here"
    public static let notSharedLine = "Share a place from Apple Maps or Google Maps, or a reservation confirmation."
}
