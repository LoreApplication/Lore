import SwiftUI
import LoreCore

/// Checks `app_config.min_ios_version` on launch and when the app comes back, at most every
/// 5 minutes. Fails open: offline, a missing table or an odd value never blocks (AppVersionGate).
@MainActor
final class UpdateGate: ObservableObject {
    @Published private(set) var mustUpdate = false {
        didSet { Self.isUpdateRequired = mustUpdate }
    }
    /// The please-update screen is up, for RootView, which doesn't own the gate: What's New waits.
    private(set) static var isUpdateRequired = false
    private var lastCheck: Date?

    func check(now: Date = Date()) async {
        #if DEBUG
        // Screenshot runs stay off the network.
        if ScreenshotHarness.screen != nil { return }
        #endif
        if let last = lastCheck, now.timeIntervalSince(last) < 5 * 60 { return }
        lastCheck = now
        let minimum = await SupabaseAPI.shared.fetchMinimumIOSVersion()
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        mustUpdate = AppVersionGate.mustUpdate(current: current, minimum: minimum)
    }
}

/// `UpdateRequiredView` in a window of its own, above every sheet and alert.
@MainActor
final class UpdateRequiredWindow {
    static let shared = UpdateRequiredWindow()
    private(set) var window: UIWindow?

    func show(_ on: Bool) {
        guard on else {
            window?.isHidden = true
            window = nil
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard window == nil, let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.overrideUserInterfaceStyle = scene.windows.first?.overrideUserInterfaceStyle ?? .unspecified
        window.rootViewController = UIHostingController(rootView: UpdateRequiredView()
            .tint(Theme.accent).foregroundColor(Theme.text))
        // Key, so a keyboard that's up goes away.
        window.makeKeyAndVisible()
        self.window = window
    }
}

/// Covers the whole app when this version is too old to keep using.
struct UpdateRequiredView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "arrow.down.app")
                .font(.system(size: 52, weight: .regular))
                .foregroundColor(Theme.accent)
                .accessibilityHidden(true)
            Text("Update Lore")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("This version of Lore is out of date. Get the latest one from the App Store to keep going.")
                .font(.body)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button {
                openURL(AppStoreLink.url)
            } label: {
                Text("Open the App Store")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}
