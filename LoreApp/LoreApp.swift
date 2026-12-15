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
        #if DEBUG
        // Screenshot runs stay off the network.
        if ScreenshotHarness.screen == nil { ErrorReporter.start() }
        #else
        ErrorReporter.start()
        #endif
        // AsyncImage loads through URLSession.shared, whose default cache (about 512 KB in memory)
        // is too small to hold a screen of photos, so feeds and profiles re-downloaded them on
        // every scroll. 50 MB in memory and 200 MB on disk keeps recent photos and avatars.
        URLCache.shared = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                   diskCapacity: 200 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if let screen = ScreenshotHarness.screen {
                    ScreenshotHarness(screen: screen, auth: auth)
                } else {
                    signedInOrOut
                }
                #else
                signedInOrOut
                #endif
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
            .alert(auth.claimedNightNotice ?? "", isPresented: Binding(
                get: { auth.claimedNightNotice != nil },
                set: { if !$0 { auth.claimedNightNotice = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("It's in your feed. Rank it too when you're ready.")
            }
            .task {
                // Signed in at launch. Sign-in, sign-up and a new password call the same thing
                // themselves (AuthModel), so someone who signs in later is asked too.
                if auth.isLoggedIn {
                    location.sessionDidStart()
                    // An invite link's night that couldn't be claimed before (offline, or the
                    // server didn't have the function yet).
                    await auth.claimPendingNight()
                }
            }
            .task {
                // A session left by a sign-up that stopped partway has no profile: sign out
                // and send the person back to the sign-up form to finish it.
                await auth.signOutIfSignUpUnfinished()
            }
        }
    }

    @ViewBuilder
    private var signedInOrOut: some View {
        if auth.isLoggedIn {
            // A reset link for another account switches accounts without a log out:
            // a new identity gives the new account its own RootView and AppModel.
            RootView(auth: auth)
                .id(auth.accountSwitches)
        } else {
            LoginView(auth: auth)
                .onAppear { PerfSignpost.endLaunch() }
        }
    }

    private func handleInvite(_ url: URL) {
        if let code = Invite.code(from: url) {
            auth.pendingInviteCode = code
        }
        // lore://invite/CODE?t=TOKEN: someone added this person to a night. Kept until it is
        // claimed after sign-up or log-in; claimed now if they're already signed in.
        if let token = Invite.claimToken(from: url) {
            PendingClaimStore().save(token)
            if auth.isLoggedIn { Task { await auth.claimPendingNight() } }
        }
    }
}

