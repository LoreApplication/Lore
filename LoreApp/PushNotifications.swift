import SwiftUI
import UIKit
import UserNotifications
import EventKit
import LoreCore

// Push notifications: someone follows you, someone you follow logs a night, you are tagged in a night, or someone on a night you were on ranks it.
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
        // The evening photo nudge's "Turn off photo nudges" action, and "Turn off On this day".
        UNUserNotificationCenter.current().setNotificationCategories([EveningNudgeScheduler.category,
                                                                       OnThisDayScheduler.category])
        // The Keychain outlives deleting the app. Only while the phone is unlocked: before its
        // first unlock the saved user id can't be read, and would look like a new install.
        if application.isProtectedDataAvailable { SupabaseAPI.shared.vault.discardLeftovers() }
        // iOS starts Lore in the background to hand over a visit, with no screen to make this. It has
        // to be there, listening, by the end of the launch, or the visit is lost.
        _ = LocationManager.shared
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
    /// The token upload in flight, if any. Log out waits for it (or cancels it) before deleting
    /// the token, so it can't land after the delete and put the row back (BB-38).
    private var uploadTask: Task<Void, Never>?
    /// Bumped when an upload starts and when a session ends, so an upload that finishes late
    /// knows it no longer counts.
    private var generation = 0
    /// True from the start of log out until the next sign-in: no new uploads in between.
    private var sessionEnding = false
    /// The launch release (`finishPendingTokenDeleteAtLaunch`) while it is out. It deletes the row
    /// by token alone, so if it landed after a sign-in stored this phone's token it would delete
    /// the row that sign-in just registered (#298 B1). Sign-in waits for it, and cancels it after
    /// `launchReleaseGrace`, before going on; no upload starts while it is out. Cancelling it can't
    /// recall a request already sent, so that case is covered by `lateReleaseDeadline`.
    private var launchRelease: Task<Void, Never>?
    /// Until when (system uptime) a launch release the phone stopped waiting for may still run on
    /// the server. Cancelling a request doesn't recall it once it has left the phone, so the wait in
    /// `sessionDidStart` alone can't stop a late delete (#298 B1, server side). A register that
    /// starts before this is sent again once it has passed (`LateTokenRelease`). Nil when no
    /// release is in doubt.
    private var lateReleaseDeadline: TimeInterval?
    /// The second register `registerAgainAfterLateRelease` has waiting, if any.
    private var secondRegister: Task<Void, Never>?
    private var secondRegisterGeneration = 0

    /// How long log out waits for an upload already in flight before cancelling it, and then
    /// for the delete. Log out never waits longer than the two together, plus half a second
    /// for a cancelled upload to stop. Tests shorten them.
    static var uploadGrace: TimeInterval = 1.5
    static var deleteTimeout: TimeInterval = 3
    /// How long sign-in waits for a launch release still out before cancelling it. Tests change it.
    static var launchReleaseGrace: TimeInterval = 2
    /// How long after the phone stops waiting for a launch release it may still land. Tests shorten it.
    static var lateReleaseSettle: TimeInterval = LateTokenRelease.settle

    private static func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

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

    /// After log in or sign up: let a launch release still out finish (or cancel it), finish a
    /// push-token delete a log out left behind, then store this device's token under the new user.
    func sessionDidStart() {
        sessionEnding = false
        let release = launchRelease
        Task {
            if let release {
                // Cancelled if it takes longer than the grace, then up to half a second for it to
                // stop (#298 B1). A cancelled release that was already out may still run on the
                // server: it sets `lateReleaseDeadline` when it ends, and one that hasn't even
                // ended by now is put in doubt here, so the register below is sent again later.
                let finished = await awaitTask(release, within: Self.launchReleaseGrace)
                if !finished {
                    let stopped = await awaitTask(release, within: 0.5)
                    if !stopped { noteReleaseInDoubt() }
                }
                if launchRelease == release { launchRelease = nil }
            }
            await finishPendingTokenDelete()
            await refresh()
        }
    }

    /// A log out cut short (force-quit, offline, too slow) can leave its push-token row on the
    /// server. With the same account signed in again, delete it now. Another account can't
    /// (row level security keeps the old row out of reach), so the record is dropped: that row
    /// moves to the new account if this phone registers the same token (`register_device_token`),
    /// and the push function removes a token Apple reports unregistered (log out unregistered
    /// this phone from APNs before anything else).
    func finishPendingTokenDelete() async {
        // Nobody signed in (a log out started before this ran): nothing to decide yet. The record
        // waits for the next sign-in.
        guard let pending = PendingPushTokenDelete.load(), let signedIn = SupabaseAPI.shared.userId else { return }
        guard pending.belongs(to: signedIn) else {
            PendingPushTokenDelete.clear()
            return
        }
        if await SupabaseAPI.shared.deleteDeviceToken(pending.token) { PendingPushTokenDelete.clear() }
    }

    /// At launch with nobody signed in: finish a push-token delete a log out left behind (#298-10),
    /// by the token alone, since there is no session to delete with. With someone signed in this does
    /// nothing: the account check in `finishPendingTokenDelete` decides at sign-in, and deleting
    /// by token then could remove a row the new account has just taken over.
    /// A sign-in while this is out waits for it and cancels it if it is slow (`sessionDidStart`).
    /// One that ends with no reply that settles it may still run on the server, so it puts a
    /// register sent before it can no longer land in line to be sent again (`lateReleaseDeadline`).
    func finishPendingTokenDeleteAtLaunch() async {
        guard SupabaseAPI.shared.userId == nil, launchRelease == nil,
              let pending = PendingPushTokenDelete.load() else { return }
        let release = Task {
            // Cancelled by a sign-in before it started: send nothing, and keep the record.
            guard !Task.isCancelled else { return }
            let outcome = await SupabaseAPI.shared.releaseDeviceToken(pending.token)
            if outcome.mayLandLater { noteReleaseInDoubt() }
            if outcome == .released, !Task.isCancelled, SupabaseAPI.shared.userId == nil {
                PendingPushTokenDelete.clear()
            }
        }
        launchRelease = release
        await release.value
        if launchRelease == release { launchRelease = nil }
    }

    /// A launch release may still run on the server until `lateReleaseSettle` from now.
    private func noteReleaseInDoubt() {
        lateReleaseDeadline = LateTokenRelease.deadline(stoppedWaitingAt: Self.uptime(),
                                                        settle: Self.lateReleaseSettle,
                                                        current: lateReleaseDeadline)
    }

    /// A register went through while a launch release may still land and delete its row (#298 B1,
    /// server side). Once the release can no longer land, the token is registered again: an upsert,
    /// so harmless if the row is still there, and it puts the row back if the release deleted it.
    /// That second register starts after the deadline, so it never asks for a third. Log out
    /// cancels it (`sessionWillEnd`).
    private func registerAgainAfterLateRelease(at deadline: TimeInterval) {
        guard secondRegister == nil else { return }
        secondRegisterGeneration += 1
        let mine = secondRegisterGeneration
        secondRegister = Task {
            defer { if secondRegisterGeneration == mine { secondRegister = nil } }
            let wait = deadline - Self.uptime()
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, !sessionEnding else { return }
            // An upload still out started before now; let it finish so this one isn't skipped.
            if let inFlight = uploadTask { await inFlight.value }
            guard !Task.isCancelled, !sessionEnding,
                  let token = UserDefaults.standard.string(forKey: kToken) else { return }
            uploadedKey = nil
            upload(token)
        }
    }

    /// Tests only: the second register waiting for a late launch release, if any. A test that
    /// expects it gone (log out cancelled it) awaits this instead of sleeping.
    var secondRegisterForTesting: Task<Void, Never>? { secondRegister }

    /// Tests only: wait until the second register (if one is waiting) and the upload in flight
    /// have finished, so a test can assert "nothing more was sent" without a real-time sleep.
    func settleForTesting() async {
        await secondRegister?.value
        await uploadTask?.value
    }

    /// Tests only: forget a launch release in doubt and any second register waiting for it, and
    /// which token this launch already stored, so one test's uploads can't change another's.
    func resetForTesting() {
        lateReleaseDeadline = nil
        secondRegister?.cancel()
        secondRegister = nil
        secondRegisterGeneration += 1
        uploadedKey = nil
        retryAfter = .distantPast
    }

    /// When a session ends. The delete below needs the user's session, and refreshes it if it has
    /// expired. Log out passes `ending`, the session it already took off the phone (so a
    /// force-quit while this waits can't leave anyone signed in). `bearer` stands in for it when
    /// the session is already gone (a sign-in after a password reset that failed). Otherwise the
    /// stored session is used, and the caller clears it after. It never takes longer than
    /// `uploadGrace + deleteTimeout`, plus half a second.
    ///
    /// An upload still in flight is waited for first (and cancelled if it's slow), so the
    /// delete is the last word: the upload can't land after it and leave the row (BB-38).
    func sessionWillEnd(ending: SupabaseAPI.EndingSession? = nil, bearer: String? = nil) async {
        sessionEnding = true
        // Log out: noted before any wait, so a force-quit before the delete lands leaves a record
        // for the next sign-in (`finishPendingTokenDelete`). No credential is kept.
        if let ending, let uid = ending.userId, let token = UserDefaults.standard.string(forKey: kToken) {
            PendingPushTokenDelete(token: token, userId: uid).save()
        }
        generation += 1
        uploadedKey = nil
        retryAfter = .distantPast
        // A second register waiting on a late launch release is for the session that is ending.
        // The next sign-in's register gets its own if the release is still in doubt then.
        secondRegister?.cancel()
        secondRegister = nil
        secondRegisterGeneration += 1
        // Stops delivery to this device even if the delete never reaches the
        // server. Logging in again registers again.
        UIApplication.shared.unregisterForRemoteNotifications()

        if let inFlight = uploadTask {
            let finished = await awaitTask(inFlight, within: Self.uploadGrace)
            if !finished {
                // Cancelled: give it a moment to stop before the delete goes out.
                _ = await awaitTask(inFlight, within: 0.5)
            }
            uploadTask = nil
        }

        guard let token = UserDefaults.standard.string(forKey: kToken),
              ending != nil || bearer != nil || SupabaseAPI.shared.isLoggedIn else { return }
        UserDefaults.standard.removeObject(forKey: kToken)
        let delete = Task {
            if let ending {
                if await SupabaseAPI.shared.deleteDeviceToken(token, endingSession: ending) {
                    PendingPushTokenDelete.clear()
                }
            } else {
                await SupabaseAPI.shared.deleteDeviceToken(token, bearer: bearer)
            }
        }
        _ = await awaitTask(delete, within: Self.deleteTimeout)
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
        // Not while a launch release is out: it could land after this and delete the row. The
        // sign-in that ends the wait for it asks for the token again (`sessionDidStart`).
        guard !sessionEnding, uploadTask == nil, launchRelease == nil,
              SupabaseAPI.shared.isLoggedIn, let uid = SupabaseAPI.shared.userId else { return }
        let key = "\(uid)|\(token)"
        guard key != uploadedKey, Date() >= retryAfter else { return }
        generation += 1
        let started = generation
        // Taken before the request can reach the server, so a late launch release that might run
        // after it is always caught by the check below.
        let startedAt = Self.uptime()
        uploadTask = Task {
            defer { if generation == started { uploadTask = nil } }
            // Log out may have begun before this task ran.
            guard !Task.isCancelled, !sessionEnding else { return }
            do {
                try await SupabaseAPI.shared.registerDeviceToken(token, environment: Self.apnsEnvironment)
                // Only if the same person is still logged in, with no log out since.
                if generation == started, SupabaseAPI.shared.userId == uid {
                    uploadedKey = key
                    // A launch release still in doubt could delete this row after it (#298 B1).
                    if LateTokenRelease.needsSecondRegister(registerStartedAt: startedAt,
                                                            deadline: lateReleaseDeadline),
                       let deadline = lateReleaseDeadline {
                        registerAgainAfterLateRelease(at: deadline)
                    }
                }
            } catch {
                if generation == started { retryAfter = Date().addingTimeInterval(10 * 60) }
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
    /// A friend logged a night, tagged you in one, or added to one you were on (the nightly
    /// digest): that night opens over the feed.
    case feedNight(nightId: String)
    /// Someone followed you, or asked to follow a private account: their profile opens.
    case person(userId: String)
    /// The "Out last night?" reminder for that night (yyyy-MM-dd, nil when the payload has
    /// no usable date). `LastNightReminderScheduler.destination` decides where it opens: the
    /// morning debrief when a detected visit belongs to that night, otherwise the add flow
    /// dated to it (today when there's no date).
    case logLastNight(nightDate: String?)
    /// "A year ago tonight" (`OnThisDayScheduler`): the memory screen for that Hall of Fame night.
    case onThisDay(nightId: String)

    init?(userInfo: [AnyHashable: Any]) {
        if userInfo["type"] as? String == OnThisDayScheduler.payloadType {
            guard let raw = userInfo[OnThisDayScheduler.nightIdKey] as? String,
                  !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            self = .onThisDay(nightId: raw)
            return
        }
        if userInfo["type"] as? String == LastNightReminderScheduler.payloadType {
            let date = userInfo[LastNightReminderScheduler.nightDateKey] as? String
            let valid = date.map { $0.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil } ?? false
            self = .logLastNight(nightDate: valid ? date : nil)
            return
        }
        if let type = userInfo["type"] as? String, ["follow", "follow_request"].contains(type) {
            guard let raw = userInfo["actor_id"] as? String,
                  UUID(uuidString: raw) != nil else { return nil }
            self = .person(userId: raw.lowercased())
            return
        }
        guard let type = userInfo["type"] as? String,
              ["friend_night", "night_tag", "night_digest", "rank_take"].contains(type),
              let raw = userInfo["night_id"] as? String,
              UUID(uuidString: raw) != nil
        else { return nil }
        self = .feedNight(nightId: raw.lowercased())
    }
}

/// A follow tap opens that person the way a night link opens a night: SwiftUI
/// drops a sheet presented over another one, so the tap waits until the add
/// flow, a night, or any other sheet is gone. A person already on screen can
/// be replaced.
enum PushPersonOpen {
    static func canOpen(personAlreadyOpen: Bool, somethingOnScreen: Bool,
                        nightOpen: Bool, nightWaiting: Bool, appActive: Bool) -> Bool {
        if personAlreadyOpen { return true }
        return !somethingOnScreen && !nightOpen && !nightWaiting && appActive
    }
}

/// The night of a tapped notification, asked about before it opens: one that was deleted or made
/// private since says so over the feed instead of opening an empty page.
enum PushedNight {
    static let goneLine = "This night isn't available anymore."

    /// True only when the server answered and there's nothing you may see. No answer, or none
    /// within `wait`: false, and the night's own page says what's wrong and offers Try again.
    static func isGone(_ id: String, wait: UInt64 = 4_000_000_000,
                       fetch: @escaping @Sendable (String) async throws -> LinkedNight? = {
                           try await SupabaseAPI.shared.fetchLinkedNight(id: $0)
                       }) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                do { return try await fetch(id) == nil } catch { return false }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: wait)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}

extension PushManager: UNUserNotificationCenterDelegate {
    /// A notification was tapped. Remember where it points; RootView reads
    /// `pendingRoute` and opens it. Runs on cold launch too, since the
    /// delegate is set in `didFinishLaunchingWithOptions`.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        // "Turn off photo nudges" on the evening nudge: runs in the background, opens nothing.
        if response.actionIdentifier == EveningNudgeScheduler.turnOffActionId {
            EveningNudgeScheduler.turnOff()
            completionHandler()
            return
        }
        // "Turn off On this day": the same, for the Hall of Fame anniversary.
        if response.actionIdentifier == OnThisDayScheduler.turnOffActionId {
            OnThisDayScheduler.turnOff()
            completionHandler()
            return
        }
        Self.tellTheBell(of: response.notification)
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
        // A push from the server is today's one push: a photo nudge set for later today steps aside.
        if Self.isFromServer(notification.request.identifier) {
            EveningNudgeScheduler.anotherPushArrived(at: notification.date)
            OnThisDayScheduler.anotherPushArrived(at: notification.date)
        }
        Self.tellTheBell(of: notification)
        completionHandler([.banner, .list, .sound])
    }

    /// Not one of the phone's own reminders.
    nonisolated static func isFromServer(_ identifier: String) -> Bool {
        identifier != EveningNudgeScheduler.identifier && identifier != OnThisDayScheduler.identifier
            && !LastNightReminderScheduler.identifiers.contains(identifier)
    }

    /// Someone did something: the bell's dot looks now, however lately it was checked.
    nonisolated private static func tellTheBell(of notification: UNNotification) {
        guard isFromServer(notification.request.identifier), MainNav().hasActivity else { return }
        let date = notification.date
        Task { @MainActor in await ActivityModel.shared.pushArrived(at: date) }
    }

    /// Whether a push from the server came after `since` and is still in Notification Center. iOS
    /// doesn't tell Lore about one that came while it was away and wasn't tapped.
    nonisolated static func pushCame(since: Date) async -> Bool {
        await UNUserNotificationCenter.current().deliveredNotifications()
            .contains { isFromServer($0.request.identifier) && $0.date > since }
    }
}

