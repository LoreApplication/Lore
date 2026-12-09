import SwiftUI
import UIKit
import UserNotifications
import LoreCore

// Push notifications: someone you follow logs a night, or tags you in one.
// Plus one local notification, the "Out last night?" reminder, at the end of this file.
//
// This file is the device's half: ask for permission, get the APNs token, hand
// it to Supabase for the signed-in user, and take it back at logout. Who gets
// notified about what is decided on the server (supabase/functions/push-notify
// and the SQL beside it). Setup is in docs/push-notifications.md.

/// Receives the APNs callbacks that SwiftUI's App lifecycle has no hook for.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = PushManager.shared
        return true
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushManager.shared.didRegister(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushManager.shared.didFailToRegister(error)
    }
}

@MainActor
final class PushManager: NSObject, ObservableObject {
    static let shared = PushManager()

    /// What iOS says about notifications for Lore. Nil until first read, so the
    /// in-app prompt doesn't flash for someone who has already answered.
    @Published private(set) var status: UNAuthorizationStatus? = nil

    /// Set when a notification is tapped; RootView acts on it and clears it.
    @Published var pendingRoute: PushRoute? = nil

    private let center = UNUserNotificationCenter.current()
    private let kToken = "push.deviceToken"
    /// "<user id>|<token>" once this launch has stored the token for that user.
    private var uploadedKey: String?
    /// Set after a failed upload (offline, or the migration isn't applied yet)
    /// so coming back to the app doesn't retry every time.
    private var retryAfter = Date.distantPast

    private override init() {
        super.init()
        // Covers launch, and coming back from Settings after changing the permission.
        NotificationCenter.default.addObserver(self, selector: #selector(appBecameActive),
                                               name: UIApplication.didBecomeActiveNotification,
                                               object: nil)
    }

    @objc private func appBecameActive() {
        Task { await refresh() }
    }

    private var allowed: Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    /// Re-reads the permission. If Lore may notify and someone is logged in,
    /// asks iOS for the device token, which arrives in `didRegister`. Never
    /// shows the system prompt, and does nothing when the answer was no.
    func refresh() async {
        status = await center.notificationSettings().authorizationStatus
        guard allowed, SupabaseAPI.shared.isLoggedIn else { return }
        UIApplication.shared.registerForRemoteNotifications()
    }

    /// Shows the system prompt. iOS only ever shows it once; after that this
    /// just re-reads the answer.
    func requestPermission() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    // MARK: Session

    /// After log in or sign up: store this device's token under the new user.
    func sessionDidStart() {
        Task { await refresh() }
    }

    /// At log out, before the session is cleared: the delete below needs the
    /// user's access token.
    func sessionWillEnd() {
        uploadedKey = nil
        retryAfter = .distantPast
        // Stops delivery to this device even if the delete never reaches the
        // server. Logging in again registers again.
        UIApplication.shared.unregisterForRemoteNotifications()
        guard let token = UserDefaults.standard.string(forKey: kToken),
              let jwt = SupabaseAPI.shared.accessToken else { return }
        UserDefaults.standard.removeObject(forKey: kToken)
        Task { await SupabaseAPI.shared.deleteDeviceToken(token, bearer: jwt) }
    }

    // MARK: Token

