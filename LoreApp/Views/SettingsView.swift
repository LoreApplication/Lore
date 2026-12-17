import SwiftUI
import UIKit
import LoreCore

/// Profile → gear. A plain grouped list in the order iOS Settings and the big apps use:
/// Account, Your nights, Display, Privacy, Notifications, Help and about, then Log out and, last,
/// Delete account. Opened as a sheet, like Profile's other screens.
struct SettingsView: View {
    /// Your nights, for Add past nights.
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    @ObservedObject var profile: ProfileModel
    /// Profile's own model, so the Private account switch agrees in both places.
    @ObservedObject var privacy: AccountPrivacyModel
    @Binding var isPresented: Bool
    /// Everyone on your nights, hidden or not (`profilePeople` with nothing hidden), so
    /// Hidden from your people can name them.
    var everyone: [ProfilePerson] = []

    @ObservedObject private var push = PushManager.shared
    /// Overlapping nights (flag on): "Link my nights with friends automatically".
    @StateObject private var autoLink = AutoLinkNightsModel()
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue
    @Environment(\.openURL) private var openURL
    /// At the accessibility text sizes a row's value goes under its label instead of
    /// squeezing it, and nothing is cut to one line.
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var email: String?
    @State private var emailLoaded = false
    @State private var showEdit = false
    @State private var showPastNights = false
    @State private var showBlocked = false
    @State private var showHiddenPeople = false
    @State private var showRequests = false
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
                nightsSection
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
        .task {
            if OverlapUI.showsAutoLinkSetting() { await autoLink.load() }
        }
        // A swipe down is a Cancel: unsaved edits leave the profile (a no-op after Save).
        .sheet(isPresented: $showEdit, onDismiss: { profile.cancelEditing() }) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .sheet(isPresented: $showPastNights) {
            ImportNightsView(model: model, auth: auth, isPresented: $showPastNights)
        }
        .sheet(isPresented: $showBlocked) {
            BlockedUsersView(isPresented: $showBlocked)
        }
        .sheet(isPresented: $showHiddenPeople) {
            HiddenPeopleView(everyone: everyone, isPresented: $showHiddenPeople)
        }
        .sheet(isPresented: $showRequests, onDismiss: { Task { await privacy.load() } }) {
            FollowRequestsView(isPresented: $showRequests)
        }
        .sheet(isPresented: $showDeleteAccount) {
            DeleteAccountView(auth: auth, isPresented: $showDeleteAccount)
        }
        .confirmationDialog("Log out of Lore?", isPresented: $confirmLogOut, titleVisibility: .visible) {
            Button("Log out", role: .destructive) {
                isPresented = false
                Task { await auth.logOut() }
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
            valueRow(email == nil && emailLoaded ? "Logged in as" : "Email", icon: "envelope") {
                if emailLoaded {
                    let line = SettingsInfo.accountLine(email: email, username: auth.currentUsername)
                    // The whole address at every size: it wraps at "@" and "." when it doesn't
                    // fit, never cut short or hyphenated mid-word.
                    WrappingText(line)
                        .foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                        // Copies the plain address, without the wrap marks a text selection
                        // would pick up.
                        .contextMenu {
                            Button { UIPasteboard.general.string = line } label: {
                                Label("Copy", systemImage: "doc.on.doc")
                            }
                        }
                } else {
                    ProgressView()
                }
            }
        } header: {
            header("Account")
        }
        .listRowBackground(Theme.surface)
    }

    private var nightsSection: some View {
        Section {
            navRow("Add past nights", icon: "clock.arrow.circlepath") { showPastNights = true }
        } header: {
            header("Your nights")
        } footer: {
            footer("Get suggestions from your calendar and photos. Nothing is added until you keep a night.")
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
            privateAccountToggle
            followRequestsRow
        } header: {
            header("Privacy")
        } footer: {
            // What the switch does, and why it couldn't change if it didn't.
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                footer(privacy.note ?? privacy.explanation)
                if let failure = privacy.failure {
                    Text(failure).font(.footnote).foregroundColor(Theme.accent)
                }
            }
        }
        .listRowBackground(Theme.surface)

