import Foundation

// One local reminder for a reservation, asked for on that reservation (docs/universe/reservations.md,
// section 13). Behind `LaunchFlags.reservationReminders`, which is off, and it needs Ben and Noah's call
// on the one-push-a-day rule first (decision D1). Part 1 fixed the reminder, the scheduler's boundary
// and the fake every test uses. Part 4 added the rules at the end of this file
// (`ReservationReminderRules`: when it fires, what to set and what to take away, and what the switch
// may truthfully say). The app's `UNUserNotificationCenter` scheduler is in ReservationReminders.swift.

/// A reminder as it is set on the phone. It says when and where, and for how many: never anyone else's
/// name, and never a confirmation detail.
public struct ReservationReminder: Equatable, Sendable {
    /// Every reservation reminder's identifier starts with this.
    public static let idPrefix = "lore.reservation."

    /// The identifier of the one reminder a reservation can have.
    public static func id(for reservationId: String) -> String { idPrefix + reservationId }

    /// The reservation a notification identifier is for, or nil when it isn't a reservation reminder.
    public static func reservationId(in identifier: String) -> String? {
        guard identifier.hasPrefix(idPrefix), identifier.count > idPrefix.count else { return nil }
        return String(identifier.dropFirst(idPrefix.count))
    }

    /// `"lore.reservation." + reservationId`.
    public var id: String
    public var reservationId: String
    public var planId: String?
    public var fireDate: Date
    /// "Table at 8 PM".
    public var title: String
    /// "Carbone, for 4."
    public var body: String
    /// The reservation's revision it was made from, so a change is seen to need a new one.
    public var revision: Int

    public init(reservationId: String, planId: String? = nil, fireDate: Date, title: String, body: String, revision: Int) {
        self.id = Self.id(for: reservationId)
        self.reservationId = reservationId
        self.planId = planId
        self.fireDate = fireDate
        self.title = title
        self.body = body
        self.revision = revision
    }
}

public enum ReminderAuthorization: Sendable { case allowed, denied, notAsked }

/// The phone's notifications, as far as a reservation reminder needs them.
public protocol ReservationReminderScheduling: Sendable {
    func authorization() async -> ReminderAuthorization
    /// iOS's own prompt, only from the person's tap.
    func ask() async -> ReminderAuthorization
    func pending() async -> [ReservationReminder]
    /// Everything else from Lore, delivered today or set.
    func otherLorePushes() async -> [LorePush]
    func schedule(_ reminder: ReservationReminder) async throws
    func cancel(ids: [String]) async
}

public enum ReservationReminderError: Error, Equatable { case notAllowed }

