import Foundation

// Lore-native requests (docs/universe/reservations.md, section 12): asking a partner bar for a table,
// and the bar's answer. Part 1 fixed the model and the store's signatures. Part 5 adds the transition
// rules (`ReservationRequestRules.apply`, expiry, the confirmed reservation), `ReservationRequestProblem`,
// the desk row's builder, `InMemoryReservationRequestStore` and `SeedSlotSource`. The bar's side is made
// up in this phase: nothing here reaches a network, and no real venue is ever a partner.

// MARK: - Partner bars and set times

/// A bar that can be asked for a table from Lore.
public struct ReservablePartner: Identifiable, Equatable, Codable, Sendable {
    /// `venues.id` when the schema ships.
    public let id: String
    public var name: String
    public var area: String?
    public var latitude: Double?
    public var longitude: Double?
    public var takesRequests: Bool
    /// Minutes of the day, for the time picker. A bar that closes after midnight closes past 1,440:
    /// 2 AM is 1,560.
    public var opensAt: Int
    public var closesAt: Int
    public var largestParty: Int

    public init(id: String, name: String, area: String? = nil, latitude: Double? = nil, longitude: Double? = nil,
                takesRequests: Bool, opensAt: Int, closesAt: Int, largestParty: Int) {
        self.id = id
        self.name = name
        self.area = area
        self.latitude = latitude
        self.longitude = longitude
        self.takesRequests = takesRequests
        self.opensAt = opensAt
        self.closesAt = closesAt
        self.largestParty = largestParty
    }
}

/// A set time at a partner bar, such as a bar crawl's stop. The crawl feature owns crawls; this is all
/// reservations needs to know about one.
public struct ReservableSlot: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var partnerId: String
    /// "West Village crawl, stop 2".
    public var label: String
    public var startsAt: Date
    public var endsAt: Date
    public var largestParty: Int?

    public init(id: String, partnerId: String, label: String, startsAt: Date, endsAt: Date, largestParty: Int? = nil) {
        self.id = id
        self.partnerId = partnerId
        self.label = label
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.largestParty = largestParty
    }
}

/// Where set times come from. The bar-crawl branch conforms to this when both exist; reservations
/// never imports a crawl type.
public protocol ReservableSlotSource: Sendable {
    func slots(partnerId: String, on day: Date) async -> [ReservableSlot]
}

// MARK: - A request

public enum ReservationRequestStatus: String, Codable, CaseIterable, Sendable {
    case requested, confirmed, alternateOffered, cantDo, withdrawn, cancelledByVenue, expired

    /// Nothing more can happen to it: a new ask is a new request.
    public var isClosed: Bool {
        switch self {
        case .requested, .confirmed, .alternateOffered: return false
        case .cantDo, .withdrawn, .cancelledByVenue, .expired: return true
        }
    }
}

/// One step in a request's history: what it became, when, and whose step it was.
public struct ReservationRequestEvent: Equatable, Codable, Sendable {
    /// What the step came to. It is the request's status after the step, with one exception: when a
    /// confirmed table stood through a change that didn't happen, the request is `confirmed` again and
    /// this says how the ask for the change ended (`cantDo`, `withdrawn`, `expired`).
    public var status: ReservationRequestStatus
    public var side: ReservationRequestRules.Side
    public var at: Date
    /// The request's revision after this step.
    public var revision: Int
    /// The time asked for or offered at this step, when the step was about a time.
    public var time: Date?
    public var partySize: Int?

    public init(status: ReservationRequestStatus, side: ReservationRequestRules.Side, at: Date, revision: Int,
                time: Date? = nil, partySize: Int? = nil) {
        self.status = status
        self.side = side
        self.at = at
        self.revision = revision
        self.time = time
        self.partySize = partySize
    }
}

