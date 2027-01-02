import Foundation
import UserNotifications
import LoreCore

// One local reminder for a reservation (universe/reservations, docs/universe/reservations.md,
// section 13). Behind `LaunchFlags.reservationReminders`, which is off in every build and needs Ben and
// Noah's call on the one-push-a-day rule first (decision D1).
//
// Part 4: `ReservationReminderScheduler`, the `UNUserNotificationCenter` implementation of LoreCore's
// `ReservationReminderScheduling`, built like `EveningNudgeScheduler.makeRequest`; its notification
// category, with "Turn off this reminder" on the notification itself; what a tap on one does; and
// `ReservationReminderWishes`, which reservations this person asked to be reminded of, on this phone.
// The rules (when it fires, what is set and what goes, one push a day) are LoreCore's
// `ReservationReminderRules`. Nothing here is reached unless the flag is on and the person turned a
// reservation's switch on, and nothing here touches the network.

// MARK: - What was asked for

/// The reservations whose reminder this person turned on, on this phone. A reminder never comes unasked:
/// this starts empty, and a switch on one reservation's page is the only thing that adds to it. Emptied
/// at log out.
struct ReservationReminderWishes: @unchecked Sendable {
    static let key = "lore.reservation.reminders.wanted"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var all: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }

    func contains(_ reservationId: String) -> Bool { all.contains(reservationId) }

    func set(_ reservationId: String, wanted: Bool) {
        var ids = all
        if wanted { ids.insert(reservationId) } else { ids.remove(reservationId) }
        write(ids)
    }

    /// Forgets the wishes for reservations that are no longer there to be reminded of.
    func keep(only reservationIds: Set<String>) {
        let ids = all
        let kept = ids.intersection(reservationIds)
        if kept != ids { write(kept) }
    }

    func clear() { defaults.removeObject(forKey: Self.key) }

    private func write(_ ids: Set<String>) {
        if ids.isEmpty { defaults.removeObject(forKey: Self.key) } else { defaults.set(ids.sorted(), forKey: Self.key) }
    }
}

// MARK: - The phone's notification center

/// A reservation's reminder as a local notification: identifier `lore.reservation.<id>`, a calendar
/// trigger two hours before the table, and "Turn off this reminder" on the notification itself. It is
/// set only from a person's own tap on that reservation's switch, and it carries where, when and for how
/// many: never anyone's name, and never a confirmation detail.
struct ReservationReminderScheduler: ReservationReminderScheduling {
    static let categoryId = "lore.reservation"
    static let turnOffActionId = "lore.reservation.turnOff"
    /// `type` in the payload. `PushRoute` has no route for it: a tap opens the plan (`tap`).
    static let payloadType = "reservation_reminder"
    static let reservationIdKey = "reservation_id"
    static let planIdKey = "plan_id"
    static let revisionKey = "revision"
    /// The moment it fires, as seconds since the reference date, so what is pending reads back exactly.
    static let fireKey = "fire"

    /// The calendar its trigger is read in.
    var calendar: Calendar = .current

    /// "Turn off this reminder", right on the notification. Runs in the background and opens nothing.
    static var category: UNNotificationCategory {
        let off = UNNotificationAction(identifier: turnOffActionId, title: ReservationCopy.reminderTurnOff,
                                       options: [], icon: UNNotificationActionIcon(systemImageName: "bell.slash"))
        return UNNotificationCategory(identifier: categoryId, actions: [off], intentIdentifiers: [], options: [])
    }

    // MARK: The request

