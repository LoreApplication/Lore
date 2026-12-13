import XCTest
import LoreCore
@testable import LoreApp

/// Edit night → add a stop asks nothing. Stops aren't ranked (only nights are), so Save adds the
/// new stop right away, unranked, at its place on the timeline, and sends it with the rest of the
/// edit. Before, Save held the stop back and opened a stop rank sheet that couldn't be closed
/// until the stop was ranked or removed (`EditNightNewStops`, removed).
/// The server is a fake, so nothing goes over the network.
final class EditNightAddStopTests: XCTestCase {

    /// Records Edit Night's server writes, in order.
    private final class FakeServer: EditNightServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls: [String] = []
        private var _editedStops: [[SyncStop]] = []
        private var _stopRankRows: [[StopRankRow]] = []
        var calls: [String] { lock.withLock { _calls } }
        var editedStops: [[SyncStop]] { lock.withLock { _editedStops } }
        var stopRankRows: [[StopRankRow]] { lock.withLock { _stopRankRows } }

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            lock.withLock { _calls.append("syncNight") }
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            lock.withLock { _calls.append("updateNight") }
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
            lock.withLock {
                _calls.append("saveEditedStops")
                _editedStops.append(ordered)
            }
        }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            lock.withLock {
                _calls.append("syncRankPositions")
                _stopRankRows.append(stops)
            }
        }
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {
            lock.withLock { _calls.append("markWantToTryDone") }
        }
    }

    private let night = "11111111-1111-4111-8111-111111111111"
    private let tacos = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"   // Dinner, 19:00, Loved
    private let bar = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"     // Drinks, 22:00, Fine
    private let ramen = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"   // Dinner on another night, Fine
    private let cafe = "dddddddd-dddd-4ddd-8ddd-dddddddddddd"    // added: Coffee, 20:00, starred
    private let pizza = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"   // added: Dinner, 18:00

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

    /// What Edit Night's Save does.
    @discardableResult
    private func save(_ m: AppModel, adding new: [StopDraft]) -> [String] {
        m.updateNight(eveningId: night, title: "Tacos night", person: "Sam",
                      date: "2026-12-01", stops: drafts(adding: new))
    }

    func testAddedStopIsOnTheNightRightAwayUnrankedWithItsStar() {
        let (m, _) = model()
        let before = m.db
        let timeline = save(m, adding: [cafeDraft])

        XCTAssertEqual(timeline, [tacos, cafe, bar], "19:00, 20:00, 22:00")
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [tacos, cafe, bar])
        let added = m.db.items[cafe]
        XCTAssertEqual(added?.name, "Blue Bottle")
        XCTAssertEqual(added?.subtype, "Cafe")
        XCTAssertEqual(added?.eveningId, night)
        XCTAssertNil(added?.bucket, "nothing asked, nothing ranked")
        XCTAssertTrue(m.db.highlights.contains(cafe), "the star is the stop's signal")
        XCTAssertEqual(m.db.catRanks[.coffee], [cafe])
        // The night's rank and every ranked stop are as they were.
        XCTAssertEqual(m.db.eveningRank, before.eveningRank)
        XCTAssertEqual(m.db.eveningBucket, before.eveningBucket)
        XCTAssertEqual(rankedStopCount(m.db), rankedStopCount(before))
        XCTAssertEqual(venueScoresFor(m.db), venueScoresFor(before))
    }

    /// A new stop in a category with ranked stops goes last there, as a library load puts it.
    func testAddedStopGoesLastInItsCategory() {
        let (m, _) = model()
        save(m, adding: [pizzaDraft])
        XCTAssertEqual(m.db.catRanks[.dinner], [tacos, ramen, pizza])
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [pizza, tacos, bar], "18:00 comes first")
    }

    /// Save's own writes carry the new stop: no stop rank sheet, no extra call.
    func testSaveSendsTheNewStopWithTheEditAndNothingElse() async throws {
        let (m, server) = model()
        save(m, adding: [cafeDraft])
        await m.serverWritesDone()

        XCTAssertEqual(server.calls, ["updateNight", "saveEditedStops", "syncRankPositions"])
        let sent = try XCTUnwrap(server.editedStops.first)
        XCTAssertEqual(sent.map(\.id), [tacos, cafe, bar])
        XCTAssertNil(sent[1].bucket)
        XCTAssertNil(sent[1].categoryRank)
        XCTAssertTrue(sent[1].highlight)

        // `saveEditedStops` inserts it at its slot, with no rank columns, and patches the others.
        let plan = planEditedStopSync(ordered: sent, serverStopIds: [tacos, bar])
        XCTAssertEqual(plan.insert.map(\.stop.id), [cafe])
        XCTAssertEqual(plan.insert.map(\.sortOrder), [1])
        XCTAssertEqual(plan.update.map(\.sortOrder), [0, 2])
        let row = try XCTUnwrap(editedStopInsertRows(plan.insert, nightId: night).first)
        XCTAssertEqual(row["name"] as? String, "Blue Bottle")
        XCTAssertEqual(row["sort_order"] as? Int, 1)
        XCTAssertNil(row["bucket"])
        XCTAssertNil(row["category_rank"])

        // Rank rows never name the unranked stop.
        XCTAssertFalse(server.stopRankRows.flatMap { $0 }.contains { $0.id == cafe })
    }

    func testAddingTwoStopsAsksNothingForEither() async {
        let (m, server) = model()
        save(m, adding: [cafeDraft, pizzaDraft])
        await m.serverWritesDone()
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [pizza, tacos, cafe, bar])
        XCTAssertNil(m.db.items[cafe]?.bucket)
        XCTAssertNil(m.db.items[pizza]?.bucket)
        XCTAssertEqual(server.calls, ["updateNight", "saveEditedStops", "syncRankPositions"])
    }

    /// A night removed meanwhile gets no orphan stops.
    func testNoStopIsAddedToANightThatIsGone() {
        let (m, _) = model()
        m.db.evenings.removeValue(forKey: night)
        save(m, adding: [cafeDraft])
        XCTAssertNil(m.db.items[cafe])
        XCTAssertFalse((m.db.catRanks[.coffee] ?? []).contains(cafe))
    }

    /// The only re-rank left in Edit night is the night's.
    func testRerankTargetIsANight() {
        XCTAssertEqual(RerankTarget.night(night).id, "night:\(night)")
        let s = RankSession(rerank: .night(night), db: database())
        XCTAssertTrue(s.isValid)
        XCTAssertEqual(s.mode, "eveningTriage")
        XCTAssertEqual(s.currentPositionText, "#1 of 2")
    }
}