public struct ReservationRequest: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var partnerId: String
    public var slotId: String?
    public var planId: String?
    public var requestedBy: String
    /// All the bar learns about who (decision D2).
    public var firstName: String
    public var partySize: Int
    public var requestedFor: Date
    /// The bar's other time.
    public var offered: Date?
    public var note: String?
    public var venueNote: String?
    public var status: ReservationRequestStatus
    public var history: [ReservationRequestEvent]
    public var revision: Int
    public var expiresAt: Date
    /// The table the bar has confirmed, while one stands. A confirmed table is kept when its guest asks
    /// to change it: the ask is `requestedFor` and `partySize`, and this is the table until the bar
    /// answers. Nil before the first confirmation, and once the request is closed.
    public var confirmedFor: Date?
    public var confirmedParty: Int?

    public init(id: String, partnerId: String, slotId: String? = nil, planId: String? = nil, requestedBy: String,
                firstName: String, partySize: Int, requestedFor: Date, offered: Date? = nil, note: String? = nil,
                venueNote: String? = nil, status: ReservationRequestStatus = .requested,
                history: [ReservationRequestEvent] = [], revision: Int = 1, expiresAt: Date,
                confirmedFor: Date? = nil, confirmedParty: Int? = nil) {
        self.id = id
        self.partnerId = partnerId
        self.slotId = slotId
        self.planId = planId
        self.requestedBy = requestedBy
        self.firstName = firstName
        self.partySize = partySize
        self.requestedFor = requestedFor
        self.offered = offered
        self.note = note
        self.venueNote = venueNote
        self.status = status
        self.history = history
        self.revision = revision
        self.expiresAt = expiresAt
        self.confirmedFor = confirmedFor
        self.confirmedParty = confirmedParty
    }
}

public enum ReservationRequestAction: Equatable, Sendable {
    // The guest
    case request, acceptOffer, turnDownOffer, withdraw, askToChange(time: Date?, partySize: Int?)
    // The bar
    case confirm, offer(time: Date, note: String?), cantDo(note: String?), cancel(note: String?)
    // The clock
    case expire
}

/// Why a step on a request wasn't taken. The request is left exactly as it was.
public enum ReservationRequestProblem: Error, Equatable, Sendable {
    /// Not this side's step: a guest can't confirm, and a bar can't withdraw.
    case notYourStep
    /// The step can't follow where the request stands.
    case notNow
    /// Nothing more can happen to it: a new ask is a new request.
    case closed
    /// `.request` is only for a draft, and this one has been sent.
    case alreadySent
    /// It lapsed before this step could be taken. The clock's own step comes first.
    case lapsed
    /// The clock's step, before its time.
    case notDue
    /// The bar isn't taking requests.
    case notTaking
    /// A table needs a first name.
    case noName
    /// Not a party of 1 to `ReservationRules.maxParty`.
    case party
    /// More than the bar, or the set time, takes.
    case partyTooLarge(largest: Int)
    /// Outside the bar's hours.
    case outsideHours
    /// Not inside the set time it was asked for.
    case outsideSlot
    /// Under two hours away, or already been.
    case tooSoon
    /// Further ahead than a bar is asked.
    case tooFar
    /// The same time and party size as before.
    case nothingNew
    /// The store has no such request, or no such bar.
    case notFound
}

/// The one place that says what may follow what.
///
/// | From | Guest may | Bar may | Clock |
/// | --- | --- | --- | --- |
/// | `requested` | `withdraw`, `askToChange` (stays `requested`) | `confirm`, `offer`, `cantDo` | `expire` |
/// | `alternateOffered` | `acceptOffer`, `turnDownOffer`, `askToChange` (back to `requested`) | `offer` again, `cantDo` | `expire` |
/// | `confirmed` | `withdraw` (a cancellation), `askToChange` (back to `requested`) | `cancel` | none |
/// | `cantDo`, `withdrawn`, `cancelledByVenue`, `expired` | a new request | nothing | nothing |
///
/// One thing the table leaves to be said: a confirmed table is kept while its guest asks to change it
/// (`ReservationRequest.confirmedFor`). While it is kept, an ask that ends without the bar confirming
/// it (the bar can't, the offer is turned down, nobody answers in time) puts the request back to
/// `confirmed` at the table that stood. Asking for a change never costs anyone the table they had.
/// Only `withdraw` and the bar's `cancel` end a confirmed table.
public enum ReservationRequestRules {
    public enum Side: String, Codable, Sendable { case guest, venue, clock }

    /// A request lapses this long after it was made...
    public static let answerWithin: TimeInterval = 24 * 3600
    /// ...or this long before the time asked for, whichever is first. So nothing can be asked for
    /// under two hours out: it would lapse as it was made.
    public static let lead: TimeInterval = 2 * 3600
    /// How far ahead a bar can be asked: as far as a plan can be made.
    public static let maxAhead: TimeInterval = TimeInterval(PlanDraft.daysAhead + 1) * 86_400
    public static let maxFirstName = 40

    // MARK: Whose step

    public static func side(of action: ReservationRequestAction) -> Side {
        switch action {
        case .request, .acceptOffer, .turnDownOffer, .withdraw, .askToChange: return .guest
        case .confirm, .offer, .cantDo, .cancel: return .venue
        case .expire: return .clock
        }
    }

