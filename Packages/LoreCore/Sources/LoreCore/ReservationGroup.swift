import Foundation

// A reservation on a plan, for everyone on the plan (docs/universe/reservations.md, section 13): the
// card each person sees, what follows a change, and the words that go out with "Send the details".
// Pure logic. The app draws it (ReservationPlanViews.swift) and the store decides who gets what
// (`ReservationStoreRules`): by the time a reservation reaches `card`, it is already as the viewer may
// see it, and someone who isn't on the plan was never handed one.

// MARK: - The card

/// A reservation as one person sees it on the plan's page. It says where, when, for how many and who
/// booked. It never says who else has or hasn't seen it, and the party size is the booking's size: it
/// is never set beside who is in (decision D4).
public struct ReservationCard: Equatable, Sendable {
    /// "Table for 4 at Carbone".
    public var title: String
    /// "thu, jan 14 · 8 pm", as `PlanInviteCopy.when`.
    public var when: String
    /// "You booked it on Resy", "Noah booked it on SevenRooms".
    public var bookedLine: String
    /// "Moved to 8:30 PM" until this person has seen it, "Cancelled", or a request's status.
    public var statusLine: String?
    /// The booker only: the confirmation number is theirs alone (decision D3).
    public var showsConfirmation: Bool
    /// The booker only, while it is booked and ahead.
    public var canChange: Bool
    /// There is a revision this person hasn't seen.
    public var isNewToViewer: Bool

    public init(title: String, when: String, bookedLine: String, statusLine: String? = nil, showsConfirmation: Bool = false,
                canChange: Bool = false, isNewToViewer: Bool = false) {
        self.title = title
        self.when = when
        self.bookedLine = bookedLine
        self.statusLine = statusLine
        self.showsConfirmation = showsConfirmation
        self.canChange = canChange
        self.isNewToViewer = isNewToViewer
    }

