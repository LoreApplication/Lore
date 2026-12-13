import XCTest
import LoreCore
@testable import LoreApp

/// Rank the night, not every stop. After logging, the rank step asks only about the night: the
/// gut take, then a few "Which was better?" questions against your other nights. Stops are saved
/// unranked and keep their star. Before, each stop got its own gut take and compares inside its
/// category first, about 10-12 extra taps on a 3-stop night.
/// Offline: every session ranks a database built here; the one save goes to a fake server.
final class RankNightOnlyTests: XCTestCase {

    /// Insert settings pinned so a default change cannot move these results.
    private func config() -> RankingConfig {
        var c = RankingConfig.standard
        c.maxComparisonsPerInsert = 0
        c.tiePutsNewItemAhead = 0
        c.allowRerank = 1
        return c
    }

    /// 19 nights already ranked (8 Loved, 7 Fine, 4 Not great), each with one Dinner stop ranked
    /// the old way, so the new night is the 20th.
    private func library() -> AppDatabase {
        var db = emptyDatabase()
        for i in 0..<19 {
            let n = "n\(i)", s = "s\(i)"
            let bucket: Bucket = i < 8 ? .loved : (i < 15 ? .fine : .meh)
            db.evenings[n] = Evening(id: n, title: "Night \(i)", person: "", date: "2026-11-01", stopIds: [s])
            db.eveningRank.append(n)
            db.eveningBucket[n] = bucket
            db.items[s] = Venue(id: s, name: "Spot \(i)", category: .dinner, eveningId: n, bucket: bucket,
                                timeMinutes: 19 * 60)
            db.catRanks[.dinner, default: []].append(s)
        }
        return db
    }

    private var nightTitles: Set<String> { Set((0..<19).map { "Night \($0)" }) }

    /// A 3-stop night: dinner, drinks (starred), a walk.
    private func threeStopNight() -> FlowState {
        var flow = FlowState()
        flow.title = "Tacos and a long walk"
        flow.person = "Sam"
        flow.date = "2026-12-06"
        flow.phase = "rank"
        flow.stops = [
            StopDraft(tmpId: "t", name: "Los Tacos No. 1", category: .dinner, timeMinutes: 19 * 60 + 30),
            StopDraft(tmpId: "d", name: "Dante", category: .drinks, highlight: true, timeMinutes: 22 * 60 + 30),
            StopDraft(tmpId: "w", name: "High Line", category: .activity, timeMinutes: 21 * 60),
        ]
        return flow
    }

    private func session(_ db: AppDatabase? = nil) -> RankSession {
        let s = RankSession(flow: threeStopNight(), db: db ?? library())
        s.engineConfig = config()
        return s
    }

    /// Answers every question with `newIsBetter` until the night is placed. Returns how many
    /// questions were asked, checking each one is night against night.
    @discardableResult
    private func answerAll(_ s: RankSession, newIsBetter: Bool, file: StaticString = #filePath,
                           line: UInt = #line) -> Int {
        var asked = 0
        while !s.finished {
            guard let cards = s.compareCards() else {
                XCTFail("not finished, but no question open", file: file, line: line)
                return asked
            }
            XCTAssertTrue(cards.newCard.isNight && cards.oppCard.isNight, file: file, line: line)
            XCTAssertEqual(cards.newCard.title, "Tacos and a long walk", file: file, line: line)
            XCTAssertTrue(nightTitles.contains(cards.oppCard.title),
                          "\(cards.oppCard.title) is not one of your nights", file: file, line: line)
            asked += 1
            if asked > 10 { XCTFail("too many questions", file: file, line: line); return asked }
            s.answerCompare(newIsBetter: newIsBetter)
        }
        return asked
    }

    // MARK: Logging a 3-stop night asks only night questions

    func testThreeStopNightOpensOnTheNightNotAStop() {
        let s = session()
        XCTAssertEqual(s.mode, "eveningTriage", "the first question is the night's gut take")
        XCTAssertNil(s.compareCards())
        XCTAssertFalse(s.finished)
    }

