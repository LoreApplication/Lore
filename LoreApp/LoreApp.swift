import SwiftUI

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared

    init() {
        // Crash and error reporting: MetricKit diagnostics and app errors, sent to Supabase.
        ErrorReporter.start()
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
                if url.scheme == "lore", url.host?.lowercased() == "reset-password" {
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
        var code: String?
        if let host = url.host, host.lowercased() == "invite" {
            code = url.pathComponents.last
        }
        if code == nil,
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let q = comps.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value {
            code = q
        }
        if let c = code, !c.isEmpty {
            auth.pendingInviteCode = c.uppercased()
        }
    }
}