    /// The card read out in one go.
    public var spoken: String {
        [title, when, statusLine, bookedLine].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - What follows a change

/// What a change to a reservation sets off, in one place: the revision everyone's page is now at,
/// whether the plan's stop moves with the table, what happens to a reminder, and the line each other
/// person sees once. A cancellation leaves the plan and its stop alone: the night can still happen.
public struct ReservationEffects: Equatable, Sendable {
    public enum Reminder: Equatable, Sendable {
        /// Nothing changed that a reminder says.
        case stays
        /// A new time or a new party size: the reminder is set again, with the new words.
        case setAgain
        /// Cancelled: the reminder goes.
        case goes
    }

    /// The revision the reservation is at after the change.
    public var revision: Int
    /// The plan's first stop moves to this time. Nil leaves the plan as it is.
    public var planStopMovesTo: Date?
    public var reminder: Reminder
    /// What every other person's card says until they have seen it: "Moved to 8:30 PM".
    public var lineForOthers: String?

    public init(revision: Int, planStopMovesTo: Date? = nil, reminder: Reminder = .stays, lineForOthers: String? = nil) {
        self.revision = revision
        self.planStopMovesTo = planStopMovesTo
        self.reminder = reminder
        self.lineForOthers = lineForOthers
    }
}

public enum ReservationGroup {

    // MARK: The card

    /// The card `viewer` sees for `reservation`, which is already as they may see it.
    /// - Parameters:
    ///   - request: the Lore request behind it, when it was asked for through Lore.
    ///   - seenRevision: the revision `viewer` has seen (`ReservationStore.seenRevision`).
    public static func card(_ reservation: Reservation, request: ReservationRequest? = nil, viewer: String, seenRevision: Int,
                            now: Date, calendar: Calendar) -> ReservationCard {
        let isBooker = ReservationStoreRules.isBooker(viewer, of: reservation)
        let isNew = reservation.revision > seenRevision
        let isAhead = reservation.status.isBooked && !reservation.isOver(now: now)
        return ReservationCard(
            title: ReservationCopy.table(for: reservation.partySize, at: reservation.venue.name),
            when: PlanInviteCopy.when(reservation.startsAt, calendar: calendar),
            bookedLine: ReservationCopy.booked(by: reservation.bookedByName, isYou: isBooker, on: reservation.provider),
            statusLine: statusLine(reservation, request: request, isNew: isNew, calendar: calendar),
            showsConfirmation: isBooker && reservation.status.isBooked && reservation.confirmation.number != nil,
            canChange: isBooker && isAhead,
            isNewToViewer: isNew)
    }

    /// Cancelled stays said. A move or a new party size is said until this person has seen it, and is
    /// then just the time and the table. Otherwise a Lore request says where it stands.
    static func statusLine(_ reservation: Reservation, request: ReservationRequest?, isNew: Bool, calendar: Calendar) -> String? {
        if reservation.status.isCancelled { return ReservationCopy.cancelled }
        if isNew, let line = ReservationCopy.changeLine(reservation.lastChange, calendar: calendar) { return line }
        guard let request, reservation.status.isBooked else { return nil }
        return ReservationCopy.requestLine(request, venue: reservation.venue.name, calendar: calendar)
    }

    // MARK: What follows a change

    /// What `reservation`'s last change sets off on `viewer`'s phone.
    /// - Parameter plan: the plan it is on, as `viewer` sees it. Its first stop follows the table's
    ///   new time only when the table is that first stop and the plan is `viewer`'s own to change.
    public static func effects(of reservation: Reservation, plan: PlanInvite?, viewer: String, calendar: Calendar) -> ReservationEffects {
        guard let change = reservation.lastChange else { return ReservationEffects(revision: reservation.revision) }
        var out = ReservationEffects(revision: reservation.revision,
                                     lineForOthers: ReservationCopy.changeLine(change, calendar: calendar))
        switch change.kind {
        case .cancelled:
            out.reminder = .goes
        case .time, .partySize:
            out.reminder = .setAgain
        }
        if change.kind == .time, reservation.status.isBooked, let plan, plan.isMine, plan.id == reservation.planId,
           ReservationStoreRules.isBooker(viewer, of: reservation), let first = plan.stops.first,
           PlaceGuess.sameName(first.name, reservation.venue.name),
           let at = first.at ?? plan.startsAt, abs(at.timeIntervalSince(reservation.startsAt)) >= 60 {
            out.planStopMovesTo = reservation.startsAt
        }
        return out
    }

    /// The plan with its first stop at the table's new time: the draft to save over the plan, as the
    /// plan maker would (`PlanDraft(changing:)`). On the same evening only that stop moves. On another
    /// evening the whole night moves with it. Nil when the table isn't the plan's first stop, or it is
    /// there already.
    public static func planDraft(following reservation: Reservation, plan: PlanInvite, now: Date, calendar: Calendar) -> PlanDraft? {
        var draft = PlanDraft(changing: plan, now: now)
        guard let first = draft.stops.first, PlaceGuess.sameName(first.place.name, reservation.venue.name) else { return nil }
        let by = reservation.startsAt.timeIntervalSince(first.at)
        guard abs(by) >= 60 else { return nil }
        var moved = draft
        moved.setTime(first.id, to: reservation.startsAt, calendar: calendar)
        if let placed = moved.stops.first(where: { $0.id == first.id }),
           abs(placed.at.timeIntervalSince(reservation.startsAt)) < 60 {
            return moved
        }
        draft.start(at: draft.startsAt.addingTimeInterval(by))
        return draft
    }

    // MARK: Send the details

    /// "Table for 4 at Carbone. Thu, Jan 14, 8 PM. Booked by Ben." and the plan's link. It goes through
    /// the share sheet and nothing is stored. Never the confirmation number, the manage link or the
    /// name on the booking.
    public static func shareText(_ reservation: Reservation, link: PlanLink? = nil, calendar: Calendar) -> String {
        var sentences = [ReservationCopy.table(for: reservation.partySize, at: reservation.venue.name),
                         PlanTime.day(reservation.startsAt, calendar) + ", " + PlanTime.label(reservation.startsAt, calendar)]
        if let name = reservation.bookedByName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            sentences.append(ReservationCopy.bookedBy(inviteFirstName(name)))
        }
        let line = sentences.map { $0 + "." }.joined(separator: " ")
        guard let link else { return line }
        return line + "\n" + ReservationCopy.joinLink(link.urlString)
    }
}
