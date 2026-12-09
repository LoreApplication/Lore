import SwiftUI
import LoreCore

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared

    init() {
        // Crash and error reporting: MetricKit diagnostics and app errors, sent to Supabase.
        ErrorReporter.start()
        // AsyncImage loads through URLSession.shared, whose default cache (about 512 KB in memory)
        // is too small to hold a screen of photos, so feeds and profiles re-downloaded them on
        // every scroll. 50 MB in memory and 200 MB on disk keeps recent photos and avatars.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                   diskCapacity: 200 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isLoggedIn {
                    RootView(auth: auth)
                } else {
                    LoginView(auth: auth)
                }
            }
            .tint(Theme.accent)
            .foregroundColor(Theme.text)
            .onOpenURL { url in
                if PasswordResetLink.isResetLink(url) {
                    Task { await auth.handlePasswordResetLink(url) }
                } else {
                    handleInvite(url)
                }
            }
            .sheet(isPresented: $auth.passwordRecoveryPending) {
                SetNewPasswordView(auth: auth)
            }
            .task {
                if auth.isLoggedIn {
                    location.requestPermission()
                    location.startMonitoring()
                }
            }
        }
    }

    private func handleInvite(_ url: URL) {
        if let code = Invite.code(from: url) {
            auth.pendingInviteCode = code
        }
    }
}