    // MARK: The clock

    /// A request lapses 24 hours after it was made, or 2 hours before the time asked for, whichever is first.
    public static func expiry(requestedAt: Date, requestedFor: Date) -> Date {
        min(requestedAt.addingTimeInterval(answerWithin), requestedFor.addingTimeInterval(-lead))
    }

    /// True when the clock's step is due: the bar, or the guest with an offer in hand, hasn't answered in time.
    public static func isDue(_ request: ReservationRequest, at now: Date) -> Bool {
        (request.status == .requested || request.status == .alternateOffered) && !request.history.isEmpty
            && now >= request.expiresAt
    }

    // MARK: What a bar takes

    /// True when `time` is inside the bar's hours, on the calendar's wall clock. A bar that closes after
    /// midnight is open in the small hours of the next day.
    public static func isOpen(_ partner: ReservablePartner, at time: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard partner.closesAt > partner.opensAt else { return false }
        let hours = partner.opensAt..<partner.closesAt
        return hours.contains(minute) || hours.contains(minute + 1_440)
    }

    /// What is wrong with asking for `time` and `partySize`, or nil when it can be asked. The request
    /// page shows this before anything is sent, and `apply` holds a new ask and a change to the same.
    /// - Parameters:
    ///   - partner: the bar. With none, only the limits every request has are checked.
    ///   - slot: the set time the ask is for, when it is for one. Its own window stands in for the bar's hours.
    public static func asking(time: Date, partySize: Int, now: Date, partner: ReservablePartner? = nil,
                              slot: ReservableSlot? = nil, calendar: Calendar) -> ReservationRequestProblem? {
        guard ReservationRules.isValidParty(partySize) else { return .party }
        if let partner {
            guard partner.takesRequests else { return .notTaking }
            let largest = slot?.largestParty ?? partner.largestParty
            guard partySize <= largest else { return .partyTooLarge(largest: largest) }
        } else if let largest = slot?.largestParty, partySize > largest {
            return .partyTooLarge(largest: largest)
        }
        guard time.addingTimeInterval(-lead) > now else { return .tooSoon }
        guard time.timeIntervalSince(now) <= maxAhead else { return .tooFar }
        if let slot {
            if let partner, slot.partnerId != partner.id { return .outsideSlot }
            guard time >= slot.startsAt, time < slot.endsAt else { return .outsideSlot }
        } else if let partner, !isOpen(partner, at: time, calendar: calendar) {
            return .outsideHours
        }
        return nil
    }

    // MARK: The table that stands

    /// The table the bar has confirmed and nobody has ended: the confirmed time and size, which stay
    /// as they are while a change is being asked for. Nil before a confirmation and once it is closed.
    public static func standingTable(_ request: ReservationRequest) -> (startsAt: Date, partySize: Int)? {
        guard !request.status.isClosed, !request.history.isEmpty else { return nil }
        if request.status == .confirmed { return (request.requestedFor, request.partySize) }
        guard let at = request.confirmedFor else { return nil }
        return (at, request.confirmedParty ?? request.partySize)
    }

    /// How an ask to change a confirmed table ended, when it ended without the change: the step that
    /// says so (`cantDo`, `expired` or `withdrawn`, with the time that didn't happen). Nil otherwise.
    public static func unmetChange(_ request: ReservationRequest) -> ReservationRequestEvent? {
        guard request.status == .confirmed, let last = request.history.last, last.status != .confirmed else { return nil }
        return last
    }

    // MARK: One step

