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
                    handleLink(url)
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
                Text(OverlapUI.claimedNightMessage())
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

    /// Invite and night links.
    private func handleLink(_ url: URL) {
        auth.holdLink(url)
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
/// - `night`: the night a link opens, as its owner sees it (with Share link).
/// - `night-friend`: the same night, as someone tagged on it sees it.
/// - `night-gone`: a night link to a night that can't be shown.
/// - `night-held`: the login screen while it holds a night link.
/// - `who`: "Who was there?" empty: the search field, the people you go out with most as faces,
///   and From Contacts.
/// - `who-search`: "je" typed: On Lore (Jess, Jérémy, DJ Marco by handle), Your contacts (Jenna,
///   Alex Jensen) and Recent (Jessie, not on Lore).
/// - `who-add`: "Theo" typed, matching nobody: "+ Add “Theo”".
/// - `who-selected`: four people on the night as faces at the top: Jess and Sam (on Lore),
///   Nia (invited) and Theo (a name on its own).
/// - `who-contacts`: after picking from Contacts: one on Lore you don't follow (tagged, with
///   Follow) and one not on Lore (on the night by name, with their number).
/// - `who-invite-batch`: after saving: "Send the night to Nia, Dev and Theo", Nia's sent
///   (paper plane), Dev's next (a text) and Theo's after (a link to share: no number).
/// - `autodraft-…`: "the night writes itself" on a made-up night: the draft in the morning
///   debrief, the in-context photo ask, the plain fallback, and New night out filled in from the
///   draft (`AutoDraftShots.screens`).
/// - `overlap-…`: overlapping nights (behind `LaunchFlags.overlappingNights`, drawn as if on), on
///   fakes: see `OverlapShots.screens`.
/// - `login-failed`: Log in with an email and a password typed and "That email and password
///   don't match." under them.
/// - `signup-after-failed-login`: the same, then "Don't have an account? Sign up" tapped: the
///   sign-up form keeps the email, and its password field is empty.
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
            // Jess and Sam (on Lore); Nia (invited) and Theo (a name on its own).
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
    /// The made-up account's past nights: Jérémy was tagged before but isn't followed; Nia,
    /// Dev and Jessie aren't on Lore.
    private static let demoPast: [WhoPastPerson] = [
        WhoPastPerson(name: "Jess Rivera", friend: demoJess, nights: 6, lastDate: "2026-12-05"),
        WhoPastPerson(name: "Sam", friend: demoSam, nights: 4, lastDate: "2026-11-28"),
        WhoPastPerson(name: "Nia Brooks", friend: nil, nights: 3, lastDate: "2026-11-21"),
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
    /// `who-selected`: Nia was sent her invite; Theo is a name on its own.
    private static let demoSelectedPending: [PendingPerson] = [
        PendingPerson(name: "Nia Brooks", phone: "+15552010001", invited: true),
        PendingPerson(name: "Theo"),
    ]
    private static let demoJordan = SBFriend(id: "0de00000-0000-4000-8000-0000000000b2", username: "jordanlee",
                                             displayName: "Jordan", avatarUrl: nil)
    /// `who-invite-batch`: three people who aren't on Lore: two with made-up numbers, and Theo
    /// with none (he gets a link to share).
    private static let demoPending: [PendingPerson] = [
        PendingPerson(name: "Nia Brooks", phone: "+15552010001", invited: true),
        PendingPerson(name: "Dev", phone: "+15552010002"),
        PendingPerson(name: "Theo"),
    ]

    /// `who-invite-batch`: part-way through, with Nia (invited) done.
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
                // Nia's invite already went out (she shows the paper plane, as on `who-selected`);
                // Dev's text is next, then Theo's link.
                BatchInviteView(invitees: Self.demoPending, nightTitle: Self.demoNightTitle, onDone: {},
                                initialQueue: Self.demoBatchQueue)
                    .padding(18)
            case let name where name.hasPrefix("overlap-"):
                OverlapShotScreen(name: name)
            case "night":
                NightView(model: NightViewModel(nightId: Self.demoLinkedNight.id, state: .loaded(Self.demoLinkedNight)),
                          viewerId: Self.demoLinkedNight.ownerId)
            case "night-friend":
                NightView(model: NightViewModel(nightId: Self.demoLinkedNight.id, state: .loaded(Self.demoLinkedNight)),
                          viewerId: Self.demoSam.id)
            case "night-gone":
                NightView(model: NightViewModel(nightId: Self.demoLinkedNight.id, state: .notAvailable), viewerId: nil)
            case "night-held":
                LoginView(auth: auth).onAppear { auth.pendingNightId = Self.demoLinkedNight.id }
            case let name where name.hasPrefix("autodraft-"):
                AutoDraftShotScreen(name: name)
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
        FeedPost(id: "0de00000-0000-4000-8000-000000000002", who: "niabrooks", initials: "N",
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

    /// The night the `night` screens show: made-up people and places.
    private static let demoLinkedNight: LinkedNight = {
        func stop(_ i: Int, _ name: String, _ category: Category, _ area: String, _ minutes: Int,
                  highlight: Bool = false) -> SBStopRow {
            SBStopRow(id: nil, name: name, category: category.rawValue, subtype: nil, area: area,
                      highlight: highlight, sortOrder: i, timeMinutes: minutes, latitude: nil, longitude: nil)
        }
        func profile(_ id: String, _ name: String) -> SBProfile {
            SBProfile(id: id, username: "demo", phone: nil, displayName: name, bio: nil, avatarUrl: nil,
                      tasteTags: nil, inviteCode: nil)
        }
        let owner = "0de00000-0000-4000-8000-0000000000a1", leo = "0de00000-0000-4000-8000-0000000000a3"
        let night = SBNight(id: "0de00000-0000-4000-8000-000000000001", userId: owner,
                            title: "Dumplings, then dancing", person: "", date: "2026-12-11", score: nil,
                            createdAt: "", stops: [
                                stop(0, "Dumpling House", .dinner, "Lower East Side", 19 * 60),
                                stop(1, "Corner Bar", .drinks, "East Village", 21 * 60 + 30),
                                stop(2, "Disco Basement", .club, "Bushwick", 30, highlight: true),
                            ], users: nil, nightPhotos: nil, nightTags: nil, visibility: "public")
        return LinkedNight(night: night, taggedIds: [demoSam.id, leo],
                           profiles: [owner: profile(owner, "Maya Fields"), demoSam.id: profile(demoSam.id, "Sam"),
                                      leo: profile(leo, "Leo")])
    }()

    /// A made-up night: no real people, and drawn placeholder photos.
    static let demoNight: FlowState = {
        var flow = FlowState()
        flow.title = "Oysters, then a secret disco"
        flow.date = "2026-12-06"
        var oysters = StopDraft(tmpId: IDGen.next(), name: "Oyster Bar", category: .dinner, area: "Chelsea",
                                price: 2, timeMinutes: 19 * 60 + 30)
        oysters.photos = [placeholderPhoto(.systemOrange, "fork.knife"), placeholderPhoto(.systemPink, "sparkles")]
        let bar = StopDraft(tmpId: IDGen.next(), name: "Wine Bar", category: .drinks, area: "West Village",
                            price: 2, timeMinutes: 21 * 60 + 30)
        let disco = StopDraft(tmpId: IDGen.next(), name: "Secret Disco", category: .club, highlight: true,
                              area: "Lower East Side", timeMinutes: 23 * 60 + 30)
        flow.stops = [oysters, bar, disco]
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

/// Overlapping nights' screens for PR screenshots, on `FakeOverlapService` and `OverlapDemo`'s
/// made-up nights: no network, no account. Drawn with the feature on, whatever the flag says.
enum OverlapShots {
    static let screens = [
        "overlap-log", "overlap-log-split", "overlap-friend-night", "overlap-friend-night-added",
        "overlap-private-place", "overlap-shared-simple", "overlap-shared-diverging", "overlap-ranks",
        "overlap-two-groups", "overlap-two-groups-theirs", "overlap-moment", "overlap-card",
        "overlap-morning", "overlap-morning-added",
        // Ben's picks, Dec 13: one-tap Leave with Undo, and the Settings > Privacy switch.
        "overlap-leave", "overlap-left", "overlap-leave-failed",
        "overlap-settings", "overlap-settings-failed",
    ]

    static let sam = SBFriend(id: OverlapDemo.sam, username: "sam.k", displayName: "Sam", avatarUrl: nil)
    static let ben = SBFriend(id: OverlapDemo.ben, username: "ben", displayName: "Ben", avatarUrl: nil)
    static let maya = SBFriend(id: OverlapDemo.maya, username: "maya", displayName: "Maya", avatarUrl: nil)
    static let mom = SBFriend(id: OverlapDemo.mom, username: "mom", displayName: "Mom", avatarUrl: nil)
    static let dad = SBFriend(id: OverlapDemo.dad, username: "dad", displayName: "Dad", avatarUrl: nil)

    /// Bar Pisellino, Le Bain, Pacha.
    static let stops = [StopPeopleDraft(id: 0, name: "Bar Pisellino", timeMinutes: 22 * 60 + 40),
                        StopPeopleDraft(id: 1, name: "Le Bain", timeMinutes: 23 * 60 + 30),
                        StopPeopleDraft(id: 2, name: "Pacha", timeMinutes: 75)]

    /// Dad's 60th: Lucien, then Pacha and Joe's Pizza.
    static let twoGroupStops = [StopPeopleDraft(id: 0, name: "Lucien", timeMinutes: 19 * 60),
                                StopPeopleDraft(id: 1, name: "Pacha", timeMinutes: 23 * 60),
                                StopPeopleDraft(id: 2, name: "Joe's Pizza", timeMinutes: 2 * 60)]

    /// Mom and Dad at dinner; "New group from here" before Pacha with Sam and Ben.
    static var twoGroups: NightGroups {
        var groups = NightGroups()
        groups.split(at: 1, everyone: [mom, dad].map { WhoIcon(lore: $0).id })
        for f in [sam, ben] { groups.add(WhoIcon(lore: f).id, to: .second) }
        return groups
    }

    static func service() -> FakeOverlapService {
        FakeOverlapService(nights: [OverlapDemo.samsNight, OverlapDemo.kemisNight, OverlapDemo.twoGroups,
                                    OverlapDemo.diverging, OverlapDemo.together])
    }

    /// The confetti, mid-burst, so a still shows it.
    static let burst = 0.45
}

/// One overlapping-nights screen by name (`OverlapShots.screens`).
struct OverlapShotScreen: View {
    let name: String
    @State private var person = ""
    @State private var tagged = [OverlapShots.sam, OverlapShots.ben, OverlapShots.maya]
    @State private var taggedTwoGroups = [OverlapShots.mom, OverlapShots.dad, OverlapShots.sam, OverlapShots.ben]
    @StateObject private var morning = MorningSuggestionsModel(service: OverlapShots.service(),
                                                               preloaded: [OverlapDemo.suggestion],
                                                               seen: OverlapSeen(defaults: UserDefaults(suiteName: "overlap-shots") ?? .standard))

    private var me: String { OverlapDemo.me }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            content
        }
    }

    private func friendNight(_ night: OverlapNight, owner: String, viewer: String = OverlapDemo.me,
                             added: Bool = false) -> some View {
        let model = AddToMyNightModel(sourceNightId: night.nightId, ownerName: owner,
                                      service: OverlapShots.service(), meId: { viewer },
                                      preloaded: night.display(for: viewer))
        model.undoWindow = 60_000_000_000
        return AddToMyNightView(model: model, frozenBurst: OverlapShots.burst)
            .task { if added { await model.addAll() } }
    }

    @ViewBuilder private var content: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "overlap-log":
            WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "Pisellino, then Pacha", friends: tagged,
                            stops: OverlapShots.stops, overlapOn: true)
                .padding(18)
        case "overlap-log-split":
            WhoWasThereView(person: $person, tagged: $taggedTwoGroups, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "Dad's 60th, then Pacha", friends: taggedTwoGroups,
                            stops: OverlapShots.twoGroupStops, overlapOn: true, groups: OverlapShots.twoGroups)
                .padding(18)
        case "overlap-friend-night":
            friendNight(OverlapDemo.samsNight, owner: "Sam")
        case "overlap-friend-night-added":
            friendNight(OverlapDemo.samsNight, owner: "Sam", added: true)
        case "overlap-private-place":
            friendNight(OverlapDemo.kemisNight, owner: "Kemi")
        case "overlap-shared-simple":
            page(OverlapDemo.together.display(for: me))
        case "overlap-shared-diverging":
            page(OverlapDemo.diverging.display(for: me))
        case "overlap-ranks":
            SharedRanksSheet(display: OverlapDemo.diverging.display(for: me))
        case "overlap-two-groups":
            page(OverlapDemo.twoGroups.display(for: me),
                 note: "Mom and Dad see dinner. Sam and Ben see Pacha and Joe's Pizza. Neither group sees the other's people or places.")
        case "overlap-two-groups-theirs":
            friendNight(OverlapDemo.twoGroups, owner: "Riley", viewer: OverlapDemo.sam)
        case "overlap-moment":
            VStack {
                Spacer()
                if let moment = OverlapDemo.diverging.display(for: me).moment {
                    OverlapMomentToast(moment: moment, frozenBurst: OverlapShots.burst, onDone: {})
                        .padding(.horizontal, 18)
                        .padding(.bottom, 84)
                }
            }
        case "overlap-card":
            GroupShareCard(display: OverlapDemo.diverging.display(for: me))
        case "overlap-morning", "overlap-morning-added":
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    Text("Good morning, Riley").font(Theme.display).foregroundColor(Theme.text)
                    Text("Here's last night.").font(Theme.body).foregroundColor(Theme.textSecondary)
                    MorningSuggestionList(model: morning, meName: "riley", frozenBurst: OverlapShots.burst)
                }
                .padding(24)
            }
            .task {
                guard name.contains("added") else { return }
                morning.undoWindow = 60_000_000_000
                await morning.accept(OverlapDemo.suggestion)
            }
        case "overlap-leave", "overlap-left", "overlap-leave-failed":
            OverlapLeaveShot(name: name.replacingOccurrences(of: "-dark", with: ""))
        case "overlap-settings", "overlap-settings-failed":
            OverlapSettingsShot(failed: name.contains("failed"))
        default:
            EmptyView()
        }
    }

    /// Your night page's new part: the verdict, the faces, then the route.
    private func page(_ display: SharedNightDisplay, note: String? = nil) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(formatDateLabel(display.date).uppercased())
                        .font(.system(size: 11.5, weight: .bold)).tracking(1.4).foregroundColor(Theme.accent)
                    Text(display.title).font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundColor(Theme.text).fixedSize(horizontal: false, vertical: true)
                }
                SharedNightSection(display: display)
                SharedRouteList(display: display)
                if let note {
                    Label(note, systemImage: "lock")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Theme.spaceLG)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
                }
            }
            .padding(18)
        }
    }
}

