import XCTest
@testable import LoreCore

/// Where have my friends been going? (Noah, Dec 23): which nights Explore shows without asking, the
/// places they add up to, and the one row of suggestions. Fixed clock in New York.
final class ExploreFriendsTests: XCTestCase {
    private let nyc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 20) -> Date {
        nyc.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// Wednesday the 23rd, 8 PM.
    private var wednesday: Date { at(12, 23) }

    private let smalls = ExploreStop(name: "Smalls", coordinate: ExploreCoordinate(latitude: 40.7346, longitude: -74.0027))
    private let dante = ExploreStop(name: "Dante", coordinate: ExploreCoordinate(latitude: 40.7296, longitude: -74.0006))
    private let lilia = ExploreStop(name: "Lilia", coordinate: ExploreCoordinate(latitude: 40.7176, longitude: -73.9524))

    private func night(_ id: String, _ date: String?, by name: String = "Sam", score: Double? = nil,
                       kind: ExploreRouteKind = .friend, _ stops: ExploreStop...) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, nightId: id, ownerId: "u-" + name, ownerDisplayName: name, title: id, score: score,
                     nightDate: date, stops: stops.isEmpty ? [smalls] : stops)
    }

    private func latest(_ dates: [String?], now: Date? = nil) -> ExploreLatest {
        ExploreLatest.make(dates.enumerated().map { night("n\($0.offset)", $0.element) }, now: now ?? wednesday, calendar: nyc)
    }

    // MARK: How far back

    func testItWidensUntilThereAreThree() {
        let three = latest(["2026-12-22", "2026-12-22", "2026-12-22", "2026-12-19"])
        XCTAssertEqual(three.window, .lastNight)
        XCTAssertEqual(three.nights.count, 3, "last night only, when that's enough")

        let week = latest(["2026-12-22", "2026-12-22", "2026-12-19", "2026-12-05"])
        XCTAssertEqual(week.window, .week)
        XCTAssertEqual(week.nights.count, 3)

        XCTAssertEqual(latest(["2026-12-22", "2026-12-10", "2026-12-02", "2026-11-28"]).window, .month)

        let all = latest(["2026-12-22", "2026-12-10", "2026-11-29", "2026-11-28"])
        XCTAssertEqual(all.window, .allTime)
        XCTAssertEqual(all.nights.count, 4)
    }

    /// With fewer than three, it's all there are, under the closest words that are true of them.
    func testFewNightsAreAllShown() {
        XCTAssertEqual(latest(["2026-12-22"]).window, .lastNight)
        XCTAssertEqual(latest(["2026-12-17"]).window, .week)
        XCTAssertEqual(latest(["2026-12-22", "2026-12-01"]).window, .month)
        XCTAssertEqual(latest(["2026-11-28"]).window, .allTime)
        XCTAssertEqual(latest(["2026-12-22", "2026-11-28"]).nights.count, 2)
        XCTAssertEqual(latest([]), ExploreLatest(window: .allTime, nights: []))
    }

    func testTheNewestNightIsNeverHiddenAndNeverCalledLastNightWhenItIsnt() {
        let l = latest(["2026-12-22", "2026-12-23", "2026-12-22", "2026-12-22"])
        XCTAssertEqual(l.window, .week, "one posted already tonight isn't last night's")
        XCTAssertEqual(l.nights.first?.nightDate, "2026-12-23")
        // A wrong date in the future doesn't change what the rest are called.
        XCTAssertEqual(latest(["2027-06-01", "2026-12-22", "2026-12-22", "2026-12-22"]).window, .lastNight)
        XCTAssertEqual(latest(["2027-06-01"]).window, .allTime)
        XCTAssertEqual(latest([nil]).window, .allTime)
    }

    /// Under the title "last night", every card said "Last night" again.
    func testCardsSayWhenUnlessTheTitleHasSaidIt() {
        let lastNight = latest(["2026-12-22"])
        XCTAssertEqual(lastNight.window, .lastNight)
        XCTAssertFalse(time(lastNight.nights, .lastNight).cardsSayWhen)
        XCTAssertTrue(time(lastNight.nights, .allTime).cardsSayWhen, "the title says no time, so the card does")
        XCTAssertTrue(ExploreNightWords.spoken(lastNight.nights[0], now: wednesday, calendar: nyc).contains("Last night"),
                      "VoiceOver still says it")
        for window in [ExploreTimeWindow.week, .month] { XCTAssertTrue(time(lastNight.nights, window).cardsSayWhen) }
    }

    func testLastNightRunsToSevenInTheMorning() {
        XCTAssertEqual(latest(["2026-12-22"], now: at(12, 24, 2)).window, .lastNight, "2 AM Thursday is still Wednesday")
        XCTAssertEqual(latest(["2026-12-22"], now: at(12, 24, 8)).window, .week)
    }

    func testAMonthStartsOnTheFirst() {
        XCTAssertEqual(ExploreTimeWindow.month.nightDates(now: at(12, 2), calendar: nyc), ["2026-12-01", "2026-12-02"])
        XCTAssertEqual(ExploreTimeWindow.week.nightDates(now: at(12, 2), calendar: nyc)?.count, 7)
        XCTAssertEqual(ExploreTimeWindow.recentNight(now: at(12, 31), calendar: nyc), "2026-12-01")
    }

    func testNewestFirstThenByScore() {
        let nights = [night("nan", "2026-12-22", score: .nan), night("low", "2026-12-22", score: 6.1), night("none", nil),
                      night("old", "2026-12-19", score: 9.9), night("high", "2026-12-22", score: 9.2)]
        XCTAssertEqual(ExploreLatest.newestFirst(nights).map(\.id), ["high", "low", "nan", "old", "none"])
    }

    // MARK: Where they go

    func testPlacesByHowManyFriendsThenByHowRecent() {
        let places = ExploreFriendPlace.make([
            night("a", "2026-12-22", by: "Ava", dante),
            night("b", "2026-12-20", by: "Sam", smalls, dante),
            night("c", "2026-12-21", by: "Sam", smalls),
            night("d", "2026-12-19", by: "Sam", smalls),
        ], in: nil)
        XCTAssertEqual(places.map(\.name), ["Dante", "Smalls"], "two friends beat one who goes a lot")
        XCTAssertEqual(places[0].friends.map(\.name), ["Ava", "Sam"], "the latest to go first")
        XCTAssertEqual(places[1].friends.count, 1, "each friend once")
        XCTAssertEqual(places[1].lastNight, "2026-12-21")
        let recent = ExploreFriendPlace.make([night("a", "2026-12-10", dante), night("b", "2026-12-20", by: "Ava", smalls)], in: nil)
        XCTAssertEqual(recent.map(\.name), ["Smalls", "Dante"])
    }

    func testOnlyFriendsNightsInTheArea() {
        let nights = [night("mine", "2026-12-22", kind: .mine, dante), night("crowd", nil, kind: .crowd, dante),
                      night("sam", "2026-12-22", smalls, lilia)]
        XCTAssertEqual(ExploreFriendPlace.make(nights, in: ExploreHome.manhattan.reach).map(\.name), ["Smalls"],
                       "never yours or the crowd's, and Williamsburg is out of the area")
    }

    func testOneNameIsOnePlaceOnlyWhenItsClose() {
        let door = ExploreStop(name: "smalls ", coordinate: ExploreCoordinate(latitude: 40.7347, longitude: -74.0028))
        let branch = ExploreStop(name: "Smalls", coordinate: ExploreCoordinate(latitude: 40.7259, longitude: -73.9846))
        let places = ExploreFriendPlace.make([night("a", "2026-12-22", smalls), night("b", "2026-12-21", by: "Ava", door),
                                              night("c", "2026-12-20", by: "Nia", branch)], in: nil)
        XCTAssertEqual(places.map { $0.friends.count }, [2, 1])
        XCTAssertEqual(Set(places.map(\.id)).count, 2)
        XCTAssertEqual(places[0].place.area, "West Village")
    }

    func testTheLineIsPlainAndNeverACount() {
        func line(_ names: String...) -> String {
            ExploreFriendPlace.make(names.enumerated().map { ExploreRoute(id: "\($0.offset)", kind: .friend, ownerId: "u\($0.offset)",
                                                                          ownerDisplayName: $0.element, title: "", nightDate: "2026-12-22",
                                                                          stops: [smalls]) }, in: nil)[0].line
        }
        XCTAssertEqual(line("Sam Okafor"), "Sam has been")
        XCTAssertEqual(line("Sam", "Ava"), "Sam and Ava have been")
        XCTAssertEqual(line("Sam", "Ava", "Nia"), "Sam, Ava and Nia have been")
        XCTAssertEqual(line("Sam", "Ava", "Nia", "Jess"), "Sam, Ava and others have been")
        XCTAssertEqual(line(""), "A friend has been")
        XCTAssertEqual(line("Sam", ""), "Sam and others have been")
    }

    // MARK: Suggested spots

    func testSuggestedSpotsYourNeighborhoodFirstWithoutWhatFriendsAlreadyShow() {
        let popular = [ExploreServerModules.HotPlace(name: "Attaboy", coordinate: smalls.coordinate, category: "Drinks")]
        let all = ExploreSuggestions.make(popular: popular, catalog: .newYork, area: "West Village", leaving: ["dante"])
        XCTAssertEqual(all.count, ExploreSuggestions.limit)
        XCTAssertEqual(all.first?.place.name, "Attaboy")
        XCTAssertEqual(all.first?.type, .cocktailBar)
        XCTAssertEqual(all[1].place.area, "West Village")
        XCTAssertFalse(all.contains { $0.id == "dante" })
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertTrue(ExploreSuggestions.make(popular: [], catalog: NightRecommendationCatalog(city: "", recommendations: []),
                                              area: nil).isEmpty)
        XCTAssertTrue(ExploreNeighbourhoods.matches("Financial District", "FiDi"))
    }

    // MARK: Words

    func testTheTitleSaysWhatYoureLookingAt() {
        let nights = [night("sam", "2026-12-22")]
        let some = time(nights, .lastNight), none = time([], .allTime)
        XCTAssertEqual(ExplorePeekCopy.title(some, phase: .loaded), "Last night")
        XCTAssertEqual(ExplorePeekCopy.title(some, phase: .loading), "Last night", "nights already here keep their title")
        // The control and the title never disagree, whatever nights there are.
        for dates in [["2026-12-22"], ["2026-12-22", "2026-12-19"], ["2026-12-03"], ["2026-08-01"]] {
            let friends = dates.map { night($0, $0) }
            for asked in ExploreTimeWindow.allCases {
                let t = time(friends, asked)
                let title = ExplorePeekCopy.title(t, first: .friend, phase: .loaded)
                XCTAssertEqual(title, t.window == .allTime ? "Latest from friends" : t.window.title, "\(dates) \(asked)")
            }
        }
        XCTAssertEqual(ExplorePeekCopy.spokenTitle(some, phase: .loaded), "Your friends' nights, last night")
        XCTAssertEqual(ExplorePeekCopy.title(none, phase: .loading), ExplorePeekCopy.loadingTitle)
        XCTAssertEqual(ExplorePeekCopy.title(none, phase: .loaded), "Where your friends go")
        XCTAssertEqual(ExplorePeekCopy.title(none, first: .pick, phase: .loaded), "Nights to try")
        XCTAssertEqual(ExplorePeekCopy.title(none, first: .crowd, phase: .failed), "Nights to try")
        XCTAssertEqual(ExplorePeekCopy.title(none, first: .mine, phase: .loaded), "Your nights around here")
        XCTAssertEqual(ExplorePeekCopy.title(time([], own: [night("me", "2026-12-22", kind: .mine)], .week), first: .mine, phase: .loaded),
                       "This week")
        XCTAssertEqual(ExploreTimeWindow.allCases.map(\.title), ["Last night", "This week", "This month", "All time"])
        XCTAssertEqual(ExplorePeekCopy.spokenTitle(time(nights, .allTime), phase: .loaded), "Latest from friends")
        // Everything that can be a heading on the page at once.
        let headings = [ExplorePeekCopy.latestTitle, ExplorePeekCopy.picksTitle, ExplorePeekCopy.ownTitle, ExplorePeekCopy.loadingTitle,
                        ExplorePeekCopy.picksShelfTitle] + ExploreSection.allCases.map(\.title) + ExploreTimeWindow.allCases.map(\.title)
        XCTAssertEqual(Set(headings.map { $0.lowercased() }).count, headings.count, "no two the same")
        for line in [ExplorePeekCopy.latestTitle, ExplorePeekCopy.emptyLine, ExplorePeekCopy.placesTitle, ExplorePeekCopy.picksTitle,
                     ExplorePeekCopy.picksShelfTitle, ExplorePeekCopy.ownTitle,
                     ExplorePeekCopy.loadingTitle, ExplorePeekCopy.loadFailedLine] + ExploreTimeWindow.allCases.map(\.title) {
            XCTAssertNil(line.range(of: #"\d|tonight|quiet|enough"#, options: [.regularExpression, .caseInsensitive]), line)
        }
    }

    /// What the title hasn't said, and nothing when it has.
    func testTheLineUnderTheTitleSaysWhoseNightsTheyAre() {
        let sam = night("sam", "2026-12-22"), pick = night("pick", nil, kind: .pick), mine = night("me", "2026-12-22", kind: .mine)
        func line(_ friends: [ExploreRoute], own: [ExploreRoute] = [], asked: ExploreTimeWindow = .allTime,
                  row: [ExploreRoute]) -> String? {
            ExplorePeekCopy.subtitle(time(friends, own: own, asked), row: row)
        }
        XCTAssertEqual(line([sam], asked: .lastNight, row: [sam]), "Your friends' nights")
        XCTAssertEqual(line([sam], asked: .lastNight, row: [sam, pick]), "Your friends' nights, then some to try")
        let old = night("old", "2026-08-01")
        XCTAssertNil(line([old], row: [old]), "the title has said whose")
        XCTAssertEqual(line([old], row: [old, pick]), "And some nights to try")
        XCTAssertEqual(line([old], asked: .lastNight, row: [old]), "None from last night, so this goes further back")
        XCTAssertNil(line([], row: [pick]), "each card says it's suggested")
        XCTAssertNil(line([], own: [mine], row: [mine]))
        XCTAssertEqual(line([], own: [mine], asked: .week, row: [mine]), "Your nights")
        XCTAssertEqual(line([], own: [night("me", "2026-08-01", kind: .mine)], asked: .week, row: [pick]),
                       "None of yours from this week, so the map goes further back")
        XCTAssertNil(line([], row: []))
        XCTAssertNil(line([], asked: .week, row: [pick]), "nothing from any time: nothing to say about it")
    }

    // MARK: The time control

    private func time(_ friends: [ExploreRoute], own: [ExploreRoute] = [], _ asked: ExploreTimeWindow) -> ExploreTimeFilter {
        ExploreTimeFilter.make(friends: friends, own: own, asked: asked, now: wednesday, calendar: nyc)
    }

    func testItOpensOnEverythingWithTheLatestLeading() {
        let t = time([night("a", "2026-12-22"), night("b", "2026-12-22"), night("c", "2026-12-22"), night("old", "2026-06-01")],
                     own: [night("me", "2025-03-01", kind: .mine)], .allTime)
        XCTAssertFalse(t.isWidened)
        XCTAssertEqual(t.friends.count, 4)
        XCTAssertEqual(t.own.count, 1)
        XCTAssertEqual(t.latest.window, .lastNight)
    }

    func testAPickedTimeFiltersYoursAndTheirsAndKeepsEvenOneNight() {
        let t = time([night("a", "2026-12-22"), night("b", "2026-12-19"), night("c", nil)],
                     own: [night("me", "2026-12-22", kind: .mine), night("mine", "2026-12-19", kind: .mine)], .lastNight)
        XCTAssertEqual(t.window, .lastNight)
        XCTAssertEqual(t.latest.nights.map(\.id), ["a"])
        XCTAssertEqual(t.own.map(\.id), ["me"])
        // The title is the time you picked, even when last night alone had enough.
        let week = time((0..<3).map { night("n\($0)", "2026-12-22") } + [night("b", "2026-12-19")], .week)
        XCTAssertEqual(week.latest.window, .week)
        XCTAssertEqual(week.latest.nights.count, 4)
    }

    func testATimeWithNothingOpensUpToTheNextThatHasSomething() {
        XCTAssertEqual(time([night("a", "2026-12-19"), night("old", "2026-12-02")], .lastNight).window, .week)
        XCTAssertEqual(time([night("a", "2026-12-02")], .lastNight).window, .month)
        let old = time([night("a", "2026-05-02")], own: [night("me", "2026-12-22", kind: .mine)], .month)
        XCTAssertEqual(old.window, .allTime)
        XCTAssertTrue(old.isWidened)
        XCTAssertEqual(old.own.count, 1)
        // With no friends' nights, yours decide.
        XCTAssertEqual(time([], own: [night("me", "2026-12-19", kind: .mine)], .lastNight).window, .week)
        XCTAssertEqual(time([], .lastNight).window, .allTime)
    }

    func testTheMapAndTheSheetFollowTheTime() {
        let modules = ExploreServerModules(heat: [.init(coordinate: lilia.coordinate, strength: 3)],
                                           crowdRoutes: [.init(stops: [dante, smalls], bucket: "10+", title: "Crowd")])
        func made(_ window: ExploreTimeWindow) -> ExploreRouteLists {
            ExploreRouteLists(friends: [night("a", "2026-12-22", smalls), night("old", "2026-08-01", by: "Ava", dante)],
                              own: [night("me", "2026-06-01", kind: .mine, lilia)], picks: [pick], modules: modules,
                              now: wednesday, window: window, calendar: nyc)
        }
        let last = made(.lastNight), all = made(.allTime)
        XCTAssertEqual(last.browse.map(\.kind), [.friend, .crowd, .pick], "suggested ones still fill the row")
        XCTAssertEqual(last.places.map(\.name), ["Smalls"])
        XCTAssertEqual(last.highlights.flatMap(\.routeIds), ["a"], "no older night, and none of the month's crowd")
        XCTAssertTrue(last.yours.isEmpty)
        XCTAssertFalse(last.allIds.contains("old"))
        XCTAssertEqual(last.own.map(\.id), ["me"], "home is still where you go out")
        XCTAssertEqual(Set(all.places.map(\.name)), ["Smalls", "Dante"])
        XCTAssertTrue(all.yours.isEmpty, "yours are on Lists and your profile")
        XCTAssertFalse(all.allIds.contains("me"))
        XCTAssertFalse(all.highlights.contains { $0.isYours })
        XCTAssertTrue(all.hasTime)
        XCTAssertFalse(lists([], picks: [pick]).hasTime, "nothing to choose between")
    }

    func testTheSmallCardsWords() {
        let crawl = ExploreRoute(id: "x", kind: .friend, ownerDisplayName: "Sam Okafor", title: "WV Holiday Bar Crawl",
                                 nightDate: "2026-12-22", stops: [dante, smalls, lilia], withLine: "Maya")
        XCTAssertEqual(ExploreNightWords.byline(crawl, saysWhen: true, now: wednesday, calendar: nyc), "Sam · Last night · with Maya")
        XCTAssertEqual(ExploreNightWords.byline(crawl, saysWhen: false, now: wednesday, calendar: nyc), "Sam with Maya")
        XCTAssertEqual(ExploreNightWords.byline(crawl, saysWhen: true, saysWith: false, now: wednesday, calendar: nyc), "Sam · Last night")
        let mine = night("me", "2026-12-22", kind: .mine)
        XCTAssertEqual(ExploreNightWords.byline(mine, saysWhen: false, now: wednesday, calendar: nyc), "You · Last night",
                       "only a friend's card leaves it to the title")
        XCTAssertEqual(ExploreNightWords.stopsLine(crawl), "Dante, then Smalls")
        XCTAssertEqual(ExploreNightWords.stopsLine(ExploreRoute(id: "x", kind: .friend, title: "", stops: [])), "")
    }

    // MARK: The row and the list

    private func lists(_ friends: [ExploreRoute], own: [ExploreRoute] = [], picks: [ExploreRoute] = [], crowd: Bool = false,
                       loaded: Bool = true) -> ExploreRouteLists {
        let modules = crowd ? ExploreServerModules(crowdRoutes: [.init(stops: [dante, smalls], bucket: "10+", title: "Crowd")]) : .none
        return ExploreRouteLists(friends: friends, own: own, picks: picks, modules: modules, now: wednesday,
                                 reach: ExploreHome.manhattan.reach, loaded: loaded, calendar: nyc)
    }

    private var pick: ExploreRoute { night("pick", nil, kind: .pick, dante, smalls) }

    func testEnoughFriendsNightsAreTheWholeRowAndTheListHasTheOnesBefore() {
        let l = lists([night("a", "2026-12-22"), night("b", "2026-12-22"), night("c", "2026-12-22"), night("old", "2026-12-02"),
                       night("older", "2026-11-28")], own: [night("me", "2026-12-20", kind: .mine)], picks: [pick], crowd: true)
        XCTAssertEqual(l.browse.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(l.people.map(\.id), ["old", "older"], "not the row's again")
        XCTAssertEqual(l.opening?.id, "a")
        XCTAssertEqual(l.pager(for: "older").map(\.id), ["old", "older"])
        XCTAssertEqual(l.pager(for: "pick").map(\.id), ["pick"])
        XCTAssertEqual(l.pager(for: nil).map(\.id), ["a", "b", "c"])
        for id in ["old", "pick"] { XCTAssertTrue(l.allIds.contains(id), "\(id) opens on the map") }
        XCTAssertFalse(l.allIds.contains("me"), "your own nights aren't on Explore")
    }

    func testAFewFriendsNightsLeadAndSuggestedOnesFollow() {
        let l = lists([night("a", "2026-12-22")], own: [night("me", "2026-12-20", kind: .mine)], picks: [pick], crowd: true)
        XCTAssertEqual(l.browse.map(\.kind), [.friend, .crowd, .pick])
        XCTAssertEqual(l.people.map(\.id), ["a"])
        XCTAssertEqual(l.latest.nights.map(\.id), ["a"], "the title is still only about hers")
    }

    func testABrandNewAccountHasNightsToOpen() {
        let l = lists([], picks: [pick])
        XCTAssertEqual(l.browse.map(\.id), ["pick"])
        XCTAssertEqual(l.opening?.id, "pick")
        XCTAssertTrue(l.people.isEmpty && l.places.isEmpty && l.yours.isEmpty)
        XCTAssertTrue(l.highlights.isEmpty, "a suggestion never lights the map")
        XCTAssertTrue(lists([], picks: [pick], loaded: false).browse.isEmpty, "not before your friends' nights can have come")
        let nothing = lists([])
        XCTAssertNil(nothing.opening)
        XCTAssertTrue(nothing.pager(for: "gone").isEmpty)
    }

    /// Explore is everyone else's nights (Noah, Dec 27). Yours choose the area, and show only where there would
    /// be nothing else.
    func testWithYourOwnNightsTheMapOpensOnYourArea() {
        let mine = [night("trip", "2026-12-21", kind: .mine, ExploreStop(name: "Broken Shaker", coordinate: ExploreCoordinate(latitude: 25.79, longitude: -80.13))),
                    night("me", "2026-12-20", kind: .mine), night("old", "2026-10-01", kind: .mine)]
        let l = lists([], own: mine, picks: [pick])
        XCTAssertEqual(l.opening?.id, "pick", "nothing glows: a suggested route, not empty streets")
        XCTAssertEqual(l.browse.map(\.id), ["pick"])
        XCTAssertEqual(l.allIds, ["pick"])
        XCTAssertTrue(l.yours.isEmpty && l.highlights.isEmpty)
        XCTAssertFalse(l.hasTime, "nothing of a friend's to choose between")
        XCTAssertEqual(l.own.count, 3, "still known, for the area")
        let lit = ExploreRouteLists(friends: [], own: mine, picks: [pick],
                                    modules: ExploreServerModules(heat: [.init(coordinate: dante.coordinate, strength: 3)]),
                                    now: wednesday, reach: ExploreHome.manhattan.reach, calendar: nyc)
        XCTAssertNil(lit.opening, "with a glow to look at, it opens on where you go out")
        XCTAssertTrue(lists([], own: mine, loaded: false).allIds.isEmpty, "not before others' nights can have come")
        // Where Lore has nothing to suggest, the row is your own nights around here.
        let away = lists([], own: mine)
        XCTAssertEqual(away.yours.map(\.id), ["trip", "me", "old"])
        XCTAssertEqual(away.browse.map(\.id), ["me", "old"])
        XCTAssertEqual(away.opening?.id, "me")
    }

    func testSuggestedNightsStartNearestFirst() {
        let near = night("near", nil, kind: .pick, dante), far = night("far", nil, kind: .pick, lilia)
        let none = ExploreRoute(id: "none", kind: .pick, title: "", stops: [])
        XCTAssertEqual(ExploreRouteLists.nearestFirst([none, far, near], to: smalls.coordinate).map(\.id), ["near", "far", "none"])
        XCTAssertEqual(ExploreRouteLists.nearestFirst([far, near], to: nil).map(\.id), ["far", "near"])
    }

    func testTheCardInOneSentence() {
        let crawl = ExploreRoute(id: "x", kind: .friend, ownerDisplayName: "Sam Okafor", title: "WV Holiday Bar Crawl",
                                 nightDate: "2026-12-22", stops: [dante, smalls], withLine: "Maya")
        XCTAssertEqual(ExploreNightWords.spoken(crawl, now: wednesday, calendar: nyc),
                       "Sam with Maya, Last night. WV Holiday Bar Crawl. Dante, then Smalls.")
        XCTAssertEqual(ExploreNightWords.owner(ExploreRoute(id: "x", kind: .friend, title: "", stops: [])), "A friend")
    }
}
