import XCTest
import LoreCore
@testable import LoreApp

/// December 23 bug bash, wave 2: Edit Night.
/// - A stop that reached the phone or the server while the sheet was open was deleted by Save,
///   because every stop missing from the sheet counted as removed.
/// - A stop with no time was saved as 8 PM by any edit.
final class BugBashWave2EditNightTests: XCTestCase {

    private final class FakeServer: EditNightServer {
        var edits: [(ordered: [SyncStop], removed: Set<String>)] = []

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] { [] }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
            XCTFail("An edit says which stops it removed.")
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws {
            edits.append((ordered, removed))
        }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private let night = "11111111-1111-4111-8111-111111111111"
    private let tacos = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let bar = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let late = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"

    private func stop(_ id: String, _ name: String, _ category: LoreCore.Category, at minutes: Int?) -> Venue {
        Venue(id: id, name: name, category: category, eveningId: night, bucket: .loved, timeMinutes: minutes)
    }

    private func model(_ stops: [Venue]) -> (AppModel, FakeServer) {
        var db = emptyDatabase()
        for v in stops {
            db.items[v.id] = v
            db.catRanks[v.category, default: []].append(v.id)
        }
        db.evenings[night] = Evening(id: night, title: "Friday", person: "", date: "2026-12-18", stopIds: stops.map(\.id))
        db.eveningRank = [night]
        db.eveningBucket = [night: .loved]
        let m = AppModel()
        m.db = db
        let server = FakeServer()
        m.editNightServer = server
        return (m, server)
    }

    /// What Edit Night opens with.
    private func drafts(_ m: AppModel) -> [StopDraft] {
        StopDraft.saved((m.db.evenings[night]?.stopIds ?? []).compactMap { m.db.items[$0] }, highlights: m.db.highlights)
    }

    // MARK: A stop that arrived while the sheet was open

    func testAStopThatArrivedWhileEditNightWasOpenStays() async {
        let (m, server) = model([stop(tacos, "Tacos", .dinner, at: 19 * 60), stop(bar, "Dive bar", .drinks, at: 23 * 60)])
        let opened = [tacos, bar]
        let sheet = drafts(m).filter { $0.tmpId != tacos }   // the person takes Tacos off

        // A sync brings a stop from another phone before Save.
        m.db.items[late] = stop(late, "Smalls", .other, at: 21 * 60)
        m.db.catRanks[.other] = [late]
        m.db.evenings[night]?.stopIds = [tacos, late, bar]

        let timeline = m.updateNight(eveningId: night, title: "Friday", person: "", date: "2026-12-18",
                                     stops: sheet, opened: opened)
        await m.serverWritesDone()

        XCTAssertEqual(timeline, [late, bar])
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [late, bar])
        XCTAssertEqual(m.db.items[late]?.name, "Smalls")
        XCTAssertEqual(m.db.catRanks[.other], [late], "it keeps its rank")
        XCTAssertNil(m.db.items[tacos], "the stop the person removed goes")
        XCTAssertEqual(server.edits.count, 1)
        XCTAssertEqual(server.edits.first?.ordered.map(\.id), [late, bar])
        XCTAssertEqual(server.edits.first?.removed, [tacos])
    }

    func testOnlyRemovedStopsAreDeletedOnTheServer() {
        let kept = SyncStop(id: bar, name: "Dive bar", category: .drinks, subtype: nil, area: nil, highlight: false,
                            bucket: .loved, categoryRank: 0, timeMinutes: nil, latitude: nil, longitude: nil)
        // The server also has a stop this phone has never seen.
        let plan = planEditedStopSync(ordered: [kept], serverStopIds: [tacos, bar, late], removed: [tacos.uppercased()])
        XCTAssertEqual(plan.deleteIds, [tacos])
        XCTAssertEqual(plan.update.map(\.stop.id), [bar])
        XCTAssertTrue(planEditedStopSync(ordered: [kept], serverStopIds: [bar, late], removed: []).deleteIds.isEmpty)
        // A stop removed and then put back isn't deleted.
        XCTAssertTrue(planEditedStopSync(ordered: [kept], serverStopIds: [bar], removed: [bar]).deleteIds.isEmpty)
    }

    // MARK: A stop with no time

    func testAStopWithNoTimeStillHasNoneAfterAnEdit() async {
        let (m, server) = model([stop(bar, "Dive bar", .drinks, at: 22 * 60), stop(tacos, "Tacos", .dinner, at: nil)])
        let sheet = drafts(m)
        XCTAssertEqual(sheet.map(\.hasTime), [true, false])

        m.updateNight(eveningId: night, title: "A new name", person: "", date: "2026-12-18",
                      stops: sheet, opened: [bar, tacos])
        await m.serverWritesDone()

        XCTAssertNil(m.db.items[tacos]?.timeMinutes)
        XCTAssertEqual(m.db.items[bar]?.timeMinutes, 22 * 60)
        XCTAssertEqual(m.db.evenings[night]?.stopIds, [bar, tacos], "it keeps its place")
        XCTAssertEqual(server.edits.first?.ordered.map(\.timeMinutes), [22 * 60, nil])
    }

    func testMovingTheTimeGivesTheStopOne() async {
        let (m, server) = model([stop(tacos, "Tacos", .dinner, at: nil)])
        var sheet = drafts(m)
        XCTAssertNil(sheet[0].savedTime)
        sheet[0].timeMinutes = steppedTime(sheet[0].timeMinutes, by: timeStepMinutes)
        XCTAssertEqual(sheet[0].savedTime, 20 * 60 + 15)

        m.updateNight(eveningId: night, title: "Friday", person: "", date: "2026-12-18", stops: sheet, opened: [tacos])
        await m.serverWritesDone()
        XCTAssertEqual(m.db.items[tacos]?.timeMinutes, 20 * 60 + 15)
        XCTAssertEqual(server.edits.first?.ordered.first?.timeMinutes, 20 * 60 + 15)
    }
}
