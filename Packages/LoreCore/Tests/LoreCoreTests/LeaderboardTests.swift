import XCTest
@testable import LoreCore

final class LeaderboardTests: XCTestCase {

    // MARK: Helpers

    private func person(_ id: String, me: Bool = false) -> LeaderboardPerson {
        LeaderboardPerson(id: id, username: id, isMe: me)
    }

    private func tally(nights: Int, scored: Int = 0, average: Double = 0) -> LeaderboardTally {
        LeaderboardTally(nights: nights, scoredNights: scored, scoreSum: average * Double(scored))
    }

    private func night(_ owner: String, _ score: Double?, date: String? = nil) -> SBLeaderboardNight {
        SBLeaderboardNight(id: UUID().uuidString, userId: owner, score: score, date: date)
    }

    /// The threshold pinned, so a change to the default cannot move these results.
    private var config: RankingConfig {
        var c = RankingConfig.standard
        c.minRankedBeforeScores = 10
        c.scoreDecimalPlaces = 1
        return c
    }

    private func names(_ entries: [LeaderboardEntry]) -> [String] { entries.map { $0.person.id } }
    private func ranks(_ entries: [LeaderboardEntry]) -> [Int?] { entries.map { $0.rank } }

    // MARK: Tallies

    func testTalliesCountEveryNightAndOnlyAverageScoredOnes() {
        let t = Leaderboard.tallies([night("A", 8.0), night("a", nil), night("a", 6.0), night("b", nil)])
        XCTAssertEqual(t["a"], LeaderboardTally(nights: 3, scoredNights: 2, scoreSum: 14.0))
        XCTAssertEqual(t["b"], LeaderboardTally(nights: 1, scoredNights: 0, scoreSum: 0))
        XCTAssertNil(t["A"], "owners are keyed by lowercased id")
    }

    // MARK: Nights logged

    func testNightsBoardSortsMostNightsFirst() {
        let board = Leaderboard.standings(
            people: [person("me", me: true), person("maya"), person("sam")],
            tallies: ["me": tally(nights: 3), "maya": tally(nights: 7), "sam": tally(nights: 5)],
            metric: .nights, config: config)
        XCTAssertEqual(names(board), ["maya", "sam", "me"])
        XCTAssertEqual(ranks(board), [1, 2, 3])
    }

    func testTiesShareAPlaceAndTheNextPlaceIsSkipped() {
        let board = Leaderboard.standings(
            people: [person("zed"), person("amy"), person("me", me: true), person("bo")],
            tallies: ["zed": tally(nights: 4), "amy": tally(nights: 4),
                      "me": tally(nights: 9), "bo": tally(nights: 1)],
            metric: .nights, config: config)
        XCTAssertEqual(names(board), ["me", "amy", "zed", "bo"])
        XCTAssertEqual(ranks(board), [1, 2, 2, 4])
    }

    func testSomeoneWithNoNightsStaysOnTheBoardWithoutAPlace() {
        let board = Leaderboard.standings(
            people: [person("me", me: true), person("maya")],
            tallies: ["maya": tally(nights: 2)],
            metric: .nights, config: config)
        XCTAssertEqual(names(board), ["maya", "me"])
        XCTAssertEqual(ranks(board), [1, nil])
        XCTAssertEqual(board.last?.nights, 0)
        XCTAssertTrue(board.last?.person.isMe == true, "the signed-in user is always listed")
    }

    func testAPersonListedTwiceIsCountedOnce() {
        let board = Leaderboard.standings(
            people: [person("me", me: true), person("maya"), person("maya")],
            tallies: ["maya": tally(nights: 2), "me": tally(nights: 1)],
            metric: .nights, config: config)
        XCTAssertEqual(names(board), ["maya", "me"])
    }

    // MARK: Avg night

    func testAverageBoardOnlyPlacesPeopleWithEnoughScoredNights() {
        let board = Leaderboard.standings(
            people: [person("me", me: true), person("maya"), person("sam")],
            tallies: ["me": tally(nights: 12, scored: 12, average: 7.0),
                      "maya": tally(nights: 1, scored: 1, average: 10.0),   // one Loved night
                      "sam": tally(nights: 20, scored: 10, average: 8.0)],
            metric: .average, config: config)
        XCTAssertEqual(names(board), ["sam", "me", "maya"])
        XCTAssertEqual(ranks(board), [1, 2, nil])
        XCTAssertNil(board.last?.average, "a single 10.0 is not an average worth ranking")
    }

    func testAveragesThatShowTheSameNumberTie() {
        let board = Leaderboard.standings(
            people: [person("b"), person("a")],
            tallies: ["a": tally(nights: 10, scored: 10, average: 8.42),
                      "b": tally(nights: 10, scored: 10, average: 8.38)],
            metric: .average, config: config)
        XCTAssertEqual(names(board), ["a", "b"])
        XCTAssertEqual(ranks(board), [1, 1])
        XCTAssertEqual(board.map { $0.average }, [8.4, 8.4])
    }

    // MARK: This month

    func testOnlyNightsDatedThisMonthAreCounted() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US")
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28))!
        let kept = Leaderboard.nights([
            night("a", 8.0, date: "2026-12-01"),
            night("a", 6.0, date: "2026-11-30"),
            night("b", nil, date: "2026-12-28"),
            night("b", 9.0, date: "2027-01-01"),
            night("c", 7.0),
        ], inMonthOf: december, calendar: calendar)
        XCTAssertEqual(kept.map(\.userId), ["a", "b"])
        XCTAssertEqual(Leaderboard.monthKey(for: december, calendar: calendar), "2026-12")
        XCTAssertEqual(Leaderboard.monthName(for: december, calendar: calendar), "December")
    }

    func testAMonthWithNoNightsLeavesEveryoneUnplaced() {
        let board = Leaderboard.standings(
            people: [person("me", me: true), person("maya")],
            tallies: [:],
            metric: .nights, config: config)
        XCTAssertEqual(names(board), ["maya", "me"])
        XCTAssertEqual(ranks(board), [nil, nil])
    }

    func testThresholdOfZeroStillNeedsOneScoredNight() {
        var c = config
        c.minRankedBeforeScores = 0
        XCTAssertEqual(Leaderboard.scoredNightsToPlace(config: c), 1)
        let board = Leaderboard.standings(
            people: [person("a"), person("b")],
            tallies: ["a": tally(nights: 3), "b": tally(nights: 1, scored: 1, average: 5.0)],
            metric: .average, config: c)
        XCTAssertEqual(ranks(board), [1, nil])
        XCTAssertEqual(names(board), ["b", "a"])
    }
}