    func testThreeStopTwentiethNightAsksOneGutTakeAndAtMostFourCompares() {
        for newIsBetter in [true, false] {
            let s = session()
            s.beginSearch(.loved)
            let asked = answerAll(s, newIsBetter: newIsBetter)
            XCTAssertTrue(s.finished)
            XCTAssertGreaterThan(asked, 0, "8 other Loved nights: at least one compare")
            XCTAssertLessThanOrEqual(asked, 4, "binary search over 8 Loved nights")
            XCTAssertEqual(s.result?.total, 20)
            XCTAssertEqual(s.result?.position, newIsBetter ? 1 : 9)
        }
    }

    /// Picking a bucket with no other night in it places the night with no compare at all.
    func testEmptyBucketPlacesTheNightWithNoCompare() {
        var db = library()
        for i in 15..<19 { db.eveningBucket["n\(i)"] = .fine }   // no Not great nights left
        let s = session(db)
        s.beginSearch(.meh)
        XCTAssertTrue(s.finished)
        XCTAssertEqual(s.result?.position, 20)
    }

    func testStopsAreSavedUnrankedWithTheirStarAndOldStopRanksAreUntouched() throws {
        let db = library()
        let s = session(db)
        s.beginSearch(.fine)
        answerAll(s, newIsBetter: true)

        let night = try XCTUnwrap(s.work.evenings[s.eveningId])
        XCTAssertEqual(night.stopIds.count, 3)
        let stops = night.stopIds.compactMap { s.work.items[$0] }
        XCTAssertEqual(stops.map(\.name), ["Los Tacos No. 1", "High Line", "Dante"], "timeline order")
        XCTAssertTrue(stops.allSatisfy { $0.bucket == nil }, "no stop is ranked")
        let starred = night.stopIds.filter { s.work.highlights.contains($0) }
        XCTAssertEqual(starred.compactMap { s.work.items[$0]?.name }, ["Dante"], "the star stays")
        // Each new stop goes last in its category, as a library load puts an unranked stop.
        XCTAssertEqual(s.work.catRanks[.dinner]?.last, night.stopIds[0])
        XCTAssertEqual(Array((s.work.catRanks[.dinner] ?? []).dropLast()), db.catRanks[.dinner] ?? [])
        XCTAssertEqual(s.work.catRanks[.activity], [night.stopIds[1]])
        XCTAssertEqual(s.work.catRanks[.drinks], [night.stopIds[2]])
        // Stops ranked before this change keep their buckets, order and scores.
        XCTAssertEqual(rankedStopCount(s.work), rankedStopCount(db))
        XCTAssertEqual(venueScoresFor(s.work), venueScoresFor(db))
    }

    /// The one save sends the night ranked and its stops with no rank.
    func testCommittedNightSendsItsStopsWithNoRank() async throws {
        let s = session()
        s.beginSearch(.loved)
        answerAll(s, newIsBetter: true)

        let model = AppModel()
        model.db = library()
        let server = RecordingServer()
        model.editNightServer = server
        model.commit(s.work, addedId: s.eveningId)
        await model.serverWritesDone()

        let sent = try XCTUnwrap(server.syncedNights.first)
        XCTAssertEqual(sent.id, s.eveningId)
        XCTAssertEqual(sent.bucket, .loved)
        XCTAssertEqual(sent.rankIndex, 0)
        XCTAssertEqual(sent.stops.count, 3)
        XCTAssertTrue(sent.stops.allSatisfy { $0.bucket == nil && $0.categoryRank == nil })
        XCTAssertEqual(sent.stops.filter(\.highlight).map(\.name), ["Dante"])
    }

    // MARK: The reveal follows the night stage

    /// The session finishes, with the reveal ready, on the answer that places the night. There
    /// is no stop stage before or after it.
    func testRevealIsReadyRightAfterTheNightIsPlaced() throws {
        let s = session()
        XCTAssertNil(s.result)
        s.beginSearch(.loved)
        while let cards = s.compareCards(), !s.finished {
            XCTAssertNil(s.result, "no reveal while a night question is open")
            XCTAssertTrue(cards.oppCard.isNight)
            s.answerCompare(newIsBetter: false)
        }
        XCTAssertTrue(s.finished)
        let result = try XCTUnwrap(s.result)
        XCTAssertEqual(result.nightId, s.eveningId)
        XCTAssertEqual(result.title, "Tacos and a long walk")
        XCTAssertEqual(result.bucket, .loved)
        XCTAssertEqual(result.position, 9)
        XCTAssertEqual(result.climb?.title, "Night 8", "moved past the best Fine night")
        XCTAssertEqual(result.stops.map(\.name), ["Los Tacos No. 1", "High Line", "Dante"])
        XCTAssertTrue(result.stops.allSatisfy { $0.score == nil && $0.bucket == nil })
    }

