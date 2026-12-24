import Foundation
import XCTest
@testable import LoreCore

/// Nights you've seen, shown again once the feed's new ones run out (`SeenAgain`). Offline, on
/// fixed days, made-up people.
final class SeenAgainTests: XCTestCase {

    private let today = "2026-12-19"

    private func night(_ id: String, _ owner: String, _ date: String = "2026-11-10", mine: Bool = false, there: Bool = false,
                       together: Int = 0, photos: Int = 0, news: SeenAgainNews? = nil, since: Int? = nil) -> SeenAgainNight {
        SeenAgainNight(id: id, ownerId: owner, nightDate: date, isMine: mine, wasThere: there, nightsTogether: together,
                       photos: photos, news: news, daysSinceSeen: since)
    }

    private func some(_ count: Int, _ owner: String) -> [SeenAgainNight] {
        (0..<count).map { night("\(owner)\($0)", owner) }
    }

    /// A night's points without the day's shuffle.
    private func reasons(_ n: SeenAgainNight) -> Double {
        SeenAgain.points(n, day: today) - SeenAgain.shuffle(n.id, day: today) * SeenAgain.shufflePoints
    }

    // MARK: - The points

    func testEachReasonCountsForWhatItSays() {
        XCTAssertEqual(reasons(night("a", "sam")), 0, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", news: .comments(1))), 5, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", there: true)), 3, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", "2025-12-20")), 3, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", together: 1)), 0, accuracy: 0.0001, "one night isn't close yet")
        XCTAssertEqual(reasons(night("a", "sam", together: 2)), 2, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", photos: 1)), 1, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", photos: 9)), 2, accuracy: 0.0001)
    }

    func testANightSeenThisWeekRestsUnlessSomethingIsNew() {
        XCTAssertEqual(reasons(night("a", "sam", since: 0)), -7, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", since: 1)), -6, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", since: 6)), -1, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", since: 7)), 0, accuracy: 0.0001)
        XCTAssertEqual(reasons(night("a", "sam", since: -2)), -7, accuracy: 0.0001, "a phone's clock set back")
        XCTAssertEqual(reasons(night("a", "sam", news: .photos(2), since: 0)), 5, accuracy: 0.0001)
        // The biggest shuffle can't lift last night's repeat over one that has rested a week.
        let order = SeenAgain.lineup([night("tired", "sam", since: 1), night("rested", "ava", since: 7)], day: today)
        XCTAssertEqual(order, ["rested", "tired"])
    }

    func testThisWeekLastYear() {
        for (date, expected) in [("2025-12-16", true), ("2025-12-19", true), ("2025-12-22", true), ("2025-12-23", false),
                                 ("2024-12-19", false), ("2026-12-18", false), ("someday", false)] {
            XCTAssertEqual(SeenAgain.isThisWeekLastYear(date, day: today), expected, date)
        }
        XCTAssertFalse(SeenAgain.isThisWeekLastYear("2025-12-31", day: "2026-01-02"), "that was this week")
        XCTAssertTrue(SeenAgain.isThisWeekLastYear("2024-12-31", day: "2026-01-02"), "across New Year")
        XCTAssertTrue(SeenAgain.isThisWeekLastYear("2027-02-28", day: "2028-02-29"), "from a leap day")
    }

    // MARK: - The order

    func testTheOrderIsTheSameAllDayAndDifferentOnAnotherDay() {
        let nights = some(6, "sam") + some(6, "ava")
        let first = SeenAgain.lineup(nights, day: today)
        XCTAssertEqual(SeenAgain.lineup(nights.reversed(), day: today), first, "whatever order the pages came in")
        XCTAssertNotEqual(SeenAgain.lineup(nights, day: "2026-12-20"), first)
        XCTAssertEqual(Set(first).count, 12, "each night once")
    }

    /// The main case: a new account, two friends, five nights.
    func testASmallFeedShowsEveryNightOnceMixedByFriendAndChangesTomorrow() {
        let nights = some(3, "sam") + some(2, "ava")
        let first = SeenAgain.lineup(nights, day: today)
        XCTAssertEqual(first.sorted(), nights.map(\.id).sorted())
        XCTAssertEqual(first.map { $0.prefix(3) }, ["sam", "ava", "sam", "ava", "sam"])
        XCTAssertNotEqual(SeenAgain.lineup(nights, day: "2026-12-20"), first)
        XCTAssertEqual(SeenAgain.lineup(some(3, "sam"), day: today).count, 3, "one friend still fills it")
        XCTAssertEqual(SeenAgain.lineup([], day: today), [])
    }

    func testARefreshKeepsEveryPlaceAndAddsAtTheEnd() {
        let nights = some(4, "sam") + some(4, "ava")
        let first = SeenAgain.lineup(nights, day: today)
        // Something new on the last one, and two more nights just seen.
        var later = nights.map { n -> SeenAgainNight in
            var n = n
            if n.id == first.last { n.news = .comments(3) }
            return n
        }
        later += [night("new1", "ben", news: .comments(1)), night("new2", "ben")]
        let second = SeenAgain.lineup(later, keeping: first, day: today)
        XCTAssertEqual(Array(second.prefix(8)), first)
        XCTAssertEqual(Set(second.suffix(2)), ["new1", "new2"])
        // One deleted, or its owner blocked: it leaves, and the rest hold.
        let gone = SeenAgain.lineup(later.filter { $0.id != first[2] }, keeping: second, day: today)
        XCTAssertEqual(gone, second.filter { $0 != first[2] })
    }

    func testOneFriendNeverFillsThePage() {
        var sam = some(8, "sam")
        for i in sam.indices { sam[i].wasThere = true; sam[i].photos = 5 }
        let order = SeenAgain.lineup(sam + some(7, "ava"), day: today)
        for (a, b) in zip(order, order.dropFirst()) {
            XCTAssertNotEqual(a.prefix(3), b.prefix(3), "two in a row with someone else's to show")
        }
    }

    func testAtMostFortyADayAndTheRestedOnesComeRound() {
        let nights = some(30, "sam") + some(30, "ava")
        let first = SeenAgain.lineup(nights, day: today)
        XCTAssertEqual(first.count, SeenAgain.limit)
        let tomorrow = nights.map { n -> SeenAgainNight in
            var n = n
            n.daysSinceSeen = first.contains(n.id) ? 1 : nil
            return n
        }
        let second = SeenAgain.lineup(tomorrow, day: "2026-12-20")
        XCTAssertTrue(Set(nights.map(\.id)).subtracting(first).isSubset(of: second), "the ones left out yesterday")
    }

    func testYourOwnRecentNightsAlwaysJoin() {
        let mine = [night("new", "me", "2026-12-12", mine: true), night("month", "me", "2026-11-19", mine: true),
                    night("old", "me", "2026-11-18", mine: true)]
        let order = SeenAgain.lineup(some(8, "sam") + mine, day: today)
        XCTAssertTrue(order.contains("new") && order.contains("month"), "\(order)")
        XCTAssertFalse(order.contains("old"), "older ones only fill a small feed")
    }

    func testYourOlderNightsOnlyFillASmallFeed() {
        let mine = (0..<9).map { night("me\($0)", "me", mine: true) }
        XCTAssertEqual(SeenAgain.lineup(some(2, "sam") + mine, day: today).filter { $0.hasPrefix("me") }.count, 4)
        XCTAssertTrue(SeenAgain.lineup(some(6, "sam") + mine, day: today).allSatisfy { $0.hasPrefix("sam") })
        // A friend's night seen later doesn't take away one already shown.
        let small = SeenAgain.lineup(some(2, "sam") + mine, day: today)
        XCTAssertEqual(Array(SeenAgain.lineup(some(5, "sam") + mine, keeping: small, day: today).prefix(6)), small)
    }

    // MARK: - What's new

    func testWhatsNewComparesWithWhenYouSawIt() {
        var mark = SeenAgainMark(day: "2026-12-10")
        XCTAssertNil(mark.news(SeenAgainCounts(comments: 4, reactions: 2, photos: 3)), "nothing to compare with")
        mark.remember(SeenAgainCounts(comments: 1, reactions: 2, photos: 3))
        XCTAssertNil(mark.news(SeenAgainCounts(comments: 1, reactions: 2, photos: 3)))
        XCTAssertNil(mark.news(SeenAgainCounts(comments: 0, reactions: 0, photos: 0)), "something taken back isn't news")
        XCTAssertNil(mark.news(SeenAgainCounts(photos: 3)), "the counts haven't come")
        XCTAssertEqual(mark.news(SeenAgainCounts(comments: 3, reactions: 9, photos: 9)), .comments(2))
        XCTAssertEqual(mark.news(SeenAgainCounts(comments: 1, reactions: 3, photos: 9)), .reactions(1))
        XCTAssertEqual(mark.news(SeenAgainCounts(photos: 4)), .photos(1))
        // Offline: seeing it again doesn't forget the counts it had.
        mark.remember(SeenAgainCounts(photos: 4))
        XCTAssertEqual(mark.news(SeenAgainCounts(comments: 2, reactions: 2, photos: 4)), .comments(1))
    }

    func testDaysSinceIgnoresTodaysOwnLook() throws {
        var mark = SeenAgainMark(day: "2026-12-15")
        XCTAssertEqual(mark.daysSince(today), 4)
        mark.saw(on: today)
        mark.saw(on: today)
        XCTAssertEqual(mark.daysSince(today), 4, "opening Lore again today gives today's order again")
        XCTAssertEqual(mark.daysSince("2026-12-20"), 1)
        XCTAssertEqual(SeenAgainMark(day: today).daysSince(today), 0)
        let kept = try JSONDecoder().decode(SeenAgainMark.self, from: JSONEncoder().encode(mark))
        XCTAssertEqual(kept, mark)
    }

    func testTheLines() {
        XCTAssertEqual(SeenAgainCopy.label, "nights you've seen")
        XCTAssertEqual(SeenAgain.line(night("a", "sam", news: .comments(1)), day: today), "new comment since you saw it")
        XCTAssertEqual(SeenAgain.line(night("a", "sam", news: .reactions(4)), day: today), "new reactions since you saw it",
                       "never a number")
        XCTAssertEqual(SeenAgain.line(night("a", "sam", "2025-12-19"), day: today), "this week last year")
        XCTAssertNil(SeenAgain.line(night("a", "sam"), day: today))
    }

    // MARK: - In the feed

    private func plan(_ again: [String], seen: Set<String>, finished: Bool = true) -> WeekFeedPlan {
        let nights = [WeekRhythmTests.night("new", "Ben", "Joe's Pub", "2026-12-18"),
                      WeekRhythmTests.night("old", "Ava", "Dante", "2026-12-01"),
                      WeekRhythmTests.night("seen1", "Ava", "Smalls", "2026-11-28"),
                      WeekRhythmTests.night("seen2", "Ben", "Attaboy", "2026-11-20"),
                      WeekRhythmTests.night("mine", "Noah", "The first crawl", "2025-12-19", mine: true)]
        return WeekFeedPlan.make(nights: nights, mine: [], saved: [], seen: seen, publicNights: [], catalog: [], trend: nil,
                                 seenAgain: again, seenLines: ["seen2": "new comment since you saw it", "new": "no"],
                                 finished: finished, now: WeekRhythmTests.saturday, calendar: WeekRhythmTests.ny)
    }

    func testNewNightsFirstThenTheLabelThenNightsYouveSeenThenTheEnd() {
        // "gone" isn't loaded any more, "new" is already above, and "mine" is the On this day card.
        let p = plan(["seen2", "gone", "new", "mine", "seen1"], seen: ["seen1", "seen2", "mine"])
        XCTAssertEqual(p.items, [
            .label("latest"), .night(id: "new", band: .recent),
            .label(WeekCopy.labelUnseen), .night(id: "old", band: .unseen),
            .label("nights you've seen"), .night(id: "seen2", band: .seenAgain), .night(id: "seen1", band: .seenAgain),
            .onThisDay, .caughtUp,
        ])
        XCTAssertEqual(p.sources, ["seen2": "new comment since you saw it"])
        XCTAssertEqual(p.seenBefore.map(\.id), ["seen1", "seen2"])
    }

    func testUntilTheNewNightsRunOutNothingSeenShows() {
        let p = plan([], seen: ["seen1", "seen2"], finished: false)
        XCTAssertFalse(p.items.contains(.label(SeenAgainCopy.label)))
        XCTAssertEqual(p.seenBefore.map(\.id), ["seen1", "seen2"], "they're known, for the day's order")
        XCTAssertEqual(plan(["seen1"], seen: []).items.filter { $0 == .label(SeenAgainCopy.label) }, [], "nothing seen: no label")
    }

    func testThePlentyCaseIsTheSameDownToTheLabel() {
        let ids = (0..<12).map { "n\($0)" }
        func items(_ again: [String]) -> [WeekFeedItem] {
            WeekFeed.items(recent: ids, unseen: ["u"], publicNights: [], lens: .tonight, seenAgain: again, hasDayRow: true,
                           hasOnThisDay: false, hasPicks: true, finished: true)
        }
        let before = items([])
        let after = items(["s1", "s2"])
        XCTAssertEqual(Array(after.prefix(before.count - 2)), Array(before.dropLast(2)))
        XCTAssertEqual(after.suffix(2), before.suffix(2), "and it still ends in Explore")
    }
}