        if OverlapUI.showsAutoLinkSetting() {
            AutoLinkNightsSection(model: autoLink)
        }

        Section {
            navRow("Blocked people", icon: "hand.raised") { showBlocked = true }
            navRow("Hidden from your people", icon: "eye.slash") { showHiddenPeople = true }
            // Include my nights in anonymous trends (on unless turned off), with what it means.
            // Off until it ships (`FeatureFlags.anonymousTrends`).
            if FeatureFlags.current.anonymousTrends {
                NavigationLink {
                    AnonymousTrendsView()
                } label: {
                    rowLabel("Anonymous trends", icon: "chart.line.uptrend.xyaxis")
                }
            }
        } footer: {
            footer("Hiding someone only changes Your people on your profile. No one is told.")
        }
        .listRowBackground(Theme.surface)
    }

    private var notificationsSection: some View {
        let state = notificationState
        return Section {
            Button(action: notificationsTapped) {
                HStack {
                    // Label over value at the accessibility sizes, so neither is cut short.
                    stackedIfLarge {
                        rowLabel("Notifications", icon: "bell")
                        if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.spaceSM) }
                        Text(state.value)
                            .foregroundColor(state == .ask ? Theme.accent : Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if typeSize.isAccessibilitySize { Spacer(minLength: 0) }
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
            valueRow("Version", icon: "info.circle") {
                Text(SettingsInfo.appVersion).foregroundColor(Theme.textSecondary)
            }
        } header: {
            header("Help and about")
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
                    // Not `.red`: 3.4:1 on this row in light mode. `danger` is 5.1:1 (dark is unchanged).
                    .foregroundColor(Theme.danger)
                    .frame(maxWidth: .infinity)
            }
        } footer: {
            footer("Opens a two-step check. Nothing is deleted until you confirm.")
        }
        .listRowBackground(Theme.surface)
    }

    // MARK: Rows

    /// True when the switch sits under its title instead of beside it. At the accessibility sizes a
    /// switch beside the title left "Private account" one word per line.
    static func toggleStacks(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    @ViewBuilder
    private var privateAccountToggle: some View {
        let isOn = Binding(get: { privacy.isPrivate },
                           set: { on in Task { await privacy.set(on) } })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    rowLabel("Private account", icon: "lock")
                        .accessibilityHidden(true)
                    Toggle("Private account", isOn: isOn)
                        .labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    rowLabel("Private account", icon: "lock")
                }
            }
        }
        .tint(Theme.accent)
        .disabled(!privacy.available || privacy.saving)
    }

    /// Follow requests (moved here from Profile), with how many are waiting.
    private var followRequestsRow: some View {
        Button(action: { showRequests = true }) {
            HStack {
                rowLabel("Follow requests", icon: "person.badge.plus")
                Spacer(minLength: Theme.spaceSM)
                if privacy.incomingCount > 0 {
                    Text("\(privacy.incomingCount)")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.onAccent)
                        .padding(.horizontal, Theme.spaceSM).padding(.vertical, 3)
                        .background(Theme.accent).clipShape(Capsule())
                }
                chevron
            }
        }
        .accessibilityValue(privacy.incomingCount == 0 ? "None waiting" : "\(privacy.incomingCount) waiting")
    }

    private func rowLabel(_ title: String, icon: String) -> some View {
        SettingsRowLabel(title: title, icon: icon)
    }

    /// A row's label and value side by side, or one over the other at the accessibility sizes.
    private func stackedIfLarge<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout())
        return layout(content)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundColor(Theme.textSecondary)
            .accessibilityHidden(true)
    }

    /// A label with a read-only value: on the trailing edge, or under the label at the
    /// accessibility sizes.
    private func valueRow<Value: View>(_ title: String, icon: String,
                                       @ViewBuilder value: () -> Value) -> some View {
        stackedIfLarge {
            rowLabel(title, icon: icon)
            if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.spaceSM) }
            value()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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

