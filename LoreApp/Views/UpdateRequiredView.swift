import SwiftUI
import LoreCore

/// Checks `app_config.min_ios_version` on launch and when the app comes back, at most every
/// 5 minutes. Fails open: offline, a missing table or an odd value never blocks (AppVersionGate).
@MainActor
final class UpdateGate: ObservableObject {
    @Published private(set) var mustUpdate = false {
        didSet { Self.isUpdateRequired = mustUpdate }
    }
    /// Readable from anywhere (RootView's What's New check): the please-update screen is up.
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
        if mustUpdate { NotificationCenter.default.post(name: .updateRequiredShown, object: nil) }
    }
}

extension Notification.Name {
    /// Posted when the please-update screen goes up, so a sheet already showing can step aside.
    static let updateRequiredShown = Notification.Name("lore.updateRequiredShown")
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