    /// `request` after `action`, or why it can't be taken. A refused step returns nothing changed.
    /// - Parameters:
    ///   - side: who is taking the step. Each action belongs to one side.
    ///   - partner: the bar, so a new ask and a change are held to its hours and its largest party.
    ///   - slot: the set time the request is for, when it is for one.
    public static func apply(_ action: ReservationRequestAction, to request: ReservationRequest, by side: Side, at now: Date,
                             partner: ReservablePartner? = nil, slot: ReservableSlot? = nil,
                             calendar: Calendar = .current) -> Result<ReservationRequest, ReservationRequestProblem> {
        guard side == self.side(of: action) else { return .failure(.notYourStep) }
        if case .request = action { return make(request, at: now, partner: partner, slot: slot, calendar: calendar) }
        // A draft has only one step: being sent.
        guard !request.history.isEmpty else { return .failure(.notNow) }
        guard !request.status.isClosed else { return .failure(.closed) }
        if action != .expire, isDue(request, at: now) { return .failure(.lapsed) }

        let status = request.status
        let waiting = status == .requested || status == .alternateOffered
        /// A confirmed table standing behind a newer ask.
        let kept = status == .confirmed ? nil : standingTable(request)
        var out = request

        func step(_ next: ReservationRequestStatus, saying said: ReservationRequestStatus? = nil, time: Date?,
                  partySize: Int? = nil) {
            out.status = next
            out.revision += 1
            out.history.append(ReservationRequestEvent(status: said ?? next, side: side, at: now, revision: out.revision,
                                                       time: time, partySize: partySize))
        }
        /// The ask for a change ended as `said`, and the table that stood is the table again.
        func fallBack(to table: (startsAt: Date, partySize: Int), saying said: ReservationRequestStatus, unmet: Date?) {
            let askedParty = out.partySize
            out.requestedFor = table.startsAt
            out.partySize = table.partySize
            out.confirmedFor = table.startsAt
            out.confirmedParty = table.partySize
            out.offered = nil
            step(.confirmed, saying: said, time: unmet, partySize: askedParty)
        }
        func close(_ next: ReservationRequestStatus) {
            out.offered = nil
            out.confirmedFor = nil
            out.confirmedParty = nil
            step(next, time: nil)
        }

        switch action {
        case .request:
            return .failure(.alreadySent)

        // The guest
        case .withdraw:
            guard status == .requested || status == .confirmed else { return .failure(.notNow) }
            close(.withdrawn)
        case .acceptOffer:
            guard status == .alternateOffered, let offered = request.offered else { return .failure(.notNow) }
            out.requestedFor = offered
            out.offered = nil
            out.confirmedFor = offered
            out.confirmedParty = out.partySize
            step(.confirmed, time: offered, partySize: out.partySize)
        case .turnDownOffer:
            guard status == .alternateOffered else { return .failure(.notNow) }
            if let kept { fallBack(to: kept, saying: .withdrawn, unmet: request.offered) } else { close(.withdrawn) }
        case .askToChange(let time, let partySize):
            let newTime = time ?? request.requestedFor, newParty = partySize ?? request.partySize
            if let kept, newTime == kept.startsAt, newParty == kept.partySize {
                // Asking for the table that stands is taking the ask back.
                fallBack(to: kept, saying: .withdrawn, unmet: request.requestedFor)
                break
            }
            guard newTime != request.requestedFor || newParty != request.partySize else { return .failure(.nothingNew) }
            if let problem = asking(time: newTime, partySize: newParty, now: now, partner: partner, slot: slot, calendar: calendar) {
                return .failure(problem)
            }
            if status == .confirmed {
                out.confirmedFor = request.requestedFor
                out.confirmedParty = request.partySize
            }
            out.requestedFor = newTime
            out.partySize = newParty
            out.offered = nil
            out.venueNote = nil
            out.expiresAt = expiry(requestedAt: now, requestedFor: newTime)
            step(.requested, time: newTime, partySize: newParty)

        // The bar
        case .confirm:
            guard status == .requested else { return .failure(.notNow) }
            out.confirmedFor = request.requestedFor
            out.confirmedParty = request.partySize
            out.offered = nil
            out.venueNote = nil
            step(.confirmed, time: request.requestedFor, partySize: request.partySize)
        case .offer(let time, let note):
            guard waiting else { return .failure(.notNow) }
            guard time != request.requestedFor, time != request.offered else { return .failure(.nothingNew) }
            guard time > now else { return .failure(.tooSoon) }
            guard time.timeIntervalSince(now) <= maxAhead else { return .failure(.tooFar) }
            out.offered = time
            out.venueNote = ReservationRules.notes(note)
            step(.alternateOffered, time: time)
        case .cantDo(let note):
            guard waiting else { return .failure(.notNow) }
            out.venueNote = ReservationRules.notes(note)
            if let kept { fallBack(to: kept, saying: .cantDo, unmet: request.requestedFor) } else { close(.cantDo) }
        case .cancel(let note):
            guard status == .confirmed else { return .failure(.notNow) }
            out.venueNote = ReservationRules.notes(note)
            close(.cancelledByVenue)

        // The clock
        case .expire:
            guard waiting else { return .failure(.notNow) }
            guard now >= request.expiresAt else { return .failure(.notDue) }
            if let kept { fallBack(to: kept, saying: .expired, unmet: request.requestedFor) } else { close(.expired) }
        }
        return .success(out)
    }

