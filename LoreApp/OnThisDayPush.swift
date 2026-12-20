import Foundation
import UIKit
import UserNotifications
import LoreCore

// "On this day": one local notification a year after a Hall of Fame night ("A year ago tonight",
// 6 PM on the anniversary), which opens a short memory screen (HallOfFameMoments.swift). Rules and
// copy are in LoreCore (`OnThisDay`, HallOfFameMoments.swift). Nothing goes to a server.
//
// The day's one push (`OnePushADay`, docs/emotion-guardrails.md): it isn't set on a day another
// Lore notification went off or is set to; once it's set, the evening photo nudge sees it and
// steps aside that day; it's worked out again after the "Out last night?" reminder is set, and
// gives way to it; and a push from the server that arrives while Lore is open takes it out for
// that day. Only when notifications are already allowed (this never asks), and one tap mutes
// it, on the notification and in Settings.

/// The On this day switch (Settings → Notifications). On unless turned off, on this phone.
enum OnThisDayPreference {
    static let key = "lore.onThisDay.on"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func set(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}

enum OnThisDayScheduler {
    static let identifier = "lore.onThisDay"
    static let categoryId = "lore.onThisDay"
    static let turnOffActionId = "lore.onThisDay.turnOff"
    /// `type` in the payload (`PushRoute.onThisDay`).
    static let payloadType = "on_this_day"
    static let nightIdKey = "night_id"
    /// Your Hall of Fame nights, kept on the phone so Settings can set it again before they load.
    static let nightsKey = "lore.onThisDay.nights"

    /// "Turn off On this day", right on the notification. Runs in the background.
    static var category: UNNotificationCategory {
        let off = UNNotificationAction(identifier: turnOffActionId, title: OnThisDay.turnOffAction,
                                       options: [], icon: UNNotificationActionIcon(systemImageName: "bell.slash"))
        return UNNotificationCategory(identifier: categoryId, actions: [off], intentIdentifiers: [], options: [])
    }