/// `overlap-leave`, `overlap-left`, `overlap-leave-failed`: your night page for WV Holiday Bar Crawl
/// (linked with Sam's and Maya's), with Leave; just after Leave, with Undo; and after a Leave that
/// didn't reach the server (the shared night is back, with the quiet line). The real night page,
/// on `FakeOverlapService`.
private struct OverlapLeaveShot: View {
    let name: String
    @StateObject private var model = AppModel()
    @StateObject private var shared: SharedNightModel
    @State private var presented = true

    init(name: String) {
        self.name = name
        let service = OverlapShots.service()
        service.failLeaves = name == "overlap-leave-failed"
        let preview = SharedNightModel(service: service,
                                       preloaded: OverlapDemo.barCrawl.display(for: OverlapDemo.me))
        _shared = StateObject(wrappedValue: preview)
    }

    var body: some View {
        NightRecapView(eveningId: OverlapDemo.barCrawl.nightId, model: model, isPresented: $presented,
                       sharedPreview: shared)
            .onAppear { model.db = Self.library }
            .task {
                switch name {
                case "overlap-left":
                    shared.undoWindow = 600_000_000_000
                    await shared.leave(nightId: OverlapDemo.barCrawl.nightId)
                case "overlap-leave-failed":
                    shared.undoWindow = 0
                    shared.retryDelays = []
                    await shared.leave(nightId: OverlapDemo.barCrawl.nightId)
                default:
                    break
                }
            }
    }

