import SwiftUI
import UIKit

/// Profile → gear. A plain grouped list in the order iOS Settings and the big apps use:
/// Account, Display, Privacy, Notifications, Help & About, then Log out and, last,
/// Delete account. Opened as a sheet, like Profile's other screens.
struct SettingsView: View {
    @ObservedObject var auth: AuthModel
    @ObservedObject var profile: ProfileModel
    /// Profile's own model, so the Private account switch agrees in both places.
    @ObservedObject var privacy: AccountPrivacyModel
    @Binding var isPresented: Bool

    @ObservedObject private var push = PushManager.shared
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue
    @Environment(\.openURL) private var openURL

    @State private var email: String?
    @State private var emailLoaded = false
    @State private var showEdit = false
    @State private var showBlocked = false
    @State private var showDeleteAccount = false
    @State private var confirmLogOut = false
    @State private var showFeedbackFallback = false

    private var appearance: Binding<AppearancePreference> {
        Binding(get: { AppearancePreference(stored: appearanceRaw) },
                set: { appearanceRaw = $0.rawValue })
    }

    private var notificationState: NotificationRowState { NotificationRowState(status: push.status) }

    var body: some View {
        NavigationStack {
            List {
                accountSection
                displaySection
                privacySections
                notificationsSection
                helpSection
                logOutSection
                deleteSection
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        .task { await loadEmail() }
        .task {
            // Profile loads this too. Only try again here if that load didn't get an answer.
            if !privacy.available { await privacy.load() }
        }
        .task { await push.refresh() }
        .sheet(isPresented: $showEdit) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .sheet(isPresented: $showBlocked) {
            BlockedUsersView(isPresented: $showBlocked)
        }
        .sheet(isPresented: $showDeleteAccount) {
            DeleteAccountView(auth: auth, isPresented: $showDeleteAccount)
        }
        .confirmationDialog("Log out of Lore?", isPresented: $confirmLogOut, titleVisibility: .visible) {
            Button("Log out", role: .destructive) {
                isPresented = false
                auth.logOut()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Send feedback", isPresented: $showFeedbackFallback) {
            Button("Copy address") { UIPasteboard.general.string = SettingsInfo.feedbackAddress }
            Button("OK", role: .cancel) {}
        } message: {
            Text("There's no email app set up on this phone. Write to \(SettingsInfo.feedbackAddress).")
        }
    }

    // MARK: Sections

    private var accountSection: some View {
        Section {
            navRow("Edit profile", icon: "person.crop.circle") { showEdit = true }
            LabeledContent {
                if emailLoaded {
                    Text(SettingsInfo.accountLine(email: email, username: auth.currentUsername))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                } else {
                    ProgressView()
                }
            } label: {
                rowLabel(email == nil && emailLoaded ? "Signed in as" : "Email", icon: "envelope")
            }
            .accessibilityElement(children: .combine)
        } header: {
            header("Account")
        }
        .listRowBackground(Theme.surface)
    }

    private var displaySection: some View {
        Section {
            Picker(selection: appearance) {
                ForEach(AppearancePreference.allCases) { option in
                    Text(option.label).tag(option)
                }
            } label: {
                rowLabel("Appearance", icon: "circle.lefthalf.filled")
            }
            .pickerStyle(.menu)
        } header: {
            header("Display")
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder
    private var privacySections: some View {
        Section {
            Toggle(isOn: Binding(get: { privacy.isPrivate },
                                 set: { on in Task { await privacy.set(on) } })) {
                rowLabel("Private account", icon: "lock")
            }
            .tint(Theme.accent)
            .disabled(!privacy.available || privacy.saving)
        } header: {
            header("Privacy")
        } footer: {
            // The same lines Profile shows under its switch.
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                footer(privacy.note ?? privacy.explanation)
                if let failure = privacy.failure {
                    Text(failure).font(.footnote).foregroundColor(Theme.accent)
                }
            }
        }
        .listRowBackground(Theme.surface)

        Section {
            navRow("Blocked people", icon: "hand.raised") { showBlocked = true }
        }
        .listRowBackground(Theme.surface)
    }

    private var notificationsSection: some View {
        let state = notificationState
        return Section {
            Button(action: notificationsTapped) {
                HStack {
                    rowLabel("Push notifications", icon: "bell")
                    Spacer(minLength: Theme.spaceSM)
                    Text(state.value)
                        .foregroundColor(state == .ask ? Theme.accent : Theme.textSecondary)
                    if state != .checking { chevron }
                }
            }
            .disabled(state == .checking)
            .accessibilityHint(state.opensSystemSettings ? "Opens Lore in the Settings app" : "")
        } header: {
            header("Notifications")
        } footer: {
            footer(notificationsFooter(state))
        }
        .listRowBackground(Theme.surface)
    }

    private var helpSection: some View {
        Section {
            navRow("Send feedback", icon: "bubble.left") { sendFeedback() }
            linkRow("Privacy Policy", icon: "hand.raised.square", url: SettingsInfo.privacyPolicyURL)
            linkRow("Terms of Service", icon: "doc.text", url: SettingsInfo.termsURL)
            LabeledContent {
                Text(SettingsInfo.appVersion).foregroundColor(Theme.textSecondary)
            } label: {
                rowLabel("Version", icon: "info.circle")
            }
            .accessibilityElement(children: .combine)
        } header: {
            header("Help & About")
        }
        .listRowBackground(Theme.surface)
    }

    private var logOutSection: some View {
        Section {
            Button(action: { confirmLogOut = true }) {
                Text("Log out")
                    .foregroundColor(Theme.accent)
                    .frame(maxWidth: .infinity)
            }
        }
        .listRowBackground(Theme.surface)
    }

    /// Last and quiet. It only opens the two-step sheet; nothing is deleted from here.
    private var deleteSection: some View {
        Section {
            Button(role: .destructive, action: { showDeleteAccount = true }) {
                Text("Delete account")
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity)
            }
        } footer: {
            footer("Opens a two-step check. Nothing is deleted until you confirm.")
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: Rows

    private func rowLabel(_ title: String, icon: String) -> some View {
        Label {
            Text(title).foregroundColor(Theme.text)
        } icon: {
            Image(systemName: icon).foregroundColor(Theme.accent)
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundColor(Theme.textSecondary)
            .accessibilityHidden(true)
    }

    /// A row that opens another screen.
    private func navRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                rowLabel(title, icon: icon)
                Spacer(minLength: Theme.spaceSM)
                chevron
            }
        }
    }

    /// A row that opens a web page.
    private func linkRow(_ title: String, icon: String, url: URL) -> some View {
        Link(destination: url) {
            HStack {
                rowLabel(title, icon: icon)
                Spacer(minLength: Theme.spaceSM)
                chevron
            }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).foregroundColor(Theme.textSecondary)
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundColor(Theme.textSecondary)
    }

    private func notificationsFooter(_ state: NotificationRowState) -> String {
        switch state {
        case .off:
            return "Notifications are off for Lore. Turn them on in the Settings app."
        case .on:
            return "Lore tells you when someone you follow logs a night or tags you in one. Turn this off in the Settings app."
        case .ask, .checking:
            return "Hear when someone you follow logs a night or tags you in one."
        }
    }

    // MARK: Actions

    @MainActor
    private func loadEmail() async {
        // Any failure falls back to the @username; never an error here.
        email = try? await SupabaseAPI.shared.fetchSignedInEmail()
        emailLoaded = true
    }

    private func notificationsTapped() {
        switch notificationState {
        case .ask:
            Task { await push.requestPermission() }
        case .on, .off:
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
        case .checking:
            Task { await push.refresh() }
        }
    }

    private func sendFeedback() {
        guard let url = SettingsInfo.feedbackURL(version: SettingsInfo.appVersion) else {
            showFeedbackFallback = true
            return
        }
        openURL(url) { accepted in
            if !accepted { showFeedbackFallback = true }
        }
    }
}