    /// A draft as it is first kept: checked, trimmed, at revision 1, with its first step and its clock.
    private static func make(_ draft: ReservationRequest, at now: Date, partner: ReservablePartner?, slot: ReservableSlot?,
                             calendar: Calendar) -> Result<ReservationRequest, ReservationRequestProblem> {
        guard draft.history.isEmpty, draft.status == .requested else { return .failure(.alreadySent) }
        if let partner, partner.id != draft.partnerId { return .failure(.notFound) }
        let name = draft.firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(.noName) }
        if let problem = asking(time: draft.requestedFor, partySize: draft.partySize, now: now, partner: partner, slot: slot,
                                calendar: calendar) {
            return .failure(problem)
        }
        var out = draft
        out.firstName = String(name.prefix(maxFirstName))
        out.note = ReservationRules.notes(draft.note)
        out.offered = nil
        out.venueNote = nil
        out.confirmedFor = nil
        out.confirmedParty = nil
        out.revision = 1
        out.expiresAt = expiry(requestedAt: now, requestedFor: draft.requestedFor)
        out.history = [ReservationRequestEvent(status: .requested, side: .guest, at: now, revision: 1, time: draft.requestedFor,
                                               partySize: draft.partySize)]
        return .success(out)
    }

    /// A request that hasn't been sent: what `.request` takes. The first name is the first word of
    /// `firstName`'s trimmed text, so a whole name typed by habit isn't handed to the bar.
    public static func draft(id: String, partner: ReservablePartner, slot: ReservableSlot? = nil, planId: String? = nil,
                             requestedBy: String, firstName: String, partySize: Int, requestedFor: Date,
                             note: String? = nil) -> ReservationRequest {
        let name = firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ReservationRequest(id: id, partnerId: partner.id, slotId: slot?.id, planId: planId, requestedBy: requestedBy,
                                  firstName: name.isEmpty ? "" : inviteFirstName(name), partySize: partySize,
                                  requestedFor: requestedFor, note: ReservationRules.notes(note),
                                  expiresAt: requestedFor.addingTimeInterval(-lead))
    }

    // MARK: Confirmed: the reservation that goes on the plan

    /// The id of the reservation a request's table is kept as.
    public static func reservationId(for request: ReservationRequest) -> String { "lore-" + request.id }

    /// The table a request holds, as a reservation (provider `.lore`): the confirmed time and size, at the
    /// bar, on the request's plan. Nil when no table stands. The note to the bar is not carried over:
    /// it was written for the bar, and a reservation's notes are read by everyone on the plan.
    public static func reservation(from request: ReservationRequest, partner: ReservablePartner,
                                   bookerName: String?) -> Reservation? {
        guard partner.id == request.partnerId, let table = standingTable(request) else { return nil }
        let confirmedAt = request.history.last { $0.status == .confirmed }?.at ?? request.history.last?.at ?? table.startsAt
        let reservation = Reservation(id: reservationId(for: request), provider: .lore,
                                      venue: ReservationVenue(name: partner.name, area: partner.area, latitude: partner.latitude,
                                                              longitude: partner.longitude, category: .drinks),
                                      startsAt: table.startsAt, partySize: table.partySize, bookedBy: request.requestedBy,
                                      bookedByName: bookerName, planId: request.planId, updatedAt: confirmedAt)
        return ReservationRules.problems(reservation).isEmpty ? reservation : nil
    }

    // MARK: A plan that stops at a partner bar

    /// The first of a plan's stops that is a bar taking requests, with that bar. A name alone is never
    /// enough (another bar may have it): the stop has to be on the map, within a short walk of the bar.
    public static func partner(for stops: [InviteStop], in partners: [ReservablePartner]) -> (partner: ReservablePartner, stop: InviteStop)? {
        for stop in stops where !stop.isPrivate {
            if let partner = partners.first(where: { $0.takesRequests && isAt(stop, $0) }) { return (partner, stop) }
        }
        return nil
    }

    static func isAt(_ stop: InviteStop, _ partner: ReservablePartner) -> Bool {
        guard PlaceMatch.key(stop.name) == PlaceMatch.key(partner.name), !PlaceMatch.key(stop.name).isEmpty,
              let a = stop.latitude, let b = stop.longitude, let c = partner.latitude, let d = partner.longitude else { return false }
        return ExploreCoordinate(latitude: a, longitude: b).distance(to: ExploreCoordinate(latitude: c, longitude: d))
            <= PlaceMatch.sameSpotMeters
    }

    // MARK: A bar's own page

    /// Of your asks at one bar, the one its page shows: the one still open, else the last one to have
    /// had something happen to it, while its evening is still ahead. An ask you took back has nothing
    /// to show.
    public static func latest(of requests: [ReservationRequest], at partnerId: String, now: Date) -> ReservationRequest? {
        requests.filter { request in
            request.partnerId == partnerId && request.status != .withdrawn && !request.history.isEmpty
                && now < request.requestedFor.addingTimeInterval(ReservationRules.overAfter)
        }
        .sorted { a, b in
            if a.status.isClosed != b.status.isClosed { return !a.status.isClosed }
            let x = a.history.last?.at ?? .distantPast, y = b.history.last?.at ?? .distantPast
            return x != y ? x > y : a.id < b.id
        }
        .first
    }

    // MARK: An evening at a bar

    /// True when a minute of the day is in the small hours of a bar's night: before it opens, and
    /// before it closes past midnight.
    static func isAfterMidnight(_ minute: Int, at partner: ReservablePartner) -> Bool {
        minute < partner.opensAt && minute + 1_440 < partner.closesAt
    }

    /// The evening a time at a bar belongs to, as the start of its day: 1 AM on Friday, at a bar open
    /// until 2, is Thursday's night.
    public static func evening(of time: Date, at partner: ReservablePartner, calendar: Calendar) -> Date {
        let parts = calendar.dateComponents([.hour, .minute], from: time)
        let day = calendar.startOfDay(for: time)
        guard isAfterMidnight((parts.hour ?? 0) * 60 + (parts.minute ?? 0), at: partner) else { return day }
        return calendar.date(byAdding: .day, value: -1, to: day) ?? day
    }

    /// A time of day on an evening at a bar. Past midnight it is the next calendar day: "1 AM on
    /// Thursday night" is Friday at 1.
    public static func time(onEvening evening: Date, hour: Int, minute: Int, at partner: ReservablePartner,
                            calendar: Calendar) -> Date {
        let day = calendar.startOfDay(for: evening)
        let late = isAfterMidnight(hour * 60 + minute, at: partner)
        let base = late ? calendar.date(byAdding: .day, value: 1, to: day) ?? day : day
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
    }

    /// Where the request page starts: 8 PM, or when the bar opens if that is later, on the first
    /// evening that can still be asked for.
    public static func suggested(now: Date, at partner: ReservablePartner, calendar: Calendar) -> Date {
        let minute = min(max(20 * 60, partner.opensAt), max(partner.opensAt, partner.closesAt - 60))
        var evening = calendar.startOfDay(for: now)
        for _ in 0..<3 {
            let time = self.time(onEvening: evening, hour: (minute / 60) % 24, minute: minute % 60, at: partner, calendar: calendar)
            if time.addingTimeInterval(-lead) > now { return time }
            evening = calendar.date(byAdding: .day, value: 1, to: evening) ?? evening.addingTimeInterval(86_400)
        }
        return now.addingTimeInterval(86_400)
    }

    // MARK: On the plan's page, before there is a table

    /// A request as one person on its plan sees it while it has no table yet: the card the plan's page
    /// draws where a reservation's card would be. Everyone on the plan reads where it stands. Nil when
    /// there is nothing to say to this person: the ask was taken back, or (for anyone but its asker) it
    /// lapsed. It never says who else is coming.
    public static func card(for request: ReservationRequest, venue: String, viewer: String, calendar: Calendar) -> ReservationCard? {
        guard !request.history.isEmpty, request.status != .withdrawn else { return nil }
        let isAsker = ReservationStoreRules.same(viewer, request.requestedBy)
        let line = isAsker ? ReservationCopy.requestStanding(request, venue: venue, calendar: calendar)
            : ReservationCopy.requestLine(request, venue: venue, calendar: calendar)
        guard let line else { return nil }
        return ReservationCard(title: ReservationCopy.table(for: request.partySize, at: venue),
                               when: PlanInviteCopy.when(request.requestedFor, calendar: calendar),
                               bookedLine: ReservationCopy.asked(by: request.firstName, isYou: isAsker), statusLine: line)
    }
}