#if DEBUG
/// Debug builds only: screens for PR screenshots, opened with the launch arguments
/// `-LoreShotScreen <name>`. Never signs in and makes no network calls (no account, so the
/// friend list and error reporting don't run). Not in Release builds.
///
/// - `log-draft`: New night out with a night entered (which saves it as the draft).
/// - `log-discard`: the same, then the X is tapped, so "Discard this night?" shows.
/// - `log-reopen`: New night out opened empty, so it puts back the draft the last run saved.
/// - `log-empty`: no draft on the phone, New night out opened empty.
/// - `log-empty-close`: the app's real tabs (`RootView`, on the feed, with made-up nights), New
///   night out opened empty from there, then the X tapped: it closes with no dialog, back to the
///   feed.
/// - `log-keep-editing`: `log-discard`, then Keep editing: still on the filled form.
/// - `log-discard-close`: the real tabs again, New night out opened on a saved draft, then the X
///   and Discard: back to the feed.
/// - `log-discard-reopen`: `log-discard`, then Discard, then New night out opened again, empty.
/// - `tap-targets`: the text buttons raised to a 44pt tap area, each outlined with its size.
/// - `tap-targets-plain`: the same buttons without the outlines, as the app draws them.
/// - `who`: "Who was there?" empty: the search field, the people you go out with most as faces,
///   and From Contacts.
/// - `who-search`: "je" typed: On Lore (Jess, Jérémy, DJ Marco by handle), Your contacts (Jenna,
///   Alex Jensen) and Recent (Jessie, not on Lore).
/// - `who-add`: "Theo" typed, matching nobody: "+ Add “Theo”".
/// - `who-selected`: four people on the night as faces at the top: Jess and Sam (on Lore),
///   Priya (invited) and Theo (a name on its own).
/// - `who-contacts`: after picking from Contacts: one on Lore you don't follow (tagged, with
///   Follow) and one not on Lore (on the night by name, with their number).
/// - `who-invite-batch`: after saving: "Send the night to Priya, Dev and Theo", Priya's sent
///   (paper plane), Dev's next (a text) and Theo's after (a link to share: no number).
/// - `autodraft-…`: "the night writes itself" on a made-up night: the draft in the morning
///   debrief, the in-context photo ask, the plain fallback, and New night out filled in from the
///   draft (`AutoDraftShots.screens`).
/// - `login-failed`: Log in with an email and a password typed and "That email and password
///   don't match." under them.
/// - `signup-after-failed-login`: the same, then "Don't have an account? Sign up" tapped: the
///   sign-up form keeps the email, and its password field is empty.
/// - `streak-recap`, `streak-share`, `streak-year`, `streak-profile`: streaks show only on the
///   profile (`StreakShotScreen`).
///
/// simctl can't tap, so the X, Keep editing and Discard are triggered by DEBUG-only
/// notifications that run the same code the buttons run.
struct ScreenshotHarness: View {
    static let screen = UserDefaults.standard.string(forKey: "LoreShotScreen")
    /// New night out treats it as a tap on its X.
    static let tapCloseNotification = Notification.Name("LoreShotTapClose")
    /// New night out treats it as a tap on "Keep editing".
    static let tapKeepEditingNotification = Notification.Name("LoreShotTapKeepEditing")
    /// New night out treats it as a tap on "Discard" (only while the dialog is showing).
    static let tapDiscardNotification = Notification.Name("LoreShotTapDiscard")
    /// `RootView` treats it as a tap on "+".
    static let openNewNightNotification = Notification.Name("LoreShotOpenNewNight")
    /// `LoginView` treats it as a tap on "Don't have an account? Sign up" (or "… Log in").
    static let switchFormNotification = Notification.Name("LoreShotSwitchForm")

    /// The screens that show what New night out closes to: the real tabs.
    private static func showsRealTabs(_ screen: String) -> Bool {
        screen == "log-empty-close" || screen == "log-discard-close"
    }
    /// The feed's made-up nights on those screens; nil everywhere else (tests and normal runs).
    static var feedPosts: [FeedPost]? { screen.map(showsRealTabs) == true ? demoFeed : nil }

    let screen: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    /// New night out, while it's showing. It carries its own prefill, so the sheet can never open
    /// with a stale one.
    @State private var sheet: ShotSheet?
    @State private var didLog = false
    @State private var person = ""
    @State private var tagged: [SBFriend] = []

    private struct ShotSheet: Identifiable {
        let id = UUID()
        /// Opens on the made-up night (else empty).
        let prefilled: Bool
    }

    init(screen: String, auth: AuthModel) {
        self.screen = screen
        self.auth = auth
        if Self.showsRealTabs(screen), !auth.isLoggedIn { Self.usedBefore }
        if screen == "who-contacts" {
            let picked = applyingContactPicks(Self.demoContactPicks.map(\.outcome), person: "",
                                              tagged: [Self.demoSam])
            _person = State(initialValue: picked.person)
            _tagged = State(initialValue: picked.tagged)
        }
        if screen == "who-selected" {
            // Jess and Sam (on Lore); Priya (invited) and Theo (a name on its own).
            var people = WhoPeople(person: "", tagged: [Self.demoJess, Self.demoSam])
            for p in Self.demoSelectedPending { people.addPending(p.name) }
            _person = State(initialValue: people.person)
            _tagged = State(initialValue: people.tagged)
        }
    }

