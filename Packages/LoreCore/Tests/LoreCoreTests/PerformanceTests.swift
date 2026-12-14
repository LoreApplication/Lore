import XCTest
import LoreCore

/// Timing for LoreCore's hot pure logic, at realistic sizes (50, 200 and 1,000 items).
///
/// These only measure. A measurement never fails on time unless a baseline is saved, and none
/// is (no `.xcbaseline` files, no timing asserts), so they can't make CI flaky. Each test checks
/// its result once, outside the timed block, so a broken fixture still fails loudly.
///
/// `scripts/perf-report.sh` runs this class and compares each test's average against
/// `docs/perf/budgets.txt`. The metric name is the test name without `test`, first letter
/// lowercased (`testRankInsert_200` -> `rankInsert_200`). What one timed iteration does is in
/// each test's comment and in docs/perf/README.md.
final class PerformanceTests: XCTestCase {

    /// Five timed runs on the monotonic clock. Plain `measure {}` adds about 0.25 s of fixed
    /// overhead per test on macOS, which across this class would add ~7 s to every `swift test`.
    private func time(_ block: () -> Void) {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTClockMetric()], options: options, block: block)
    }

    // MARK: Fixtures (deterministic: same input every run)

    /// Loved for the first 30%, Fine for the next 40%, Meh for the rest. Best first.
    private func bucket(_ index: Int, of count: Int) -> Bucket {
        let f = Double(index) / Double(max(count, 1))
        return f < 0.3 ? .loved : (f < 0.7 ? .fine : .meh)
    }

    /// A best-first, bucket-contiguous ranking of `count` ids.
    private func rankedList(_ count: Int) -> [RankedItem] {
        (0..<count).map { RankedItem(id: "r\($0)", bucket: bucket($0, of: count)) }
    }

    /// yyyy-MM-dd spread over about three years.
    private func dateString(_ i: Int) -> String {
        String(format: "%04d-%02d-%02d", 2024 + (i / 336) % 3, 1 + (i / 28) % 12, 1 + i % 28)
    }

    /// A signed-in account's library: `nights` nights with three stops each, every night and
    /// stop ranked, the way `buildLibraryDatabase` leaves it.
    private func library(nights: Int) -> AppDatabase {
        var db = emptyDatabase()
        let categories = Category.allCases
        for n in 0..<nights {
            let nightId = "n\(n)"
            var stopIds: [String] = []
            for s in 0..<3 {
                let sid = "s\(n)_\(s)"
                let category = categories[(n + s) % categories.count]
                db.items[sid] = Venue(id: sid, name: "Stop \(sid)", category: category, eveningId: nightId,
                                      timeMinutes: (18 * 60 + s * 90) % (24 * 60))
                db.catRanks[category, default: []].append(sid)
                if s == 0 { db.highlights.insert(sid) }
                stopIds.append(sid)
            }
            db.evenings[nightId] = Evening(id: nightId, title: "Night \(n)", person: "Friend \(n % 7)",
                                           date: dateString(n), stopIds: stopIds)
            db.eveningRank.append(nightId)
            db.eveningBucket[nightId] = bucket(n, of: nights)
        }
        for (_, ids) in db.catRanks {
            for (i, sid) in ids.enumerated() { db.items[sid]?.bucket = bucket(i, of: ids.count) }
        }
        return db
    }

    private func people(_ count: Int) -> [LeaderboardPerson] {
        (0..<count).map { LeaderboardPerson(id: "u\($0)", username: "user\($0)",
                                            displayName: $0 % 3 == 0 ? nil : "Person \($0 % 97)",
                                            isMe: $0 == 0) }
    }

    /// Ten nights per person; every third night has no score.
    private func leaderboardNights(people count: Int) -> [SBLeaderboardNight] {
        (0..<(count * 10)).map { i in
            SBLeaderboardNight(id: "night\(i)", userId: "U\(i % count)",
                               score: i % 3 == 0 ? nil : Double(i % 100) / 10)
        }
    }

    // MARK: RankingEngine insert sessions

    /// Inserts `newItems` new ids into `base`, answering every question with a fixed mix of
    /// newIsBetter / opponentIsBetter / skip / tooTough. Returns the final list size.
    private func insertSession(into base: [RankedItem], newItems: Int = 20) -> Int {
        var engine = RankingEngine(items: base, config: .standard)
        let buckets: [Bucket] = [.loved, .fine, .meh]
        for k in 0..<newItems {
            var step = engine.beginInsert(id: "new\(k)", bucket: buckets[k % 3])
            var turn = 0
            while case .needsChoice = step {
                switch (k + turn) % 8 {
                case 0, 2, 4: step = engine.newIsBetter()
                case 1, 3, 5: step = engine.opponentIsBetter()
                case 6: step = engine.skip()
                default: step = engine.tooTough()
                }
                turn += 1
            }
        }
        return engine.items.count
    }

    private func checkRankInsert(_ count: Int) {
        let base = rankedList(count)
        XCTAssertEqual(insertSession(into: base), count + 20)
        time { _ = insertSession(into: base) }
    }

    /// One iteration: 20 inserts (beginInsert, then answers until placed) into a list of 50.
    func testRankInsert_50() { checkRankInsert(50) }
    /// One iteration: 20 inserts into a list of 200.
    func testRankInsert_200() { checkRankInsert(200) }
    /// One iteration: 20 inserts into a list of 1,000.
    func testRankInsert_1000() { checkRankInsert(1000) }

    // MARK: mergeRanked

    /// Writes 20 different finished inserts back into a full list of `count` ranked ids plus
    /// one unranked id every 10 rows (the shape `RankSession.writeBack` passes).
    private func checkMergeRanked(_ count: Int) {
        let ranked = (0..<count).map { "r\($0)" }
        var full: [String] = []
        for (i, id) in ranked.enumerated() {
            full.append(id)
            if i % 10 == 9 { full.append("unranked\(i)") }
        }
        // Each case moves one id to a new place, as a finished insert would.
        let cases: [(newId: String, ranked: [String])] = (0..<20).map { k in
            var order = ranked
            let id = order.remove(at: (k * 37) % count)
            order.insert(id, at: min((k * 53 + 7) % count, order.count))
            return (id, order)
        }
        for c in cases {
            XCTAssertEqual(RankingEngine.mergeRanked(into: full, ranked: c.ranked, newId: c.newId).count, full.count)
        }
        time {
            for c in cases { _ = RankingEngine.mergeRanked(into: full, ranked: c.ranked, newId: c.newId) }
        }
    }

    /// One iteration: 20 `mergeRanked` calls on a list of 50 (+5 unranked).
    func testMergeRanked_50() { checkMergeRanked(50) }
    /// One iteration: 20 calls on a list of 200 (+20 unranked).
    func testMergeRanked_200() { checkMergeRanked(200) }
    /// One iteration: 20 calls on a list of 1,000 (+100 unranked).
    func testMergeRanked_1000() { checkMergeRanked(1000) }

    // MARK: bucketRange

    private func checkBucketRange(_ count: Int) {
        let items = rankedList(count)
        let (start, end) = RankingEngine.bucketRange(items, .fine)
        XCTAssertEqual(items[start].bucket, .fine)
        XCTAssertEqual(items[end - 1].bucket, .fine)
        time {
            for _ in 0..<30 {
                for b in [Bucket.loved, .fine, .meh] { _ = RankingEngine.bucketRange(items, b) }
            }
        }
    }

    /// One iteration: 90 `bucketRange` lookups (30 per bucket) on a list of 50.
    func testBucketRange_50() { checkBucketRange(50) }
    /// One iteration: 90 lookups on a list of 200.
    func testBucketRange_200() { checkBucketRange(200) }
    /// One iteration: 90 lookups on a list of 1,000.
    func testBucketRange_1000() { checkBucketRange(1000) }

    // MARK: Scores

    private func checkComputeScores(_ count: Int) {
        let ordered = rankedList(count).map { (id: $0.id, bucket: $0.bucket) }
        XCTAssertEqual(computeScores(ordered).count, count)
        time {
            for _ in 0..<5 { _ = computeScores(ordered) }
        }
    }

    /// One iteration: 5 `computeScores` calls (each runs `RankingEngine.scores`) on 50 items.
    func testComputeScores_50() { checkComputeScores(50) }
    /// One iteration: 5 calls on 200 items.
    func testComputeScores_200() { checkComputeScores(200) }
    /// One iteration: 5 calls on 1,000 items.
    func testComputeScores_1000() { checkComputeScores(1000) }

    /// One iteration: 5 `RankingEngine.scores` calls on 1,000 items with recency and friend
    /// factors for every id and both weights on (paths the standard config skips).
    func testEngineScoresWeighted_1000() {
        let items = rankedList(1000)
        var config = RankingConfig.standard
        config.recencyWeight = 0.1
        config.friendWeight = 0.05
        var recency: [String: Double] = [:]
        var friend: [String: Double] = [:]
        for (i, it) in items.enumerated() {
            recency[it.id] = Double(i % 10) / 10
            friend[it.id] = Double(i % 4) / 4
        }
        XCTAssertEqual(RankingEngine.scores(items: items, config: config,
                                            recencyFactor: recency, friendFactor: friend).count, 1000)
        time {
            for _ in 0..<5 {
                _ = RankingEngine.scores(items: items, config: config, recencyFactor: recency, friendFactor: friend)
            }
        }
    }

    private func checkVenueScores(_ nights: Int) {
        let db = library(nights: nights)
        XCTAssertEqual(venueScoresFor(db).count, nights * 3)
        time {
            for _ in 0..<2 { _ = venueScoresFor(db) }
        }
    }

    /// One iteration: 2 `venueScoresFor` calls on a library of 50 nights (150 stops).
    func testVenueScores_50() { checkVenueScores(50) }
    /// One iteration: 2 calls on 200 nights (600 stops).
    func testVenueScores_200() { checkVenueScores(200) }
    /// One iteration: 2 calls on 1,000 nights (3,000 stops).
    func testVenueScores_1000() { checkVenueScores(1000) }

    private func checkEveningScores(_ nights: Int) {
        let db = library(nights: nights)
        XCTAssertEqual(eveningScoresFor(db).count, nights)
        time {
            for _ in 0..<3 { _ = eveningScoresFor(db) }
        }
    }

    /// One iteration: 3 `eveningScoresFor` calls on a library of 50 nights, standard config.
    func testEveningScores_50() { checkEveningScores(50) }
    /// One iteration: 3 calls on 200 nights.
    func testEveningScores_200() { checkEveningScores(200) }
    /// One iteration: 3 calls on 1,000 nights.
    func testEveningScores_1000() { checkEveningScores(1000) }

    /// One iteration: one `eveningScoresFor` call on 200 nights (600 stops) with the stop blend
    /// on (`nightScoreFromStopsWeight`), so it also runs `venueScoresFor` and `stopAverage`.
    func testEveningScoresBlended_200() {
        let db = library(nights: 200)
        var config = RankingConfig.standard
        config.nightScoreFromStopsWeight = 0.3
        XCTAssertEqual(eveningScoresFor(db, config: config).count, 200)
        time { _ = eveningScoresFor(db, config: config) }
    }

    /// One iteration: `recencyFactor` on 100 dates. Each call builds its own DateFormatter,
    /// so this one is kept small.
    func testRecencyFactor_100() {
        let dates = (0..<100).map(dateString)
        let now = Date(timeIntervalSince1970: 1_798_000_000)   // a fixed day in late 2026
        var config = RankingConfig.standard
        config.recencyFadeDays = 2000
        XCTAssertGreaterThan(RankingEngine.recencyFactor(for: dates[99], now: now, config: config), 0)
        time {
            for d in dates { _ = RankingEngine.recencyFactor(for: d, now: now, config: config) }
        }
    }

    // MARK: Leaderboard

    private func checkLeaderboard(_ count: Int) {
        let nights = leaderboardNights(people: count)
        let board = people(count)
        let tallies = Leaderboard.tallies(nights)
        XCTAssertEqual(tallies.count, count)
        XCTAssertEqual(Leaderboard.standings(people: board, tallies: tallies, metric: .average).count, count)
        time {
            let t = Leaderboard.tallies(nights)
            _ = Leaderboard.standings(people: board, tallies: t, metric: .average)
        }
    }

    /// One iteration: `tallies` over 500 nights, then `standings` ("Avg night") for 50 people.
    func testLeaderboard_50() { checkLeaderboard(50) }
    /// One iteration: 2,000 nights, 200 people.
    func testLeaderboard_200() { checkLeaderboard(200) }
    /// One iteration: 10,000 nights, 1,000 people.
    func testLeaderboard_1000() { checkLeaderboard(1000) }

    // MARK: Dates and timeline order

    /// One iteration: sorts 1,000 stop times into night order with `nightTimelineKey`, twice.
    func testTimelineSort_1000() {
        let minutes = (0..<1000).map { ($0 * 47) % (24 * 60) }
        let keys = minutes.sorted { nightTimelineKey($0) < nightTimelineKey($1) }.map(nightTimelineKey)
        XCTAssertEqual(keys, keys.sorted())
        time {
            for _ in 0..<2 { _ = minutes.sorted { nightTimelineKey($0) < nightTimelineKey($1) } }
        }
    }

    /// One iteration: `statDay` on 200 night dates (profile stats, year in review).
    func testStatDay_200() {
        let dates = (0..<200).map(dateString)
        XCTAssertNotNil(statDay(dates[0]))
        time {
            for d in dates { _ = statDay(d) }
        }
    }

    /// One iteration: `formatDateLabel` on 200 night dates (each night card's date).
    func testFormatDateLabel_200() {
        let dates = (0..<200).map(dateString)
        XCTAssertNotEqual(formatDateLabel(dates[0]), dates[0])
        time {
            for d in dates { _ = formatDateLabel(d) }
        }
    }
}
