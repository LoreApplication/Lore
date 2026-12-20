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
        // The Keychain outlives deleting the app. Only while the phone is unlocked: before its
        // first unlock the saved user id can't be read, and would look like a new install.
        if application.isProtectedDataAvailable { SupabaseAPI.shared.vault.discardLeftovers() }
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
    /// A friend logged a night, or tagged you in one. Both show up in the feed.
    case feedNight(nightId: String)
    /// The "Out last night?" reminder for that night (yyyy-MM-dd, nil when the payload has
    /// no usable date). `LastNightReminderScheduler.destination` decides where it opens: the
    /// morning debrief when a detected visit belongs to that night, otherwise the add flow
    /// dated to it (today when there's no date).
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
    /// The feed passes your own night count, so after first run's Not now the card waits for the
    /// next night logged (`NotificationReAsk`). Nil (Find Friends): no wait.
    let ownNightCount: Int?
    @ObservedObject private var push = PushManager.shared
    @AppStorage("push.promptDismissed") private var dismissed = false

    init(dismissible: Bool = true, ownNightCount: Int? = nil) {
        self.dismissible = dismissible
        self.ownNightCount = ownNightCount
    }

    /// Whether first run's Not now still holds the card back.
    private var waitsForANight: Bool {
        guard let ownNightCount else { return false }
        return !NotificationReAsk.feedCardShows(
            notDetermined: true, cardDismissed: false,
            nightsAtFirstRunNotNow: NotificationFirstRunNotNow.nights(userId: SupabaseAPI.shared.userId),
            nightCount: ownNightCount)
    }

    static let bodyCopy = "Hear when a friend logs a night or tags you in one, and get a nudge the morning after a night out."
    static let footerCopy = "Only about people you follow, and your own nights."
    /// The body and footer copy. A Theme text style, so it follows Dynamic Type (tests check it scales).
    static let textFont = Theme.caption
    /// The two buttons' labels. Also a Theme text style.
    static let buttonFont = Theme.caption.weight(.semibold)

    var body: some View {
        if push.status == .notDetermined && !(dismissible && dismissed) && !waitsForANight {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bell").font(Theme.body).foregroundColor(Theme.accent)
                        .accessibilityHidden(true)
                    Text(Self.bodyCopy)
                        .font(Self.textFont).foregroundColor(Theme.text)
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
                Text(Self.footerCopy)
                    .font(Self.textFont).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                .font(Self.buttonFont).foregroundColor(Theme.onAccent)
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
                    .font(Self.buttonFont).foregroundColor(Theme.textSecondary)
                    .padding(.vertical, 6)
            }
        }
    }
}

// MARK: - First run's Not now on notifications

/// Not now on first run's step 6, per account on this phone: how many nights they had then. The
/// feed's card comes back once they have more (`NotificationReAsk`). Not now means not now.
enum NotificationFirstRunNotNow {
    static func key(userId: String) -> String { "push.firstRunNotNow.\(userId)" }

    static func record(nightCount: Int, userId: String?, defaults: UserDefaults = .standard) {
        guard let userId, !userId.isEmpty else { return }
        defaults.set(max(0, nightCount), forKey: key(userId: userId))
    }

    static func nights(userId: String?, defaults: UserDefaults = .standard) -> Int? {
        guard let userId, !userId.isEmpty else { return nil }
        return defaults.object(forKey: key(userId: userId)) as? Int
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
enum LastNightReminderScheduler {
    static let identifier = "lore.lastNightReminder"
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
    static func loggedNightDates<C: Collection>(_ evenings: C, calendar: Calendar) -> Set<String>
    where C.Element == Evening {
        Set(evenings.map { nightOfDate($0.date, loggedAt: $0.loggedAt, calendar: calendar) })
    }

    /// The reminder for leaving the app at `now`, or nil when it's not during a night out,
    /// that night is already in `loggedNightDates` (from `loggedNightDates(_:calendar:)`), or
    /// the morning debrief already asked about it (`debriefShownNight`). A detected visit
    /// doesn't stop it: where the reminder goes is decided when it's tapped (`destination`).
    static func makeRequest(now: Date, calendar: Calendar,
                            loggedNightDates: Set<String>,
                            debriefShownNight: String? = nil) -> UNNotificationRequest? {
        guard let fire = lastNightReminderDate(now: now, calendar: calendar) else { return nil }
        let nightDate = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        // The visit inputs only choose between the debrief and the add flow; either sets it.
        guard lastNightPrompt(nightDate: nightDate, nightLogged: loggedNightDates.contains(nightDate),
                              debriefShown: debriefShownNight == nightDate,
                              locationAuthorized: false, visitNightDate: nil).setsReminder else { return nil }

        let content = UNMutableNotificationContent()
        content.title = "Out last night?"
        content.body = "Log it while it's fresh."
        content.sound = .default
        content.userInfo = ["type": payloadType, nightDateKey: nightDate]
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        return UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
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
    static func appDidEnterBackground(loggedNightDates: Set<String>, now: Date = Date()) {
        guard let request = makeRequest(now: now, calendar: .current,
                                        loggedNightDates: loggedNightDates,
                                        debriefShownNight: debriefShownNight()) else { return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                center.add(request)
            default:
                break
            }
        }
    }

    /// Lore came forward. Drops the reminder only when the night it asks about is already
    /// logged (`loggedNightDates`), the debrief already asked about it, or its time has
    /// passed. Just opening the app the morning after keeps it, even with a detected visit:
    /// the debrief cover then asks (and drops it through `debriefAsked`) or, if the cover
    /// can't come up, the reminder still goes off and opens the debrief when tapped.
    static func appDidBecomeActive(loggedNightDates: Set<String>, now: Date = Date()) {
        let id = identifier
        var asked: Set<String> = loggedNightDates
        if let night = debriefShownNight() { asked.insert(night) }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            guard let request = requests.first(where: { $0.identifier == id }) else { return }
            let fire = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate() ?? now
            let nightAsked = Self.covers(request.content.userInfo, nightDates: asked)
            guard lastNightReminderShouldCancelOnOpen(now: now, fireDate: fire, nightLogged: nightAsked)
            else { return }
            center.removePendingNotificationRequests(withIdentifiers: [id])
        }
    }

    /// A night dated `date` was logged at `now`. If it's the night the reminder is about,
    /// drop the reminder, and take it out of Notification Center if it already went off.
    /// A night logged after midnight is about the evening before (`nightOfDate`).
    static func nightLogged(date: String, now: Date = Date()) {
        remove(forNights: [nightOfDate(date, loggedAt: now, calendar: .current)])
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
        let id = identifier
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            if requests.contains(where: { $0.identifier == id && Self.covers($0.content.userInfo, nightDates: nights) }) {
                center.removePendingNotificationRequests(withIdentifiers: [id])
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
        UserDefaults.standard.removeObject(forKey: debriefNightKey)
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