    private static let demoNightTitle = "Friday at Trick Dog"
    private static let demoJess = SBFriend(id: "0de00000-0000-4000-8000-0000000000b3", username: "jessr",
                                           displayName: "Jess Rivera", avatarUrl: nil)
    private static let demoJeremy = SBFriend(id: "0de00000-0000-4000-8000-0000000000b4", username: "jbot",
                                             displayName: "Jérémy Okafor", avatarUrl: nil)
    private static let demoMarco = SBFriend(id: "0de00000-0000-4000-8000-0000000000b5", username: "jeffdj",
                                            displayName: "DJ Marco", avatarUrl: nil)
    /// Who you follow on the made-up account (`who`, `who-search`, `who-add`).
    private static var demoFriends: [SBFriend] { [demoJess, demoSam, demoMarco, demoJordan] }
    /// The made-up account's past nights: Jérémy was tagged before but isn't followed; Priya,
    /// Dev and Jessie aren't on Lore.
    private static let demoPast: [WhoPastPerson] = [
        WhoPastPerson(name: "Jess Rivera", friend: demoJess, nights: 6, lastDate: "2026-12-05"),
        WhoPastPerson(name: "Sam", friend: demoSam, nights: 4, lastDate: "2026-11-28"),
        WhoPastPerson(name: "Priya Shah", friend: nil, nights: 3, lastDate: "2026-11-21"),
        WhoPastPerson(name: "Jérémy Okafor", friend: demoJeremy, nights: 2, lastDate: "2026-11-14"),
        WhoPastPerson(name: "Dev", friend: nil, nights: 2, lastDate: "2026-10-31"),
        WhoPastPerson(name: "Jessie", friend: nil, nights: 1, lastDate: "2026-10-10"),
    ]
    /// Made-up cards, as if Contacts were already on.
    private static let demoContacts: [WhoContact] = [
        WhoContact(id: "demo-c1", name: "Jenna Park", phone: "(555) 201-0011"),
        WhoContact(id: "demo-c2", name: "Alex Jensen", phone: "(555) 201-0012"),
        WhoContact(id: "demo-c3", name: "Jess Rivera", phone: "(555) 201-0013"),
        WhoContact(id: "demo-c4", name: "Bob Ortiz", phone: "(555) 201-0014"),
    ]
    /// `who-selected`: Priya was sent her invite; Theo is a name on its own.
    private static let demoSelectedPending: [PendingPerson] = [
        PendingPerson(name: "Priya Shah", phone: "+15552010001", invited: true),
        PendingPerson(name: "Theo"),
    ]
    private static let demoJordan = SBFriend(id: "0de00000-0000-4000-8000-0000000000b2", username: "jordanlee",
                                             displayName: "Jordan", avatarUrl: nil)
    /// `who-invite-batch`: three people who aren't on Lore: two with made-up numbers, and Theo
    /// with none (he gets a link to share).
    private static let demoPending: [PendingPerson] = [
        PendingPerson(name: "Priya Shah", phone: "+15552010001", invited: true),
        PendingPerson(name: "Dev", phone: "+15552010002"),
        PendingPerson(name: "Theo"),
    ]

    /// `who-invite-batch`: part-way through, with Priya (invited) done.
    private static var demoBatchQueue: BatchInviteQueue {
        var queue = BatchInviteQueue(names: demoPending.map(\.name))
        for person in demoPending where person.invited { queue.finish(.sent) }
        return queue
    }

