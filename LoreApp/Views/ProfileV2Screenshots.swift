#if DEBUG
import SwiftUI
import LoreCore

// Debug builds only: Profile v2's screens for PR screenshots (`-LoreShotScreen <name>`), drawn
// as if `LaunchFlags.profileV2` were on. Riley's made-up nights from `ProfileShots` (WV Holiday
// Bar Crawl, Dante, Bar Pisellino, ...), a made-up circle, and no network calls.
//
// - `profile-v2-people`: your profile on People: the circle web, "+2 private", the list.
// - `profile-v2-nights`: the Nights tab: your #1, Lately, the next few and "All nights", then the calendar.
// - `profile-v2-nights-untagged`: the same with the newest night untagged, so among the top nights its "Who was there? ·
//   Add people" row (E1, `UntaggedNightShots`).
// - `profile-v2-nights-pinned`(-dark): the Nights tab scrolled until People · Nights · Gallery are pinned,
//   with Lately's first cards part way under them, at any text size.
// - `profile-v2-gallery`: the Gallery tab.
// - `profile-v2-friend`(-dark): Sam's whole profile opened from your circle: "Riley › Sam", his header
//   tile, the card for the two of you, then his people with you among them.
// - `profile-v2-friend-one`, `-zero`: the same with one night together, and with none.
// - `profile-v2-friend-people`: the List button on his People tab: everyone, then "+2 private".
// - `profile-v2-friend-popup`(-dark), `-popup-one`: a tap on his name: the small sheet with your
//   nights together and "View full profile".
// - `profile-v2-bio-short-dark`, `-long-dark`, `-none-dark`: your header in dark mode with a short
//   bio, a long one that wraps, and none. The bio sits inside the colored card.
//
// With the flag on (the launch build), the older `profile-…` names (`ProfileShots.screens`) draw
// the same people on v2 too: your profile on People (on Nights for `profile-own-scrolled`) with
// Riley's circle, Sam's profile with his, and the private, empty and new-account states with an
// empty circle (`legacyOwnFixture` / `legacyFriendFixture`). Nothing loads on any of them.
//
// Nav v2 (#296), as the launch build draws it (`NavV2Shots.screens`):
// - `nav-feed`: Feed with the Activity bell (its dot on) and Feed · Explore · + · Lists · Profile.
// - `nav-activity`: the bell tapped: Activity over Feed, with Back to Feed, on made-up rows.
// - `nav-lists`: the Lists tab (layout A with its small map), as `lists` (`ListsShots`) draws it.

enum ProfileV2Shots {
    static let screens = ["profile-v2-people", "profile-v2-nights", "profile-v2-nights-pinned",
                          "profile-v2-nights-pinned-dark", "profile-v2-gallery", "profile-v2-friend",
                          "profile-v2-friend-dark", "profile-v2-friend-one", "profile-v2-friend-zero",
                          "profile-v2-friend-people", "profile-v2-friend-popup", "profile-v2-friend-popup-dark",
                          "profile-v2-friend-popup-one",
                          "profile-v2-leaderboard-dark", "profile-v2-city-rank-dark",
                          "profile-v2-bio-short-dark", "profile-v2-bio-long-dark", "profile-v2-bio-none-dark"]

    /// Dark-mode header shots: a short bio, a long one that wraps, and none.
    static let shortBio = "Hello"
    static let longBio = "Natural wine, late dinners, and any karaoke bar that stays open past two, then one more stop if the night still has it."

    private static func id(_ n: Int) -> String { String(format: "0de00000-0000-4000-8000-0000000000e%d", n) }

    private static func member(_ id: String, _ username: String, _ name: String, nights: Int, weight: Int,
                               last: String, mutual: Bool = false) -> CircleMember {
        CircleMember(userId: id, username: username, displayName: name, nightsTogether: nights, weight: weight,
                     lastNightAt: last, isMutual: mutual)
    }