// MARK: - "Out last night?" reminder

/// One local notification, no server: when Lore goes to the background during a night out
/// (6 PM to 7 AM, the shared after-midnight rule), remind the next morning to log it: at 11:00,
/// or at 13:00 after a late one (left the app between 4 and 7 AM). Always the same identifier,
/// so a newer one replaces the old one. Only scheduled when notifications are already
/// allowed; this never asks for permission. Timing rules live in LoreCore
/// (`lastNightReminderDate` and friends) so they can be tested without a simulator.
///
/// Sharing a night with the morning debrief (`lastNightPrompt` in LoreCore): the reminder is
/// set for every night that isn't logged, whether or not visit detection found a place.
/// Tapping it opens the morning debrief when a fresh visit belongs to that night (and
/// location is allowed), otherwise the add flow dated to that night. The debrief asks about
/// a night at most once: when it does (from the tap, or from opening Lore that morning),
/// `debriefAsked(nightDate:)` records the night and drops the reminder for it, pending or
/// already in Notification Center, and the debrief cover doesn't come up for it again.
///
/// New Year's Eve has its own, set ahead of time (`refreshNewYears`), in place of the ordinary one.
enum LastNightReminderScheduler {
    static let identifier = "lore.lastNightReminder"
    /// January 1's, for New Year's Eve. Its own identifier, so December's ordinary ones don't replace it.
    static let newYearsIdentifier = "lore.newYearsReminder"
    static let identifiers = [identifier, newYearsIdentifier]
    /// `type` in the payload, which `PushRoute` reads when the reminder is tapped.
    static let payloadType = "last_night"
    /// The evening the reminder asks about (yyyy-MM-dd); the add flow is dated to it.
    static let nightDateKey = "night_date"
    /// The night (yyyy-MM-dd) the morning debrief last asked about, so neither the reminder
    /// nor the debrief cover asks about it again.
    static let debriefNightKey = "lore.lastNightReminder.debriefNight"