    func didRegister(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: kToken)
        upload(token)
    }

    func didFailToRegister(_ error: Error) {
        // No Push Notifications entitlement, or no network. Nothing to show
        // the person; `refresh` asks again the next time the app comes forward.
        #if DEBUG
        print("Push registration failed: \(error.localizedDescription)")
        #endif
    }

    private func upload(_ token: String) {
        guard SupabaseAPI.shared.isLoggedIn, let uid = SupabaseAPI.shared.userId else { return }
        let key = "\(uid)|\(token)"
        guard key != uploadedKey, Date() >= retryAfter else { return }
        Task {
            do {
                try await SupabaseAPI.shared.registerDeviceToken(token, environment: Self.apnsEnvironment)
                // Only if the same person is still logged in.
                if SupabaseAPI.shared.userId == uid { uploadedKey = key }
            } catch {
                retryAfter = Date().addingTimeInterval(10 * 60)
            }
        }
    }

    /// Which APNs host can reach this build's token. Development-signed builds
    /// and the Simulator get sandbox tokens; TestFlight, App Store and ad hoc
    /// builds get production ones. The server has to send to the matching host.
    static let apnsEnvironment: String = {
        #if targetEnvironment(simulator)
        return "sandbox"
        #else
        // App Store and TestFlight builds ship without a signing profile, and
        // are always production.
        return PushManager.profileApsEnvironment() == "development" ? "sandbox" : "production"
        #endif
    }()

    /// The `aps-environment` of the profile this build was signed with, or nil
    /// if it has no profile. Only called on a device, but kept outside the
    /// `#if` above so Simulator builds (all that CI does) still compile it.
    nonisolated private static func profileApsEnvironment() -> String? {
        // The profile is a signed blob with a plain XML plist inside it.
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .isoLatin1),
              let start = text.range(of: "<plist"),
              let end = text.range(of: "</plist>", range: start.upperBound..<text.endIndex),
              let xml = String(text[start.lowerBound..<end.upperBound]).data(using: .isoLatin1),
              let plist = (try? PropertyListSerialization.propertyList(from: xml, format: nil)) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return nil }
        return entitlements["aps-environment"] as? String
    }
}

/// Where tapping a notification should take you. Built from the push payload
/// that `supabase/functions/push-notify` sends: `{"type": ..., "night_id": ...}`,
/// or from the local "Out last night?" reminder (`LastNightReminderScheduler`).
/// Pure so it can be unit-tested.
enum PushRoute: Equatable {
    /// A friend logged a night, or tagged you in one. Both show up in the feed.
    case feedNight(nightId: String)
    /// The "Out last night?" reminder: open the add flow, dated that night when the
    /// payload says which (yyyy-MM-dd), otherwise today as usual.
    case logLastNight(nightDate: String?)

    init?(userInfo: [AnyHashable: Any]) {
        if userInfo["type"] as? String == LastNightReminderScheduler.payloadType {
            let date = userInfo[LastNightReminderScheduler.nightDateKey] as? String
            let valid = date.map { $0.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil } ?? false
            self = .logLastNight(nightDate: valid ? date : nil)
            return
        }
        guard let type = userInfo["type"] as? String,
              type == "friend_night" || type == "night_tag",
              let raw = userInfo["night_id"] as? String,
              UUID(uuidString: raw) != nil
        else { return nil }
        self = .feedNight(nightId: raw.lowercased())
    }
}

extension PushManager: UNUserNotificationCenterDelegate {
    /// A notification was tapped. Remember where it points; RootView reads
    /// `pendingRoute` and switches to the feed. Runs on cold launch too, since the
    /// delegate is set in `didFinishLaunchingWithOptions`.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let route = PushRoute(userInfo: response.notification.request.content.userInfo)
        Task { @MainActor in
            if let route { PushManager.shared.pendingRoute = route }
            completionHandler()
        }
    }

    /// Show the banner while Lore is open too. Nothing in the app surfaces a
    /// friend's new night on its own.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - The ask before the system ask

/// An inline card that offers notifications. The system prompt only appears
/// when the pill is tapped, the same way Find Friends asks for contacts.
/// Renders nothing once iOS has an answer, whichever way it went.
struct NotificationPrompt: View {
    /// The feed lets people wave it off for good. Find Friends only shows it
    /// once you follow someone, so there it stays until answered.
    let dismissible: Bool
    @ObservedObject private var push = PushManager.shared
    @AppStorage("push.promptDismissed") private var dismissed = false

    init(dismissible: Bool = true) {
        self.dismissible = dismissible
    }

    var body: some View {
        if push.status == .notDetermined && !(dismissible && dismissed) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bell").font(.system(size: 15)).foregroundColor(Theme.accent)
                    Text("Hear when a friend logs a night or tags you in one, and get a nudge the morning after a night out.")
                        .font(.system(size: 13.5)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Side by side when they fit; stacked, with a full-width pill that wraps
                // between words, when large text leaves no room.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        turnOnButton(fullWidth: false)
                        notNowButton
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    VStack(spacing: Theme.spaceMD) {
                        turnOnButton(fullWidth: true)
                        notNowButton
                    }
                }
                Text("Only about people you follow, and your own nights.")
                    .font(.system(size: 11)).foregroundColor(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
        }
    }

