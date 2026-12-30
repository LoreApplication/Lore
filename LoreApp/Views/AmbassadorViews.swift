import SwiftUI
import LoreCore

// Lore's ambassadors (LoreCore Ambassador.swift; docs/ambassadors.md): the seal on their profile, and
// the one screen that tells them. Nowhere else: not the feed, lists or comments.
//
// - `AmbassadorSeal`: the Hall of Fame's drawing with a pastel ring and AMBASSADOR (`SealStyle`).
// - `AmbassadorStore`: whether the signed-in account has it, and whether they've been told.
// - `AmbassadorWelcomeView`: "You're a Lore ambassador.", once per account.

// MARK: - The seal

/// For a person, never a night: the pastel ring, and none of the Hall of Fame's gold ring or halo. It
/// holds still.
struct AmbassadorSeal: View {
    var size: CGFloat = CGFloat(Ambassador.onPhoto)

    var body: some View {
        let detail = Ambassador.detail(size: Double(size))
        Canvas { ctx, box in
            ctx.scaleBy(x: box.width / 100, y: box.height / 100)
            SealArt.draw(.ambassador, in: ctx, detail: detail)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The small seal on a profile photo's bottom corner. The line beside it is what VoiceOver reads.
    func ambassadorSeal(_ on: Bool) -> some View {
        overlay(alignment: .bottomTrailing) {
            if on {
                AmbassadorSeal()
                    .offset(x: CGFloat(Ambassador.overhangX), y: CGFloat(Ambassador.overhangY))
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - The signed-in account

/// The server's answer for the signed-in account. The last one is kept on the phone, so the seal is
/// there without a connection; the welcome only ever comes from a fresh answer.
@MainActor
final class AmbassadorStore: ObservableObject {
    static let shared = AmbassadorStore()

    @Published private(set) var isAmbassador = false
    /// The welcome is asked for, and actually on screen. It counts as shown only once it's on screen.
    @Published var open = false
    @Published private(set) var onScreen = false

    /// Whose answer this is.
    private var owner: String?
    private var due = false
    /// It's waiting for a moment with nothing else up.
    private var waiting = false
    private let defaults: UserDefaults

    // Tests replace these.
    var currentUser: () -> String? = { SupabaseAPI.shared.isLoggedIn ? SupabaseAPI.shared.userId : nil }
    var fetch: (String) async throws -> SBAmbassador? = { try await SupabaseAPI.shared.fetchAmbassador($0) }
    var tell: () async throws -> Void = { try await SupabaseAPI.shared.ambassadorWelcomed() }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static func shownKey(_ id: String) -> String { "ambassador.welcomed.\(id.lowercased())" }

    private func isStill(_ id: String?) -> Bool { id != nil && currentUser()?.lowercased() == id?.lowercased() }

    /// The seal shows on the signed-in account's profile.
    var isMine: Bool { isAmbassador && isStill(owner) }
    /// Something of its is up or about to be.
    var isPresenting: Bool { open || onScreen }
    var isWelcomeDue: Bool { due && isStill(owner) }

    /// Asks the server. No answer keeps what was known.
    func refresh() async {
        guard let me = currentUser() else { return }
        if owner?.lowercased() != me.lowercased() {
            owner = me
            due = false
            isAmbassador = OfflineCopies.load(Bool.self, .ambassador) ?? false
        }
        guard let answer = try? await fetch(me), isStill(me) else { return }
        if isAmbassador != answer.ambassador { isAmbassador = answer.ambassador }
        OfflineCopies.save(answer.ambassador, .ambassador, owner: me)
        let shownHere = defaults.bool(forKey: Self.shownKey(me))
        due = Ambassador.showsWelcome(due: answer.welcomeDue, shownHere: shownHere)
        if Ambassador.owesServer(due: answer.welcomeDue, shownHere: shownHere) { try? await tell() }
    }

    /// Puts the welcome up at the first moment with nothing else on screen (`isCalm`), a second after
    /// whatever was there. If SwiftUI couldn't present it, it goes on waiting.
    func present(pause: UInt64 = 1_000_000_000, isCalm: @MainActor () -> Bool) async {
        guard !waiting else { return }
        waiting = true
        defer { waiting = false }
        while isWelcomeDue, !isPresenting, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: pause)
            guard !Task.isCancelled, isWelcomeDue, isCalm() else { continue }
            open = true
            try? await Task.sleep(nanoseconds: pause)
            if !onScreen { open = false }
        }
    }

    /// It's on screen: that was the once. Kept here first, so it stays once if the server can't be told
    /// now; it's told the next time Lore asks.
    func appeared() {
        onScreen = true
        guard let owner else { return }
        due = false
        defaults.set(true, forKey: Self.shownKey(owner))
        Task { try? await tell() }
    }

    func closed() {
        open = false
        onScreen = false
    }
}

/// Asks when Lore opens, comes forward or gets its connection back, and shows the welcome.
struct AmbassadorWelcomeHost: ViewModifier {
    /// Nothing else is up or on its way. Asked at the time, never kept.
    let isCalm: @MainActor () -> Bool
    let onProfile: () -> Void
    @ObservedObject private var store = AmbassadorStore.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task { await check() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await check() } } }
            .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in Task { await check() } }
            .fullScreenCover(isPresented: $store.open, onDismiss: { store.closed() }) {
                AmbassadorWelcomeView {
                    onProfile()
                    store.open = false
                }
                .onAppear { store.appeared() }
            }
    }