    /// Your copy of the night: the three bars you logged.
    static var library: AppDatabase {
        let night = OverlapDemo.barCrawl
        var d = emptyDatabase()
        var ids: [String] = []
        for stop in night.stops where stop.peopleIds.contains(OverlapDemo.me) {
            let id = "wv-" + stop.id
            ids.append(id)
            d.items[id] = Venue(id: id, name: stop.name, category: stop.category, eveningId: night.nightId,
                                bucket: .loved, area: "Morgantown", timeMinutes: stop.timeMinutes)
        }
        d.evenings[night.nightId] = Evening(id: night.nightId, title: night.title, person: "Sam and Maya",
                                            date: night.date, stopIds: ids)
        d.eveningRank = [night.nightId]
        d.eveningBucket[night.nightId] = .loved
        return d
    }
}

/// `overlap-settings`, `overlap-settings-failed`: Settings > Privacy with "Link my nights with
/// friends automatically" (on, the default), and after turning it off failed to save (back on, with
/// the quiet line). The real section, on a made-up server.
private struct OverlapSettingsShot: View {
    let failed: Bool
    @StateObject private var autoLink: AutoLinkNightsModel

    init(failed: Bool) {
        self.failed = failed
        let defaults = UserDefaults(suiteName: "overlap-shots-settings") ?? .standard
        defaults.removeObject(forKey: autoLinkNightsStorageKey)
        _autoLink = StateObject(wrappedValue: AutoLinkNightsModel(
            defaults: defaults, fetch: { true },
            write: { _ in throw OverlapServiceError.failed("offline") }))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: .constant(false)) { SettingsRowLabel(title: "Private account", icon: "lock") }
                        .tint(Theme.accent)
                } header: {
                    Text("Privacy").foregroundColor(Theme.textSecondary)
                } footer: {
                    Text("Anyone on Lore can follow you and see your nights.")
                        .font(.footnote).foregroundColor(Theme.textSecondary)
                }
                .listRowBackground(Theme.surface)
                AutoLinkNightsSection(model: autoLink)
                Section {
                    SettingsRowLabel(title: "Blocked people", icon: "hand.raised")
                }
                .listRowBackground(Theme.surface)
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            await autoLink.load()
            if failed { await autoLink.set(false) }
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
#endif