    static func makeRequest(_ plan: OnThisDayPlan, night: OnThisDayNight, calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = OnThisDay.title
        content.body = OnThisDay.body(title: night.title, person: night.person)
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.userInfo = ["type": payloadType, nightIdKey: night.nightId]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: plan.fireDate)
        let when = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: when)
    }

    // MARK: Your Hall of Fame nights

    /// Your Hall of Fame nights that are on this phone, with their titles, who was there and scores.
    @MainActor
    static func nights(model: AppModel, marks: [HallOfFameMark]) -> [OnThisDayNight] {
        let keys = Dictionary(model.db.evenings.keys.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let scores = model.eveningScores
        return marks.compactMap { mark -> OnThisDayNight? in
            guard let key = keys[mark.nightId.lowercased()], let ev = model.db.evenings[key] else { return nil }
            return OnThisDayNight(nightId: key, day: ev.date.isEmpty ? mark.day : ev.date, title: ev.title,
                                  person: ev.person, score: scores[key])
        }
    }

    /// Your Hall of Fame nights once your nights have loaded; nil before (then `refresh` uses the
    /// ones kept on the phone, so an empty library never takes a set push out).
    @MainActor
    static func knownNights(model: AppModel) -> [OnThisDayNight]? {
        guard model.serverLibraryApplied else { return nil }
        return nights(model: model, marks: HallOfFameStore.shared.currentMarks())
    }

    static func saveNights(_ nights: [OnThisDayNight], defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(nights) { defaults.set(data, forKey: nightsKey) }
    }

    static func loadNights(_ defaults: UserDefaults = .standard) -> [OnThisDayNight] {
        guard let data = defaults.data(forKey: nightsKey),
              let nights = try? JSONDecoder().decode([OnThisDayNight].self, from: data) else { return [] }
        return nights
    }

    // MARK: Deciding

    /// Works out the next one and sets it, replaces it or takes it out. `nights`: your Hall of
    /// Fame nights when they're known (they're kept for later); nil uses the ones kept on the phone.
    static func refresh(nights: [OnThisDayNight]? = nil, now: Date = Date(),
                        defaults: UserDefaults = .standard) async {
        if let nights { saveNights(nights, defaults: defaults) }
        let known = nights ?? loadNights(defaults)
        let center = UNUserNotificationCenter.current()
        // Went off today already: today's had its push, and the next one is at least a day away,
        // so nothing changes until tomorrow (and today's record keeps counting for the nudge).
        if let last = LocalPushLog.entry(id: identifier, defaults: defaults), last.fireDate <= now,
           Calendar.current.isDate(last.fireDate, inSameDayAs: now) { return }
        let status = await center.notificationSettings().authorizationStatus
        let authorized = status == .authorized || status == .provisional || status == .ephemeral
        // Every other Lore notification, set or still in Notification Center, the photo nudge too.
        let scheduled = await center.pendingNotificationRequests().filter { $0.identifier != identifier }.map { request in
            EveningNudgeScheduler.lorePush(identifier: request.identifier, userInfo: request.content.userInfo,
                                           date: (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? now)
        }
        let went = await center.deliveredNotifications().filter { $0.request.identifier != identifier }.map { note in
            EveningNudgeScheduler.lorePush(identifier: note.request.identifier, userInfo: note.request.content.userInfo,
                                           date: note.date)
        }
        let others = scheduled + went + LocalPushLog.fired(now: now, defaults: defaults).filter { $0.kind != .onThisDay }
        let calendar = Calendar.current
        guard let plan = OnThisDay.next(nights: known, now: now, calendar: calendar, authorized: authorized,
                                        enabled: OnThisDayPreference.isOn(defaults), otherPushes: others),
              let night = known.first(where: { $0.nightId == plan.nightId })
        else {
            LocalPushLog.clearIfNotFired(id: identifier, now: now, defaults: defaults)
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            return
        }
        do {
            try await center.add(makeRequest(plan, night: night, calendar: calendar))
            LocalPushLog.record(id: identifier, fireDate: plan.fireDate, nightDate: plan.day, defaults: defaults)
        } catch {}
    }

    // MARK: Events

    /// A push from the server came in while Lore is open: it's today's one push, so an On this day
    /// set for later today is taken out (the next refresh picks the next anniversary).
    static func anotherPushArrived(at date: Date, calendar: Calendar = .current) {
        let center = UNUserNotificationCenter.current()
        let id = identifier
        center.getPendingNotificationRequests { requests in
            guard let mine = requests.first(where: { $0.identifier == id }),
                  let fire = (mine.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                  calendar.isDate(fire, inSameDayAs: date) else { return }
            LocalPushLog.clearIfNotFired(id: id)
            center.removePendingNotificationRequests(withIdentifiers: [id])
        }
    }

    /// "Turn off On this day" on the notification, or the Settings switch.
    static func turnOff(defaults: UserDefaults = .standard) {
        OnThisDayPreference.set(false, defaults: defaults)
        LocalPushLog.clearIfNotFired(id: identifier, defaults: defaults)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    /// Log out and account deletion: the push and the nights kept for it belong to the account
    /// that left. The switch stays (it's this phone's).
    static func cancel(defaults: UserDefaults = .standard) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        defaults.removeObject(forKey: nightsKey)
        LocalPushLog.clear(id: identifier, defaults: defaults)
    }
}

// MARK: - Opening it

/// Where a tapped "A year ago tonight" goes: RootView's `openPushRoute` sets the night, and
/// `hallOfFameMoments` opens the memory screen on it.
final class OnThisDayRouter: ObservableObject {
    static let shared = OnThisDayRouter()
    @Published var nightId: String?

    func open(_ nightId: String) { self.nightId = nightId }
}

/// The Jan 1 pack's state: the year it's open for, whether it's on screen (the morning debrief
/// waits for it), and the year this account last saw it on this phone (`JanFirstPack`).
final class JanFirstPackPresenter: ObservableObject {
    static let shared = JanFirstPackPresenter()

    struct Open: Identifiable, Equatable {
        let year: Int
        var id: Int { year }
    }

    @Published var open: Open?
    /// True while the pack is up.
    @Published var onScreen = false

    static func seenKey(_ userId: String) -> String { "lore.janFirstPack.seen.\(userId.lowercased())" }

    func seenYear(userId: String?, defaults: UserDefaults = .standard) -> Int? {
        guard let userId, defaults.object(forKey: Self.seenKey(userId)) != nil else { return nil }
        return defaults.integer(forKey: Self.seenKey(userId))
    }

    func markSeen(_ year: Int, userId: String?, defaults: UserDefaults = .standard) {
        guard let userId else { return }
        defaults.set(year, forKey: Self.seenKey(userId))
    }
}