    /// The nights (evenings, yyyy-MM-dd) that `evenings` are about, for matching against a
    /// reminder's night. A night logged after midnight is dated that day but is about the
    /// evening before (`nightOfDate`), so it doesn't stand in for the next night.
    ///
    /// A night logged on this phone keeps the answer from when it was logged (`nightLogged`): read
    /// again after a flight, 6 PM in Tokyo is 4 AM in New York, and the night moved back a day.
    static func loggedNightDates<C: Collection>(_ evenings: C, calendar: Calendar,
                                                defaults: UserDefaults = .standard) -> Set<String>
    where C.Element == Evening {
        let kept = defaults.dictionary(forKey: loggedNightsKey) as? [String: String] ?? [:]
        return Set(evenings.map { ev in
            // "2026-12-05|2026-12-05": its date then, and the night. Not once the date is changed.
            let parts = (kept[ev.id.lowercased()] ?? "").split(separator: "|").map(String.init)
            if parts.count == 2, parts[0] == ev.date { return parts[1] }
            return nightOfDate(ev.date, loggedAt: ev.loggedAt, calendar: calendar)
        })
    }

    /// What `loggedNightDates` is worked out from, for `LastAnswer`: `revision` goes up with every
    /// change to the nights (`AppModel.dbRevision`).
    struct LoggedNightsKey: Equatable {
        let revision: Int
        let kept: [String: String]
        let calendar: Calendar

