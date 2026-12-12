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
            .task {
                // Signed in at launch. Sign-in, sign-up and a new password call the same thing
                // themselves (AuthModel), so someone who signs in later is asked too.
                if auth.isLoggedIn {
                    location.sessionDidStart()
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
/// - `who`: "Who was there?" with "Find a friend".
/// - `find-friends`: Find friends with made-up people suggested, so it never asks for contacts.
/// - `profile-bars`: Profile on made-up nights, scrolled to the score and category bars.
/// - `edit-night`: Edit night on a made-up night, with the Ranking card.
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

    /// The screens that show what New night out closes to: the real tabs.
    private static func showsRealTabs(_ screen: String) -> Bool {
        screen == "log-empty-close" || screen == "log-discard-close"
    }
    /// The feed's made-up nights on those screens; nil everywhere else (tests and normal runs).
    static var feedPosts: [FeedPost]? { screen.map(showsRealTabs) == true ? demoFeed : nil }
    /// The made-up people on `find-friends`; nil everywhere else (tests and normal runs).
    static var suggestedPeople: [SBProfile]? { screen == "find-friends" ? demoPeople : nil }

    let screen: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @Environment(\.dynamicTypeSize) private var typeSize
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
        if screen == "profile-bars" || screen == "edit-night" {
            let nights = AppModel()
            nights.db = Self.demoNights
            _model = StateObject(wrappedValue: nights)
        }
    }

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
            case "who":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _ in }, onSkip: {})
                    .padding(18)
            case "log-empty-close", "log-discard-close":
                // Signed out only: signed in, it would load that account's nights.
                if !auth.isLoggedIn { RootView(auth: auth) }
            // Signed out only, so none of these can load or change a real account.
            case "find-friends":
                if !auth.isLoggedIn {
                    NavigationStack {
                        FindFriendsView()
                            .navigationTitle("Find Friends")
                            .navigationBarTitleDisplayMode(.inline)
                    }
                }
            case "profile-bars":
                if !auth.isLoggedIn {
                    ScrollView {
                        ProfileView(model: model, auth: auth)
                            // Less of the space left for the tab bar at XL, so both sets of bars
                            // and their headings fit in one shot.
                            .padding(.bottom, typeSize.isAccessibilitySize ? -72 : 0)
                    }
                        .defaultScrollAnchor(.bottom)
                        // Keeps the scrolled content out from under the status bar.
                        .clipped()
                        .padding(.top, 1)
                }
            case "edit-night":
                if !auth.isLoggedIn {
                    EditNightView(eveningId: "demo-1", model: model, isPresented: .constant(true))
                }
            default: EmptyView()
            }
        }
        .sheet(item: $sheet) { shown in
            AddFlowView(model: model, auth: auth, isPresented: isPresented, didLogNight: $didLog,
                        prefill: shown.prefilled ? Self.demoNight : nil)
        }
        .onAppear {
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

    /// Made-up people, most with long names.
    private static let demoPeople: [SBProfile] = [
        demoPerson("0de00000-0000-4000-8000-0000000000b1", "alexandra_montgomery", "Alexandra Montgomery-Whitfield"),
        demoPerson("0de00000-0000-4000-8000-0000000000b2", "christopher.vandermeer", "Christopher Vandermeer"),
        demoPerson("0de00000-0000-4000-8000-0000000000b3", "maya", "Maya"),
        demoPerson("0de00000-0000-4000-8000-0000000000b4", "sam_o", "Samantha Okonkwo"),
    ]

    private static func demoPerson(_ id: String, _ username: String, _ name: String) -> SBProfile {
        SBProfile(id: id, username: username, phone: nil, displayName: name, bio: nil,
                  avatarUrl: nil, tasteTags: nil, inviteCode: nil)
    }

    /// A dozen made-up ranked nights covering every score band and category. The ids aren't
    /// server ids, so nothing is fetched for them.
    private static let demoNights: AppDatabase = {
        var db = emptyDatabase()
        let places: [(name: String, category: Category)] = [
            ("Taco Spot", .dinner), ("Wine Bar", .drinks), ("City Museum", .activity),
            ("Corner Cafe", .coffee), ("Disco Basement", .club), ("Night Market", .other),
        ]
        for n in 1...12 {
            let id = "demo-\(n)"
            let bucket: Bucket = n <= 7 ? .loved : (n <= 10 ? .fine : .meh)
            var stops: [String] = []
            // Later nights visit fewer kinds of place, so every bar has its own length.
            for (i, place) in places.enumerated() where n <= 12 - 2 * i {
                let sid = "\(id)-\(i)"
                db.items[sid] = Venue(id: sid, name: place.name, category: place.category, eveningId: id,
                                      bucket: bucket, timeMinutes: 18 * 60 + i * 60)
                db.catRanks[place.category, default: []].append(sid)
                stops.append(sid)
            }
            db.evenings[id] = Evening(id: id, title: n == 1 ? "Tacos and a long walk" : "Night \(n)",
                                      person: n == 1 ? "Leo" : "", date: "2026-11-\(n + 10)", stopIds: stops)
            db.eveningRank.append(id)
            db.eveningBucket[id] = bucket
        }
        return db
    }()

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
#endif
