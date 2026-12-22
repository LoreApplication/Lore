import XCTest
@testable import LoreCore

/// Regression tests for the second pass over the December 22 launch audit.
final class LaunchAuditWave2Tests: XCTestCase {

    private static let newYork = TimeZone(identifier: "America/New_York")!

    private static func calendar(_ id: Calendar.Identifier) -> Calendar {
        var c = Calendar(identifier: id)
        c.timeZone = newYork
        return c
    }

    private static func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        calendar(.gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    // MARK: #61, the week's rhythm

    /// The phone's calendar went into the stored dates: a Buddhist one gave 2569, a Japanese one 0008.
    func testWeekDatesAreGregorianWhateverCalendarThePhoneIsSetTo() {
        let monday = Self.at(2026, 12, 14, 9)
        let mine = [WeekNight(id: "old", ownerId: "me", ownerName: "Noah", isMine: true, title: "A year ago",
                              nightDate: "2025-12-14")]
        for id in [Calendar.Identifier.gregorian, .buddhist, .japanese, .islamicUmmAlQura, .hebrew] {
            let calendar = Self.calendar(id)
            let weekend = WeekRhythm.lastWeekend(before: monday, calendar: calendar)
            XCTAssertEqual(weekend.friday, "2026-12-11", "\(id)")
            XCTAssertEqual(weekend.sunday, "2026-12-13", "\(id)")
            XCTAssertEqual(weekend.label, "fri, dec 11 \u{2013} sun, dec 13", "\(id)")
            XCTAssertTrue(weekend.contains(nightDate: "2026-12-12"), "\(id)")
            XCTAssertEqual(WeekRhythm.dayString(monday, calendar: calendar), "2026-12-14", "\(id)")
            XCTAssertEqual(WeekRhythm.kicker(at: monday, calendar: calendar), "monday \u{00B7} dec 14", "\(id)")
            XCTAssertEqual(WeekFeed.onThisDay(mine, now: monday, calendar: calendar)?.id, "old", "\(id)")
        }
        XCTAssertEqual(WeekRhythm.weekday(ofNightDate: "2026-12-12"), "Saturday")
    }

    private func recapLine(mine: Int, friends: Int) -> String? {
        let weekend = WeekendWindow(friday: "2026-12-11", sunday: "2026-12-13", label: "")
        let yours = (0..<mine).map {
            WeekNight(id: "m\($0)", ownerId: "me", ownerName: "Noah", isMine: true, title: "Mine \($0)",
                      nightDate: "2026-12-1\(1 + $0)", ownRank: $0 + 1)
        }
        let theirs = (0..<friends).map {
            WeekNight(id: "f\($0)", ownerId: "sam", ownerName: "Sam", isMine: false, title: "Theirs \($0)",
                      nightDate: "2026-12-12")
        }
        return WeekendRecap.make(nights: yours + theirs, window: weekend)?.line
    }

    /// Your own Friday and Saturday read as "Your friends posted one more."
    func testTheRecapCountsOnlyFriendsNightsAsFriends() {
        XCTAssertEqual(recapLine(mine: 2, friends: 0), "Your night made #1 of your nights.")
        XCTAssertEqual(recapLine(mine: 1, friends: 0), "Your night made #1 of your nights.")
        XCTAssertEqual(recapLine(mine: 2, friends: 1),
                       "Your night made #1 of your nights. Your friends posted one more.")
        XCTAssertEqual(recapLine(mine: 1, friends: 2),
                       "Your night made #1 of your nights. Your friends posted two more.")
    }

    // MARK: #2, #29, #30 and #36, kept answers

    func testAnAnswerIsKeptUntilItsQuestionChanges() {
        let kept = LastAnswer<Int, String>()
        for _ in 0..<50 { XCTAssertEqual(kept.value(for: 1) { "one" }, "one") }
        XCTAssertEqual(kept.builds, 1)
        XCTAssertEqual(kept.value(for: 2) { "two" }, "two")
        XCTAssertEqual(kept.value(for: 1) { "one again" }, "one again", "only the last one is kept")
        XCTAssertEqual(kept.builds, 3)
    }

    private let smalls = ExploreStop(name: "Smalls", coordinate: ExploreCoordinate(latitude: 40.7346, longitude: -74.0027))

    private func route(_ id: String, _ kind: ExploreRouteKind, _ date: String?, owner: String? = nil) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, ownerId: owner, title: id, nightDate: date, stops: [smalls])
    }

    private func lists(friends: [ExploreRoute], own: [ExploreRoute], modules: ExploreServerModules = .none,
                       answers: Bool = true) -> ExploreRouteLists {
        ExploreRouteLists(allFriends: friends, own: own, picks: [route("pick", .pick, nil)], modules: modules,
                          layersAnswerWindow: answers, window: .tonight, now: Self.at(2026, 12, 16, 20),
                          calendar: Self.calendar(.gregorian))
    }

    /// The lists Explore keeps say what its computed properties said.
    func testExploreListsMatchTheRulesTheyWereMadeFrom() {
        let friends = [route("f1", .friend, "2026-12-16", owner: "a"), route("f2", .friend, "2026-12-01", owner: "b")]
        let own = [route("m1", .mine, "2026-12-15"), route("m2", .mine, "2025-06-01")]
        let l = lists(friends: friends, own: own)
        XCTAssertEqual(l.friends.map(\.id), ["f1"])
        XCTAssertEqual(l.ownInWindow.map(\.id), ["m1"])
        XCTAssertEqual(l.postingFriends, 2, "from every window")
        XCTAssertEqual(l.allIds, ["f1", "m1", "m2", "pick"], "every night of yours is on the map")
        XCTAssertEqual(l.all.map(\.id), l.allIds)
        XCTAssertEqual(l.browse.map(\.id), ["pick", "f1", "m1"], "under three posting friends, Picks lead")
        XCTAssertEqual(l.everyInOrder.map(\.id), ["pick", "f1", "m1", "m2"])
        XCTAssertEqual(l.highlights.flatMap(\.routeIds), ["f1", "m1"], "a Pick never lights an area")
    }

    func testExploreListsFillInOnlyOnceTheCityLayersAreKnownToBeEmpty() {
        let friends = [route("f2", .friend, "2026-12-01", owner: "b")]
        let own = [route("m2", .mine, "2025-06-01")]
        let known = lists(friends: friends, own: own)
        XCTAssertEqual(known.peopleListed.map(\.id), ["f2"])
        XCTAssertEqual(known.yoursListed.map(\.id), ["m2"])
        let waiting = lists(friends: friends, own: own, answers: false)
        XCTAssertTrue(waiting.peopleListed.isEmpty)
        XCTAssertTrue(waiting.yoursListed.isEmpty)
        let trending = lists(friends: friends, own: own, modules: ExploreServerModules(trends: ["Rooftops are up this week"]))
        XCTAssertTrue(trending.peopleListed.isEmpty)
    }

    /// The kept lists are thrown away exactly when the day, or the night, moves on.
    func testExploreDayTurnsWithTheStoredDayAndTheNight() {
        let calendar = Self.calendar(.gregorian)
        var days = Set<String>(), numbers = Set<Int>(), nights = Set<String>(), nightNumbers = Set<Int>()
        // Every 20 minutes for two days either side of each clock change of 2026.
        for start in [Self.at(2026, 3, 6, 12), Self.at(2026, 10, 30, 12)] {
            for i in 0..<288 {
                let now = start.addingTimeInterval(Double(i) * 1_200)
                let d = ExploreDay(now, timeZone: Self.newYork)
                days.insert("\(d.day) " + storedDayString(now, timeZone: Self.newYork))
                numbers.insert(d.day)
                let night = ExploreTimeWindow.currentNight(now: now, calendar: calendar)
                nights.insert("\(d.night) " + storedDayString(night, timeZone: Self.newYork))
                nightNumbers.insert(d.night)
            }
        }
        XCTAssertEqual(days.count, numbers.count, "one number per stored day")
        XCTAssertEqual(nights.count, nightNumbers.count, "one number per night")
        XCTAssertEqual(numbers.count, 10)
        XCTAssertNotEqual(ExploreDay(Self.at(2026, 12, 14, 9), timeZone: Self.newYork),
                          ExploreDay(Self.at(2026, 12, 14, 9), timeZone: TimeZone(identifier: "Asia/Tokyo")!))
    }

    // MARK: #29, night search

    private var library: AppDatabase {
        var db = AppDatabase()
        db.evenings["e1"] = Evening(id: "e1", title: "Wrong bar, best night", person: "Sam", date: "2026-12-05",
                                    stopIds: ["v1", "v2"])
        db.evenings["e2"] = Evening(id: "e2", title: "Last call", person: "Ava", date: "2026-11-02", stopIds: ["v3"])
        db.items["v1"] = Venue(id: "v1", name: "Bar Pisellino", category: .drinks, eveningId: "e1", area: "West Village")
        db.items["v2"] = Venue(id: "v2", name: "Joe's Pizza", category: .dinner, eveningId: "e1")
        db.items["v3"] = Venue(id: "v3", name: "BAR PISELLINO", category: .drinks, eveningId: "e2", area: "Uptown")
        // "gone" was deleted: it still holds a place in the ranking.
        db.eveningRank = ["e2", "gone", "e1"]
        db.catRanks = [.drinks: ["v1", "v3"], .dinner: ["v2"]]
        return db
    }

    func testNightSearchFindsNightsAndPlaces() {
        let index = NightSearchIndex(library)
        XCTAssertEqual(index.results(for: "WRONG").nights.map(\.id), ["e1"], "title")
        XCTAssertEqual(index.results(for: "ava").nights.map(\.id), ["e2"], "person")
        XCTAssertEqual(index.results(for: " joe's ").nights.map(\.id), ["e1"], "a stop's name")
        XCTAssertEqual(index.results(for: "west v").nights.map(\.id), ["e1"], "a stop's area")
        let bars = index.results(for: "pisellino")
        XCTAssertEqual(bars.nights.map(\.id), ["e2", "e1"], "in ranked order")
        XCTAssertEqual(bars.nights.map(\.rank), [1, 3], "the rank the Nights tab shows")
        XCTAssertEqual(bars.spots.map(\.id), ["v1"], "one row per place")
        XCTAssertEqual(index.results(for: "uptown").spots.map(\.id), ["v3"], "a repeat that alone matches still shows")
        XCTAssertEqual(index.results(for: Category.dinner.label).spots.map(\.id), ["v2"], "category")
        XCTAssertTrue(index.results(for: "zzz").isEmpty)
        XCTAssertTrue(index.results(for: "   ").isEmpty)
    }

    // MARK: #11, a late profile load

    func testALateLoadKeepsWhatYouTypedAndFillsInTheRest() {
        XCTAssertEqual(LateLoad.field(shown: "Typed", openedWith: "", loaded: "Server"), "Typed")
        XCTAssertEqual(LateLoad.field(shown: "", openedWith: "", loaded: "Server"), "Server")
        XCTAssertEqual(LateLoad.field(shown: "Old", openedWith: nil, loaded: "Server"), "Server", "no form open")
        let nothing: String? = nil
        XCTAssertEqual(LateLoad.field(shown: "new.jpg", openedWith: .some(nothing), loaded: "old.jpg"), "new.jpg")
        XCTAssertEqual(LateLoad.field(shown: nothing, openedWith: .some(nothing), loaded: "old.jpg"), "old.jpg")
    }

    func testTagsTickedBeforeTheLoadJoinTheSavedOnes() {
        XCTAssertEqual(LateLoad.tags(shown: ["Dancing"], openedWith: [], loaded: ["Brunch", "Museums"]),
                       ["Brunch", "Museums", "Dancing"], "saving must not drop the tags that hadn't loaded")
        XCTAssertEqual(LateLoad.tags(shown: ["Brunch"], openedWith: [], loaded: ["Brunch"]), ["Brunch"])
        XCTAssertEqual(LateLoad.tags(shown: ["B"], openedWith: ["A", "B"], loaded: ["A", "B", "C"]), ["B", "C"])
        XCTAssertEqual(LateLoad.tags(shown: [], openedWith: [], loaded: ["Brunch"]), ["Brunch"])
        XCTAssertEqual(LateLoad.tags(shown: ["X"], openedWith: nil, loaded: ["Brunch"]), ["Brunch"])
    }

    // MARK: #20, feed paging

    func testTheNextPageRowComesBackAfterEveryLoad() {
        func shows(more: Bool = true, loading: Bool = false, refreshing: Bool = false, paging: Bool = false,
                   failed: Bool = false) -> Bool {
            FeedPaging.showsNextPageRow(hasMore: more, isLoading: loading, isRefreshing: refreshing,
                                        isLoadingMore: paging, failed: failed)
        }
        XCTAssertTrue(shows())
        XCTAssertFalse(shows(paging: true), "gone while a page loads, so it appears again after")
        XCTAssertFalse(shows(refreshing: true), "and after a refresh, which turns a page away")
        XCTAssertFalse(shows(loading: true))
        XCTAssertFalse(shows(failed: true), "Try again asks, not the row")
        XCTAssertFalse(shows(more: false))
    }

    // MARK: #22, stopping a Maps import

    func testTheStoppedImportSaysWhereTheRestWent() {
        XCTAssertEqual(MapsImportCopy.stoppedDetail(added: 12, waiting: 40),
                       "They're in Want to try. The other 40 are waiting in Review.")
        XCTAssertEqual(MapsImportCopy.stoppedDetail(added: 1, waiting: 1),
                       "It's in Want to try. The other one is waiting in Review.")
        XCTAssertEqual(MapsImportCopy.stoppedDetail(added: 0, waiting: 5), "Your 5 spots are waiting in Review.")
        XCTAssertEqual(MapsImportCopy.stoppedDetail(added: 0, waiting: 1), "Your spot is waiting in Review.")
        XCTAssertEqual(MapsImportCopy.stoppedDetail(added: 3, waiting: 0), "They're in Want to try.")
    }
}