    /// A stray second tap on a gut take after the night is placed changes nothing.
    func testGutTakeAfterTheNightIsPlacedChangesNothing() {
        let s = session()
        s.beginSearch(.loved)
        answerAll(s, newIsBetter: true)
        let rank = s.work.eveningRank
        let result = s.result?.position
        s.beginSearch(.meh)
        XCTAssertEqual(s.work.eveningRank, rank)
        XCTAssertEqual(s.work.eveningBucket[s.eveningId], .loved)
        XCTAssertEqual(s.result?.position, result)
    }

    // MARK: Undo, Skip and Too tough on the night stage

    func testUndoStepsBackThroughNightQuestionsThenToTheGutTake() throws {
        let db = library()
        let s = session(db)
        s.beginSearch(.loved)
        let first = try XCTUnwrap(s.compareCards()?.oppCard.title)
        s.answerCompare(newIsBetter: true)
        XCTAssertNotEqual(s.compareCards()?.oppCard.title, first)
        XCTAssertTrue(s.canUndo)

        s.undoCompare()
        XCTAssertEqual(s.mode, "compare")
        XCTAssertEqual(s.compareCards()?.oppCard.title, first, "back to the first night question")

        s.undoCompare()
        XCTAssertEqual(s.mode, "eveningTriage", "back to the gut take")
        XCTAssertFalse(s.canUndo)
        XCTAssertFalse(s.finished)
        XCTAssertNil(s.work.eveningBucket[s.eveningId])
        XCTAssertEqual(s.work.eveningRank, db.eveningRank)

        // A different gut take starts over in that bucket.
        s.beginSearch(.meh)
        answerAll(s, newIsBetter: true)
        XCTAssertEqual(s.result?.position, 16, "first of the Not great nights")
    }

    func testSkipAsksAnotherNightAndStillFinishes() throws {
        let s = session()
        s.beginSearch(.loved)
        let first = try XCTUnwrap(s.compareCards()?.oppCard.title)
        s.skipCompare()
        XCTAssertFalse(s.finished)
        XCTAssertNotEqual(s.compareCards()?.oppCard.title, first)
        answerAll(s, newIsBetter: false)
        XCTAssertTrue(s.finished)
        let position = try XCTUnwrap(s.result?.position)
        XCTAssertTrue((1...9).contains(position), "stays among the Loved nights: #\(position)")
    }

    func testTooToughPlacesTheNightRightAfterTheOneItCouldntSeparate() throws {
        let s = session()
        s.beginSearch(.loved)
        let title = try XCTUnwrap(s.compareCards()?.oppCard.title)
        let opponent = try XCTUnwrap(s.work.evenings.first { $0.value.title == title }?.key)
        s.tooTough()
        XCTAssertTrue(s.finished)
        let at = try XCTUnwrap(s.work.eveningRank.firstIndex(of: s.eveningId))
        XCTAssertEqual(s.work.eveningRank[at - 1], opponent)
        XCTAssertEqual(s.result?.position, at + 1)
    }
}

/// Records `syncNight`; every other write succeeds and does nothing. Nothing leaves the test.
private final class RecordingServer: EditNightServer, @unchecked Sendable {
    struct Night {
        let id: String
        let bucket: Bucket?
        let rankIndex: Int?
        let stops: [SyncStop]
    }
    private let lock = NSLock()
    private var _nights: [Night] = []
    var syncedNights: [Night] { lock.withLock { _nights } }

    func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                   bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                   taggedFromNightId: String?) async throws -> [String] {
        lock.withLock { _nights.append(Night(id: id, bucket: bucket, rankIndex: rankIndex, stops: stops)) }
        return []
    }
    func updateNight(id: String, title: String, person: String, date: String) async throws {}
    func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
    func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
    func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
}