        init(revision: Int, calendar: Calendar, defaults: UserDefaults = .standard) {
            self.revision = revision
            self.calendar = calendar
            kept = defaults.dictionary(forKey: LastNightReminderScheduler.loggedNightsKey) as? [String: String] ?? [:]
        }
    }

    private static let loggedNightsKey = "lore.lastNightReminder.loggedNights"

    /// The reminder for leaving the app at `now`, or nil when it's not during a night out,
    /// that night is already in `loggedNightDates` (from `loggedNightDates(_:calendar:)`), or
    /// the morning debrief already asked about it (`debriefShownNight`). A detected visit
    /// doesn't stop it: where the reminder goes is decided when it's tapped (`destination`).
    /// Nil for New Year's Eve too, which has its own (`refreshNewYears`).
    static func makeRequest(now: Date, calendar: Calendar,
                            loggedNightDates: Set<String>,
                            debriefShownNight: String? = nil) -> UNNotificationRequest? {
        guard let fire = lastNightReminderDate(now: now, calendar: calendar) else { return nil }
        let nightDate = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        // The visit inputs only choose between the debrief and the add flow; either sets it.
        guard !isNewYearsEve(nightDate), lastNightPrompt(nightDate: nightDate, nightLogged: loggedNightDates.contains(nightDate),
                              debriefShown: debriefShownNight == nightDate,
                              locationAuthorized: false, visitNightDate: nil).setsReminder else { return nil }

        return request(id: identifier, title: LastNightReminderCopy.title, body: LastNightReminderCopy.body,
                       fire: fire, nightDate: nightDate, calendar: calendar)
    }

    /// January 1's reminder. Tapped, it goes where the ordinary one does.
    static func makeNewYearsRequest(fire: Date, calendar: Calendar) -> UNNotificationRequest {
        let night = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        return request(id: newYearsIdentifier, title: NewYearsReminder.title, body: NewYearsReminder.body(night: night),
                       fire: fire, nightDate: night, calendar: calendar)
    }

