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
    /// Screenshots: open with Data and privacy pushed.
    var opensDataPrivacy = false
    /// Screenshots: open scrolled down so the Privacy section, header first, is on screen.
    var scrollsToPrivacy = false
    static let displayRowID = "settings-display-row"
    static let dataPrivacyRowID = "settings-data-privacy-row"
    /// Everyone on your nights, hidden or not (`profilePeople` with nothing hidden), so
    /// Hidden from your people can name them.
    var everyone: [ProfilePerson] = []

    @ObservedObject private var push = PushManager.shared
    /// The Photo nudges switch (`PhotoNudgePreference`), on unless turned off.
    @AppStorage(PhotoNudgePreference.key) private var photoNudgesOn = true
    /// The On this day switch (`OnThisDayPreference`), on unless turned off.
    @AppStorage(OnThisDayPreference.key) private var onThisDayOn = true
    /// Overlapping nights (flag on): "Link my nights with friends automatically".
    @StateObject private var autoLink = AutoLinkNightsModel()
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue
    @Environment(\.openURL) private var openURL
    /// At the accessibility text sizes a row's value goes under its label instead of
    /// squeezing it, and nothing is cut to one line.
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Screenshots: how the account logs in, without asking the server.
    var demoLogIn: AccountLogIn? = nil

    /// How the account logs in. Nil until it's known, and when it couldn't be read.
    @State private var logIn: AccountLogIn?
    @State private var emailLoaded = false
    @State private var showChangeEmail = false
    @State private var showChangePassword = false
    @Environment(\.scenePhase) private var scenePhase
    private var email: String? { logIn?.email }
    @State private var showEdit = false
    @State private var showPastNights = false
    /// Maps import: Google Maps saves into Want to try (MapsImportViews.swift).
    @State private var showMapsImport = false
    @State private var showBlocked = false
    @State private var showDataPrivacy = false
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
            ScrollViewReader { proxy in
                List {
                    accountSection
                    nightsSection
                    mapsSection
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
                .task {
                    // Screenshots: bring the Privacy section, down to its Data and privacy row,
                    // into view. At the accessibility sizes it's well below the first screen.
                    // Standard text: the row above Privacy to the top. (A List scrolls a section's
                    // header to just above the top, so asking for the header itself left it
                    // under the bar.) Accessibility sizes: the Data and privacy row at the bottom.
                    guard scrollsToPrivacy else { return }
                    try? await Task.sleep(for: .milliseconds(400))
                    if typeSize.isAccessibilitySize {
                        proxy.scrollTo(Self.dataPrivacyRowID, anchor: .bottom)
                    } else {
                        proxy.scrollTo(Self.displayRowID, anchor: .top)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            // A solid bar: iOS 26's see-through one let the rows show behind the title and clock.
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
            .navigationDestination(isPresented: $showDataPrivacy) { DataPrivacyView() }
            .navigationDestination(isPresented: $showChangeEmail) {
                ChangeEmailView(auth: auth, logIn: logIn ?? AccountLogIn(), onSent: { logIn = $0 })
            }
            .navigationDestination(isPresented: $showChangePassword) {
                ChangePasswordView(auth: auth, email: email)
            }
        }
        .onAppear { if opensDataPrivacy { showDataPrivacy = true } }
        .task { await loadEmail() }
        .onChange(of: auth.emailLinksOpened) { _, _ in Task { await loadEmail() } }
        // The link may have been opened in a browser or on another phone.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, logIn?.pendingEmail != nil { Task { await loadEmail() } }
        }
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
        .sheet(isPresented: $showMapsImport) {
            MapsImportSheet(knownSpots: Array(model.db.items.values), isPresented: $showMapsImport)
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
            DeleteAccountView(auth: auth, isPresented: $showDeleteAccount, closeSheets: {
                // Settings going takes the delete page on top of it too.
                isPresented = false
                await SheetsClosed.wait()
            })
        }
        .confirmationDialog("Log out of Lore?", isPresented: $confirmLogOut, titleVisibility: .visible) {
            Button("Log out", role: .destructive) {
                isPresented = false
                Task {
                    // The login screen replaces the app under this sheet: gone first, then log out.
                    await SheetsClosed.wait()
                    if auth.isLoggedIn { await auth.logOut() }
                }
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
            if !emailLoaded || SettingsInfo.hasAccountLine(email: email, username: auth.currentUsername) {
                // Continue with Apple only: the email is Apple's to change, so the row only shows it.
                if email != nil, logIn?.onlyApple == false {
                    Button(action: { showChangeEmail = true }) { identityRow(opens: true) }
                        .accessibilityHint(EmailChange.title)
                } else {
                    identityRow(opens: false)
                }
            }
            if let logIn {
                if logIn.onlyApple {
                    valueRow("Log in with", icon: "apple.logo") {
                        Text("Apple").foregroundColor(Theme.textSecondary)
                    }
                } else {
                    navRow(PasswordChange.title, icon: "key") { showChangePassword = true }
                }
            }
        } header: {
            header("Account")
        } footer: {
            if let line = logIn?.footer {
                WrappingText(line).font(.footnote).foregroundColor(Theme.textSecondary)
            }
        }
        .listRowBackground(Theme.surface)
    }

    /// Who is logged in. Left out when neither the email nor the username is known.
    private func identityRow(opens: Bool) -> some View {
        valueRow(email == nil && emailLoaded ? "Logged in as" : "Email", icon: "envelope", opens: opens) {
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

    /// Maps import, for later: the Want to try card says "You can import later in Settings".
    private var mapsSection: some View {
        Section {
            navRow(MapsImportCopy.settingsRow, icon: "map") { showMapsImport = true }
        } header: {
            header("Want to try")
        } footer: {
            footer("Bring your Google Maps saves, or a place shared from Maps. Your download is read on your phone and never uploaded.")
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
            .id(Self.displayRowID)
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
        } footer: {
            // Right under the row it's about.
            footer("Hiding someone only changes Your people on your profile. No one is told.")
        }
        .listRowBackground(Theme.surface)

        Section {
            // Anonymous trends is inside Data and privacy, not here (Ben, Dec 15: buried, nothing
            // points to it). #198's flag-gated row here was replaced by that one.
            navRow("Data and privacy", icon: "lock.shield") { showDataPrivacy = true }
                .id(Self.dataPrivacyRowID)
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
            if state == .on {
                photoNudgesToggle
                onThisDayToggle
            }
        } header: {
            header("Notifications")
        } footer: {
            footer(notificationsSectionFooter(state))
        }
        .listRowBackground(Theme.surface)
    }

    private var helpSection: some View {
        Section {
            navRow("Send feedback", icon: "bubble.left") { sendFeedback() }
            linkRow("Rate Lore", icon: "star", url: RatingAskHost.reviewURL)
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
        // Not while saving: a flip then is queued (`AccountPrivacyModel.set`), not dropped.
        .disabled(!privacy.available)
    }

    /// Photo nudges: one gentle reminder on a night you're likely out (`EveningNudgeScheduler`).
    @ViewBuilder
    private var photoNudgesToggle: some View {
        let title = EveningNudgeCopy.settingsTitle
        let isOn = Binding(get: { photoNudgesOn }, set: { on in
            if on {
                PhotoNudgePreference.set(true)
                Task { await EveningNudgeScheduler.refresh() }
            } else {
                EveningNudgeScheduler.turnOff()
            }
            photoNudgesOn = on
        })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    rowLabel(title, icon: "camera")
                        .accessibilityHidden(true)
                    Toggle(title, isOn: isOn)
                        .labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    rowLabel(title, icon: "camera")
                }
            }
        }
        .tint(Theme.accent)
    }

    /// On this day: one note a year after a Hall of Fame night (`OnThisDayScheduler`).
    @ViewBuilder
    private var onThisDayToggle: some View {
        let title = OnThisDay.settingsTitle
        let isOn = Binding(get: { onThisDayOn }, set: { on in
            if on {
                OnThisDayPreference.set(true)
                Task { await OnThisDayScheduler.refresh() }
            } else {
                OnThisDayScheduler.turnOff()
            }
            onThisDayOn = on
        })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    rowLabel(title, icon: "sparkles")
                        .accessibilityHidden(true)
                    Toggle(title, isOn: isOn)
                        .labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    rowLabel(title, icon: "sparkles")
                }
            }
        }
        .tint(Theme.accent)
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

    private var chevron: some View { SettingsChevron() }

    /// A label with a read-only value: on the trailing edge, or under the label at the
    /// accessibility sizes.
    private func valueRow<Value: View>(_ title: String, icon: String, opens: Bool = false,
                                       @ViewBuilder value: () -> Value) -> some View {
        HStack {
            stackedIfLarge {
                rowLabel(title, icon: icon)
                if !typeSize.isAccessibilitySize { Spacer(minLength: Theme.spaceSM) }
                value()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if opens { chevron }
        }
        .accessibilityElement(children: .combine)
    }

    /// A row that opens another screen.
    private func navRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SettingsNavLabel(title: title, icon: icon) }
    }

    /// A row that opens a web page.
    private func linkRow(_ title: String, icon: String, url: URL) -> some View {
        Link(destination: url) { SettingsNavLabel(title: title, icon: icon) }
    }

    private func header(_ text: String) -> some View {
        Text(text).foregroundColor(Theme.textSecondary)
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundColor(Theme.textSecondary)
    }

    /// The section's footer: with notifications on, what Photo nudges and On this day do too.
    private func notificationsSectionFooter(_ state: NotificationRowState) -> String {
        guard state == .on else { return notificationsFooter(state) }
        return [notificationsFooter(state), EveningNudgeCopy.settingsFooter, OnThisDay.settingsFooter]
            .joined(separator: "\n\n")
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
        if let demoLogIn {
            logIn = demoLogIn
        } else if let now = try? await SupabaseAPI.shared.fetchAccountLogIn() {
            logIn = now
        }
        // Any failure keeps what was shown, or falls back to the @username; never an error here.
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

/// Waits for the sheets over the app to finish closing, two seconds at most, so a log out never
/// swaps the whole app out while they are still on it.
@MainActor
enum SheetsClosed {
    static func wait(limit: TimeInterval = 2, anyUp: @MainActor () -> Bool = { SheetsClosed.anyUp }) async {
        let start = ProcessInfo.processInfo.systemUptime
        while anyUp(), ProcessInfo.processInfo.systemUptime - start < limit {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    static var anyUp: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { !$0.isHidden && $0.rootViewController?.presentedViewController != nil }
    }
}

/// Settings > Privacy > "Link my nights with friends automatically" (overlapping nights, Ben's pick
/// Dec 13): default on; off, nothing links on its own and the morning asks first. Its own view so
/// the PR screenshots can show it on fakes, whatever the flag is set to.
struct AutoLinkNightsSection: View {
    @ObservedObject var model: AutoLinkNightsModel
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The switch's row, for scrolling to it.
    static let rowID = "settings-auto-link-row"

    var body: some View {
        Section {
            toggle
                .id(Self.rowID)
        } footer: {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                // Right under the switch that went back, not after the long explanation.
                if let failure = model.failure {
                    Text(failure).font(.footnote).foregroundColor(Theme.accent)
                }
                Text(AutoLinkNightsCopy.footer).font(.footnote).foregroundColor(Theme.textSecondary)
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

/// The chevron at the end of a Settings row that opens something.
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundColor(Theme.textSecondary)
            .accessibilityHidden(true)
    }
}

/// What a Settings row that opens something shows: its icon and title, then the chevron. Every such
/// row, on Settings and on the screens it opens, uses this, so they all look the same.
struct SettingsNavLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack {
            SettingsRowLabel(title: title, icon: icon)
            Spacer(minLength: Theme.spaceSM)
            SettingsChevron()
        }
    }
}

// MARK: - Settings → Privacy → Data and privacy

/// Settings → Privacy → Data and privacy: the Privacy Policy, then Anonymous trends, last. Ben
/// (Dec 15): trends stay on by default and anyone can turn them off, but the switch isn't on the
/// main Settings screen and nothing points to it (no banner, no prompt). Ben (Dec 16): where it
/// sits is right, but its rows look like every other Settings row, not muted.
struct DataPrivacyView: View {
    /// The rows, top to bottom. Anonymous trends stays last.
    static let rows = ["Privacy Policy", AnonymousTrendsView.rowTitle]
    /// Each row's icon, in the same order as `rows`. Every row has one, as on Settings.
    static let rowIcons = ["hand.raised.square", AnonymousTrendsView.icon]

    /// Row `index` as it shows: the same label as every other Settings row.
    static func rowLabel(_ index: Int) -> SettingsNavLabel {
        SettingsNavLabel(title: rows[index], icon: rowIcons[index])
    }

    /// Whether the Anonymous trends row shows: `FeatureFlags.anonymousTrends`, on in `shipped`.
    static func showsTrends(_ flags: FeatureFlags = .current) -> Bool { flags.anonymousTrends }

    /// Screenshots: open with Anonymous trends pushed.
    var opensTrends = false
    /// The model Anonymous trends opens with. Screenshots pass a fixed one.
    var makeTrendsModel: @MainActor () -> AnonymousTrendsModel = { AnonymousTrendsModel() }

    @State private var showTrends = false

    var body: some View {
        List {
            Section {
                Link(destination: SettingsInfo.privacyPolicyURL) { Self.rowLabel(0) }
            } footer: {
                Text("What Lore collects, how it's used, and your choices.")
                    .font(.footnote).foregroundColor(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)

            // On in `FeatureFlags.shipped` (launching Dec 17); the flag stays as a switch to pull it.
            if Self.showsTrends() {
                Section {
                    Button(action: { showTrends = true }) { Self.rowLabel(1) }
                }
                .listRowBackground(Theme.surface)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Data and privacy")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showTrends) {
            AnonymousTrendsView(model: makeTrendsModel())
        }
        .onAppear { if opensTrends { showTrends = true } }
    }
}

// MARK: - Settings → Privacy → Data and privacy → Anonymous trends

/// The one switch behind `users.share_in_trends`: whether your nights count toward Explore's
/// anonymous trends (popular spots, heat, crowd routes, trend lines). On unless you turn it off.
/// Off takes effect at once on the server: the Explore functions check it on every call.
@MainActor
final class AnonymousTrendsModel: ObservableObject {
    @Published private(set) var isOn = true
    /// False until the server has answered, and for as long as it has no such setting.
    @Published private(set) var available = false
    @Published private(set) var saving = false
    /// Why the switch can't be used right now.
    @Published private(set) var note: String?
    /// A change that didn't go through. The switch is back where it was.
    @Published private(set) var failure: String?

    /// Where the setting is read and written. Tests and screenshots swap these.
    var fetch: () async throws -> Bool? = { try await SupabaseAPI.shared.fetchShareInTrends() }
    var save: (Bool) async throws -> Bool = { try await SupabaseAPI.shared.setShareInTrends($0) }

    static let unavailable = "This setting isn't available yet."
    static let loadFailed = "Couldn't load this setting. Check your connection and try again."
    static let saveFailed = "Couldn't save. Check your connection and try again."

    func load() async {
        do {
            if let value = try await fetch() {
                isOn = value
                available = true
                note = nil
                TrendsPreference.set(value)
            } else {
                available = false
                note = Self.unavailable
            }
        } catch {
            available = false
            note = Self.loadFailed
        }
    }

    /// Shows the new value straight away, and puts the old one back if the server didn't take it.
    func set(_ on: Bool) async {
        guard available, !saving, on != isOn else { return }
        let before = isOn
        isOn = on
        saving = true
        failure = nil
        do {
            isOn = try await save(on)
            // The phone's copy, which the feed's trend hints read (#198, `TrendsPreference`).
            TrendsPreference.set(isOn)
        } catch {
            isOn = before
            failure = Self.saveFailed
        }
        saving = false
    }
}

/// One switch and what it means. Ported from #198's screen, without its preview card, impact line
/// and "Turn off?" sheet: Ben asked for a plain switch with no prompts.
struct AnonymousTrendsView: View {
    static let rowTitle = "Anonymous trends"
    /// On its Data and privacy row and on its switch.
    static let icon = "chart.line.uptrend.xyaxis"
    static let toggleTitle = "Include my nights"
    static let explanation = "Explore shows popular spots and busy areas, built from people's public nights. It never names anyone. Turn this off and your nights won't count toward it, and friends won't see your Top %."
    /// With the switch already off.
    static let explanationOff = "Explore shows popular spots and busy areas, built from people's public nights. It never names anyone. This is off, so your nights don't count toward it, and friends don't see your Top %."

    static func explanation(isOn: Bool) -> String { isOn ? explanation : explanationOff }

    @StateObject private var model: AnonymousTrendsModel
    @Environment(\.dynamicTypeSize) private var typeSize

    init(model: AnonymousTrendsModel) {
        _model = StateObject(wrappedValue: model)
    }

    var body: some View {
        List {
            Section {
                toggleRow
            } footer: {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    Text(Self.explanation(isOn: model.isOn))
                    if let note = model.note { Text(note) }
                    if let failure = model.failure { Text(failure).foregroundColor(Theme.accent) }
                }
                .font(.footnote)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .listRowBackground(Theme.surface)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(Self.rowTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
    }

    /// As Private account: the switch goes under its title at the accessibility sizes.
    @ViewBuilder private var toggleRow: some View {
        let isOn = Binding(get: { model.isOn }, set: { on in Task { await model.set(on) } })
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    SettingsRowLabel(title: Self.toggleTitle, icon: Self.icon)
                        .accessibilityHidden(true)
                    Toggle(Self.toggleTitle, isOn: isOn)
                        .labelsHidden()
                }
            } else {
                Toggle(isOn: isOn) {
                    SettingsRowLabel(title: Self.toggleTitle, icon: Self.icon)
                }
            }
        }
        .tint(Theme.accent)
        .disabled(!model.available || model.saving)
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
                .font(Theme.body.weight(.semibold)).foregroundColor(Facelift.Colors.ink)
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
        FaceliftHaptics.answer(adds: false)
        if fixture != nil {
            withAnimation { hidden.remove(person.id) }
            return
        }
        store.unhide(person.id)
        withAnimation { hidden = store.hidden() }
    }
}
