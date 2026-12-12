import SwiftUI
import LoreCore

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared
    /// Settings → Display → Appearance.
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue

    init() {
        // Ends when RootView (or, signed out, LoginView) first appears.
        PerfSignpost.beginLaunch()
        // Crash and error reporting: MetricKit diagnostics and app errors, sent to Supabase.
        // Screenshot runs (Debug builds only) stay off the network.
        if Self.shotScreen == nil { ErrorReporter.start() }
        // AsyncImage loads through URLSession.shared, whose default cache (about 512 KB in memory)
        // is too small to hold a screen of photos, so feeds and profiles re-downloaded them on
        // every scroll. 50 MB in memory and 200 MB on disk keeps recent photos and avatars.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                   diskCapacity: 200 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let screen = Self.shotScreen {
                    shotView(screen)
                } else if auth.isLoggedIn {
                    RootView(auth: auth)
                } else {
                    LoginView(auth: auth)
                        .onAppear { PerfSignpost.endLaunch() }
                }
            }
            .tint(Theme.accent)
            .foregroundColor(Theme.text)
            // Light, Dark, or nil to follow the phone. Login, sheets and pushed screens all
            // sit under this.
            .preferredColorScheme(AppearancePreference(stored: appearanceRaw).colorScheme)
            .onChange(of: appearanceRaw, initial: true) { _, raw in
                AppearancePreference(stored: raw).applyToWindows()
            }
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
                if auth.isLoggedIn, Self.shotScreen == nil {
                    location.requestPermission()
                    location.startMonitoring()
                }
            }
            .task {
                // A session left by a sign-up that stopped partway has no profile: sign out
                // and send the person back to the sign-up form to finish it.
                guard Self.shotScreen == nil else { return }
                await auth.signOutIfSignUpUnfinished()
            }
        }
    }

    /// Debug builds only: the screenshot screen named by the launch argument
    /// `-LoreOfflineShot <name>` (see `OfflineSyncShot`). Always nil in Release.
    static var shotScreen: String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: "LoreOfflineShot")
        #else
        return nil
        #endif
    }

    @ViewBuilder
    private func shotView(_ screen: String) -> some View {
        #if DEBUG
        OfflineSyncShot(screen: screen, auth: auth)
        #else
        EmptyView()
        #endif
    }

    private func handleInvite(_ url: URL) {
        if let code = Invite.code(from: url) {
            auth.pendingInviteCode = code
        }
    }
}
