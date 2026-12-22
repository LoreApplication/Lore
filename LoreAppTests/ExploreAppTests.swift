import XCTest
import LoreCore
@testable import LoreApp

/// Explore v1 on the app side: server nights and your library as routes, the Activity model's
/// dot and empty state, the tab bar's slots, and the search request. Offline: fakes only.
@MainActor
final class ExploreAppTests: XCTestCase {

    private func nights(_ json: String) throws -> [SBNight] {
        try JSONDecoder().decode([SBNight].self, from: Data(json.utf8))
    }

    func testServerNightsBecomeRoutesWithTheOwnersFace() throws {
        let rows = try nights(#"""
        [{"id":"n1","user_id":"U-SAM","title":"Karaoke for Kemi","person":"Kemi","date":"2026-12-12","score":9.2,
          "created_at":"2026-12-13T10:00:00+00:00","stops":[
            {"id":"s2","name":"Song Room","category":"Activity","highlight":false,"sort_order":1,"latitude":40.7262,"longitude":-73.9897},
            {"id":"s1","name":"Noodle Bar","category":"Dinner","highlight":false,"sort_order":0,"latitude":40.7290,"longitude":-73.9846},
            {"id":"s3","name":"Insa","category":"Drinks","highlight":true,"sort_order":2,"latitude":null,"longitude":null}]},
         {"id":"n2","user_id":"u-nia","title":"Rooftop till sunrise","person":"","date":"2026-12-11","score":8.8,
          "created_at":"2026-12-12T10:00:00+00:00","stops":[
            {"id":"s4","name":"Somewhere","category":"Drinks","highlight":false,"sort_order":0,"latitude":null,"longitude":null}]}]
        """#)
        let sam = SBProfile(id: "u-sam", username: "samokafor", phone: nil, displayName: "Sam Okafor", bio: nil,
                            avatarUrl: "https://example.test/sam.jpg", tasteTags: nil, inviteCode: nil)
        let routes = ExploreModel.routes(from: ExploreNightsPage(nights: rows, owners: ["u-sam": sam]))
        XCTAssertEqual(routes.count, 1, "a night with no placed stop isn't drawn")
        let r = try XCTUnwrap(routes.first)
        XCTAssertEqual(r.kind, .friend)
        XCTAssertEqual(r.nightId, "n1")
        XCTAssertEqual(r.ownerShortName, "Sam")
        XCTAssertEqual(r.ownerAvatarURL, "https://example.test/sam.jpg")
        XCTAssertEqual(r.stops.map(\.name), ["Noodle Bar", "Song Room"])
        XCTAssertEqual(r.stopsLine, "Noodle Bar → Song Room → Insa")
        XCTAssertEqual(r.withLine, "Kemi")
    }

    func testYourOwnNightsAreFaintRoutesImportedOnesToo() {
        var db = AppDatabase()
        db.evenings["e1"] = Evening(id: "e1", title: "Wrong bar, best night", person: "Sam", date: "2026-12-05",
                                    stopIds: ["v1", "v2"])
        db.evenings["e2"] = Evening(id: "e2", title: "Last call at Smalls", person: "", date: "2026-11-02",
                                    stopIds: ["v3"])
        db.evenings["e3"] = Evening(id: "e3", title: "No places", person: "", date: "2026-11-01", stopIds: ["v4"])
        db.items["v1"] = Venue(id: "v1", name: "Bar Pisellino", category: .drinks, eveningId: "e1", timeMinutes: 21 * 60,
                               latitude: 40.7330, longitude: -74.0034)
        db.items["v2"] = Venue(id: "v2", name: "Joe's Pizza", category: .dinner, eveningId: "e1", timeMinutes: 60,
                               latitude: 40.7305, longitude: -74.0021)
        db.items["v3"] = Venue(id: "v3", name: "Smalls", category: .activity, eveningId: "e2",
                               latitude: 40.7346, longitude: -74.0027)
        db.items["v4"] = Venue(id: "v4", name: "Home", category: .other, eveningId: "e3")
        db.eveningRank = ["e1"]   // e2 was imported and isn't ranked yet: still a line
        let routes = ExploreModel.ownRoutes(db, scores: ["e1": 9.1])
        XCTAssertEqual(routes.map(\.id), ["mine:e1", "mine:e2"])
        XCTAssertEqual(routes[0].kind, .mine)
        XCTAssertEqual(routes[0].stops.map(\.name), ["Bar Pisellino", "Joe's Pizza"], "1 AM comes after 9 PM")
        XCTAssertEqual(routes[0].score, 9.1)
    }

    func testFirstLoadOpensOnAWindowThatHasYourPeoplesNights() async throws {
        let model = ExploreModel()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 20))!   // Wednesday
        model.now = { now }
        let rows = try nights(#"""
        [{"id":"n1","user_id":"u1","title":"Jazz at midnight, pizza at 3","person":"","date":"2026-12-12","score":9.0,
          "created_at":"2026-12-13T10:00:00+00:00","stops":[
            {"id":"s1","name":"Smalls","category":"Activity","highlight":false,"sort_order":0,"latitude":40.7346,"longitude":-74.0027}]}]
        """#)
        model.nightsSource = { _ in ExploreNightsPage(nights: rows, owners: [:]) }
        model.server = FixedExploreServer(value: .none)
        await model.load()
        XCTAssertEqual(model.window, .weekend, "Tonight is empty; last weekend has a night")
        XCTAssertEqual(model.routesInWindow.map(\.nightId), ["n1"])
        XCTAssertFalse(model.loadFailed)
        XCTAssertTrue(model.modules.isEmpty, "no server layers in v1")
        XCTAssertFalse(model.picks(near: nil).isEmpty)
    }

    func testAFailedLoadSaysSoAndKeepsTheMapUsable() async {
        let model = ExploreModel()
        struct Offline: Error {}
        model.nightsSource = { _ in throw Offline() }
        model.server = FixedExploreServer(value: .none)
        await model.load()
        XCTAssertTrue(model.loadFailed)
        XCTAssertTrue(model.friendRoutes.isEmpty)
        XCTAssertFalse(model.picks(near: nil).isEmpty, "Picks still fill the map")
    }

    func testServerLayersShowWhenTheyHaveRowsAndPicksStepBackThere() async throws {
        let model = ExploreModel()
        model.nightsSource = { _ in ExploreNightsPage(nights: [], owners: [:]) }
        model.server = FixedExploreServer(value: .none)
        await model.load()
        let picks = model.picks(near: nil)
        let first = try XCTUnwrap(picks.first?.stops.first)
        XCTAssertTrue(model.crowdRoutes.isEmpty)

        let lilia = ExploreStop(name: "Lilia", coordinate: ExploreCoordinate(latitude: 40.718, longitude: -73.952))
        let pool = ExploreStop(name: "Union Pool", coordinate: ExploreCoordinate(latitude: 40.715, longitude: -73.952))
        model.server = FixedExploreServer(value: ExploreServerModules(
            heat: [.init(coordinate: first.coordinate, strength: 2)],
            crowdRoutes: [.init(stops: [lilia, pool], bucket: "3+", title: "Dinner, then a bar")],
            trends: ["Clubs are up this week"]))
        model.window = .weekend
        await model.reloadModules()
        XCTAssertEqual(model.crowdRoutes.map(\.title), ["Dinner, then a bar"])
        XCTAssertEqual(model.modules.trends, ["Clubs are up this week"])
        for p in model.picks(near: nil) {
            for s in p.stops {
                XCTAssertGreaterThanOrEqual(s.coordinate.distance(to: first.coordinate), ExplorePicks.stepBackMeters,
                                            "a Pick steps back where the heat is")
            }
        }
    }

    // MARK: Activity

    func testActivityBeforeTheMigrationIsTheEmptyState() async {
        let activity = ActivityModel()
        activity.fetch = { _ in nil }
        await activity.refresh()
        XCTAssertFalse(activity.available)
        XCTAssertTrue(activity.rows.isEmpty)
        XCTAssertFalse(activity.hasUnread)
    }

    func testActivityDotClearsWhenOpened() async {
        let key = "activity.lastSeen.\(SupabaseAPI.shared.userId ?? "")"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: key)
        let activity = ActivityModel()
        let event = ActivityEvent(id: "like:1", kind: .like, createdAt: Date(), actorId: "u-nia",
                                  actorUsername: "niabrooks", actorDisplayName: "Nia Brooks",
                                  nightId: "n1", nightTitle: "Birthday that ended on a ferry")
        activity.fetch = { _ in ActivityPage(events: [event]) }
        await activity.refresh()
        XCTAssertTrue(activity.available)
        XCTAssertTrue(activity.hasUnread)
        activity.markSeen()
        XCTAssertFalse(activity.hasUnread)
        await activity.refresh()
        XCTAssertFalse(activity.hasUnread, "nothing newer since it was opened")
    }

    private func like(_ id: String) -> ActivityEvent {
        ActivityEvent(id: id, kind: .like, createdAt: Date(), actorId: "u-nia",
                      actorUsername: "niabrooks", actorDisplayName: "Nia Brooks",
                      nightId: "n1", nightTitle: "Birthday that ended on a ferry")
    }

    /// One phone, two accounts: the last account's inbox and dot don't wait for the next one.
    func testActivityResetClearsTheLastAccountsInbox() async {
        let activity = ActivityModel()
        let event = like("like:1")
        activity.fetch = { _ in ActivityPage(events: [event]) }
        await activity.refresh()
        XCTAssertEqual(activity.events.count, 1)
        activity.reset()
        XCTAssertTrue(activity.events.isEmpty)
        XCTAssertFalse(activity.hasUnread)
        XCTAssertFalse(activity.hasMore)
        XCTAssertFalse(activity.loading)
    }

    /// An answer still on its way when the account logs out is dropped.
    func testAnAnswerForTheLastAccountIsDropped() async {
        let activity = ActivityModel()
        let event = like("like:1")
        activity.fetch = { [weak activity] _ in
            await activity?.reset()
            return ActivityPage(events: [event])
        }
        await activity.refresh()
        XCTAssertTrue(activity.events.isEmpty)
        XCTAssertFalse(activity.hasUnread)
        // The next account's own load still works.
        activity.fetch = { _ in ActivityPage(events: [event]) }
        await activity.refresh()
        XCTAssertEqual(activity.events.map(\.id), ["like:1"])
    }

    /// A failed load says so, and marks nothing as seen.
    func testAFailedActivityLoadIsNotAnEmptyInbox() async {
        let key = "activity.lastSeen.\(SupabaseAPI.shared.userId ?? "")"
        let saved = UserDefaults.standard.object(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        UserDefaults.standard.removeObject(forKey: key)
        let activity = ActivityModel()
        activity.fetch = { _ in throw URLError(.notConnectedToInternet) }
        await activity.refresh()
        activity.markSeen()
        XCTAssertTrue(activity.loadFailed)
        XCTAssertNil(activity.lastSeen)
    }

    // MARK: Tabs and search

    func testExploreAndActivityAreFullBleedTabs() {
        XCTAssertTrue(AppTab.explore.isFullBleed)
        XCTAssertTrue(AppTab.activity.isFullBleed)
        XCTAssertFalse(AppTab.feed.isFullBleed)
        XCTAssertFalse(AppTab.profile.isFullBleed)
        XCTAssertEqual(TabBarView(tab: .feed, onTab: { _ in }, onAdd: {}).fiveSlots, LaunchFlags.exploreTab)
    }

    func testRecentSearchesStayOnThisPhonePerAccount() {
        let key = "explore.recent.\(SupabaseAPI.shared.userId ?? "")"
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        RecentSearchStore.clear()
        RecentSearchStore.add(.query("okafor"))
        RecentSearchStore.add(.query("rooftop"))
        XCTAssertEqual(RecentSearchStore.load(), [.query("rooftop"), .query("okafor")])
        RecentSearchStore.clear()
        XCTAssertEqual(RecentSearchStore.load(), [])
    }

    func testLibrarySearchInputs() {
        var db = AppDatabase()
        db.evenings["e1"] = Evening(id: "e1", title: "Oysters, then a secret disco", person: "Maya", date: "2026-12-05",
                                    stopIds: ["v1"])
        db.items["v1"] = Venue(id: "v1", name: "Maison Premiere", category: .drinks, eveningId: "e1", area: "Williamsburg",
                               latitude: 40.7143, longitude: -73.9614)
        db.eveningRank = ["e1"]
        db.catRanks[.drinks] = ["v1"]
        XCTAssertEqual(LibrarySearch.nights(db).map(\.stopNames), [["Maison Premiere"]])
        XCTAssertEqual(LibrarySearch.places(db).first?.metaLine, "Drinks · Williamsburg · shows on the map")
    }
}