/// Settings > Privacy > "Link my nights with friends automatically" (overlapping nights, Ben's pick
/// Dec 13): default on; off, nothing links on its own and the morning asks first. Its own view so
/// the PR screenshots can show it on fakes, whatever the flag is set to.
struct AutoLinkNightsSection: View {
    @ObservedObject var model: AutoLinkNightsModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            toggle
        } footer: {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text(AutoLinkNightsCopy.footer).font(.footnote).foregroundColor(Theme.textSecondary)
                if let failure = model.failure {
                    Text(failure).font(.footnote).foregroundColor(Theme.accent)
                }
            }
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder
    private var toggle: some View {
        let isOn = Binding(get: { model.isOn },
                           set: { on in Task { await model.set(on) } })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    SettingsRowLabel(title: AutoLinkNightsCopy.title, icon: "link")
                        .accessibilityHidden(true)
                    Toggle(AutoLinkNightsCopy.title, isOn: isOn)
                        .labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    SettingsRowLabel(title: AutoLinkNightsCopy.title, icon: "link")
                }
            }
        }
        .tint(Theme.accent)
        .disabled(!model.available || model.saving)
    }
}

/// A Settings row's icon and title. At the standard sizes it is a plain Label, as before. At the
/// accessibility sizes the icon sits above the title, so the title gets the row's whole width and
/// its lines wrap under each other. (As a Label in a List, the second line started under the icon
/// at the row's left edge, and "Blocked people" broke one word per line.)
struct SettingsRowLabel: View {
    let title: String
    let icon: String
    @Environment(\.dynamicTypeSize) private var typeSize

    static func iconAboveTitle(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        if Self.iconAboveTitle(at: typeSize) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Image(systemName: icon).foregroundColor(Theme.accent)
                    .accessibilityHidden(true)
                titleText
            }
        } else {
            Label {
                titleText
            } icon: {
                Image(systemName: icon).foregroundColor(Theme.accent)
            }
        }
    }

    private var titleText: some View {
        Text(title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Hidden from your people

/// Settings → Privacy → Hidden from your people: everyone hidden with a long press on Your
/// people, each with Unhide. Hiding is kept on this phone per account (`HiddenPeopleStore`) and
/// is silent: no one is told either way.
struct HiddenPeopleView: View {
    let everyone: [ProfilePerson]
    @Binding var isPresented: Bool
    /// Screenshot screens only: the hidden ids to show, without reading this phone's store.
    var fixture: Set<String>? = nil

    @State private var hidden: Set<String> = []
    @State private var keptNames: [String: String] = [:]

    private var store: HiddenPeopleStore { HiddenPeopleStore(userId: SupabaseAPI.shared.userId) }

    var body: some View {
        let rows = hiddenPeopleRows(hidden: hidden, everyone: everyone, keptNames: keptNames)
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if rows.isEmpty {
                        VStack(spacing: Theme.spaceSM) {
                            Image(systemName: "eye.slash").font(Theme.display).foregroundColor(Theme.border)
                                .accessibilityHidden(true)
                            Text("No one is hidden. To hide someone, press and hold their face in Your people.")
                                .font(Theme.body).foregroundColor(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 40)
                    } else {
                        Text("They don't show in Your people on your profile. No one is told.")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, Theme.spaceSM)
                        ForEach(rows) { row($0) }
                    }
                }
                .padding(18)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Hidden from your people")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        .onAppear(perform: reload)
    }

    private func row(_ person: HiddenPersonRow) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Text(person.initial)
                .font(Theme.body.weight(.semibold)).foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(Circle().fill(personFaceColor(person.id)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = person.detail {
                    Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            Spacer(minLength: Theme.spaceSM)
            Button { unhide(person) } label: {
                Text("Unhide")
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.accentWash)
                    .clipShape(Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Unhide \(person.name)")
        }
        .padding(.vertical, Theme.spaceSM)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    private func reload() {
        if let fixture {
            hidden = fixture
            return
        }
        hidden = store.hidden()
        keptNames = store.names()
    }

    private func unhide(_ person: HiddenPersonRow) {
        if fixture != nil {
            withAnimation { hidden.remove(person.id) }
            return
        }
        store.unhide(person.id)
        withAnimation { hidden = store.hidden() }
    }
}