// MARK: - The bar's side

/// What the bar gets about one request, and all it gets (decision D2): a first name, a party size, a
/// time, a note, a slot's label and a status. No user id, no plan id and nobody else's name. `id` is the
/// request's own id, so an answer can say which request it answers. `init(_:slotLabel:)` builds it from
/// a request, and `PartnerDeskRowTests` checks that nothing else is in it.
public struct PartnerDeskRow: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var firstName: String
    public var partySize: Int
    public var time: Date
    public var note: String?
    public var slotLabel: String?
    public var status: ReservationRequestStatus

    public init(id: String, firstName: String, partySize: Int, time: Date, note: String? = nil,
                slotLabel: String? = nil, status: ReservationRequestStatus) {
        self.id = id
        self.firstName = firstName
        self.partySize = partySize
        self.time = time
        self.note = note
        self.slotLabel = slotLabel
        self.status = status
    }

    /// The row a bar gets for `request`. The time is the one on the table now: the bar's own offer while
    /// one is out, else the time asked for. Who asked (beyond a first name), the plan and everyone on it
    /// are left behind here, and nothing downstream of a row can bring them back.
    public init(_ request: ReservationRequest, slotLabel: String? = nil) {
        self.init(id: request.id, firstName: request.firstName, partySize: request.partySize,
                  time: request.status == .alternateOffered ? request.offered ?? request.requestedFor : request.requestedFor,
                  note: ReservationRules.notes(request.note), slotLabel: slotLabel, status: request.status)
    }
}