    private static func request(id: String, title: String, body: String, fire: Date, nightDate: String,
                                calendar: Calendar) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["type": payloadType, nightDateKey: nightDate]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }

    /// Sets, keeps or takes out January 1's reminder (`NewYearsReminder`). Run whenever Lore comes
    /// forward, leaves the screen or has loaded your nights, and never in the way of that
    /// evening's photo nudge: New Year's Eve gets both.
    static func refreshNewYears(loggedNightDates: Set<String>, now: Date = Date()) async {
        let calendar = Calendar.current
        guard let account = SupabaseAPI.shared.userId,
              let due = NewYearsReminder.fireDate(now: now, calendar: calendar) else { return }
        let night = lastNightReminderNightDate(fireDate: due, calendar: calendar)
        /// Logged or asked about, as far as this phone knows. Either can happen while iOS is answering.
        func answers() -> [Bool] {
            [debriefShownNight() == night, EveningNudgeScheduler.loadNights()[night] != nil]
        }
        let before = answers()
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        let pending = await center.pendingNotificationRequests()
        let decision = NewYearsReminder.decide(
            now: now, calendar: calendar,
            allowed: status == .authorized || status == .provisional || status == .ephemeral,
            doneNights: loggedNightDates.union([debriefShownNight()].compactMap { $0 }),
            pending: pending.first { $0.identifier == newYearsIdentifier }
                .flatMap { ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() })
        switch decision {
        case .leave: break
        case .remove: dropPendingReminder(forNight: night)
        case .set(let fire):
            guard SupabaseAPI.shared.userId == account, answers() == before,
                  (try? await center.add(makeNewYearsRequest(fire: fire, calendar: calendar))) != nil else { return }
            LocalPushLog.record(id: newYearsIdentifier, fireDate: fire, nightDate: night)
            // Logged, asked about or signed out meanwhile: what took it out then came too early.
            guard SupabaseAPI.shared.userId == account, answers() == before else {
                dropPendingReminder(forNight: night)
                return
            }
            // An ordinary one for that night, set by the version before this one.
            if pending.contains(where: { $0.identifier == identifier && covers($0.content.userInfo, nightDates: [night]) }) {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
                LocalPushLog.clearIfNotFired(id: identifier, nightDates: [night])
            }
        }
    }

    /// Where tapping the reminder for `nightDate` (from `PushRoute.logLastNight`) goes:
    /// `.morningDebrief` when location is allowed and the fresh visit (`visitNightDate`)
    /// belongs to that night, `.logFlow` otherwise (also when the payload had no usable
    /// date), and `.none` when that night is logged or the debrief already asked about it.
    static func destination(nightDate: String?, loggedNightDates: Set<String>,
                            debriefShownNight: String?, locationAuthorized: Bool,
                            visitNightDate: String?) -> LastNightPrompt {
        guard let nightDate else { return .logFlow }
        return lastNightPrompt(nightDate: nightDate, nightLogged: loggedNightDates.contains(nightDate),
                               debriefShown: debriefShownNight == nightDate,
                               locationAuthorized: locationAuthorized, visitNightDate: visitNightDate)
    }

    /// True when a reminder's payload asks about a night in `nightDates` (evenings, as
    /// `loggedNightDates(_:calendar:)` gives them).
    static func covers(_ userInfo: [AnyHashable: Any], nightDates: Set<String>) -> Bool {
        (userInfo[nightDateKey] as? String).map { nightDates.contains($0) } ?? false
    }

    /// Lore went to the background. Sets (or replaces) the reminder when it's during a
    /// night out, that night isn't logged yet, the debrief hasn't already asked about it,
    /// and notifications are already allowed.
    ///
    /// Not for a night the evening photo nudge already has (`OnePushADay`): the nudge, set or
    /// gone off, was that night's one push, so the morning after doesn't push again. Run it after
    /// `EveningNudgeScheduler.refresh`, so it sees tonight's nudge.
    static func appDidEnterBackground(loggedNightDates: Set<String>, now: Date = Date()) async {
        guard let request = makeRequest(now: now, calendar: .current,
                                        loggedNightDates: loggedNightDates,
                                        debriefShownNight: debriefShownNight()) else { return }
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }
        if let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
           let night = request.content.userInfo[nightDateKey] as? String {
            let nudges = EveningNudgeScheduler.nudges(pending: await center.pendingNotificationRequests(),
                                                      delivered: await center.deliveredNotifications())
                + LocalPushLog.fired(now: now).filter { $0.kind == .eveningNudge }
            guard OnePushADay.allowsLastNightReminder(fireDate: fire, nightDate: night,
                                                      eveningNudges: nudges, calendar: .current) else {
                dropPendingReminder(forNight: night)
                return
            }
            try? await center.add(request)
            LocalPushLog.record(id: identifier, fireDate: fire, nightDate: night)
            return
        }
        try? await center.add(request)
    }

    /// Lore came forward. Drops the reminder only when the night it asks about is already
    /// logged (`loggedNightDates`), the debrief already asked about it, or its time has
    /// passed. Just opening the app the morning after keeps it, even with a detected visit:
    /// the debrief cover then asks (and drops it through `debriefAsked`) or, if the cover
    /// can't come up, the reminder still goes off and opens the debrief when tapped.
    static func appDidBecomeActive(loggedNightDates: Set<String>, now: Date = Date()) {
        var asked: Set<String> = loggedNightDates
        if let night = debriefShownNight() { asked.insert(night) }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            for request in requests where identifiers.contains(request.identifier) {
                let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? now
                let nightAsked = Self.covers(request.content.userInfo, nightDates: asked)
                guard lastNightReminderShouldCancelOnOpen(now: now, fireDate: fire, nightLogged: nightAsked)
                else { continue }
                LocalPushLog.clearIfNotFired(id: request.identifier, now: now, nightDates: asked)
                center.removePendingNotificationRequests(withIdentifiers: [request.identifier])
            }
        }
    }

    /// A night dated `date` was logged at `now`. If it's the night the reminder is about,
    /// drop the reminder, and take it out of Notification Center if it already went off.
    /// A night logged after midnight is about the evening before (`nightOfDate`).
    static func nightLogged(date: String, id: String? = nil, now: Date = Date(), calendar: Calendar = .current,
                            defaults: UserDefaults = .standard) {
        let night = nightOfDate(date, loggedAt: now, calendar: calendar)
        if let id {
            // The newest nights only: the reminder never asks further back.
            var kept = defaults.dictionary(forKey: loggedNightsKey) as? [String: String] ?? [:]
            kept[id.lowercased()] = "\(date)|\(night)"
            if kept.count > 30, let oldest = kept.min(by: { $0.value < $1.value }) { kept[oldest.key] = nil }
            defaults.set(kept, forKey: loggedNightsKey)
        }
        remove(forNights: [night])
    }

    /// The morning debrief just asked about `nightDate` (its detected visit), from tapping
    /// the reminder or from opening Lore. Records it, so the debrief cover doesn't come up
    /// for that night again and no reminder is set for it, and drops the reminder for it,
    /// pending or already in Notification Center: never two asks for one night.
    static func debriefAsked(nightDate: String, defaults: UserDefaults = .standard) {
        defaults.set(nightDate, forKey: debriefNightKey)
        remove(forNights: [nightDate])
    }

    /// The night the morning debrief last asked about, or nil.
    static func debriefShownNight(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: debriefNightKey)
    }

    /// The detected visit (place and night) the morning debrief can ask about at `now`, or nil.
    /// The visit must be fresh, its night must be over (`nightIsOver`: a visit from earlier
    /// today belongs to tonight, so the evening is too soon), and `lastNightPrompt` must open
    /// the debrief for it: location allowed, that night not logged, not already asked about.
    static func debriefVisit(_ visit: PendingVisit?, now: Date, calendar: Calendar,
                             loggedNightDates: Set<String>, debriefShownNight: String?,
                             locationAuthorized: Bool) -> (place: String, night: String)? {
        guard let visit, visit.isFresh(now: now), let arrivedAt = visit.arrivedAt else { return nil }
        let night = visitNightDate(arrivedAt: arrivedAt, calendar: calendar)
        guard nightIsOver(night, now: now, calendar: calendar) else { return nil }
        let prompt = lastNightPrompt(nightDate: night, nightLogged: loggedNightDates.contains(night),
                                     debriefShown: debriefShownNight == night,
                                     locationAuthorized: locationAuthorized, visitNightDate: night)
        return prompt.opensDebrief ? (place: visit.placeName, night: night) : nil
    }

    /// The debrief cover is coming up at `now`: the visit it asks about (`debriefVisit`), with
    /// that night recorded through `debriefAsked` so it gets one ask. Nil when it asks about
    /// no visit; then nothing is recorded and that night's reminder stays.
    static func beginDebrief(visit: PendingVisit?, now: Date, calendar: Calendar,
                             loggedNightDates: Set<String>, locationAuthorized: Bool,
                             defaults: UserDefaults = .standard) -> (place: String, night: String)? {
        let asked = debriefVisit(visit, now: now, calendar: calendar, loggedNightDates: loggedNightDates,
                                 debriefShownNight: debriefShownNight(defaults: defaults),
                                 locationAuthorized: locationAuthorized)
        if let night = asked?.night { debriefAsked(nightDate: night, defaults: defaults) }
        return asked
    }

    /// Takes the reminder out, pending or already delivered, when it asks about one of `nights`.
    private static func remove(forNights nights: Set<String>) {
        removePending(forNights: nights)
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            let ids = delivered.map(\.request)
                .filter { identifiers.contains($0.identifier) && Self.covers($0.content.userInfo, nightDates: nights) }
                .map(\.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    /// Takes the reminder out before it goes off, when it asks about one of `nights`.
    private static func removePending(forNights nights: Set<String>) {
        for id in identifiers { LocalPushLog.clearIfNotFired(id: id, nightDates: nights) }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            let ids = requests
                .filter { identifiers.contains($0.identifier) && Self.covers($0.content.userInfo, nightDates: nights) }
                .map(\.identifier)
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
        }
    }

    /// "Were you out?" is asking about `nightDate` in the feed: its pending reminder is dropped,
    /// so there is never a second ask that day.
    static func dropPendingReminder(forNight nightDate: String) {
        removePending(forNights: [nightDate])
    }

    /// Log out and account deletion: the reminder belongs to the account that left.
    static func cancel() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
        UserDefaults.standard.removeObject(forKey: debriefNightKey)
        UserDefaults.standard.removeObject(forKey: loggedNightsKey)
        for id in identifiers { LocalPushLog.clear(id: id) }
    }
}

