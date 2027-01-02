import Foundation

/// Every word the reservations feature says (docs/universe/reservations.md, section 17). Kept here so
/// `CopyLintTests` reads all of it. The feeling is anticipation: an idea, never pressure. Never a count
/// of who is in, never who has or hasn't answered or seen, and a bar that can't take a table "can't do
/// 10:30 PM": it is never a refusal aimed at the person.
///
/// Part 1 holds the site names and the lines every part shares. Each later part adds its own. Part 5's
/// are the request's words, and the words of the bar's side, which is made up in this phase: the Debug
/// desk and the standalone partner page mock say the same ones (`ReservationPartnerPageTests`).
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

    // MARK: On a plan (Part 4: the group's page, the details, changing and cancelling)

    /// Over the details page's title.
    public static let detailKicker = "the reservation"
    public static let openInMaps = "Open in Apple Maps"
    /// "Manage on Resy": opens the site's own page for the booking, in the browser.
    public static func manage(on provider: ReservationProvider) -> String { "Manage on \(provider.name)" }
    public static let sendDetails = "Send the details"
    public static let change = "Change it"
    public static let cancelIt = "Cancel it"
    /// VoiceOver's hint on the plan page's card.
    public static let cardHint = "Shows the reservation"

    /// "Dining Room · Prepaid": facts about the table, from the confirmation. Nil when there are none.
    public static func facts(_ confirmation: ReservationConfirmation) -> String? {
        let seating = confirmation.experience?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = [seating?.isEmpty == false ? seating : nil, confirmation.isPrepaid ? prepaid : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " \u{00B7} ")
    }

    /// "Booked by Ben", in the text that goes out with "Send the details".
    public static func bookedBy(_ name: String) -> String { "Booked by \(name)" }
    /// The plan's link, under the details, as a plan's own share text says it.
    public static func joinLink(_ link: String) -> String { "Join: " + link }

    /// Over the change page's title.
    public static let changeKicker = "change it"
    /// Lore can't change a booking made on one of the sites, and says so in one line.
    public static func changeFirst(on provider: ReservationProvider) -> String {
        "Change it on \(provider.name) first, then tell Lore."
    }
    /// "Open Resy".
    public static func open(_ provider: ReservationProvider) -> String { "Open \(provider.name)" }
    /// A table asked for through Lore: the change is a new ask, and the table stays until the bar answers.
    public static func changeAsksVenue(_ venue: String) -> String {
        "\(venue) gets your new ask. The table stays as it is until they answer."
    }
    /// "Ask Juniper Room".
    public static func ask(venue: String) -> String { "Ask \(venue)" }
    public static let newTime = "new time"
    /// The table moved, and the plan's own time couldn't follow it just now.
    public static let planNotMoved = "The table is updated. The plan's time couldn't be: change it on the plan."
    /// A Lore table's new ask couldn't go out.
    public static let askFailed = "Couldn't ask just now. Try again."

    /// The one dialog before a cancellation, saying what happens.
    public static let cancelTitle = "Cancel this reservation?"
    public static func cancelMessage(_ provider: ReservationProvider, venue: String) -> String {
        let everyone = "The plan shows it as cancelled for everyone."
        return provider == .lore ? "\(everyone) \(venue) is told."
            : "\(everyone) Cancel it on \(provider.name) too, Lore can't."
    }
    public static let cancelFailed = "Couldn't cancel that. Try again."

    // MARK: A table asked for through Lore, on the card

    /// Where a Lore request stands, as everyone on the plan reads it: "Asked Juniper Room for 10:30 PM",
    /// "Confirmed for 10:30 PM", "Juniper Room can do 10:45 PM instead", "Juniper Room can't do 10:30 PM".
    /// A bar that can't is never a refusal aimed at the person. Nil once there is nothing to say.
    public static func requestLine(_ request: ReservationRequest, venue: String, calendar: Calendar) -> String? {
        let asked = PlanTime.label(request.requestedFor, calendar)
        switch request.status {
        case .requested: return "Asked \(venue) for \(asked)"
        case .confirmed: return "Confirmed for \(asked)"
        case .alternateOffered:
            return request.offered.map { "\(venue) can do \(PlanTime.label($0, calendar)) instead" }
        case .cantDo: return "\(venue) can't do \(asked)"
        case .cancelledByVenue: return "\(venue) had to cancel"
        case .withdrawn, .expired: return nil
        }
    }

    // MARK: Asking a bar for a table (Part 5, behind the requests flag)

    /// The row on a partner bar's page, and on a plan that stops at one.
    public static let requestTable = "Request a table"
    /// Over the request page's title, which is the bar's name.
    public static let requestKicker = "request a table"
    /// Said before anything is sent, and strictly true (decision D2): a note, when there is one, is named.
    public static func venueSees(_ venue: String, withNote: Bool = false) -> String {
        withNote ? "\(venue) sees your first name, the time, how many and your note. Nothing else."
            : "\(venue) sees your first name, the time and how many. Nothing else."
    }
    public static let firstNameLabel = "first name"
    public static let firstNamePlaceholder = "Your first name"
    public static let noteLabel = "note"
    /// "Anything Juniper Room should know".
    public static func notePlaceholder(_ venue: String) -> String { "Anything \(venue) should know" }
    /// Over the set times a bar has that evening.
    public static let slotsLabel = "set times"

    /// A minute of the day as a time: "5 PM", "5:30 PM", and "2 AM" for a bar that closes at 1,560.
    public static func clock(minute: Int) -> String {
        let inDay = ((minute % 1_440) + 1_440) % 1_440
        let hour = inDay / 60, past = inDay % 60
        let shown = hour % 12 == 0 ? 12 : hour % 12
        return (past == 0 ? "\(shown)" : String(format: "%d:%02d", shown, past)) + (hour < 12 ? " AM" : " PM")
    }

    /// "5 PM to 2 AM".
    public static func hours(_ partner: ReservablePartner) -> String {
        "\(clock(minute: partner.opensAt)) to \(clock(minute: partner.closesAt))"
    }

    /// Under the bar's name on the request page: "Tables from 5 PM to 2 AM, for up to 10."
    public static func takes(_ partner: ReservablePartner) -> String {
        "Tables from \(hours(partner)), for up to \(partner.largestParty)."
    }

    /// "9:30 PM to 10:15 PM".
    public static func span(_ slot: ReservableSlot, calendar: Calendar) -> String {
        "\(PlanTime.label(slot.startsAt, calendar)) to \(PlanTime.label(slot.endsAt, calendar))"
    }

    /// Why an ask can't go out as it is. A plain fact about the bar, never a fault of the person's.
    /// Nil for what only a retry mends: `askFailed` says that.
    public static func line(for problem: ReservationRequestProblem, partner: ReservablePartner) -> String? {
        switch problem {
        case .notTaking: return "\(partner.name) isn't taking requests on Lore right now."
        case .noName: return "\(partner.name) needs a first name for the table."
        case .party: return "A table is for 1 to \(ReservationRules.maxParty)."
        case .partyTooLarge(let largest): return "\(partner.name) takes tables of up to \(largest)."
        case .outsideHours: return "\(partner.name) takes tables from \(hours(partner))."
        case .outsideSlot: return "That's outside the set time."
        case .tooSoon: return "That's less than 2 hours away, too close to ask."
        case .tooFar: return "That's further ahead than \(partner.name) takes requests."
        case .nothingNew: return "That's the time and the table already asked for."
        case .notYourStep, .notNow, .closed, .alreadySent, .lapsed, .notDue, .notFound: return nil
        }
    }

    // MARK: Where a request stands (Part 5)

    /// Over the status page's title, which is the bar's name.
    public static let requestStatusKicker = "your request"
    /// "You asked", "Ben asked": who asked, on the plan's card, before there is a table.
    public static func asked(by firstName: String, isYou: Bool) -> String {
        let name = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        return isYou || name.isEmpty ? "You asked through Lore" : "\(name) asked through Lore"
    }

    /// Where a request stands, for the person who asked: `requestLine`, and the two things only they
    /// are told. "No answer from Juniper Room about 10:30 PM" is said about the bar and the time, and
    /// nobody is told they were ignored.
    public static func requestStanding(_ request: ReservationRequest, venue: String, calendar: Calendar) -> String? {
        switch request.status {
        case .withdrawn: return "You took this one back"
        case .expired: return "No answer from \(venue) about \(PlanTime.label(request.requestedFor, calendar))"
        case .requested, .confirmed, .alternateOffered, .cantDo, .cancelledByVenue:
            return requestLine(request, venue: venue, calendar: calendar)
        }
    }

    /// Under the standing line, for the person who asked, when a confirmed table stands behind it:
    /// "Your table for 10:30 PM stays until they answer.", or, once an ask to change it has ended
    /// without the change, "Juniper Room can't do 11 PM. Your table is still 10:30 PM."
    public static func requestKeeps(_ request: ReservationRequest, venue: String, calendar: Calendar) -> String? {
        if let unmet = ReservationRequestRules.unmetChange(request) {
            let still = "Your table is still \(PlanTime.label(request.requestedFor, calendar))."
            switch (unmet.status, unmet.time) {
            case (.cantDo, let time?): return "\(venue) can't do \(PlanTime.label(time, calendar)). \(still)"
            case (.cantDo, nil): return "\(venue) can't do the change. \(still)"
            case (.expired, let time?): return "No answer about \(PlanTime.label(time, calendar)). \(still)"
            case (.expired, nil): return "No answer about the change. \(still)"
            default: return nil
            }
        }
        guard request.status != .confirmed, let table = ReservationRequestRules.standingTable(request) else { return nil }
        return "Your table for \(PlanTime.label(table.startsAt, calendar)) stays until they answer."
    }

    /// "Juniper Room has until Wed, Jan 13 · 10 AM to answer.": while an ask is out, when it lapses.
    public static func requestAnswerBy(_ request: ReservationRequest, venue: String, calendar: Calendar) -> String? {
        guard request.status == .requested else { return nil }
        return "\(venue) has until \(when(request.expiresAt, calendar: calendar)) to answer."
    }

    /// Over the bar's own note on the status page: "from juniper room".
    public static func venueNoteLabel(_ venue: String) -> String { "from \(venue)".lowercased() }

    /// The asker's answers to another time.
    public static let thatWorks = "That works"
    public static let noThanks = "No thanks"
    /// After a bar can't, had to cancel, or didn't answer.
    public static let askAnother = "Ask for another time"
    /// Takes back an ask that is still out.
    public static let takeBack = "Take it back"
    public static let answerFailed = "Couldn't send that just now. Try again."

    // MARK: The bar's side (made up in this phase: the Debug desk and the partner page mock)

    public static let deskTitle = "Table requests"
    /// What a bar is shown, and all it is shown (decision D2). Strictly true of `PartnerDeskRow`.
    public static let deskSees = "You see a first name, the time, how many and a note. Lore never tells you who else is coming."
    public static let deskMock = "A mock with made-up requests. Nothing here is sent anywhere."
    public static let deskEmpty = "No requests right now."
    public static let deskConfirm = "Confirm"
    public static let deskOffer = "Offer another time"
    public static let deskCantDo = "Can't do it"
    public static let deskCancel = "Cancel the table"

    /// Where a request stands, in the bar's words.
    public static func deskStatus(_ status: ReservationRequestStatus) -> String {
        switch status {
        case .requested: return "New"
        case .confirmed: return "Confirmed"
        case .alternateOffered: return "Offered another time"
        case .cantDo: return "Couldn't do it"
        case .withdrawn: return "Taken back by the guest"
        case .cancelledByVenue: return "Cancelled by you"
        case .expired: return "Lapsed"
        }
    }

    // MARK: The reminder (Part 4, behind the reminders flag)

    /// The switch on the details page. One reminder, asked for on that reservation, on this phone.
    public static let remindMe = "Remind me 2 hours before"
    /// "Table at 8 PM": the notification's title.
    public static func reminderTitle(_ startsAt: Date, calendar: Calendar) -> String {
        "Table at \(PlanTime.label(startsAt, calendar))"
    }
    /// "Carbone, for 4.": the notification's body. Where and for how many, and nothing else: never
    /// anyone's name, never a confirmation detail.
    public static func reminderBody(venue: String, partySize: Int) -> String { "\(venue), for \(partySize)." }
    /// The action on the notification itself, as every kind of push has.
    public static let reminderTurnOff = "Turn off this reminder"

    /// "Set for 6 PM", "Set for Thu, Jan 14 · 6 PM". Said only when it is set.
    public static func reminderSet(for fireDate: Date, now: Date, calendar: Calendar) -> String {
        let sameDay = calendar.isDate(fireDate, inSameDayAs: now)
        return "Set for " + (sameDay ? PlanTime.label(fireDate, calendar) : when(fireDate, calendar: calendar))
    }
    /// Another notification from Lore is on that day, and Lore sends one a day. The ask stands, and the
    /// row says plainly that nothing is set.
    public static let reminderNotThatDay = "Lore sends one notification a day, and that day has one already. This reminder isn't set."
    /// The two-hour mark has gone by.
    public static let reminderTooClose = "It's less than 2 hours away."
    /// Notifications are off for Lore. The row says so and does nothing else.
    public static let reminderNotAllowed = "Notifications are off for Lore. You can turn them on in Settings."

    // MARK: The share sheet

    /// Shared to Lore, and neither a place from Maps nor a reservation.
    public static let notSharedTitle = "Nothing to save here"
    public static let notSharedLine = "Share a place from Apple Maps or Google Maps, or a reservation confirmation."
}
