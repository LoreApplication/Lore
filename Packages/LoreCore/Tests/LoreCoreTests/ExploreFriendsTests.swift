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

        let lately = latest(["2026-12-22", "2026-12-10", "2026-11-29", "2026-11-28"])
        XCTAssertEqual(lately.window, .lately)
        XCTAssertEqual(lately.nights.count, 4)
    }

    /// With fewer than three, it's all there are, under the closest words that are true of them.
    func testFewNightsAreAllShown() {
        XCTAssertEqual(latest(["2026-12-22"]).window, .lastNight)
        XCTAssertEqual(latest(["2026-12-17"]).window, .week)
        XCTAssertEqual(latest(["2026-12-22", "2026-12-01"]).window, .month)
        XCTAssertEqual(latest(["2026-11-28"]).window, .lately)
        XCTAssertEqual(latest(["2026-12-22", "2026-11-28"]).nights.count, 2)
        XCTAssertEqual(latest([]), ExploreLatest(window: .lately, nights: []))
    }

    func testTheNewestNightIsNeverHiddenAndNeverCalledLastNightWhenItIsnt() {
        let l = latest(["2026-12-22", "2026-12-23", "2026-12-22", "2026-12-22"])
        XCTAssertEqual(l.window, .week, "one posted already tonight isn't last night's")
        XCTAssertEqual(l.nights.first?.nightDate, "2026-12-23")
        // A wrong date in the future doesn't change what the rest are called.
        XCTAssertEqual(latest(["2027-06-01", "2026-12-22", "2026-12-22", "2026-12-22"]).window, .lastNight)
        XCTAssertEqual(latest(["2027-06-01"]).window, .lately)
        XCTAssertEqual(latest([nil]).window, .lately)
    }

    /// Under the title "last night", every card said "Last night" again.
    func testCardsSayWhenUnlessTheTitleHasSaidIt() {
        let lastNight = latest(["2026-12-22"])
        XCTAssertEqual(lastNight.window, .lastNight)
        XCTAssertFalse(lastNight.cardsSayWhen)
        XCTAssertTrue(ExploreNightWords.spoken(lastNight.nights[0], now: wednesday, calendar: nyc).contains("Last night"),
                      "VoiceOver still says it")
        for dates in [["2026-12-22", "2026-12-20"], ["2026-12-22", "2026-12-10"], ["2026-11-20"]] {
            XCTAssertTrue(latest(dates).cardsSayWhen, "\(latest(dates).window)")
        }
    }

    func testLastNightRunsToSevenInTheMorning() {
        XCTAssertEqual(latest(["2026-12-22"], now: at(12, 24, 2)).window, .lastNight, "2 AM Thursday is still Wednesday")
        XCTAssertEqual(latest(["2026-12-22"], now: at(12, 24, 8)).window, .week)
    }

    func testAMonthStartsOnTheFirst() {
        XCTAssertEqual(ExploreTimeWindow.month.nightDates(now: at(12, 2), calendar: nyc), ["2026-12-01", "2026-12-02"])
        XCTAssertEqual(ExploreTimeWindow.week.nightDates(now: at(12, 2), calendar: nyc)?.count, 7)
        XCTAssertEqual(ExploreTimeWindow.earliestNight(now: at(12, 31), calendar: nyc), "2026-12-01", "a whole month is loaded")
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

    func testOneRowOfSuggestionsYourNeighborhoodFirstWithoutWhatFriendsAlreadyShow() {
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
        let some = latest(["2026-12-22"]), none = latest([])
        XCTAssertEqual(ExplorePeekCopy.title(some, phase: .loaded), "Last night")
        XCTAssertEqual(ExplorePeekCopy.title(some, phase: .loading), "Last night", "nights already here keep their title")
        XCTAssertEqual(ExplorePeekCopy.spokenTitle(some, phase: .loaded), "Your friends' nights, last night")
        XCTAssertEqual(ExplorePeekCopy.title(none, phase: .loading), ExplorePeekCopy.loadingTitle)
        XCTAssertEqual(ExplorePeekCopy.title(none, phase: .loaded), "Where your friends go")
        XCTAssertEqual(ExploreTimeWindow.allCases.map(\.title), ["Last night", "This week", "This month", "Lately"])
        for line in [ExplorePeekCopy.emptyLine, ExplorePeekCopy.placesTitle, ExplorePeekCopy.suggestionsTitle,
                     ExplorePeekCopy.loadingTitle, ExplorePeekCopy.loadFailedLine] + ExploreTimeWindow.allCases.map(\.title) {
            XCTAssertNil(line.range(of: #"\d|tonight|quiet|enough"#, options: [.regularExpression, .caseInsensitive]), line)
        }
    }

    func testTheCardInOneSentence() {
        let crawl = ExploreRoute(id: "x", kind: .friend, ownerDisplayName: "Sam Okafor", title: "WV Holiday Bar Crawl",
                                 nightDate: "2026-12-22", stops: [dante, smalls], withLine: "Maya")
        XCTAssertEqual(ExploreNightWords.spoken(crawl, now: wednesday, calendar: nyc),
                       "Sam with Maya, Last night. WV Holiday Bar Crawl. Dante, then Smalls.")
        XCTAssertEqual(ExploreNightWords.owner(ExploreRoute(id: "x", kind: .friend, title: "", stops: [])), "A friend")
    }
}