/// Records what was scheduled and cancelled, with an authorization a test sets. It is what every test
/// uses: nothing reaches the phone's notification center.
public actor FakeReservationReminderScheduler: ReservationReminderScheduling {
    /// One call, in the order it was made.
    public enum Call: Equatable, Sendable {
        case ask
        case schedule(ReservationReminder)
        case cancel([String])
    }

    private var state: ReminderAuthorization
    /// What `ask()` answers when iOS hasn't asked yet.
    private var askAnswer: ReminderAuthorization
    private var waiting: [String: ReservationReminder] = [:]
    private var others: [LorePush]
    public private(set) var calls: [Call] = []

    public init(authorization: ReminderAuthorization = .allowed, askAnswer: ReminderAuthorization = .allowed,
                pending: [ReservationReminder] = [], others: [LorePush] = []) {
        self.state = authorization
        self.askAnswer = askAnswer
        self.waiting = Dictionary(pending.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        self.others = others
    }

    // MARK: The protocol

    public func authorization() async -> ReminderAuthorization { state }

    /// As iOS does: it asks once. Already allowed or denied, the answer is what it was.
    public func ask() async -> ReminderAuthorization {
        calls.append(.ask)
        if state == .notAsked { state = askAnswer }
        return state
    }

    public func pending() async -> [ReservationReminder] {
        waiting.values.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    public func otherLorePushes() async -> [LorePush] { others }

    /// A reminder replaces the one with its identifier, as a notification request does. Nothing is set
    /// unless notifications are allowed.
    public func schedule(_ reminder: ReservationReminder) async throws {
        guard state == .allowed else { throw ReservationReminderError.notAllowed }
        calls.append(.schedule(reminder))
        waiting[reminder.id] = reminder
    }

    public func cancel(ids: [String]) async {
        calls.append(.cancel(ids))
        for id in ids { waiting[id] = nil }
    }

    // MARK: For tests

    public func setAuthorization(_ authorization: ReminderAuthorization, askAnswer: ReminderAuthorization? = nil) {
        state = authorization
        if let askAnswer { self.askAnswer = askAnswer }
    }

    public func setOthers(_ pushes: [LorePush]) { others = pushes }

    /// What was scheduled, in order, whether or not it was cancelled afterwards.
    public var scheduled: [ReservationReminder] {
        calls.compactMap { if case .schedule(let reminder) = $0 { return reminder } else { return nil } }
    }

    /// Every identifier a cancel named, in order.
    public var cancelled: [String] {
        calls.flatMap { call -> [String] in if case .cancel(let ids) = call { return ids } else { return [] } }
    }
}

// MARK: - The rules (Part 4)

/// When a reservation's reminder fires, and what should be set and what should go. Pure, so it is
/// tested without a phone. A reminder is asked for on one reservation, by one person, on their own
/// phone (`wanted`), and there is at most one for a reservation. It never comes unasked.
public enum ReservationReminderRules {
    /// Two hours before the table.
    public static let lead: TimeInterval = 2 * 3600
    /// A table this close gets no reminder: it would only say what the person already knows.
    public static let tooClose: TimeInterval = 30 * 60

    public enum Policy: Sendable {
        /// The default (decision D1): a reminder is not set on a day another Lore notification has
        /// gone off or is set. `OnePushADay` decides.
        case onePushADay
        /// A reminder the person asked for always fires. Here for Ben and Noah's call on D1.
        case alwaysFires
    }

    /// The policy every caller uses unless it passes its own. The one constant to change for D1.
    public static let policy: Policy = .onePushADay

    /// Two hours before the table, as a moment: exactly 7,200 seconds earlier, whatever the clocks do
    /// in between. Nil when that moment has passed, when the table is under 30 minutes away or behind
    /// us, and for a reservation that is cancelled or already a night.
    public static func fireDate(for reservation: Reservation, now: Date) -> Date? {
        guard reservation.status.isBooked, reservation.startsAt.timeIntervalSince(now) >= tooClose else { return nil }
        let fire = reservation.startsAt.addingTimeInterval(-lead)
        return fire > now ? fire : nil
    }

    /// The reminder for `reservation`, or nil when it gets none (`fireDate`). Its words say when, where
    /// and for how many. They never name a person, and carry nothing from the confirmation.
    public static func reminder(for reservation: Reservation, now: Date, calendar: Calendar) -> ReservationReminder? {
        guard let fire = fireDate(for: reservation, now: now) else { return nil }
        return ReservationReminder(reservationId: reservation.id, planId: reservation.planId, fireDate: fire,
                                   title: ReservationCopy.reminderTitle(reservation.startsAt, calendar: calendar),
                                   body: ReservationCopy.reminderBody(venue: reservation.venue.name, partySize: reservation.partySize),
                                   revision: reservation.revision)
    }

    /// A reminder as `OnePushADay` counts it: a Lore notification on its day, about no night.
    static func push(_ reminder: ReservationReminder) -> LorePush { LorePush(kind: .server, fireDate: reminder.fireDate) }

    /// The reminders that should be set, soonest first: one for each wanted reservation that gets one.
    /// Under `.onePushADay` a day that already has a Lore notification gets none, and a day with two
    /// wanted tables gets the earlier one's.
    static func planned(reservations: [Reservation], wanted: Set<String>, others: [LorePush], now: Date, calendar: Calendar,
                        policy: Policy) -> [ReservationReminder] {
        var seen: Set<String> = []
        let asked = reservations
            .filter { wanted.contains($0.id) && seen.insert($0.id).inserted }
            .compactMap { reminder(for: $0, now: now, calendar: calendar) }
            .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
        guard policy == .onePushADay else { return asked }
        var taken = others
        var out: [ReservationReminder] = []
        for reminder in asked where OnePushADay.allows(push(reminder), alongside: taken, calendar: calendar) {
            out.append(reminder)
            taken.append(push(reminder))
        }
        return out
    }

    /// What should be set and what should go, given what is wanted and what is pending.
    /// - Parameters:
    ///   - reservations: the ones this person can see, as they stand now.
    ///   - wanted: the reservations whose reminder this person turned on.
    ///   - pending: the reservation reminders set on the phone.
    ///   - others: everything else from Lore, delivered today or set. Never a reservation reminder.
    /// - Returns: `schedule`: new ones, and ones whose time or words changed (a request with the same
    ///   identifier replaces the old one). `cancel`: the identifiers of pending ones that should go:
    ///   unwanted, cancelled, gone, too close, or on a day that now has another Lore notification.
    ///   Running it again on its own result changes nothing.
    public static func reconcile(reservations: [Reservation], wanted: Set<String>, pending: [ReservationReminder],
                                 others: [LorePush], now: Date, calendar: Calendar,
                                 policy: Policy = ReservationReminderRules.policy) -> (schedule: [ReservationReminder], cancel: [String]) {
        let planned = planned(reservations: reservations, wanted: wanted, others: others, now: now, calendar: calendar, policy: policy)
        let keeps = Set(planned.map(\.id))
        let set = Dictionary(pending.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        let schedule = planned.filter { set[$0.id] != $0 }
        let cancel = Array(Set(pending.map(\.id)).subtracting(keeps)).sorted()
        return (schedule, cancel)
    }

    // MARK: What the switch may say

    /// Where one reservation's reminder stands, for the row that holds its switch. The row tells the
    /// truth: it says "Set for 6 PM" only when a reminder is set for then.
    public enum Standing: Equatable, Sendable {
        /// Not asked for.
        case off
        /// Set, for this moment.
        case set(Date)
        /// Asked for, but that day has another Lore notification, so it isn't set (`.onePushADay`).
        case notThatDay
        /// The two-hour mark has gone by, the table is over, or it is cancelled: there is nothing to set.
        case tooClose
        /// Asked for, but notifications are off for Lore.
        case notAllowed
    }

    /// - Parameter pending: the reservation reminders set on the phone, after the last `reconcile`.
    public static func standing(of reservation: Reservation, isWanted: Bool, pending: [ReservationReminder],
                                authorization: ReminderAuthorization, now: Date) -> Standing {
        guard fireDate(for: reservation, now: now) != nil else { return .tooClose }
        // Wanted, but iOS was never asked (a restored phone): the switch reads off, and turning it on asks.
        guard isWanted, authorization != .notAsked else { return .off }
        guard authorization == .allowed else { return .notAllowed }
        if let set = pending.first(where: { $0.reservationId == reservation.id }) { return .set(set.fireDate) }
        return .notThatDay
    }

    /// The line under the switch, or nil when there is nothing to add.
    public static func line(for standing: Standing, now: Date, calendar: Calendar) -> String? {
        switch standing {
        case .off: return nil
        case .set(let fireDate): return ReservationCopy.reminderSet(for: fireDate, now: now, calendar: calendar)
        case .notThatDay: return ReservationCopy.reminderNotThatDay
        case .tooClose: return ReservationCopy.reminderTooClose
        case .notAllowed: return ReservationCopy.reminderNotAllowed
        }
    }
}