    /// `who-contacts`: made-up people. Sam is followed and already on; Jordan is on Lore but not
    /// followed; Maya isn't on Lore.
    private static let demoSam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "sam.k",
                                          displayName: "Sam", avatarUrl: nil)
    private static let demoContactPicks: [ContactPickResult] = [
        ContactPickResult(contact: PickedContact(id: "demo-jordan", givenName: "Jordan",
                                                 fullName: "Jordan Lee", phones: ["555-0101"]),
                          outcome: .tag(SBFriend(id: "0de00000-0000-4000-8000-0000000000b2",
                                                 username: "jordanlee", displayName: "Jordan",
                                                 avatarUrl: nil), following: false)),
        ContactPickResult(contact: PickedContact(id: "demo-maya", givenName: "Maya",
                                                 fullName: "Maya Fields", phones: ["555-0102"]),
                          outcome: .invite(name: "Maya")),
    ]

    /// Someone who has used Lore before: no first-run intro, no notifications offer. A `static let`
    /// so it runs once, not on every redraw: writing a default can itself cause a redraw.
    private static let usedBefore: Void = {
        Onboarding.markDone()
        UserDefaults.standard.register(defaults: ["push.promptDismissed": true])
    }()

    private var startsEmpty: Bool { screen == "log-reopen" || screen.hasPrefix("log-empty") }
    private var isPresented: Binding<Bool> {
        Binding(get: { sheet != nil }, set: { if !$0 { sheet = nil } })
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch screen {
            case "tap-targets", "tap-targets-plain": ShotTapTargets()
            case "who", "who-search", "who-add":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: Self.demoNightTitle, past: Self.demoPast,
                                friends: Self.demoFriends, contacts: Self.demoContacts,
                                query: screen == "who-search" ? "je" : (screen == "who-add" ? "Theo" : ""))
                    .padding(18)
            case "who-selected":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: Self.demoNightTitle, past: Self.demoPast,
                                pendingPeople: Self.demoSelectedPending,
                                friends: Self.demoFriends, contacts: Self.demoContacts)
                    .padding(18)
            case "who-contacts":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: Self.demoNightTitle, past: Self.demoPast,
                                contactResults: Self.demoContactPicks,
                                pendingPeople: [PendingPerson(name: "Maya", phone: "555-0102")],
                                friends: Self.demoFriends)
                    .padding(18)
            case "who-invite-batch":
                // Priya's invite already went out (she shows the paper plane, as on `who-selected`);
                // Dev's text is next, then Theo's link.
                BatchInviteView(invitees: Self.demoPending, nightTitle: Self.demoNightTitle, onDone: {},
                                initialQueue: Self.demoBatchQueue)
                    .padding(18)
            case let name where name.hasPrefix("autodraft-"):
                AutoDraftShotScreen(name: name)
            case let name where name.hasPrefix("streak-"):
                StreakShotScreen(name: name, auth: auth)
            case "log-empty-close", "log-discard-close":
                // Signed out only: signed in, it would load that account's nights.
                if !auth.isLoggedIn { RootView(auth: auth) }
            case "login-failed", "signup-after-failed-login":
                LoginView(auth: auth, failedLogInEmail: "maya@example.com", password: "mistyped-pw",
                          error: "That email and password don't match.")
            default: EmptyView()
            }
        }
        .sheet(item: $sheet) { shown in
            AddFlowView(model: model, auth: auth, isPresented: isPresented, didLogNight: $didLog,
                        prefill: shown.prefilled ? Self.demoNight : nil)
        }
        .onAppear {
            if screen == "signup-after-failed-login" { post(Self.switchFormNotification, after: 1.0) }
            guard screen.hasPrefix("log-") else { return }
            // The real tabs don't show while signed in (see `body`), so nothing would open to
            // discard the made-up night: it would replace that account's own draft for good.
            if Self.showsRealTabs(screen), auth.isLoggedIn { return }
            // Empty-form and discard screens start with no draft on the phone.
            if screen != "log-reopen" { LogDraftStore.shared.clear() }
            if Self.showsRealTabs(screen) {
                // The filled one is the draft on the phone, which New night out puts back.
                if !startsEmpty { LogDraftStore.shared.save(Self.demoNight) }
                post(Self.openNewNightNotification, after: 0.5)
            } else {
                open(prefilled: !startsEmpty)
            }
            switch screen {
            case "log-discard":
                post(Self.tapCloseNotification, after: 1.5)
            case "log-empty-close":
                post(Self.tapCloseNotification, after: 2.5)
            case "log-keep-editing":
                post(Self.tapCloseNotification, after: 1.5)
                post(Self.tapKeepEditingNotification, after: 3.0)
            case "log-discard-close":
                post(Self.tapCloseNotification, after: 2.5)
                post(Self.tapDiscardNotification, after: 4.5)
            case "log-discard-reopen":
                post(Self.tapCloseNotification, after: 1.5)
                post(Self.tapDiscardNotification, after: 3.0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                    open(prefilled: false)
                }
            default: break
            }
        }
    }

    private func open(prefilled: Bool) {
        sheet = ShotSheet(prefilled: prefilled)
    }

    private func post(_ name: Notification.Name, after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            NotificationCenter.default.post(name: name, object: nil)
        }
    }

    /// Two made-up friends' nights from last night: made-up names and places, no photos.
    private static let demoFeed: [FeedPost] = [
        FeedPost(id: "0de00000-0000-4000-8000-000000000001", who: "maya", initials: "M",
                 when: "9h", dateLabel: "Dec 11", title: "Dumplings, then dancing", person: "Leo",
                 score: 9.2,
                 stops: [
                    FeedStop(name: "Dumpling House", category: .dinner, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 19 * 60),
                    FeedStop(name: "Corner Bar", category: .drinks, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 21 * 60),
                    FeedStop(name: "Disco Basement", category: .activity, subtype: nil, highlight: true,
                             repeatCount: 1, timeMinutes: 23 * 60),
                 ],
                 rankContext: "a standout night", comments: 2,
                 ownerId: "0de00000-0000-4000-8000-0000000000a1",
                 nightId: "0de00000-0000-4000-8000-000000000001", likes: 5, likedByMe: true),
        FeedPost(id: "0de00000-0000-4000-8000-000000000002", who: "priya", initials: "P",
                 when: "11h", dateLabel: "Dec 11", title: "Museum late, pizza later", person: "",
                 score: 7.6,
                 stops: [
                    FeedStop(name: "City Museum", category: .activity, subtype: nil, highlight: true,
                             repeatCount: 1, timeMinutes: 18 * 60),
                    FeedStop(name: "Slice Shop", category: .dinner, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 20 * 60 + 30),
                 ],
                 rankContext: "a great night", comments: 0,
                 ownerId: "0de00000-0000-4000-8000-0000000000a2",
                 nightId: "0de00000-0000-4000-8000-000000000002", likes: 3),
    ]

    /// A made-up night: no real people, and drawn placeholder photos.
    static let demoNight: FlowState = {
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
        flow.date = "2026-12-06"
        var tacos = StopDraft(tmpId: IDGen.next(), name: "Taco Spot", category: .dinner, area: "Chelsea",
                              price: 1, timeMinutes: 19 * 60 + 30)
        tacos.photos = [placeholderPhoto(.systemOrange, "fork.knife"), placeholderPhoto(.systemPink, "sparkles")]
        let walk = StopDraft(tmpId: IDGen.next(), name: "Long Walk", category: .activity, area: "Hudson River",
                             timeMinutes: 21 * 60)
        let bar = StopDraft(tmpId: IDGen.next(), name: "Wine Bar", category: .drinks, highlight: true,
                            area: "West Village", price: 2, timeMinutes: 22 * 60 + 30)
        flow.stops = [tacos, walk, bar]
        return flow
    }()

    private static func placeholderPhoto(_ color: UIColor, _ symbol: String) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let config = UIImage.SymbolConfiguration(pointSize: 220, weight: .semibold)
            if let glyph = UIImage(systemName: symbol, withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                glyph.draw(at: CGPoint(x: (size.width - glyph.size.width) / 2,
                                       y: (size.height - glyph.size.height) / 2))
            }
        }
    }
}