    /// Riley's circle. Nobody is mutual on your own circle (the server never marks it there).
    static var rileyCircle: CirclePayload {
        let jess = ProfileShots.jessId, nia = ProfileShots.niaId, theo = id(3), kemi = id(4), dev = id(5)
        return CirclePayload(
            userId: ProfileShots.rileyId,
            members: [
                member(ProfileShots.samId, "samokafor", "Sam Okafor", nights: 9, weight: 14, last: "2026-12-12"),
                member(jess, "jessr", "Jess Rivera", nights: 6, weight: 9, last: "2026-11-20"),
                member(nia, "niabrooks", "Nia Brooks", nights: 5, weight: 7, last: "2026-12-10"),
                member(theo, "theolam", "Theo Lam", nights: 4, weight: 5, last: "2026-11-20"),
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
        let kemi = id(4), ade = id(6), jess = ProfileShots.jessId
        return CirclePayload(
            userId: ProfileShots.samId,
            members: [
                member(ProfileShots.rileyId, "rileypark", "Riley Park", nights: 9, weight: 14, last: "2026-12-12"),
                member(kemi, "kemi.a", "Kemi Adeyemi", nights: 7, weight: 11, last: "2026-11-21", mutual: true),
                member(ade, "adebello", "Ade Bello", nights: 5, weight: 6, last: "2026-11-14"),
                member(jess, "jessr", "Jess Rivera", nights: 3, weight: 4, last: "2026-09-25", mutual: true),
            ],
            edges: [CircleEdge(a: kemi, b: ade, nightsTogether: 4)],
            privateCount: 1)
    }

    static func ownFixture(tab: ProfileV2Tab) -> ProfileFixture {
        var riley = ProfileShots.rileyFixture
        riley.v2 = ProfileV2Fixture(circle: rileyCircle, myId: ProfileShots.rileyId, initialTab: tab)
        return riley
    }

    static var friendFixture: ProfileV2Fixture { friendFixtureOpening(.people) }

    /// Who came along on your nights with Sam (the shared web): Kemi and Jess twice, Ade and Theo
    /// once.
    static var samSharedPeople: [PeopleRow] {
        func row(_ id: String, _ name: String, _ n: Int) -> PeopleRow {
            PeopleRow(id: id, userId: id, username: name.lowercased(), name: name, kind: .lore, nightsTogether: n)
        }
        return [row(id(4), "Kemi Adeyemi", 2), row(id(1), "Jess Moreau", 2), row(id(6), "Ade Bello", 1),
                row(id(3), "Theo Lam", 1)]
    }

    /// Sam's profile, opening on `tab` (the shelf is on Nights): three nights together, on three
    /// weekends in a row.
    static func friendFixtureOpening(_ tab: ProfileV2Tab) -> ProfileV2Fixture {
        ProfileV2Fixture(circle: samCircle, myId: ProfileShots.rileyId,
                         togetherLine: ProfileV2Copy.youAnd(name: "Sam", weekendStreak: 3, nightsTogether: 9),
                         // Nov 28, Dec 5 and Dec 12: the three weekends.
                         togetherNightIds: ["0de00000-0000-4000-8000-00000000d005",
                                            "0de00000-0000-4000-8000-00000000d002",
                                            "0de00000-0000-4000-8000-00000000d003"],
                         sharedPeople: samSharedPeople,
                         friendTopNight: ProfileShelfShots.samTopNight,
                         initialTab: tab)
    }

    /// `profile-v2-friend-one`: one night together (WV Holiday Bar Crawl), Jess came along.
    static var friendOneFixture: ProfileV2Fixture {
        var f = friendFixtureOpening(.people)
        f.togetherNightIds = ["0de00000-0000-4000-8000-00000000d003"]
        // The start of a web: the two of you and nothing round you.
        f.circle = CirclePayload(userId: ProfileShots.samId,
                                 members: samCircle.members.filter { $0.userId == ProfileShots.rileyId },
                                 edges: [], privateCount: 0)
        f.sharedPeople = [PeopleRow(id: id(1), userId: id(1), username: "jessmoreau", name: "Jess Moreau",
                                    kind: .lore, nightsTogether: 1)]
        return f
    }

    /// `profile-v2-friend-zero`: no nights together yet; you both go out with Kemi and Jess.
    static var friendZeroFixture: ProfileV2Fixture {
        var f = friendFixtureOpening(.people)
        f.togetherNightIds = []
        f.sharedPeople = []
        return f
    }

    /// `profile-v2-friend-people`: more people than the web ever drew, as a list.
    static var friendPeopleFixture: ProfileV2Fixture {
        let names = ["Maya", "Omar", "Ivy", "Eli", "Rae", "Max", "Gia", "Kit"]
        var members = samCircle.members
        for (i, name) in names.enumerated() {
            members.append(member(String(format: "0de00000-0000-4000-8000-0000000007%02d", i), name.lowercased(), name,
                                  nights: i < 3 ? 2 : 1, weight: 1, last: "2026-10-17"))
        }
        var f = friendFixtureOpening(.people)
        f.circle = CirclePayload(userId: ProfileShots.samId, members: members, edges: [], privateCount: 2)
        f.peopleMode = .list
        return f
    }

    /// The small sheet a `profile-v2-friend-popup…` screen opens; nil for the whole profile.
    static func popup(_ name: String) -> ProfilePopup? {
        guard name.hasPrefix("profile-v2-friend-popup") else { return nil }
        return ProfilePopup(nightIds: Set(friendScreen(name).fixture.togetherNightIds))
    }

    static var friendZeroMutuals: [MutualPerson] {
        [MutualPerson(userId: id(4), username: "kemi.a", displayName: "Kemi Adeyemi", nightsWithYou: 3, nightsWithThem: 7),
         MutualPerson(userId: id(1), username: "jessmoreau", displayName: "Jess Moreau", nightsWithYou: 6, nightsWithThem: 3)]
    }

    /// The friend sheet's v2 data and header extras for a `profile-v2-friend…` screen.
    static func friendScreen(_ name: String) -> (fixture: ProfileV2Fixture, extras: FriendExtrasFixture) {
        switch name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name {
        case "profile-v2-friend-people": return (friendPeopleFixture, FriendExtrasFixture(cityRank: .top5))
        case "profile-v2-friend-popup-one": return (friendOneFixture, FriendExtrasFixture(cityRank: .top5))
        case "profile-v2-friend-one": return (friendOneFixture, FriendExtrasFixture(cityRank: .top5))
        case "profile-v2-friend-zero": return (friendZeroFixture, FriendExtrasFixture(mutuals: friendZeroMutuals, cityRank: .top5))
        default: return (friendFixture, FriendExtrasFixture(cityRank: .top5))
        }
    }

    // MARK: The older profile screens, with the flag on

    /// The tab an older `profile-own-…` screen opens on: Nights for the one scrolled down the
    /// nights, People (the top of v2's profile) for the rest.
    static func legacyOwnTab(_ name: String) -> ProfileV2Tab {
        name == "profile-own-scrolled" ? .nights : .people
    }

    /// Your profile's v2 data on an older `profile-…` screen: Riley's circle, or an empty one for
    /// Dana's new account (`profile-empty-own`), so its empty line shows.
    static func legacyOwnFixture(_ name: String) -> ProfileV2Fixture {
        if name == "profile-empty-own" {
            return ProfileV2Fixture(circle: .empty, myId: danaId, initialTab: .people)
        }
        return ProfileV2Fixture(circle: rileyCircle, myId: ProfileShots.rileyId, initialTab: legacyOwnTab(name))
    }

    /// A friend's v2 data on an older `profile-…friend…` screen: Sam's circle and "You and Sam",
    /// or nothing for Jordan (private) and Lee (no nights yet).
    static func legacyFriendFixture(_ name: String) -> ProfileV2Fixture {
        switch name {
        case "profile-friend-private", "profile-empty-friend":
            return ProfileV2Fixture(circle: .empty, myId: ProfileShots.rileyId, initialTab: .people)
        default:
            return friendFixture
        }
    }

    /// Dana Kim's made-up id (`profile-empty-own`).
    static let danaId = "0de00000-0000-4000-8000-0000000000c5"
}

/// One Profile v2 screenshot screen. `ScreenshotHarness` opens it for any `profile-v2-` name.
struct ProfileV2ShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    /// The Orbit nav screenshot (`OrbitShots`): Riley's initial and a follow request, so the dot
    /// on "you" shows, as in the mockup.
    var orbit = false
    @StateObject private var model = AppModel()
    @State private var tab: ProfileTab = .nights
    @State private var scroll: ProfileScrollRequest? = nil
    @State private var headerSheet: ProfileHeaderSheet? = nil
    @State private var showFriend = false

    private var ownTab: ProfileV2Tab {
        // `-dark` takes the same screen in Dark mode.
        switch name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name {
        case "profile-v2-nights", "profile-v2-nights-pinned", UntaggedNightShots.nightsScreen: return .nights
        case "profile-v2-gallery": return .gallery
        case "profile-v2-bio-short", "profile-v2-bio-long", "profile-v2-bio-none": return .nights
        default: return .people
        }
    }

    private var ownFixture: ProfileFixture {
        var fixture = ProfileV2Shots.ownFixture(tab: ownTab)
        let base = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
        if base == "profile-v2-city-rank" {
            fixture.cityRank = .top5
            fixture.opensCityRankInfo = true
        } else if base == "profile-v2-leaderboard" {
            fixture.cityRank = .top10
        } else if base == "profile-v2-bio-short" {
            fixture.bio = ProfileV2Shots.shortBio
            fixture.tasteTags = []
        } else if base == "profile-v2-bio-long" {
            fixture.bio = ProfileV2Shots.longBio
            fixture.tasteTags = []
        } else if base == "profile-v2-bio-none" {
            fixture.bio = ""
            fixture.tasteTags = []
        }
        return fixture
    }

    var body: some View {
        ZStack {
            TabSkyGround(tab: .profile)
            VStack(spacing: 0) {
                HeaderView(tab: .profile, followRequests: orbit ? 1 : 0)
                ProfileView(model: model, auth: auth, profileTab: $tab, scrollRequest: $scroll,
                            headerSheet: $headerSheet, fixture: ownFixture)
            }
            // As RootView places the Orbit nav: an inset, so the page scrolls under its fade.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {}, initial: orbit ? "R" : "",
                           followRequests: orbit ? 1 : 0)
            }
        }
        .modifier(TabSkyHost(following: 5))
        .sheet(isPresented: $showFriend) {
            ProfilePopupFrame(popup: ProfileV2Shots.popup(name)) { popup in
            NavigationStack {
                FriendProfileView(ref: FriendRef(id: ProfileShots.samId, username: "samokafor"),
                                  fixture: ProfileShots.samFixture, crumbDepth: 1,
                                  v2Fixture: ProfileV2Shots.friendScreen(name).fixture, popup: popup)
                    .environment(\.nightScoresVisible, model.nightScoresVisible)
                    .environment(\.friendExtrasFixture, ProfileV2Shots.friendScreen(name).extras)
                    .environment(\.profileTrail, ProfileTrail(names: ["Riley", "Sam"], jump: { _ in }))
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { showFriend = false }.foregroundColor(Theme.accent)
                        }
                    }
            }
            }
        }
        // Every half second for 4 s, as one scroll can miss a slow start. The first ones go a screen
        // down, so the lazy page has built the nights. `wait_for` in ci-screenshots.sh allows 7 s.
        .task {
            guard name.hasPrefix("profile-v2-nights-pinned"), ScreenshotHarness.page == 1 else { return }
            for step in 0..<8 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if step < 2 { ShotPage.scroll(toPage: 2) }
                NotificationCenter.default.post(name: ScreenshotHarness.scrollUnderProfileTabsNotification, object: nil)
            }
        }
        .onAppear {
            var db = ProfileShots.rileyDatabase
            // E1: the newest night with nobody on it, for its "Who was there?" row.
            if name == UntaggedNightShots.nightsScreen { db = UntaggedNightShots.untagging(db) }
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
            MyNightsSnapshot.shared.initial = "R"
            if name.hasPrefix("profile-v2-friend") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showFriend = true }
            }
        }
    }
}

