import SwiftUI

@main
struct LoreApp: App {
    @StateObject private var auth = AuthModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if auth.isLoggedIn {
                    RootView(auth: auth)
                } else {
                    LoginView(auth: auth)
                }
            }
            .onOpenURL { url in handleInvite(url) }
        }
    }

    /// Accepts lore://invite/CODE  or  https://<anything>?code=CODE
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