/// The four text buttons from the Dec 10 review (L5), as the screens use them, each outlined
/// just outside its tap area and labelled with its size.
private struct ShotTapTargets: View {
    /// The space between a tap area and its outline, so the line never runs through a letter (the
    /// text reaches both edges of its tap area).
    static let outlineGap: CGFloat = 4

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                // The headings and labels stay at the standard text size so that, at accessibility
                // sizes, every button (drawn at the device's text size) fits on one screen.
                Group {
                    Text("Tap targets").font(Theme.title).foregroundColor(Theme.text)
                    Text("Dashed outline: drawn \(Int(Self.outlineGap)) pt outside the tap area. Every tap area is at least 44 pt tall. Labels are at standard size; buttons are at the phone's text size.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .dynamicTypeSize(.large)
                ShotTapRow(label: "Profile · Get started card") { GetStartedHideButton {} }
                ShotTapRow(label: "Who was there?") { TextLinkButton(title: "Find a friend") {} }
                ShotTapRow(label: "Who was there? (many friends)") {
                    TextLinkButton(title: "Search everyone you follow") {}
                }
                ShotTapRow(label: "Feed · tagged night") {
                    TextLinkButton(title: "You were there. Rank it too →") {}
                }
                ShotTapRow(label: "Feed · tagged night, ranked") { TextLinkButton(title: "Compare your ranks →") {} }
                ShotTapRow(label: "Night recap") { TextLinkButton(title: "Compare with friends") {} }
            }
            .padding(18)
        }
    }
}