// MARK: - Orbit nav

/// The Orbit nav's screenshots, as the mockup's sheet shows it (nav round 2): Feed with the
/// lore. title, and you (Profile) with a follow request's dot, in light and dark. `nav-orbit-flip-dark`
/// holds the sun's plus part way through its flip.
enum OrbitShots {
    static let screens = ["nav-orbit-feed", "nav-orbit-feed-dark", "nav-orbit-you", "nav-orbit-you-dark",
                          "nav-orbit-flip-dark"]
}

// MARK: - Nav v2

enum NavV2Shots {
    static let screens = ["nav-feed", "nav-activity", "nav-lists"]

    private static func id(_ n: Int) -> String { String(format: "0de00000-0000-4000-8000-0000000000f%d", n) }

    /// Activity's made-up rows on Riley's nights: today, this week and earlier.
    static func activityEvents(now: Date = Date()) -> [ActivityEvent] {
        func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
        let crawl = "0de00000-0000-4000-8000-00000000e001"
        return [
            ActivityEvent(id: "like:1", kind: .like, createdAt: ago(1), actorId: ProfileShots.samId,
                          actorUsername: "samokafor", actorDisplayName: "Sam Okafor", nightId: crawl,
                          nightOwnerId: ProfileShots.rileyId, nightTitle: "WV Holiday Bar Crawl"),
            ActivityEvent(id: "like:2", kind: .like, createdAt: ago(1.5), actorId: ProfileShots.jessId,
                          actorUsername: "jessr", actorDisplayName: "Jess Rivera", nightId: crawl,
                          nightOwnerId: ProfileShots.rileyId, nightTitle: "WV Holiday Bar Crawl"),
            ActivityEvent(id: "comment:1", kind: .comment, createdAt: ago(2), actorId: ProfileShots.niaId,
                          actorUsername: "niabrooks", actorDisplayName: "Nia Brooks", nightId: crawl,
                          nightOwnerId: ProfileShots.rileyId, nightTitle: "WV Holiday Bar Crawl",
                          detail: "Bar Pisellino was the right call"),
            ActivityEvent(id: "tag:1", kind: .tag, createdAt: ago(50), actorId: id(4),
                          actorUsername: "kemi.a", actorDisplayName: "Kemi Adeyemi",
                          nightId: id(7), nightOwnerId: id(4), nightTitle: "Dante, then Employees Only"),
            ActivityEvent(id: "follow:1", kind: .follower, createdAt: ago(76), actorId: id(3),
                          actorUsername: "theolam", actorDisplayName: "Theo Lam"),
            ActivityEvent(id: "request:1", kind: .followRequest, createdAt: ago(100), actorId: ProfileShots.jordanId,
                          actorUsername: "jordan_r", actorDisplayName: "Jordan Reyes-Castillo"),
            ActivityEvent(id: "photos:1", kind: .photos, createdAt: ago(240), actorId: ProfileShots.samId,
                          actorUsername: "samokafor", actorDisplayName: "Sam Okafor",
                          // An earlier night: photos from before the Dec 12 crawl can't be its own.
                          nightId: id(8), nightOwnerId: ProfileShots.niaId, nightTitle: "Karaoke for Kemi", detail: "3"),
        ]
    }
}