// MARK: - The boundary

/// Where requests are kept and answered. Guest and bar act on the same store, and `changes()` is what
/// makes a status live: the guest's page and every group member's plan page redraw when the bar
/// answers. `InMemoryReservationRequestStore` is the only implementation in this phase.
public protocol ReservationRequestStore: Sendable {
    func partners() async -> [ReservablePartner]
    func requests(for userId: String) async throws -> [ReservationRequest]
    func request(onPlan planId: String) async throws -> ReservationRequest?
    /// One step. A new request is `.request` with its `draft` and no id; every other action names the
    /// request it acts on.
    /// Throws a `ReservationRequestProblem` when the step can't be taken; nothing is changed then.
    func send(_ action: ReservationRequestAction, on requestId: String?, draft: ReservationRequest?,
              by side: ReservationRequestRules.Side, at now: Date) async throws -> ReservationRequest
    /// The bar's inbox: only what a bar may see (decision D2).
    func desk(partnerId: String) async -> [PartnerDeskRow]
    func changes() -> AsyncStream<ReservationRequest>
}

// MARK: - The in-memory store

/// Every request in memory: the only request store in this phase, for tests, screenshots and the Debug
/// demo. Guest and bar act on the one store, each step goes through `ReservationRequestRules.apply`, and
/// `changes()` tells every listener as it happens. An actor, so two answers racing leave one winner:
/// the second finds the request already answered and is refused.
public actor InMemoryReservationRequestStore: ReservationRequestStore {
    private var rows: [String: ReservationRequest]
    private let bars: [ReservablePartner]
    private let slots: [ReservableSlot]
    private let calendar: Calendar
    private let broadcast = ReservationBroadcast<ReservationRequest>()

    /// - Parameters:
    ///   - partners: the bars there are. With none, nothing can be asked of anyone.
    ///   - slots: the set times a request can be for.
    ///   - requests: what is already kept, taken as it is.
    ///   - calendar: the wall clock the bars' hours are read on.
    public init(partners: [ReservablePartner] = [], slots: [ReservableSlot] = [], requests: [ReservationRequest] = [],
                calendar: Calendar = .current) {
        self.bars = partners
        self.slots = slots
        self.rows = Dictionary(requests.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.calendar = calendar
    }

    // MARK: Reading

    public func partners() async -> [ReservablePartner] { bars }

    /// Yours, soonest first.
    public func requests(for userId: String) async throws -> [ReservationRequest] {
        rows.values.filter { ReservationStoreRules.same($0.requestedBy, userId) }
            .sorted { ($0.requestedFor, $0.id) < ($1.requestedFor, $1.id) }
    }

    /// The request on a plan: the one still open, else the one that last had something happen to it.
    public func request(onPlan planId: String) async throws -> ReservationRequest? {
        rows.values.filter { $0.planId == planId }
            .sorted { a, b in
                if a.status.isClosed != b.status.isClosed { return !a.status.isClosed }
                let x = a.history.last?.at ?? .distantPast, y = b.history.last?.at ?? .distantPast
                return x != y ? x > y : a.id < b.id
            }
            .first
    }

    // MARK: One step

    public func send(_ action: ReservationRequestAction, on requestId: String?, draft: ReservationRequest?,
                     by side: ReservationRequestRules.Side, at now: Date) async throws -> ReservationRequest {
        if case .request = action {
            guard side == .guest else { throw ReservationRequestProblem.notYourStep }
            guard requestId == nil, let draft else { throw ReservationRequestProblem.notNow }
            guard !draft.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !draft.requestedBy.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ReservationRequestProblem.notFound
            }
            guard rows[draft.id] == nil else { throw ReservationRequestProblem.alreadySent }
            guard let partner = bars.first(where: { $0.id == draft.partnerId }) else { throw ReservationRequestProblem.notFound }
            var slot: ReservableSlot?
            if let slotId = draft.slotId {
                guard let found = slots.first(where: { $0.id == slotId && $0.partnerId == partner.id }) else {
                    throw ReservationRequestProblem.outsideSlot
                }
                slot = found
            }
            // A plan has one ask out at a time.
            if let planId = draft.planId, rows.values.contains(where: { $0.planId == planId && !$0.status.isClosed }) {
                throw ReservationRequestProblem.notNow
            }
            let kept = try ReservationRequestRules.apply(.request, to: draft, by: side, at: now, partner: partner, slot: slot,
                                                         calendar: calendar).get()
            rows[kept.id] = kept
            broadcast.send(kept)
            return kept
        }

        guard let requestId, var current = rows[requestId] else { throw ReservationRequestProblem.notFound }
        let partner = bars.first { $0.id == current.partnerId }
        let slot = current.slotId.flatMap { id in slots.first { $0.id == id } }
        // The clock first: what has lapsed has lapsed before anything else happens to it.
        if action != .expire, ReservationRequestRules.isDue(current, at: now),
           case .success(let lapsed) = ReservationRequestRules.apply(.expire, to: current, by: .clock, at: now) {
            rows[requestId] = lapsed
            broadcast.send(lapsed)
            current = lapsed
        }
        let kept = try ReservationRequestRules.apply(action, to: current, by: side, at: now, partner: partner, slot: slot,
                                                     calendar: calendar).get()
        rows[requestId] = kept
        broadcast.send(kept)
        return kept
    }

    // MARK: The bar's side

    /// One bar's inbox, and only that bar's: what is still open first (asked, offered or confirmed), then by time.
    public func desk(partnerId: String) async -> [PartnerDeskRow] {
        rows.values.filter { $0.partnerId == partnerId }
            .sorted { a, b in
                if a.status.isClosed != b.status.isClosed { return !a.status.isClosed }
                return (a.requestedFor, a.id) < (b.requestedFor, b.id)
            }
            .map { request in
                PartnerDeskRow(request, slotLabel: request.slotId.flatMap { id in slots.first { $0.id == id }?.label })
            }
    }

    public nonisolated func changes() -> AsyncStream<ReservationRequest> { broadcast.stream() }

    // MARK: For tests and the demo

    /// Every request as it is kept, soonest first. Not what any one side may see: for tests.
    public func everything() -> [ReservationRequest] {
        rows.values.sorted { ($0.requestedFor, $0.id) < ($1.requestedFor, $1.id) }
    }

    /// The clock, run by hand: lapses everything that is due at `now`, and says what it lapsed.
    @discardableResult
    public func lapse(at now: Date) -> [ReservationRequest] {
        var out: [ReservationRequest] = []
        for request in everything() where ReservationRequestRules.isDue(request, at: now) {
            guard case .success(let lapsed) = ReservationRequestRules.apply(.expire, to: request, by: .clock, at: now) else { continue }
            rows[lapsed.id] = lapsed
            broadcast.send(lapsed)
            out.append(lapsed)
        }
        return out
    }
}

// MARK: - Set times, made up

/// Set times from a fixed list: the seed's one crawl stop unless another list is given. The bar-crawl
/// branch conforms to `ReservableSlotSource` with real ones when both exist.
public struct SeedSlotSource: ReservableSlotSource {
    private let all: [ReservableSlot]
    private let calendar: Calendar

    public init(slots: [ReservableSlot] = [ReservationSeed.crawlSlot], calendar: Calendar = ReservationSeed.calendar) {
        self.all = slots
        self.calendar = calendar
    }

    /// One bar's set times that start on `day`, soonest first.
    public func slots(partnerId: String, on day: Date) async -> [ReservableSlot] {
        all.filter { $0.partnerId == partnerId && calendar.isDate($0.startsAt, inSameDayAs: day) }
            .sorted { ($0.startsAt, $0.id) < ($1.startsAt, $1.id) }
    }
}
