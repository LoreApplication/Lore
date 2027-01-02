import Foundation

// One local reminder for a reservation, asked for on that reservation (docs/universe/reservations.md,
// section 13). Behind `LaunchFlags.reservationReminders`, which is off, and it needs Ben and Noah's call
// on the one-push-a-day rule first (decision D1). Part 1 fixes the reminder, the scheduler's boundary
// and the fake every test uses. The rules (`ReservationReminderRules`: when it fires, what to set and
// what to take away) are Part 4, and so is the app's `UNUserNotificationCenter` scheduler.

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