/// A push-token delete log out started and may not have finished. Holds no credential: the APNs
/// device token (already kept in `push.deviceToken`) and the account it was registered to.
struct PendingPushTokenDelete: Equatable {
    let token: String
    let userId: String

    static let key = "push.pendingDelete"

    static func load(_ defaults: UserDefaults = .standard) -> PendingPushTokenDelete? {
        guard let d = defaults.dictionary(forKey: key), let token = d["token"] as? String,
              let user = d["user"] as? String, !token.isEmpty, !user.isEmpty else { return nil }
        return PendingPushTokenDelete(token: token, userId: user)
    }

    /// Written through, like log out's session clear: it is for the case the app is killed next.
    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(["token": token, "user": userId], forKey: Self.key)
        defaults.synchronize()
    }

    static func clear(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    /// Only the account the row belongs to can delete it.
    func belongs(to signedInUser: String?) -> Bool {
        signedInUser?.caseInsensitiveCompare(userId) == .orderedSame
    }
}

// MARK: - Photo nudges: the evening nudge

/// The Photo nudges switch (Settings → Notifications). On unless turned off, on this phone.
enum PhotoNudgePreference {
    static let key = "lore.photoNudges.on"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }

    static func set(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}

/// One local notification on an evening you're likely out, 7 PM to midnight, that points you to
/// your phone's Camera (rules and copy in LoreCore's EveningNudge.swift). Nothing is sent to a
/// server: the signals are your own nights (kept on the phone), today's calendar plans when
/// calendar access was already given (never asked for here), and with Always location the
/// visit you're at. The morning after, the morning draft pulls the night's photos in when Lore
/// is opened, as it already does.
///
/// It's the day's one push (`OnePushADay`): it isn't set on a day another Lore notification
/// went off or is set to, a night gets at most one, and the "Out last night?" reminder doesn't
/// also come for a nudged night. It's set whenever Lore runs that day (comes forward, goes to
/// the background, or is woken for a visit), always under the same identifier, so a newer one
/// replaces the old. Only when notifications are already allowed; this never asks.
enum EveningNudgeScheduler {
    static let identifier = "lore.eveningNudge"
    static let categoryId = "lore.evening"
    static let turnOffActionId = "lore.evening.turnOff"
    /// `type` in the payload. Tapping it just opens Lore (`PushRoute` has no route for it).
    static let payloadType = "evening_nudge"
    static let nightDateKey = "night_date"
    static let triggerKey = "trigger"
    /// Your recent nights (night → first stop minutes, -1 for none), kept on the phone so a
    /// visit wake can decide before your nights load.
    static let nightsKey = "lore.eveningNudge.nights"
    /// When you settled in somewhere tonight (Always location), until you leave.
    static let arrivalKey = "lore.eveningNudge.settledArrival"

    /// "Turn off photo nudges", right on the notification. Runs in the background.
    static var category: UNNotificationCategory {
        let off = UNNotificationAction(identifier: turnOffActionId, title: EveningNudgeCopy.turnOffAction,
                                       options: [], icon: UNNotificationActionIcon(systemImageName: "bell.slash"))
        return UNNotificationCategory(identifier: categoryId, actions: [off], intentIdentifiers: [], options: [])
    }

