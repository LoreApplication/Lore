import SwiftUI

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isLoggedIn {
                    RootView(auth: auth)
                } else {
                    LoginView(auth: auth)
                }
            }
            .preferredColorScheme(.light)
            .tint(Theme.rose)
            .foregroundColor(Theme.ink)
            .onOpenURL { url in handleInvite(url) }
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
