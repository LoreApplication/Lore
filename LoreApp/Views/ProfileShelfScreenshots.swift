#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: Profile v2's Nights tab for PR screenshots (`-LoreShotScreen <name>`), drawn
// as if `LaunchFlags.profileV2` were on, on Riley's and Sam's made-up nights (`ProfileShots`). No
// network calls, nothing saves.
//
// - `shelf-own`: your #1 (WV Holiday Bar Crawl) as the big photo card with its •••, then Lately.
// - `shelf-own-hidden`: the same after "Hide from my profile": your own quiet line "Your #1 night
//   is hidden · Show it", then Lately.
// - `shelf-own-card`: one night logged: the #1 and the calendar.
// - `shelf-own-plain`: two nights, no photos and a very long title: the night-sky cards, and one
//   Lately card as wide as the page.
// - `shelf-friend`: Sam's profile: his #1 (Ade's 30th on the roof) and Lately, with "With you" on
//   the nights you were at. No menu.
// - `shelf-own-dark`, `shelf-own-plain-dark`, `shelf-friend-dark`: the same in Dark mode.

enum ProfileShelfShots {
    static let screens = ["shelf-own", "shelf-own-dark", "shelf-own-hidden", "shelf-own-card",
                          "shelf-own-plain", "shelf-own-plain-dark", "shelf-friend", "shelf-friend-dark"]

    /// Sam's #1 (his best-scored night in `ProfileShots.samFixture`).
    static var samTopNight: ShelfTopNight {
        ShelfTopNight(id: "0de00000-0000-4000-8000-00000000d001", title: "Ade's 30th on the roof",
                      day: "2026-11-14", stops: 3, area: "Williamsburg")
    }

    /// Riley with only the WV Holiday Bar Crawl.
    static var oneNightDatabase: AppDatabase { database(keeping: ["n1"]) }

    /// Riley with two nights, the #1 with a very long title.
    static var plainDatabase: AppDatabase {
        var db = database(keeping: ["n1", "n2"])
        db.evenings["n1"]?.title = "Dante, then Bar Pisellino, then Employees Only until they turned the lights on, "
            + "then one last set at Smalls"
        return db
    }

    private static func database(keeping keep: [String]) -> AppDatabase {
        var db = ProfileShots.rileyDatabase
        let keepStops = Set(keep.flatMap { db.evenings[$0]?.stopIds ?? [] })
        db.evenings = db.evenings.filter { keep.contains($0.key) }
        db.eveningRank = keep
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

    private var isPlain: Bool { name.hasPrefix("shelf-own-plain") }

    private var ownFixture: ProfileFixture {
        var riley = ProfileV2Shots.ownFixture(tab: .nights)
        if isPlain { riley.photosByNight = [:]; riley.coverPhotoIds = [:] }
        return riley
    }

    private var database: AppDatabase {
        if isPlain { return ProfileShelfShots.plainDatabase }
        return name == "shelf-own-card" ? ProfileShelfShots.oneNightDatabase : ProfileShots.rileyDatabase
    }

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
                                headerSheet: $headerSheet, fixture: ownFixture)
                    TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
                }
            }
        }
        .onAppear {
            let db = database
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            TopNightVisibilityStore.shared.setForScreenshots(name != "shelf-own-hidden")
        }
    }
}
#endif