    /// The notification for `trigger` at `fireDate`, about night `nightDate`.
    static func makeRequest(trigger: EveningNudgeTrigger, fireDate: Date, nightDate: String,
                            calendar: Calendar) -> UNNotificationRequest {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let copy = EveningNudgeCopy.forTrigger(trigger, weekday: gregorian.component(.weekday, from: fireDate))
        let content = UNMutableNotificationContent()
        content.title = copy.title
        content.body = copy.body
        content.sound = .default
        content.categoryIdentifier = categoryId
        content.userInfo = ["type": payloadType, nightDateKey: nightDate, triggerKey: trigger.rawValue]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: fireDate)
        let when = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: when)
    }

    /// A Lore notification as `OnePushADay` sees it: this nudge, the "Out last night?" reminder,
    /// or (anything else) a server push.
    static func lorePush(identifier: String, userInfo: [AnyHashable: Any], date: Date) -> LorePush {
        let night = userInfo[nightDateKey] as? String
        switch identifier {
        case Self.identifier: return LorePush(kind: .eveningNudge, fireDate: date, nightDate: night)
        case LastNightReminderScheduler.identifier, LastNightReminderScheduler.newYearsIdentifier:
            return LorePush(kind: .lastNightReminder, fireDate: date,
                            nightDate: userInfo[LastNightReminderScheduler.nightDateKey] as? String)
        case OnThisDayScheduler.identifier: return LorePush(kind: .onThisDay, fireDate: date)
        default: return LorePush(kind: .server, fireDate: date, nightDate: nil)
        }
    }

    /// Every Lore notification in Notification Center or set to go off, except this nudge's own
    /// pending copy (a new one replaces it).
    static func otherPushes(pending: [UNNotificationRequest], delivered: [UNNotification], now: Date) -> [LorePush] {
        let set = pending.filter { $0.identifier != identifier }.map { request in
            lorePush(identifier: request.identifier, userInfo: request.content.userInfo,
                     date: (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? now)
        }
        let went = delivered.map {
            lorePush(identifier: $0.request.identifier, userInfo: $0.request.content.userInfo, date: $0.date)
        }
        return set + went
    }

    /// The evening nudges in Notification Center or set to go off, for the morning reminder's check.
    static func nudges(pending: [UNNotificationRequest], delivered: [UNNotification]) -> [LorePush] {
        let set = pending.filter { $0.identifier == identifier }.compactMap { request -> LorePush? in
            guard let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() else { return nil }
            return lorePush(identifier: request.identifier, userInfo: request.content.userInfo, date: date)
        }
        let went = delivered.filter { $0.request.identifier == identifier }.map {
            lorePush(identifier: $0.request.identifier, userInfo: $0.request.content.userInfo, date: $0.date)
        }
        return set + went
    }

    // MARK: Your nights, kept on the phone

    static func saveNights(_ nights: [String: Int?], defaults: UserDefaults = .standard) {
        defaults.set(nights.mapValues { $0 ?? -1 }, forKey: nightsKey)
    }

    static func loadNights(_ defaults: UserDefaults = .standard) -> [String: Int?] {
        let stored = defaults.dictionary(forKey: nightsKey) as? [String: Int] ?? [:]
        return stored.mapValues { value -> Int? in value < 0 ? nil : value }
    }

    // MARK: Deciding

    /// Works out tonight's nudge and sets it, replaces it or takes it out. `nights`: your nights
    /// from `usualNightInputs`, when they've loaded (they're kept for later); nil uses the ones
    /// kept on the phone.
    static func refresh(nights: [String: Int?]? = nil, now: Date = Date(),
                        defaults: UserDefaults = .standard) async {
        if let nights { saveNights(nights, defaults: defaults) }
        let known = nights ?? loadNights(defaults)
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }
        let calendar = Calendar.current
        var candidates: [EveningNudgeCandidate] = []
        if let fire = usualNightNudgeDate(today: now, nights: known, calendar: calendar) {
            candidates.append(EveningNudgeCandidate(trigger: .usualNight, fireDate: fire))
        }
        if let fire = calendarPlanNudgeDate(plans: todaysPlans(now: now, calendar: calendar), today: now,
                                            calendar: calendar) {
            candidates.append(EveningNudgeCandidate(trigger: .calendarPlan, fireDate: fire))
        }
        if let arrival = defaults.object(forKey: arrivalKey) as? Date,
           let fire = settledInNudgeDate(arrival: arrival, now: now, calendar: calendar) {
            candidates.append(EveningNudgeCandidate(trigger: .settledIn, fireDate: fire))
        }
        // No stayed-in nights to skip: Stayed in is gone (#352).
        let state = EveningNudgeState(
            enabled: PhotoNudgePreference.isOn(defaults), now: now, candidates: candidates,
            loggedNightDates: Set(known.keys),
            otherPushes: otherPushes(pending: await center.pendingNotificationRequests(),
                                     delivered: await center.deliveredNotifications(), now: now)
                + LocalPushLog.fired(now: now, defaults: defaults))
        switch eveningNudgeDecision(state, calendar: calendar) {
        case .none:
            LocalPushLog.clearIfNotFired(id: identifier, now: now, defaults: defaults)
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
        case .schedule(let trigger, let fireDate, let nightDate, let dropsLastNightReminder):
            if dropsLastNightReminder { LastNightReminderScheduler.dropPendingReminder(forNight: nightDate) }
            do {
                try await center.add(makeRequest(trigger: trigger, fireDate: fireDate, nightDate: nightDate,
                                                 calendar: calendar))
                LocalPushLog.record(id: identifier, fireDate: fireDate, nightDate: nightDate, defaults: defaults)
            } catch {}
        }
    }

    /// Today's timed calendar events, only when calendar access was already given. Only when
    /// each starts, whether it's all-day and whether it has a place are read; never its title
    /// or place, and nothing leaves the phone.
    static func todaysPlans(now: Date, calendar: Calendar) -> [EveningNudgePlan] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let day = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: day) else { return [] }
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: day, end: end, calendars: nil)
        return store.events(matching: predicate).map { event in
            let hasPlace = event.structuredLocation != nil
                || !(event.location ?? "").trimmingCharacters(in: .whitespaces).isEmpty
            return EveningNudgePlan(start: event.startDate, isAllDay: event.isAllDay, hasPlace: hasPlace)
        }
    }

    // MARK: Events

    /// Runs `work` with a little background time from iOS, for scheduling as Lore leaves the screen.
    @MainActor
    static func withBackgroundTime(_ work: @escaping () async -> Void) {
        final class Token { var id = UIBackgroundTaskIdentifier.invalid }
        let app = UIApplication.shared
        let token = Token()
        token.id = app.beginBackgroundTask(withName: "lore.pushes") {
            app.endBackgroundTask(token.id)
            token.id = .invalid
        }
        Task { @MainActor in
            await work()
            if token.id != .invalid {
                app.endBackgroundTask(token.id)
                token.id = .invalid
            }
        }
    }

    /// With Always location, Core Location says you've arrived somewhere (and not left yet).
    static func visitArrived(_ arrival: Date, defaults: UserDefaults = .standard) {
        defaults.set(arrival, forKey: arrivalKey)
        Task { await refresh(defaults: defaults) }
    }

    /// You left the visit that began at `arrival`: a settled-in nudge still waiting is dropped
    /// (another signal may still set one).
    static func visitDeparted(arrival: Date, defaults: UserDefaults = .standard) {
        guard let stored = defaults.object(forKey: arrivalKey) as? Date,
              abs(stored.timeIntervalSince(arrival)) < 60 else { return }
        defaults.removeObject(forKey: arrivalKey)
        Task {
            await refresh(defaults: defaults)
            // The nudge had taken the morning reminder's place. With it gone, that night would have
            // no push at all. Only with Lore out of sight, as when it's set on the way out.
            guard await UIApplication.shared.applicationState != .active else { return }
            await LastNightReminderScheduler.appDidEnterBackground(loggedNightDates: Set(loadNights(defaults).keys))
        }
    }

    /// A night dated `date` was logged at `now`: that night needs no nudge.
    static func nightLogged(date: String, now: Date = Date(), defaults: UserDefaults = .standard) {
        let night = nightOfDate(date, loggedAt: now, calendar: .current)
        var nights = loadNights(defaults)
        if nights[night] == nil { nights[night] = .some(nil) }
        saveNights(nights, defaults: defaults)
        removePending(forNight: night)
    }

    /// A push from the server came in while Lore is open: it's today's one push, so a nudge set
    /// for later today is dropped.
    static func anotherPushArrived(at date: Date, calendar: Calendar = .current) {
        let center = UNUserNotificationCenter.current()
        let id = identifier
        center.getPendingNotificationRequests { requests in
            guard let nudge = requests.first(where: { $0.identifier == id }),
                  let fire = (nudge.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                  calendar.isDate(fire, inSameDayAs: date) else { return }
            LocalPushLog.clearIfNotFired(id: id)
            center.removePendingNotificationRequests(withIdentifiers: [id])
        }
    }

    /// "Turn off photo nudges" on the notification, or the Settings switch.
    static func turnOff(defaults: UserDefaults = .standard) {
        PhotoNudgePreference.set(false, defaults: defaults)
        LocalPushLog.clearIfNotFired(id: identifier, defaults: defaults)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    private static func removePending(forNight night: String) {
        let center = UNUserNotificationCenter.current()
        let id = identifier
        LocalPushLog.clearIfNotFired(id: id, nightDates: [night])
        center.getPendingNotificationRequests { requests in
            if requests.contains(where: { $0.identifier == id && ($0.content.userInfo[nightDateKey] as? String) == night }) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
            }
        }
    }

    /// Log out and account deletion: the nudge and the nights kept for it belong to the account
    /// that left. The switch stays (it's this phone's).
    static func cancel(defaults: UserDefaults = .standard) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        defaults.removeObject(forKey: nightsKey)
        defaults.removeObject(forKey: arrivalKey)
        LocalPushLog.clear(id: identifier, defaults: defaults)
    }
}

