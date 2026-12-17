#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: Profile v2's screens for PR screenshots (`-LoreShotScreen <name>`), drawn
// as if `LaunchFlags.profileV2` were on. Riley's made-up nights from `ProfileShots` (WV Holiday
// Bar Crawl, Dante, Bar Pisellino, ...), a made-up circle, and no network calls.
//
// - `profile-v2-people`: your profile on People: the circle web, "+2 private", the list.
// - `profile-v2-nights`: the Nights tab: December's calendar, then every night newest first.
// - `profile-v2-gallery`: the Gallery tab.
// - `profile-v2-friend`: Sam's profile opened from your circle: "Riley › Sam", "You and Sam ·
//   3 weekends in a row", and Sam's circle with you in it.

enum ProfileV2Shots {
    static let screens = ["profile-v2-people", "profile-v2-nights", "profile-v2-gallery", "profile-v2-friend"]

    private static func id(_ n: Int) -> String { String(format: "0de00000-0000-4000-8000-0000000000e%d", n) }

    private static func member(_ id: String, _ username: String, _ name: String, nights: Int, weight: Int,
                               last: String, mutual: Bool = false) -> CircleMember {
        CircleMember(userId: id, username: username, displayName: name, nightsTogether: nights, weight: weight,
                     lastNightAt: last, isMutual: mutual)
    }

    /// Riley's circle. Nobody is mutual on your own circle (the server never marks it there).
    static var rileyCircle: CirclePayload {
        let jess = id(1), nia = id(2), theo = id(3), kemi = id(4), dev = id(5)
        return CirclePayload(
            userId: ProfileShots.rileyId,
            members: [
                member(ProfileShots.samId, "samokafor", "Sam Okafor", nights: 9, weight: 14, last: "2026-12-06"),
                member(jess, "jessmoreau", "Jess Moreau", nights: 6, weight: 9, last: "2026-11-21"),
                member(nia, "niabrooks", "Nia Brooks", nights: 5, weight: 7, last: "2026-12-10"),
                member(theo, "theolam", "Theo Lam", nights: 4, weight: 5, last: "2026-11-21"),
                member(kemi, "kemi.a", "Kemi Adeyemi", nights: 3, weight: 4, last: "2026-09-25"),
                member(dev, "devshah", "Dev Shah", nights: 2, weight: 2, last: "2026-08-14"),
            ],
            edges: [CircleEdge(a: ProfileShots.samId, b: jess, nightsTogether: 3),
                    CircleEdge(a: ProfileShots.samId, b: kemi, nightsTogether: 2),
                    CircleEdge(a: nia, b: theo, nightsTogether: 2)],
            privateCount: 2)
    }

    /// Sam's circle, with you (Riley) in it.
    static var samCircle: CirclePayload {
        let kemi = id(4), ade = id(6), jess = id(1)
        return CirclePayload(
            userId: ProfileShots.samId,
            members: [
                member(ProfileShots.rileyId, "rileypark", "Riley Park", nights: 9, weight: 14, last: "2026-12-06"),
                member(kemi, "kemi.a", "Kemi Adeyemi", nights: 7, weight: 11, last: "2026-12-05", mutual: true),
                member(ade, "adebello", "Ade Bello", nights: 5, weight: 6, last: "2026-11-14"),
                member(jess, "jessmoreau", "Jess Moreau", nights: 3, weight: 4, last: "2026-11-21", mutual: true),
            ],
            edges: [CircleEdge(a: kemi, b: ade, nightsTogether: 4)],
            privateCount: 1)
    }

    static func ownFixture(tab: ProfileV2Tab) -> ProfileFixture {
        var riley = ProfileShots.rileyFixture
        riley.v2 = ProfileV2Fixture(circle: rileyCircle, myId: ProfileShots.rileyId, initialTab: tab)
        return riley
    }

    static var friendFixture: ProfileV2Fixture {
        ProfileV2Fixture(circle: samCircle, myId: ProfileShots.rileyId,
                         togetherLine: ProfileV2Copy.youAnd(name: "Sam", weekendStreak: 3, nightsTogether: 9),
                         initialTab: .people)
    }
}

/// One Profile v2 screenshot screen. `ScreenshotHarness` opens it for any `profile-v2-` name.
struct ProfileV2ShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil
    @State private var showFriend = false

    private var ownTab: ProfileV2Tab {
        switch name {
        case "profile-v2-nights": return .nights
        case "profile-v2-gallery": return .gallery
        default: return .people
        }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: 0)
                ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                            headerSheet: $headerSheet, fixture: ProfileV2Shots.ownFixture(tab: ownTab))
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
        }
        .sheet(isPresented: $showFriend) {
            NavigationStack {
                FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                                  fixture: ProfileShots.samFixture, crumbDepth: 1,
                                  v2Fixture: ProfileV2Shots.friendFixture)
                    .environment(\.nightScoresVisible, model.nightScoresVisible)
                    .environment(\.profileTrail, ProfileTrail(names: ["Riley", "Sam"], jump: { _ in }))
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFriend = false }.foregroundColor(Theme.accent)
                        }
                    }
            }
        }
        .onAppear {
            let db = ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            if name == "profile-v2-friend" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showFriend = true }
            }
        }
    }
}
#endif