/// One nav v2 screenshot screen (`NavV2Shots.screens`), drawn as RootView draws it with the flag
/// on. `ScreenshotHarness` opens it for any `nav-` name.
struct NavV2ShotScreen: View {
    let name: String
    /// For the Orbit screens on Profile.
    var auth: AuthModel? = nil
    @StateObject private var model = AppModel()
    @StateObject private var activity = ActivityModel(events: NavV2Shots.activityEvents())

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch name {
            case "nav-activity":
                VStack(spacing: 0) {
                    // As RootView draws it over Feed: Back to Feed, and Feed still selected.
                    ActivityView(model: model, activity: activity, loads: false, onBack: {})
                    TabBarView(tab: .feed, onTab: { _ in }, onAdd: {})
                }
            case "nav-lists":
                // The Lists tab's own screenshot (layout A, `ListsShots`, ListsHomeView.swift).
                ListsShotScreen(name: "lists")
            case "nav-orbit-you", "nav-orbit-you-dark":
                if let auth { ProfileV2ShotScreen(name: "profile-v2-nights", auth: auth, orbit: true) }
            case "nav-orbit-feed", "nav-orbit-feed-dark":
                FeedCardsShot(posts: ScreenshotHarness.demoFeedWithCovers, bellDot: true, initial: "R")
            case "nav-orbit-flip-dark":
                FeedCardsShot(posts: ScreenshotHarness.demoFeedWithCovers, bellDot: true, initial: "R")
                    .environment(\.orbitStillFlip, 52)
            default:
                FeedCardsShot(posts: ScreenshotHarness.demoFeedWithCovers, bellDot: true)
            }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : nil)
        .onAppear {
            let db = ProfileShots.rileyDatabase
            model.db = db
            MyNightsSnapshot.shared.db = db
            MyNightsSnapshot.shared.userId = ProfileShots.rileyId
        }
    }
}
#endif