    private func turnOnButton(fullWidth: Bool) -> some View {
        Button {
            Task { await push.requestPermission() }
        } label: {
            Text("Turn on notifications")
                .font(.system(.footnote, weight: .semibold)).foregroundColor(Theme.onAccent)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Theme.accent).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder private var notNowButton: some View {
        if dismissible {
            Button {
                dismissed = true
            } label: {
                Text("Not now")
                    .font(.system(.footnote, weight: .semibold)).foregroundColor(Theme.textSecondary)
                    .padding(.vertical, 6)
            }
        }
    }
}

// MARK: - "Out last night?" reminder

/// One local notification, no server: when Lore goes to the background during a night out
/// (6 PM to 4 AM), remind at 11:00 the next morning to log it. Always the same identifier,
/// so a newer one replaces the old one. Only scheduled when notifications are already
/// allowed; this never asks for permission. Timing rules live in LoreCore
/// (`lastNightReminderDate` and friends) so they can be tested without a simulator.
///
/// Sharing a night with the morning debrief (`lastNightPrompt` in LoreCore): when location
/// is allowed and visit detection found a place for that night, the debrief asks about it
/// and the reminder is not set, or is dropped once the visit shows up. Otherwise the
/// reminder asks, and the debrief doesn't come up for that visit; once the reminder has gone
/// off, a visit for that night found later doesn't bring up the debrief either. Never both
/// for one night.
enum LastNightReminderScheduler {
    static let identifier = "lore.lastNightReminder"
    /// `type` in the payload, which `PushRoute` reads when the reminder is tapped.
    static let payloadType = "last_night"
    /// The evening the reminder asks about (yyyy-MM-dd); the add flow is dated to it.
    static let nightDateKey = "night_date"
    /// The reminder last set: its night and fire time, so the debrief can tell the reminder
    /// already went off for a night (`wentOff(forNight:)`).
    private static let scheduledKey = "lore.lastNightReminder.scheduled"

    /// The nights (evenings, yyyy-MM-dd) that `evenings` are about, for matching against a
    /// reminder's night. A night logged after midnight is dated that day but is about the
    /// evening before (`nightOfDate`), so it doesn't stand in for the next night.
    static func loggedNightDates<C: Collection>(_ evenings: C, calendar: Calendar) -> Set<String>
    where C.Element == Evening {
        Set(evenings.map { nightOfDate($0.date, loggedAt: $0.loggedAt, calendar: calendar) })
    }

    /// The reminder for leaving the app at `now`, or nil when it's not during a night out,
    /// that night is already in `loggedNightDates` (from `loggedNightDates(_:calendar:)`), or
    /// the morning debrief has that night (location allowed and `visitNightDate` is it).
    static func makeRequest(now: Date, calendar: Calendar,
                            loggedNightDates: Set<String>,
                            locationAuthorized: Bool = false,
                            visitNightDate: String? = nil) -> UNNotificationRequest? {
        guard let fire = lastNightReminderDate(now: now, calendar: calendar) else { return nil }
        let nightDate = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        // Set only during that night, before 11:00, so it can't have gone off yet.
        guard lastNightPrompt(nightDate: nightDate, nightLogged: loggedNightDates.contains(nightDate),
                              reminderWentOff: false, locationAuthorized: locationAuthorized,
                              visitNightDate: visitNightDate) == .reminder else { return nil }

        let content = UNMutableNotificationContent()
        content.title = "Out last night?"
        content.body = "Log it while it's fresh."
        content.sound = .default
        content.userInfo = ["type": payloadType, nightDateKey: nightDate]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    }

    /// True when a reminder's payload asks about a night in `nightDates` (evenings, as
    /// `loggedNightDates(_:calendar:)` gives them).
    static func covers(_ userInfo: [AnyHashable: Any], nightDates: Set<String>) -> Bool {
        (userInfo[nightDateKey] as? String).map { nightDates.contains($0) } ?? false
    }

