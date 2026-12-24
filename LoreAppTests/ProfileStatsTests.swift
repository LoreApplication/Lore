import XCTest
import LoreCore
@testable import LoreApp

/// Profile stats, week streaks and Year in Review. Uses a fixed UTC Gregorian calendar
/// so results don't depend on the machine's time zone or locale.
final class ProfileStatsTests: XCTestCase {

    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 1
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func stop(_ name: String, star: Bool = false, score: Double? = nil) -> StatStop {
        StatStop(name: name, category: .dinner, subtype: nil, area: nil, highlight: star, score: score)
    }

    private func night(_ id: String, person: String = "Ben", day d: Date? = nil,
                       score: Double? = nil, stops: [StatStop] = []) -> StatNight {
        StatNight(id: "local:\(id)", nightId: id, title: "Night \(id)", person: person,
                  date: "", day: d, score: score, stops: stops)
    }

    // MARK: statDay

    func testStatDayReadsTheLeadingISODate() {
        let d = statDay("2026-12-08")
        XCTAssertNotNil(d)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d!)
        XCTAssertEqual([c.year, c.month, c.day], [2026, 12, 8])
        XCTAssertNotNil(statDay("2024-02-29T23:30:00Z"))
    }

    func testStatDayRejectsShortOrInformalDates() {
        for s in ["May 3", "", "2026-12", "26-12-08"] { XCTAssertNil(statDay(s), s) }
    }

    // MARK: NightStats

    func testAverageAndRankingSkipUnscoredNights() {
        let s = NightStats(nights: [night("a", score: 8), night("b"), night("c", score: 6)],
                           now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(s.avg ?? -1, 7, accuracy: 0.0001)
        XCTAssertEqual(s.ranked.map(\.nightId), ["a", "c"])
        XCTAssertEqual(s.scoredCount, 2)
        XCTAssertEqual(s.nightCount, 3)
        XCTAssertEqual(s.best?.nightId, "a")
    }

    func testTiedScoresKeepTheirIncomingOrder() {
        let s = NightStats(nights: [night("first", score: 7), night("second", score: 7)],
                           now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(s.ranked.map(\.nightId), ["first", "second"])
    }

    func testNoScoresMeansNoAverage() {
        let s = NightStats(nights: [night("a")], now: day(2026, 12, 8), calendar: cal)
        XCTAssertNil(s.avg)
        XCTAssertTrue(s.ranked.isEmpty)
    }

    /// "Sam and Nia" was counted as one person of that name, so Sam's nights were split up.
    func testEachPersonOnANightIsCounted() {
        let s = NightStats(nights: [night("a", person: "Sam and Nia", score: 8),
                                    night("b", person: "Sam", score: 6),
                                    night("c", person: "Sam, Nia and 2 more", score: 7),
                                    night("d", person: "")],
                           now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: s.people.map { ($0.name, $0.nights) }), ["Sam": 3, "Nia": 2])
    }

    func testPeopleGroupCaseAndSpaceInsensitively() {
        let s = NightStats(nights: [night("a", person: "Ben", score: 8),
                                    night("b", person: " ben ", score: 6),
                                    night("c", person: "Sam")],
                           now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(s.people.first?.nights, 2)
        XCTAssertEqual(s.people.first?.avg ?? -1, 7, accuracy: 0.0001)
        XCTAssertEqual(s.people.count, 2)
    }

    func testBlankPersonIsNotCounted() {
        let s = NightStats(nights: [night("a", person: "   ")], now: day(2026, 12, 8), calendar: cal)
        XCTAssertTrue(s.people.isEmpty)
    }

    func testSamePlaceTwiceInOneNightIsOneVisit() {
        let n1 = night("a", stops: [stop("Tacos", star: true), stop("tacos ", star: true)])
        let n2 = night("b", stops: [stop("Tacos")])
        let s = NightStats(nights: [n1, n2], now: day(2026, 12, 8), calendar: cal)
        let tacos = s.places.first { $0.id == "tacos" }
        XCTAssertEqual(tacos?.visits, 2)
        XCTAssertEqual(tacos?.highlights, 1)
        XCTAssertEqual(s.catCounts[.dinner], 3)
        XCTAssertEqual(s.spotCount, 1)
    }

    func testBandCountsUseTheScoreBands() {
        let s = NightStats(nights: [night("a", score: 9), night("b", score: 5), night("c", score: 1)],
                           now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(s.bandCounts[.loved], 1)
        XCTAssertEqual(s.bandCounts[.fine], 1)
        XCTAssertEqual(s.bandCounts[.meh], 1)
    }

    // MARK: Week streaks

    func testStreakCountsConsecutiveWeeksBackFromNow() {
        // Sundays 3 weeks in a row, ending this week.
        let days = [day(2026, 11, 22), day(2026, 11, 29), day(2026, 12, 6)]
        let r = NightStats.weekStreaks(days: days, now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(r?.current, 3)
        XCTAssertEqual(r?.longest, 3)
    }

    func testStreakSurvivesAnOpenWeek() {
        // Nothing yet this week, but last week counts while this one is still open.
        let r = NightStats.weekStreaks(days: [day(2026, 11, 30)], now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(r?.current, 1)
    }

    func testGapEndsTheCurrentStreakButKeepsTheLongest() {
        let days = [day(2026, 10, 4), day(2026, 10, 11), day(2026, 10, 18), day(2026, 12, 6)]
        let r = NightStats.weekStreaks(days: days, now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(r?.current, 1)
        XCTAssertEqual(r?.longest, 3)
    }

    func testTwoNightsInOneWeekCountOnce() {
        let r = NightStats.weekStreaks(days: [day(2026, 12, 6), day(2026, 12, 8)], now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(r?.current, 1)
        XCTAssertEqual(r?.longest, 1)
    }

    func testNoDatesMeansNoStreak() {
        XCTAssertNil(NightStats.weekStreaks(days: [], now: day(2026, 12, 8), calendar: cal))
    }

    /// Until 7 AM on the first day of a week, the night still going belongs to the week before.
    /// Sunday Dec 6, 2026 starts a week in this Sunday-first calendar. At 3 AM Saturday's night
    /// isn't over, so a streak that reached the week before it is still alive; from 7 AM it isn't.
    func testStreakFollowsTheNightNotTheClockBeforeSevenAM() {
        let days = [day(2026, 11, 28)]   // Saturday, the week of Nov 22
        let at3AM = day(2026, 12, 6).addingTimeInterval(3 * 3600)
        let at7AM = day(2026, 12, 6).addingTimeInterval(7 * 3600)
        XCTAssertEqual(NightStats.weekStreaks(days: days, now: at3AM, calendar: cal)?.current, 1)
        XCTAssertEqual(NightStats.weekStreaks(days: days, now: at7AM, calendar: cal)?.current, 0)
    }

    func testStreakCrossesNewYear() {
        let days = [day(2025, 12, 28), day(2026, 1, 4)]
        let r = NightStats.weekStreaks(days: days, now: day(2026, 1, 5), calendar: cal)
        XCTAssertEqual(r?.current, 2)
    }

    // MARK: Year in review

    func testYearOnlyCountsNightsFromThatYear() {
        let nights = [night("a", day: day(2025, 12, 31), score: 9), night("b", day: day(2026, 1, 1), score: 7),
                      night("undated", score: 10)]
        let y = YearReview(year: 2026, nights: nights, now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(y.stats.nights.map(\.nightId), ["b"])
        XCTAssertEqual(y.monthCounts[0], 1)
        XCTAssertEqual(y.monthCounts.reduce(0, +), 1)
    }

    func testBusiestMonthIsNilOnATie() {
        let nights = [night("a", day: day(2026, 3, 1)), night("b", day: day(2026, 5, 1))]
        XCTAssertNil(YearReview(year: 2026, nights: nights, now: day(2026, 12, 8), calendar: cal).busiestMonth)
        let more = nights + [night("c", day: day(2026, 5, 9))]
        XCTAssertEqual(YearReview(year: 2026, nights: more, now: day(2026, 12, 8), calendar: cal).busiestMonth, 4)
    }

    func testRoughOneNeedsFourScoredNightsAndALowScore() {
        let three = [night("a", day: day(2026, 1, 1), score: 9), night("b", day: day(2026, 1, 2), score: 8),
                     night("c", day: day(2026, 1, 3), score: 2)]
        XCTAssertNil(YearReview(year: 2026, nights: three, now: day(2026, 12, 8), calendar: cal).roughOne)
        let four = three + [night("d", day: day(2026, 1, 4), score: 7)]
        XCTAssertEqual(YearReview(year: 2026, nights: four, now: day(2026, 12, 8), calendar: cal).roughOne?.nightId, "c")
    }

    func testLongestItineraryNeedsThreeStops() {
        let short = night("a", day: day(2026, 2, 1), stops: [stop("x"), stop("y")])
        let long = night("b", day: day(2026, 2, 2), stops: [stop("x"), stop("y"), stop("z")])
        XCTAssertNil(YearReview(year: 2026, nights: [short], now: day(2026, 12, 8), calendar: cal).longestItinerary)
        XCTAssertEqual(YearReview(year: 2026, nights: [short, long], now: day(2026, 12, 8), calendar: cal)
            .longestItinerary?.nightId, "b")
    }

    func testYearsAlwaysIncludeThisYearNewestFirst() {
        let ys = YearReview.years(for: [night("a", day: day(2024, 6, 1))], now: day(2026, 12, 8), calendar: cal)
        XCTAssertEqual(ys, [2026, 2024])
    }

    /// 3 AM on January 1 is still New Year's Eve's night, so still last year; 7 AM is the new year.
    func testThisYearFollowsTheNightUntilSevenAM() {
        let at3AM = day(2027, 1, 1).addingTimeInterval(3 * 3600)
        let at7AM = day(2027, 1, 1).addingTimeInterval(7 * 3600)
        XCTAssertEqual(YearReview.years(for: [], now: at3AM, calendar: cal), [2026])
        XCTAssertEqual(YearReview.years(for: [], now: at7AM, calendar: cal), [2027])
        let nights = [night("a", day: day(2026, 12, 31)), night("b", day: day(2027, 1, 1))]
        XCTAssertEqual(YearReview.defaultYear(for: nights, now: at3AM, calendar: cal), 2026)
        XCTAssertEqual(YearReview.defaultYear(for: nights, now: at7AM, calendar: cal), 2027)
    }

    func testDefaultYearFallsBackInEarlyJanuary() {
        let nights = [night("a", day: day(2025, 12, 20))]
        XCTAssertEqual(YearReview.defaultYear(for: nights, now: day(2026, 1, 2), calendar: cal), 2025)
        XCTAssertEqual(YearReview.defaultYear(for: nights + [night("b", day: day(2026, 1, 1))],
                                              now: day(2026, 1, 2), calendar: cal), 2026)
        XCTAssertEqual(YearReview.defaultYear(for: [], now: day(2026, 1, 2), calendar: cal), 2026)
    }
}