/// When each of Lore's own local notifications (the evening nudge and "Out last night?") was
/// set to go off, and for which night. iOS only lists one that went off while it's still in
/// Notification Center, so without this one swiped away would no longer count toward the day's
/// one push (`OnePushADay`), and a night could get a second nudge. A record is dropped when its
/// notification is taken out before it goes off.
enum LocalPushLog {
    static func key(_ id: String) -> String { "lore.pushLog.\(id)" }

    static func record(id: String, fireDate: Date, nightDate: String, defaults: UserDefaults = .standard) {
        defaults.set(["fire": fireDate.timeIntervalSince1970, "night": nightDate], forKey: key(id))
    }

    /// The record for `id`, if any.
    static func entry(id: String, defaults: UserDefaults = .standard) -> (fireDate: Date, nightDate: String)? {
        guard let d = defaults.dictionary(forKey: key(id)), let fire = d["fire"] as? Double,
              let night = d["night"] as? String else { return nil }
        return (Date(timeIntervalSince1970: fire), night)
    }

    /// Drops the record for `id` when its time hasn't come (and, with `nightDates`, only when
    /// it's about one of them): the notification was taken out before it went off.
    static func clearIfNotFired(id: String, now: Date = Date(), nightDates: Set<String>? = nil,
                                defaults: UserDefaults = .standard) {
        guard let e = entry(id: id, defaults: defaults), e.fireDate > now else { return }
        if let nightDates, !nightDates.contains(e.nightDate) { return }
        defaults.removeObject(forKey: key(id))
    }

    static func clear(id: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(id))
    }

    /// The ones that went off by `now`, as `OnePushADay` reads them.
    static func fired(now: Date, defaults: UserDefaults = .standard) -> [LorePush] {
        [(EveningNudgeScheduler.identifier, LorePushKind.eveningNudge),
         (LastNightReminderScheduler.identifier, LorePushKind.lastNightReminder),
         (LastNightReminderScheduler.newYearsIdentifier, LorePushKind.lastNightReminder),
         (OnThisDayScheduler.identifier, LorePushKind.onThisDay)].compactMap { id, kind in
            guard let e = entry(id: id, defaults: defaults), e.fireDate <= now else { return nil }
            return LorePush(kind: kind, fireDate: e.fireDate, nightDate: e.nightDate)
        }
    }
}