    /// Lore went to the background. Sets (or replaces) the reminder when it's during a
    /// night out, that night isn't logged yet, the debrief doesn't have it, and
    /// notifications are already allowed.
    static func appDidEnterBackground(loggedNightDates: Set<String>, locationAuthorized: Bool,
                                      visitNightDate: String?, now: Date = Date()) {
        guard let request = makeRequest(now: now, calendar: .current,
                                        loggedNightDates: loggedNightDates,
                                        locationAuthorized: locationAuthorized,
                                        visitNightDate: visitNightDate) else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                if let night = request.content.userInfo[Self.nightDateKey] as? String,
                   let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() {
                    UserDefaults.standard.set([Self.nightDateKey: night, "fire": fire.timeIntervalSince1970],
                                              forKey: Self.scheduledKey)
                }
                center.add(request)
            default:
                break
            }
        }
    }

    /// Lore came forward. Drops the reminder only when the night it asks about is already
    /// logged (`loggedNightDates`), its time has passed, or the morning debrief now has that
    /// night (a visit for it was detected while location is allowed). Just opening the app
    /// the morning after keeps it.
    static func appDidBecomeActive(loggedNightDates: Set<String>, locationAuthorized: Bool,
                                   visitNightDate: String?, now: Date = Date()) {
        let id = identifier
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            guard let request = requests.first(where: { $0.identifier == id }) else { return }
            let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? now
            let nightLogged = Self.covers(request.content.userInfo, nightDates: loggedNightDates)
            let debriefHasIt = (request.content.userInfo[Self.nightDateKey] as? String).map {
                // Still pending, so it hasn't gone off.
                lastNightPrompt(nightDate: $0, nightLogged: nightLogged, reminderWentOff: false,
                                locationAuthorized: locationAuthorized,
                                visitNightDate: visitNightDate) == .morningDebrief
            } ?? false
            guard debriefHasIt
                    || lastNightReminderShouldCancelOnOpen(now: now, fireDate: fire, nightLogged: nightLogged)
            else { return }
            center.removePendingNotificationRequests(withIdentifiers: [id])
            if now < fire { Self.forgetScheduled() }
        }
    }

    /// A night dated `date` was logged at `now`. If it's the night the reminder is about,
    /// drop the reminder, and take it out of Notification Center if it already went off.
    /// A night logged after midnight is about the evening before (`nightOfDate`).
    static func nightLogged(date: String, now: Date = Date()) {
        remove(forNights: [nightOfDate(date, loggedAt: now, calendar: .current)])
    }

    /// Visit detection found a place for `nightDate` (location is allowed, or it couldn't
    /// have): the morning debrief asks about that night now, so drop a reminder for it that
    /// hasn't gone off. One that already went off keeps the night (`lastNightPrompt`).
    static func visitDetected(nightDate: String) {
        let id = identifier
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            if requests.contains(where: { $0.identifier == id && Self.covers($0.content.userInfo, nightDates: [nightDate]) }) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                Self.forgetScheduled()
            }
        }
    }

    /// True when the reminder for `nightDate` has already gone off: it asked about that
    /// night, so the morning debrief doesn't.
    static func wentOff(forNight nightDate: String, now: Date = Date(),
                        defaults: UserDefaults = .standard) -> Bool {
        let saved = defaults.dictionary(forKey: scheduledKey)
        return lastNightReminderWentOff(
            scheduledNight: saved?[nightDateKey] as? String,
            scheduledFire: (saved?["fire"] as? Double).map(Date.init(timeIntervalSince1970:)),
            nightDate: nightDate, now: now)
    }

    private static func forgetScheduled() {
        UserDefaults.standard.removeObject(forKey: scheduledKey)
    }

    /// Takes the reminder out, pending or already delivered, when it asks about one of `nights`.
    private static func remove(forNights nights: Set<String>) {
        let id = identifier
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            if requests.contains(where: { $0.identifier == id && Self.covers($0.content.userInfo, nightDates: nights) }) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
                Self.forgetScheduled()
            }
        }
        center.getDeliveredNotifications { delivered in
            if delivered.contains(where: { $0.request.identifier == id
                                           && Self.covers($0.request.content.userInfo, nightDates: nights) }) {
                center.removeDeliveredNotifications(withIdentifiers: [id])
            }
        }
    }

    /// Log out and account deletion: the reminder belongs to the account that left.
    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        forgetScheduled()
    }
}
