#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: the Profile v2 shelf for PR screenshots (`-LoreShotScreen <name>`), drawn as
// if `LaunchFlags.profileV2` were on, on Riley's and Sam's made-up nights (`ProfileShots`). No
// network calls, nothing saves. The shelf is on the Nights tab (Dec 19), so these open there.
//
// - `shelf-own`: your profile: "Top night" (WV Holiday Bar Crawl, #1 all time · Dec 2026) and
//   Lately in one row (5A), with the ••• on the #1.
// - `shelf-own-hidden`: the same after "Hide from my profile": Lately only, and your own quiet
//   line "Your #1 night is hidden · Show it".
// - `shelf-own-card`: one night logged: the #1 alone as the small dated card (4A).
// - `shelf-friend`: Sam's profile: "You and Sam", his #1 (Ade's 30th on the
//   roof) and Lately, with "With you" on the nights you were at (4E + 5A). No menu.
// - `shelf-own-dark`, `shelf-friend-dark`: the same in Dark mode.

enum ProfileShelfShots {
    static let screens = ["shelf-own", "shelf-own-dark", "shelf-own-hidden", "shelf-own-card",
                          "shelf-friend", "shelf-friend-dark"]

    /// Sam's #1 (his best-scored night in `ProfileShots.samFixture`).
    static var samTopNight: ShelfTopNight {
        ShelfTopNight(id: "0de00000-0000-4000-8000-00000000d001", title: "Ade's 30th on the roof",
                      day: "2026-11-14", stops: 3, area: "Williamsburg")
    }

    /// Riley with only the WV Holiday Bar Crawl, for the card on its own.
    static var oneNightDatabase: AppDatabase {
        var db = ProfileShots.rileyDatabase
        let keep = "n1"
        let keepStops = Set(db.evenings[keep]?.stopIds ?? [])
        db.evenings = db.evenings.filter { $0.key == keep }
        db.eveningRank = [keep]
        db.items = db.items.filter { keepStops.contains($0.key) }
        return db
    }
}

/// One shelf screenshot screen. `ScreenshotHarness` opens it for `ProfileShelfShots.screens`.
struct ProfileShelfShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if name.hasPrefix("shelf-friend") {
                NavigationStack {
                    FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                                      fixture: ProfileShots.samFixture,
                                      v2Fixture: ProfileV2Shots.friendFixtureOpening(.nights))
                        .environment(\.nightScoresVisible, model.nightScoresVisible)
                }
            } else {
                VStack(spacing: 0) {
                    HeaderView(tab: .profile, followRequests: 0)
                    ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                                headerSheet: $headerSheet, fixture: ProfileV2Shots.ownFixture(tab: .nights))
                    TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
                }
            }
        }
        .onAppear {
            let db = name == "shelf-own-card" ? ProfileShelfShots.oneNightDatabase : ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            TopNightVisibilityStore.shared.setForScreenshots(name != "shelf-own-hidden")
        }
    }
}
#endif
