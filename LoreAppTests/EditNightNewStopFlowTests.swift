import XCTest
import LoreCore
@testable import LoreApp

/// A stop added in Edit Night, end to end through the app's pieces: `AppModel.updateNight`
/// (Save), `EditNightNewStops`, the stop rank sheet's `RankSession`, and
/// `AppModel.saveRankedNewStop`. The server is a fake, so nothing goes over the network.
///
/// Before, Save inserted a new stop with no bucket and ranked it in a later request, so closing
/// the app, losing the network or backing out in between left an unranked stop on the server.
/// Now the stop is held until it is ranked and then saved with its rank in one call.
final class EditNightNewStopFlowTests: XCTestCase {

    /// Records Edit Night's server writes, in order.
    private final class FakeServer: EditNightServer {
        var calls: [String] = []
        var editedStops: [[SyncStop]] = []
        var savedTogether: [AddStopWithRankParams] = []
        var syncedStopRows: [[StopRankRow]] = []
        var failSaveTogether = false

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] { [] }
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            calls.append("updateNight")
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
            calls.append("saveEditedStops")
            editedStops.append(ordered)
        }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            calls.append("syncRankPositions")
            syncedStopRows.append(stops)
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {
            calls.append("saveRankedNewStop")
            if failSaveTogether { throw URLError(.notConnectedToInternet) }
            savedTogether.append(params)
        }
        var endsCleared: [String] = []
        func clearStopEnd(stopId: String, nightId: String) async throws { endsCleared.append(stopId) }
        var wantToTryDone: [String] = []
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {
            calls.append("markWantToTryDone")
            wantToTryDone += stops.map { $0.name }
        }
    }

    private let night = "11111111-1111-1111-1111-111111111111"
    private let tacos = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"   // Dinner, 19:00, Loved
    private let bar = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"     // Drinks, 22:00, Fine
    private let ramen = "cccccccc-cccc-cccc-cccc-cccccccccccc"   // Dinner on another night, Fine
    private let cafe = "dddddddd-dddd-dddd-dddd-dddddddddddd"    // added in Edit Night: Coffee, 20:00
    private let pizza = "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee"   // added in Edit Night: Dinner, 18:00

    /// Ranking settings pinned so a default change can't move these results.
    private func config() -> RankingConfig {
        var c = RankingConfig.standard
        c.maxComparisonsPerInsert = 0
        c.tiePutsNewItemAhead = 0
        c.allowRerank = 1
        return c
    }

    private func database() -> AppDatabase {
        var db = emptyDatabase()
        db.items[tacos] = Venue(id: tacos, name: "Tacos", category: .dinner, eveningId: night,
                                bucket: .loved, timeMinutes: 19 * 60)
        db.items[bar] = Venue(id: bar, name: "Dive bar", category: .drinks, eveningId: night,
                              bucket: .fine, timeMinutes: 22 * 60)
        db.items[ramen] = Venue(id: ramen, name: "Ramen", category: .dinner, eveningId: "n2",
                                bucket: .fine, timeMinutes: 19 * 60)
        db.catRanks[.dinner] = [tacos, ramen]
        db.catRanks[.drinks] = [bar]
        db.evenings[night] = Evening(id: night, title: "Tacos night", person: "Sam",
                                     date: "2026-12-01", stopIds: [tacos, bar])
        db.evenings["n2"] = Evening(id: "n2", title: "Ramen night", person: "Jo",
                                    date: "2026-11-01", stopIds: [ramen])
        db.eveningRank = [night, "n2"]
        db.eveningBucket = [night: .loved, "n2": .fine]
        return db
    }

    /// The model as Edit Night finds it, with the fake server.
    private func model() -> (AppModel, FakeServer) {
        let m = AppModel()
        m.db = database()
        let server = FakeServer()
        m.editNightServer = server
        return (m, server)
    }

    /// Edit Night's stops at Save: the two already there, plus the new ones.
    private func drafts(adding new: [StopDraft]) -> [StopDraft] {
        [StopDraft(tmpId: tacos, name: "Tacos", category: .dinner, timeMinutes: 19 * 60),
         StopDraft(tmpId: bar, name: "Dive bar", category: .drinks, timeMinutes: 22 * 60)] + new
    }

    private var cafeDraft: StopDraft {
        StopDraft(tmpId: cafe, name: "Blue Bottle", category: .coffee, highlight: true,
                  subtype: "Cafe", area: "Mission", timeMinutes: 20 * 60)
    }
    private var pizzaDraft: StopDraft {
        StopDraft(tmpId: pizza, name: "Pizza", category: .dinner, timeMinutes: 18 * 60)
    }

    private func unsaved(_ d: StopDraft) -> UnsavedStop {
        UnsavedStop(id: d.tmpId, name: d.name, category: d.category, subtype: d.subtype,
                    area: d.area, price: d.price, highlight: d.highlight,
                    timeMinutes: d.timeMinutes, latitude: d.latitude, longitude: d.longitude)
    }

    /// What Edit Night's Save does: save the rest, hold the new stops.
    private func save(_ m: AppModel, adding new: [StopDraft]) -> EditNightNewStops {
        let all = drafts(adding: new)
        let opened = [tacos, bar]
        let added = Set(newStopIds(current: all.map { $0.tmpId }, opened: opened))
        let timeline = m.updateNight(eveningId: night, title: "Tacos night", person: "Sam",
                                     date: "2026-12-01", stops: all)
        let held = all.filter { added.contains($0.tmpId) }.map(unsaved)
        return EditNightNewStops(nightId: night, timeline: timeline, stops: held)
    }

    /// The stop rank sheet for a new stop, as `RerankView` builds it.
    private func rankSheet(_ q: EditNightNewStops, _ id: String, _ m: AppModel) -> RankSession {
        let s = RankSession(rerank: .stop(id), db: q.rankingDatabase(for: id, from: m.db) ?? m.db)
        s.engineConfig = config()
        return s
    }

    /// Waits for every server write the model has queued so far.
    private func serverWritesDone(_ m: AppModel) async {
        await m.serverWritesDone()
    }

    // MARK: Save never writes the new stop

    func testSaveHoldsTheNewStopBackLocallyAndOnTheServer() async {
        let (m, server) = model()
        let q = save(m, adding: [cafeDraft])
        await serverWritesDone(m)

        XCTAssertEqual(q.timeline, [tacos, cafe, bar], "timeline order: 19:00, 20:00, 22:00")
        XCTAssertEqual(q.waiting.map { $0.id }, [cafe])
        // Not in the app's database...
        XCTAssertNil(m.db.items[cafe])
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [tacos, bar])
        XCTAssertFalse(m.db.highlights.contains(cafe))
        XCTAssertFalse((m.db.catRanks[.coffee] ?? []).contains(cafe))
        // ...and not on the server: Save's stop writes keep its slot but don't insert it.
        XCTAssertEqual(server.calls, ["updateNight", "saveEditedStops", "syncRankPositions"])
        let sent = server.editedStops[0]
        XCTAssertEqual(sent.map { $0.id }, [tacos, cafe, bar])
        XCTAssertNil(sent[1].bucket)
        let plan = planEditedStopSync(ordered: sent, serverStopIds: [tacos, bar])
        XCTAssertTrue(plan.insert.isEmpty)
        XCTAssertEqual(plan.update.map { $0.sortOrder }, [0, 2])
        XCTAssertTrue(server.savedTogether.isEmpty)
    }

    func testSaveWithNoNewStopsHasNothingToRank() async {
        let (m, server) = model()
        var q = save(m, adding: [])
        await serverWritesDone(m)
        XCTAssertTrue(q.isDone)
        XCTAssertNil(q.nextToRank(in: m.db))
        XCTAssertTrue(server.savedTogether.isEmpty)
    }

    // MARK: Ranked → saved together

    func testRankedNewStopIsSavedThroughTheSaveTogetherCall() async {
        let (m, server) = model()
        var q = save(m, adding: [cafeDraft])
        XCTAssertEqual(q.nextToRank(in: m.db)?.id, cafe)

        let sheet = rankSheet(q, cafe, m)
        XCTAssertTrue(sheet.isValid)
        XCTAssertNil(sheet.originalBucket, "never ranked: the sheet says Rank, not Re-rank")
        XCTAssertNil(sheet.currentPositionText)
        sheet.beginSearch(.loved)   // no other coffee stop: placed at once
        XCTAssertTrue(sheet.finished)

        let result = try! XCTUnwrap(q.finishRanking(cafe, ranked: sheet.work, into: m.db))
        await m.saveRankedNewStop(result.db, params: result.params).value

        // One call carried the stop and its rank, after Save's writes.
        XCTAssertEqual(server.calls, ["updateNight", "saveEditedStops", "syncRankPositions",
                                      "saveRankedNewStop", "markWantToTryDone", "syncRankPositions"])
        // Regression: Save used to tick a new stop off Want to Try when it inserted it. The
        // stop is now inserted here, so this is where it has to happen.
        XCTAssertEqual(server.wantToTryDone, ["Blue Bottle"])
        XCTAssertEqual(server.savedTogether, [AddStopWithRankParams(
            nightId: night, stopId: cafe, name: "Blue Bottle", category: .coffee,
            subtype: "Cafe", area: "Mission", highlight: true, sortOrder: 1,
            timeMinutes: 20 * 60, bucket: .loved, categoryRank: 0)])
        // The other stops' places follow; the new stop isn't patched separately.
        XCTAssertFalse(server.syncedStopRows.last!.contains { $0.id == cafe })
        // Locally it arrives ranked, at its place on the night.
        XCTAssertEqual(m.db.items[cafe]?.bucket, .loved)
        XCTAssertEqual(m.db.catRanks[.coffee], [cafe])
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [tacos, cafe, bar])
        XCTAssertTrue(m.db.highlights.contains(cafe))
        XCTAssertTrue(q.isDone, "Edit Night can close")
    }

    func testNewStopRankedAmongOthersSendsItsPlaceInTheCategory() async {
        let (m, server) = model()
        var q = save(m, adding: [pizzaDraft])
        let sheet = rankSheet(q, pizza, m)
        sheet.beginSearch(.fine)            // the other Fine dinner is Ramen
        XCTAssertEqual(sheet.compareCards()?.oppCard.title, "Ramen")
        sheet.answerCompare(newIsBetter: false)
        XCTAssertTrue(sheet.finished)

        let result = try! XCTUnwrap(q.finishRanking(pizza, ranked: sheet.work, into: m.db))
        await m.saveRankedNewStop(result.db, params: result.params).value

        XCTAssertEqual(m.db.catRanks[.dinner], [tacos, ramen, pizza])
        XCTAssertEqual(server.savedTogether.map { $0.categoryRank }, [2])
        XCTAssertEqual(server.savedTogether.map { $0.bucket }, [.fine])
        XCTAssertEqual(server.savedTogether.map { $0.sortOrder }, [0], "18:00 comes first")
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [pizza, tacos, bar])
    }

    // MARK: No way to finish with a new stop left unranked

    /// Closing the sheet mid-compare (or the app closing) never reaches `finishRanking`, so
    /// nothing is added or sent, and Edit Night offers the same stop again.
    func testClosingTheRankSheetSendsNothingAndTheStopIsOfferedAgain() async {
        let (m, server) = model()
        var q = save(m, adding: [pizzaDraft])
        let sheet = rankSheet(q, pizza, m)
        sheet.beginSearch(.fine)
        XCTAssertFalse(sheet.finished)
        // The sheet goes away here without finishing.
        await serverWritesDone(m)

        XCTAssertNil(m.db.items[pizza])
        XCTAssertTrue(server.savedTogether.isEmpty)
        XCTAssertFalse(server.calls.contains("saveRankedNewStop"))
        XCTAssertFalse(q.isDone)
        XCTAssertEqual(q.nextToRank(in: m.db)?.id, pizza)
    }

    func testRemovingTheNewStopSendsNothing() async {
        let (m, server) = model()
        var q = save(m, adding: [cafeDraft])
        let sheet = rankSheet(q, cafe, m)
        q.remove(cafe)   // "Remove this stop"
        XCTAssertTrue(q.isDone)
        XCTAssertNil(q.nextToRank(in: m.db))

        // A ranking that somehow finishes afterwards still sends nothing.
        sheet.beginSearch(.loved)
        XCTAssertTrue(sheet.finished)
        XCTAssertNil(q.finishRanking(cafe, ranked: sheet.work, into: m.db))

        await serverWritesDone(m)
        XCTAssertNil(m.db.items[cafe])
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [tacos, bar])
        XCTAssertTrue(server.savedTogether.isEmpty)
    }

    /// The "This item isn't in your rankings anymore" case: the night is gone, so the sheet has
    /// nothing to rank. The new stop is dropped, unsaved, and Edit Night can close.
    func testItemNoLongerExistsDropsTheStopUnsaved() async {
        let (m, server) = model()
        var q = save(m, adding: [cafeDraft, pizzaDraft])
        m.db.evenings.removeValue(forKey: night)

        XCTAssertNil(q.rankingDatabase(for: cafe, from: m.db))
        let sheet = rankSheet(q, cafe, m)
        XCTAssertFalse(sheet.isValid)
        XCTAssertNil(q.nextToRank(in: m.db))
        XCTAssertTrue(q.isDone)

        await serverWritesDone(m)
        XCTAssertNil(m.db.items[cafe])
        XCTAssertNil(m.db.items[pizza])
        XCTAssertTrue(server.savedTogether.isEmpty)
    }

    /// Two new stops: one ranked, one removed. When Edit Night can close, every new stop is
    /// either saved with a rank or not saved at all.
    func testEditNightFinishesOnlyWithEveryNewStopRankedOrRemoved() async {
        let (m, server) = model()
        var q = save(m, adding: [cafeDraft, pizzaDraft])
        var closes = 0

        while let next = q.nextToRank(in: m.db) {
            closes += 1
            XCTAssertLessThan(closes, 10)
            if next.id == pizza {
                let sheet = rankSheet(q, pizza, m)
                sheet.beginSearch(.meh)   // no other Meh dinner: placed at once
                let result = try! XCTUnwrap(q.finishRanking(pizza, ranked: sheet.work, into: m.db))
                m.saveRankedNewStop(result.db, params: result.params)
            } else {
                q.remove(next.id)
            }
        }
        await serverWritesDone(m)

        XCTAssertTrue(q.isDone)
        XCTAssertEqual(server.savedTogether.map { $0.stopId }, [pizza])
        XCTAssertTrue(server.savedTogether.allSatisfy { $0.categoryRank >= 0 })
        XCTAssertEqual(m.db.items[pizza]?.bucket, .meh)
        XCTAssertNil(m.db.items[cafe])
        // Nothing on the night is unranked.
        let onNight = m.db.evenings[night]?.stopIds ?? []
        XCTAssertEqual(onNight, [pizza, tacos, bar])
        XCTAssertTrue(onNight.allSatisfy { m.db.items[$0]?.bucket != nil })
        // Save never inserted either new stop.
        let plan = planEditedStopSync(ordered: server.editedStops[0], serverStopIds: [tacos, bar])
        XCTAssertTrue(plan.insert.isEmpty)
    }

    /// If the save-together call fails (offline), nothing else is sent for it and the banner
    /// says so. The server never holds the stop without its rank.
    func testFailedSaveTogetherIsReportedAndNothingElseIsSent() async {
        let (m, server) = model()
        server.failSaveTogether = true
        var q = save(m, adding: [cafeDraft])
        let sheet = rankSheet(q, cafe, m)
        sheet.beginSearch(.fine)
        let result = try! XCTUnwrap(q.finishRanking(cafe, ranked: sheet.work, into: m.db))
        await m.saveRankedNewStop(result.db, params: result.params).value

        XCTAssertEqual(server.calls, ["updateNight", "saveEditedStops", "syncRankPositions",
                                      "saveRankedNewStop"])
        XCTAssertTrue(server.savedTogether.isEmpty)
        XCTAssertTrue(server.wantToTryDone.isEmpty, "nothing was logged, so nothing is ticked off")
        XCTAssertEqual(m.syncMessage, "Your stop changes didn't save. No connection. Try again.")
    }

    // MARK: When the night ended

    private let late = "ffffffff-ffff-ffff-ffff-ffffffffffff"    // added in Edit Night: Drinks, 23:30

    /// The night ends at the bar around 1 AM, and a place after it is added in Edit Night and saved.
    private func addingAPlaceAfterTheEnd() async -> (AppModel, FakeServer, EditNightNewStops) {
        let (m, server) = model()
        m.db.items[bar]?.leftMinutes = 60
        let added = StopDraft(tmpId: late, name: "Smalls", category: .drinks, timeMinutes: 23 * 60 + 30)
        let all = StopDraft.saved([m.db.items[tacos]!, m.db.items[bar]!], highlights: []) + [added]
        let timeline = m.updateNight(eveningId: night, title: "Tacos night", person: "Sam", date: "2026-12-01",
                                     stops: all, opened: [tacos, bar])
        await serverWritesDone(m)
        return (m, server, EditNightNewStops(nightId: night, timeline: timeline, stops: [unsaved(added)]))
    }

    /// Regression: "Left around 1 AM" went as soon as a later place was saved, and stayed gone when that
    /// place was removed instead of ranked.
    func testAPlaceAddedThenRemovedLeavesWhenTheNightEnded() async {
        var (m, server, q) = await addingAPlaceAfterTheEnd()
        q.remove(late)
        XCTAssertTrue(q.isDone)
        XCTAssertEqual(m.db.items[bar]?.leftMinutes, 60)
        XCTAssertEqual(server.editedStops.last?.map(\.id), [tacos, bar, late])
        XCTAssertEqual(server.editedStops.last?.map(\.leftMinutes), [nil, 60, nil])
        XCTAssertEqual(server.endsCleared, [])
    }

    /// Ranked, it's where the night ends: the bar's end goes, here and on the server.
    func testAPlaceRankedAfterTheEndTakesItOver() async throws {
        var (m, server, q) = await addingAPlaceAfterTheEnd()
        let sheet = rankSheet(q, late, m)
        sheet.beginSearch(.meh)
        let result = try XCTUnwrap(q.finishRanking(late, ranked: sheet.work, into: m.db))
        await m.saveRankedNewStop(result.db, params: result.params).value
        XCTAssertNotNil(m.db.items[late])
        XCTAssertNil(m.db.items[bar]?.leftMinutes)
        XCTAssertEqual(server.endsCleared, [bar])
    }

    /// One before it changes nothing about the end.
    func testAPlaceRankedBeforeTheEndLeavesIt() async throws {
        let (m, server) = model()
        m.db.items[bar]?.leftMinutes = 60
        var q = EditNightNewStops(nightId: night, timeline: [tacos, cafe, bar], stops: [unsaved(cafeDraft)])
        let sheet = rankSheet(q, cafe, m)
        sheet.beginSearch(.fine)
        let result = try XCTUnwrap(q.finishRanking(cafe, ranked: sheet.work, into: m.db))
        await m.saveRankedNewStop(result.db, params: result.params).value
        XCTAssertEqual(m.db.items[bar]?.leftMinutes, 60)
        XCTAssertEqual(server.endsCleared, [])
    }
}