/// One control, outlined, under a label giving its measured tap area (not the outline's size).
private struct ShotTapRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: () -> Control
    @State private var size: CGSize = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("\(label) · \(Int(size.width.rounded())) x \(Int(size.height.rounded())) pt")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(.large)
            control()
                .overlay {
                    if ScreenshotHarness.screen != "tap-targets-plain" {
                        Rectangle().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .padding(-ShotTapTargets.outlineGap)
                    }
                }
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { size = geo.size }
                        .onChange(of: geo.size) { _, new in size = new }
                })
        }
    }
}

/// The `streak-…` screens: streaks show only on the profile. Signed out, with made-up nights (no
/// real people), so nothing loads from the network. Shows nothing while signed in, since it would
/// stand in for that account's own data.
///
/// - `streak-recap`: the weekly recap sheet, for a week that ends an 11-week run of nights.
/// - `streak-share`: the image Share makes from that recap, as it is shared.
/// - `streak-year`: Year in review for the same nights.
/// - `streak-profile`: Profile with the same nights: the streak tiles and an On a roll badge.
struct StreakShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @StateObject private var history = ProfileStatsModel()
    @State private var ready = false

    /// What `ProfileBadgesModel` shows on `streak-profile` (signed out it loads nothing); nil on
    /// every other run unless a screenshot render sets it.
    static var demoBadges: [BadgeProgress]? = ScreenshotHarness.screen == "streak-profile" ? demoBadgeList : nil
    static let demoBadgeList: [BadgeProgress] = [
        BadgeCatalog.progress(for: .regular, value: 12), BadgeCatalog.progress(for: .onARoll, value: 12),
        BadgeCatalog.progress(for: .explorer, value: 9), BadgeCatalog.progress(for: .crew, value: 4),
    ]

    var body: some View {
        // A ZStack, not a Group: a Group with nothing in it yet has nothing to run `.task` on.
        ZStack {
            Theme.background.ignoresSafeArea()
            if ready {
                switch name {
                case "streak-recap":
                    if let recap = model.lastWeekRecap() {
                        WeeklyRecapView(recap: recap, isPresented: .constant(true))
                    }
                case "streak-share":
                    if let recap = model.lastWeekRecap() { ShotShareImage(recap: recap) }
                case "streak-year":
                    YearInReviewView(model: model, history: history, isPresented: .constant(true))
                case "streak-profile":
                    NavigationStack {
                        ScrollView { ProfileView(model: model, auth: auth) }
                            .background(Theme.background.ignoresSafeArea())
                    }
                default:
                    EmptyView()
                }
            }
        }
        .task {
            guard !ready, !auth.isLoggedIn else { return }
            model.db = Self.demoDatabase()
            auth.currentUsername = "night.owl"
            // Signed out this returns at once with no nights, so Year in review stops waiting.
            await history.load()
            ready = true
        }
    }

    /// Twelve nights over eleven weeks in a row (a Saturday each week, and a Wednesday too in the
    /// last one), ending with last week, so the profile shows a live streak and the recap's week
    /// closes a long run.
    static func demoDatabase(now: Date = Date()) -> AppDatabase {
        var db = AppDatabase()
        for c in Category.allCases { db.catRanks[c] = [] }
        guard let week = lastFullWeek(before: currentNightDate(now: now, calendar: .current)) else { return db }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "yyyy-MM-dd"
        guard let sunday = f.date(from: week.end) else { return db }
        func daysBefore(_ n: Int) -> String { f.string(from: sunday.addingTimeInterval(-Double(n) * 86_400)) }

        let nights: [(title: String, person: String, daysBack: Int, stops: [(String, Category, String)])] = [
            ("Rooftop sunset & dumplings", "Sam", 1, [("Dumpling Den", .dinner, "Dumplings"), ("Skyline Roof", .drinks, "Rooftop bar")]),
            ("Quiz night", "Jordan", 4, [("The Owl & Anchor", .drinks, "Pub"), ("Late Slice", .dinner, "Pizza")]),
            ("Gallery late, then noodles", "Maya", 8, [("North Gallery", .activity, "Gallery"), ("Noodle Bar", .dinner, "Noodles")]),
            ("Karaoke birthday", "Leo", 15, [("Box Karaoke", .activity, "Karaoke"), ("Corner Bar", .drinks, "Bar")]),
            ("Jazz in the basement", "Sam", 22, [("Blue Cellar", .club, "Jazz club")]),
            ("Bowling & burgers", "Jordan", 29, [("Lucky Lanes", .activity, "Bowling"), ("Grill House", .dinner, "Burgers")]),
            ("Comedy club", "Maya", 36, [("Laugh Room", .activity, "Comedy")]),
            ("Night market", "Leo", 43, [("Harbor Night Market", .other, "Market")]),
            ("Curry & a movie", "Sam", 50, [("Spice Route", .dinner, "Curry"), ("Rex Cinema", .activity, "Cinema")]),
            ("Wine bar catch-up", "Jordan", 57, [("Cork & Crate", .drinks, "Wine bar")]),
            ("Coffee, then a long hike", "Maya", 64, [("Daybreak Cafe", .coffee, "Cafe"), ("Ridge Trail", .activity, "Outdoors")]),
            ("Dancing till late", "Leo", 71, [("Disco Basement", .club, "Club")]),
        ]
        // Best first: the order the nights are ranked in. The top six are "loved".
        let rankOrder = [0, 3, 2, 4, 1, 6, 5, 8, 7, 10, 9, 11]
        for (i, n) in nights.enumerated() {
            let id = "demo-n\(i)"
            let loved = rankOrder.firstIndex(of: i).map { $0 < 6 } ?? false
            db.evenings[id] = Evening(id: id, title: n.title, person: n.person, date: daysBefore(n.daysBack), stopIds: [])
            for (s, stop) in n.stops.enumerated() {
                let vid = "demo-v\(i)-\(s)"
                db.items[vid] = Venue(id: vid, name: stop.0, category: stop.1, eveningId: id,
                                      bucket: loved ? .loved : .fine, subtype: stop.2, area: "Downtown", price: 2)
                db.evenings[id]?.stopIds.append(vid)
                db.catRanks[stop.1, default: []].append(vid)
                if s == 0 { db.highlights.insert(vid) }
            }
            db.eveningBucket[id] = loved ? .loved : .fine
        }
        db.eveningRank = rankOrder.map { "demo-n\($0)" }
        return db
    }
}

/// The share image as Share makes it, fitted to the screen on a neutral backdrop.
struct ShotShareImage: View {
    let recap: WeeklyRecap
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: Theme.spaceSM) {
            Text("Shared image").font(Theme.caption).foregroundColor(Theme.textSecondary)
                .dynamicTypeSize(.large)
            if let image = WeeklyRecapView.shareImage(recap: recap, colorScheme: colorScheme, scale: displayScale) {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay(Rectangle().stroke(Theme.border, lineWidth: 1))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.gray.opacity(0.25).ignoresSafeArea())
    }
}
#endif