    /// The notification for `reminder`. Its words are the reminder's own, which LoreCore makes from the
    /// venue, the time and the party size alone.
    static func makeRequest(_ reminder: ReservationReminder, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.categoryIdentifier = categoryId
        var info: [String: Any] = ["type": payloadType, reservationIdKey: reminder.reservationId,
                                   revisionKey: reminder.revision,
                                   fireKey: reminder.fireDate.timeIntervalSinceReferenceDate]
        if let planId = reminder.planId { info[planIdKey] = planId }
        content.userInfo = info
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.fireDate)
        let when = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: reminder.id, content: content, trigger: when)
    }

    /// The reminder a pending request is, or nil when the request isn't a reservation reminder.
    static func reminder(from request: UNNotificationRequest) -> ReservationReminder? {
        let info = request.content.userInfo
        guard let reservationId = ReservationReminder.reservationId(in: request.identifier),
              reservationId == self.reservationId(in: info) else { return nil }
        let fire = (info[fireKey] as? Double).map(Date.init(timeIntervalSinceReferenceDate:))
            ?? (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
        guard let fire else { return nil }
        return ReservationReminder(reservationId: reservationId, planId: planId(in: info), fireDate: fire,
                                   title: request.content.title, body: request.content.body,
                                   revision: info[revisionKey] as? Int ?? 0)
    }

    /// The reservation a reminder's payload is about. Nil for any other notification.
    static func reservationId(in userInfo: [AnyHashable: Any]) -> String? {
        guard userInfo["type"] as? String == payloadType, let id = userInfo[reservationIdKey] as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return id
    }

    /// The plan a reminder's payload points at, lowercased as `PlanPageRouter` takes it. Nil for any
    /// other notification, and for a reservation that is on no plan.
    static func planId(in userInfo: [AnyHashable: Any]) -> String? {
        guard userInfo["type"] as? String == payloadType, let id = userInfo[planIdKey] as? String,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, id.count <= 64 else { return nil }
        return id.lowercased()
    }

    // MARK: A tap

    /// What a response to a reservation reminder asks for.
    enum Tap: Equatable {
        /// "Turn off this reminder": that reservation's switch goes off. Opens nothing.
        case turnOff(reservationId: String)
        /// The notification itself was tapped: its plan's page opens, when it is on one.
        case open(planId: String?)
        /// Swiped away, or an action this build doesn't know: nothing.
        case nothing
    }

    /// Nil when the notification isn't a reservation reminder: the rest of the app's handling runs.
    static func tap(actionIdentifier: String, identifier: String, userInfo: [AnyHashable: Any]) -> Tap? {
        guard let reservationId = ReservationReminder.reservationId(in: identifier),
              reservationId == self.reservationId(in: userInfo) else { return nil }
        switch actionIdentifier {
        case turnOffActionId: return .turnOff(reservationId: reservationId)
        case UNNotificationDefaultActionIdentifier: return .open(planId: planId(in: userInfo))
        default: return .nothing
        }
    }

    /// PushNotifications.swift's hook (H10): true when `request` was a reservation reminder and has been
    /// dealt with. A tap opens the plan through `PlanPageRouter`, the way the widget does.
    static func handle(actionIdentifier: String, request: UNNotificationRequest,
                       wishes: ReservationReminderWishes = ReservationReminderWishes()) -> Bool {
        guard let tap = tap(actionIdentifier: actionIdentifier, identifier: request.identifier,
                            userInfo: request.content.userInfo) else { return false }
        switch tap {
        case .turnOff(let reservationId):
            turnOff(reservationId: reservationId, wishes: wishes)
        case .open(let planId):
            if let planId { DispatchQueue.main.async { PlanPageRouter.shared.planId = planId } }
        case .nothing:
            break
        }
        return true
    }

    /// "Turn off this reminder": the wish goes, and so does anything still set for it.
    static func turnOff(reservationId: String, wishes: ReservationReminderWishes = ReservationReminderWishes()) {
        wishes.set(reservationId, wanted: false)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [ReservationReminder.id(for: reservationId)])
    }

    /// Log out (AuthModel's hook, H11): every reservation reminder that is set or showing goes, and so
    /// does every wish. They were the last account's.
    static func cancelAll(wishes: ReservationReminderWishes = ReservationReminderWishes()) {
        wishes.clear()
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests.map(\.identifier).filter { ReservationReminder.reservationId(in: $0) != nil }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
        center.getDeliveredNotifications { notifications in
            let ids = notifications.map(\.request.identifier).filter { ReservationReminder.reservationId(in: $0) != nil }
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    // MARK: Everything else from Lore

    /// Every other Lore notification that is set, that went off and is still in Notification Center, or
    /// that the phone's own log says went off today: what `OnePushADay` weighs a reminder against. A
    /// pending reservation reminder is never "another" one (the rules weigh those against each other).
    /// One that already went off is: it was that day's push.
    static func otherPushes(pending: [UNNotificationRequest], delivered: [LorePush], logged: [LorePush], now: Date) -> [LorePush] {
        let set = pending.filter { ReservationReminder.reservationId(in: $0.identifier) == nil }.map { request in
            EveningNudgeScheduler.lorePush(identifier: request.identifier, userInfo: request.content.userInfo,
                                           date: (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? now)
        }
        return set + delivered + logged
    }

    // MARK: ReservationReminderScheduling

    func authorization() async -> ReminderAuthorization {
        Self.authorization(for: await UNUserNotificationCenter.current().notificationSettings().authorizationStatus)
    }

    static func authorization(for status: UNAuthorizationStatus) -> ReminderAuthorization {
        switch status {
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied: return .denied
        case .notDetermined: return .notAsked
        @unknown default: return .denied
        }
    }

    /// iOS's own prompt. Only ever called from the person's tap on a reservation's switch.
    func ask() async -> ReminderAuthorization {
        await PushManager.shared.requestPermission()
        return await authorization()
    }

    func pending() async -> [ReservationReminder] {
        await UNUserNotificationCenter.current().pendingNotificationRequests()
            .compactMap(Self.reminder(from:))
            .sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }
    }

    func otherLorePushes() async -> [LorePush] {
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let delivered = await center.deliveredNotifications().map {
            EveningNudgeScheduler.lorePush(identifier: $0.request.identifier, userInfo: $0.request.content.userInfo, date: $0.date)
        }
        return Self.otherPushes(pending: await center.pendingNotificationRequests(), delivered: delivered,
                                logged: LocalPushLog.fired(now: now), now: now)
    }

    /// A request with the reminder's identifier replaces the one that was set. Nothing is set unless
    /// notifications are allowed.
    func schedule(_ reminder: ReservationReminder) async throws {
        guard await authorization() == .allowed else { throw ReservationReminderError.notAllowed }
        try await UNUserNotificationCenter.current().add(Self.makeRequest(reminder, calendar: calendar))
    }

    func cancel(ids: [String]) async {
        let ours = ids.filter { ReservationReminder.reservationId(in: $0) != nil }
        guard !ours.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ours)
    }
}
