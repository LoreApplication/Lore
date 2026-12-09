import SwiftUI
import UIKit
import UserNotifications

// Push notifications: someone you follow logs a night, or tags you in one.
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
/// that `supabase/functions/push-notify` sends: `{"type": ..., "night_id": ...}`.
/// Pure so it can be unit-tested.
enum PushRoute: Equatable {
    /// A friend logged a night, or tagged you in one. Both show up in the feed.
    case feedNight(nightId: String)

    init?(userInfo: [AnyHashable: Any]) {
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
                    Text("Hear when a friend logs a night or tags you in one.")
                        .font(.system(size: 13.5)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    Button {
                        Task { await push.requestPermission() }
                    } label: {
                        Text("Turn on notifications")
                            .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.onAccent)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Theme.accent).clipShape(Capsule())
                    }
                    if dismissible {
                        Button {
                            dismissed = true
                        } label: {
                            Text("Not now")
                                .font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.textSecondary)
                        }
                    }
                }
                Text("Only about people you follow. Nothing else.")
                    .font(.system(size: 11)).foregroundColor(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.surface)
            .cornerRadius(16)
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border, lineWidth: 1))
        }
    }
}