    @MainActor private func check() async {
        await store.refresh()
        await store.present(isCalm: isCalm)
    }
}

// MARK: - The welcome

/// One full screen, the same in light and dark: the night sky, the whole seal, two lines and one button.
struct AmbassadorWelcomeView: View {
    let onProfile: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var arrived = false

    private var still: Bool { reduceMotion || MotionEnv.still }
    private var shown: Bool { arrived || still }

    var body: some View {
        // Everything on one page where it fits; at big text or on a small phone it scrolls.
        ViewThatFits(in: .vertical) {
            VStack(spacing: 0) {
                Spacer(minLength: 16).frame(maxHeight: 91)
                words
                Spacer(minLength: 24)
                button
            }
            ScrollView {
                VStack(spacing: 32) {
                    words
                    button
                }
                .padding(.top, 24)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { AmbassadorSky().ignoresSafeArea() }
        .environment(\.colorScheme, .dark)
        // Its dark text would be lost on the sky in light mode.
        .statusBarHidden()
        .onAppear {
            guard !still else { return }
            withAnimation(.easeOut(duration: 0.9)) { arrived = true }
        }
    }

    private var words: some View {
        VStack(spacing: 0) {
            AmbassadorSeal(size: CGFloat(Ambassador.onWelcome))
                .scaleEffect(shown ? 1 : 0.94)
            Text(Ambassador.welcomeTitle)
                .font(Facelift.Fonts.serif(36, relativeTo: .largeTitle))
                .foregroundColor(Color(hex: "F3EEE6"))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 44)
            Text(Ambassador.welcomeText)
                .font(Facelift.Fonts.body)
                .foregroundColor(Color(hex: "CFC6CF"))
                .lineSpacing(4)
                .frame(maxWidth: 290)
                .padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .opacity(shown ? 1 : 0)
    }

    private var button: some View {
        PrimaryButton(title: Ambassador.welcomeButton, action: onProfile)
    }
}

/// The welcome's sky, as drawn: a dusk that lifts toward the bottom, and still stars.
private struct AmbassadorSky: View {
    var body: some View {
        LinearGradient(stops: [.init(color: Color(hex: "110E17"), location: 0),
                               .init(color: Color(hex: "1A1420"), location: 0.55),
                               .init(color: Color(hex: "2C2030"), location: 1)],
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                Canvas { ctx, size in
                    let scale = size.width / 390
                    for star in Ambassador.stars {
                        let r = CGFloat(star.r)
                        let dot = CGRect(x: CGFloat(star.x) * scale - r, y: CGFloat(star.y) * scale - r, width: 2 * r, height: 2 * r)
                        ctx.fill(Path(ellipseIn: dot), with: .color(Color(hex: "F3EEE6").opacity(star.o)))
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

#if DEBUG
// MARK: - Screenshots

/// `-LoreShotScreen ambassador-…`: the welcome, the seal on your own profile, a friend's and a private
/// account's you don't follow, and the seal at each size beside the Hall of Fame's.
struct AmbassadorShotScreen: View {
    static let screens = ["ambassador-welcome", "ambassador-welcome-dark", "ambassador-own", "ambassador-own-dark",
                          "ambassador-friend", "ambassador-friend-dark", "ambassador-private", "ambassador-private-dark",
                          "ambassador-seals", "ambassador-seals-dark"]

    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest?
    @State private var headerSheet: ProfileHeaderSheet?

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            content
        }
        .onAppear {
            let db = ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
        }
    }

    @ViewBuilder private var content: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "ambassador-welcome":
            AmbassadorWelcomeView {}
        case "ambassador-own":
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: 0)
                ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                            headerSheet: $headerSheet, fixture: own)
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
        case "ambassador-friend":
            friend(FriendRef(id: ProfileShots.samId, username: "samokafor"), ProfileShots.samFixture,
                   ProfileV2Shots.friendFixtureOpening(.nights))
        case "ambassador-private":
            friend(FriendRef(id: ProfileShots.jordanFixture.profile.id, username: ProfileShots.jordanFixture.profile.username),
                   ProfileShots.jordanFixture, ProfileV2Shots.legacyFriendFixture("profile-friend-private"))
        default:
            VStack(spacing: Theme.spaceXL) {
                ForEach([22, 44, 62, 112], id: \.self) { size in
                    HStack(spacing: Theme.spaceXL) {
                        AmbassadorSeal(size: CGFloat(size))
                        HallOfFameOrb(size: CGFloat(size), breathes: false)
                    }
                }
            }
        }
    }

    private var own: ProfileFixture {
        var fixture = ProfileV2Shots.ownFixture(tab: .nights)
        fixture.v2?.ambassador = true
        return fixture
    }

    private func friend(_ ref: FriendRef, _ fixture: FriendProfileFixture, _ v2: ProfileV2Fixture) -> some View {
        var v2 = v2
        v2.ambassador = true
        return NavigationStack {
            FriendProfileView(ref: ref, fixture: fixture, v2Fixture: v2)
                .environment(\.nightScoresVisible, true)
        }
    }
}
#endif
