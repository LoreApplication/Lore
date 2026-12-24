import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// "I was there" on your night's shared route, end to end on a made-up server: the tap, a save that
/// lands, one that's refused, one with no signal, Undo, and the rows as VoiceOver reads them.
@MainActor
final class RouteWereYouThereAppTests: XCTestCase {
    private typealias Shots = RouteWereYouThereShots

    private final class Server: EditNightServer {
        var edits: [(ordered: [SyncStop], removed: Set<String>)] = []
        var error: Error?
        var otherWrites: [String] = []

        func syncNight(id: String, title: String, person: String, date: String, score: Double?,
                       bucket: Bucket?, rankIndex: Int?, stops: [SyncStop],
                       taggedFromNightId: String?) async throws -> [String] {
            otherWrites.append("syncNight")
            return []
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {
            if let error { throw error }
            otherWrites.append("updateNight")
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {
            XCTFail("A save says which stops it took off, so it can't delete one added elsewhere.")
        }
        func saveEditedStops(nightId: String, ordered: [SyncStop], removed: Set<String>) async throws {
            XCTAssertEqual(nightId, RouteWereYouThereShots.nightId, "never a friend's night")
            if let error { throw error }
            edits.append((ordered, removed))
        }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            otherWrites.append("syncRankPositions")
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws { otherWrites.append("saveRankedNewStop") }
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    private var session: TestSession!
    private let suite = "RouteWereYouThereAppTests"
    private var defaults: UserDefaults!
    private var folder: URL!
    private var store: NightOutbox!

    override func setUp() async throws {
        session = .signedIn(OverlapDemo.me)
        StubNetwork.start { _ in (200, "[]") }
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RouteWereYouThere-\(UUID().uuidString)", isDirectory: true)
        store = NightOutbox(root: folder)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func app(_ server: Server) -> AppModel {
        let m = AppModel(outbox: store)
        m.editNightServer = server
        m.finishLoad(MyLibrary(db: Shots.library, rankingColumnsAvailable: true), editsAtStart: 0)
        return m
    }

    private func prompts() -> ActivityPromptsModel {
        let me = OverlapDemo.me
        return ActivityPromptsModel(store: ActivityPromptStore(defaults: defaults), userId: { me })
    }

    private func mine(_ m: AppModel) -> [Venue] {
        (m.db.evenings[Shots.nightId]?.stopIds ?? []).compactMap { m.db.items[$0] }
    }

    private func route(_ there: RouteWereYouThereModel, _ m: AppModel) throws -> SharedNightDisplay {
        try XCTUnwrap(there.route(Shots.display, mine: mine(m)))
    }

    /// The page noted your stops, then Von Bar's "I was there" was tapped.
    private func tapVonBar(_ there: RouteWereYouThereModel, _ m: AppModel) throws -> Task<Void, Never>? {
        there.note(mine(m))
        let display = try route(there, m)
        return there.add(display.stops[2], on: display, nightId: Shots.nightId, app: m)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: Saved

    func testATapPutsTheStopOnYourNightAtOnceAndSavesOnlyThat() async throws {
        let server = Server(), m = app(server), asked = prompts()
        let there = RouteWereYouThereModel(prompts: asked)
        asked.show([ActivityPrompt(id: "were:" + Shots.samsNightId, kind: .wereYouThere, date: Date(), people: [],
                                   nights: [.init(id: Shots.samsNightId, title: "Friday")],
                                   lead: "Sam added ", title: "Friday", tail: ". Were you there?")])
        let save = try tapVonBar(there, m)

        // Before the server has answered.
        XCTAssertEqual(mine(m).map(\.name), ["The Spaniard", "Bayard's Ale House", "Von Bar"])
        let von = try XCTUnwrap(mine(m).last)
        XCTAssertEqual(von.category, .drinks)
        XCTAssertEqual(von.timeMinutes, 23 * 60)
        XCTAssertEqual(von.latitude, 40.7255)
        XCTAssertNil(von.bucket, "never ranked for you")
        let after = try route(there, m)
        XCTAssertTrue(after.isMine(after.stops[2]))
        XCTAssertTrue(there.justAdded(after.stops[2]))

        await save?.value
        XCTAssertEqual(server.edits.count, 1)
        XCTAssertEqual(server.edits.first?.ordered.map(\.name), ["The Spaniard", "Bayard's Ale House", "Von Bar"])
        XCTAssertEqual(server.edits.first?.removed, [])
        XCTAssertEqual(server.otherWrites, [], "no rankings, no tags, nothing on Sam's night")
        XCTAssertTrue(store.nights(for: OverlapDemo.me).isEmpty, "nothing left to send")
        XCTAssertEqual(asked.items.map(\.id), [], "Activity stops asking")
        XCTAssertEqual(ActivityPromptStore(defaults: defaults).answered(OverlapDemo.me), ["were:" + Shots.samsNightId])
    }

    /// The row it sends: a plain insert, with no rank on it.
    func testAnUnrankedStopOnTheNightIsInserted() async throws {
        let server = Server(), m = app(server)
        await (try tapVonBar(RouteWereYouThereModel(prompts: prompts()), m))?.value
        let ordered = try XCTUnwrap(server.edits.first?.ordered)
        let plan = planEditedStopSync(ordered: ordered, serverStopIds: [Shots.spaniard, Shots.bayards], removed: [])
        let rows = editedStopInsertRows(plan.insert, nightId: Shots.nightId)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?["name"] as? String, "Von Bar")
        XCTAssertEqual(rows.first?["night_id"] as? String, Shots.nightId)
        XCTAssertEqual(rows.first?["sort_order"] as? Int, 2)
        XCTAssertEqual(rows.first?["time_minutes"] as? Int, 23 * 60)
        XCTAssertNil(rows.first?["bucket"])
        XCTAssertNil(rows.first?["category_rank"])
        XCTAssertEqual(plan.deleteIds, [])
    }

    func testASecondTapAddsNothing() async throws {
        let server = Server(), m = app(server), there = RouteWereYouThereModel(prompts: prompts())
        let display = try route(there, m)
        let first = there.add(display.stops[2], on: display, nightId: Shots.nightId, app: m)
        XCTAssertNil(there.add(display.stops[2], on: display, nightId: Shots.nightId, app: m))
        await first?.value
        XCTAssertEqual(mine(m).count, 3)
    }

    func testAStopPastMidnightGoesLast() async throws {
        let server = Server(), m = app(server), there = RouteWereYouThereModel(prompts: prompts())
        await (try tapVonBar(there, m))?.value
        let display = try route(there, m)
        let late = OverlapStop(id: "late", name: "Smalls", category: .club, timeMinutes: 30, peopleIds: [OverlapDemo.sam])
        await there.add(late, on: display, nightId: Shots.nightId, app: m)?.value
        XCTAssertEqual(mine(m).map(\.name), ["The Spaniard", "Bayard's Ale House", "Von Bar", "Smalls"])
        XCTAssertEqual(server.edits.last?.ordered.last?.name, "Smalls")
    }

    // MARK: Not saved

    func testARefusedSaveGoesBackWithALine() async throws {
        let server = Server(), m = app(server), there = RouteWereYouThereModel(prompts: prompts())
        server.error = SupabaseAPI.Err.http(status: 400, code: "23514", message: "violates check constraint")
        await (try tapVonBar(there, m))?.value
        XCTAssertEqual(mine(m).map(\.name), ["The Spaniard", "Bayard's Ale House"])
        XCTAssertEqual(m.db.catRanks[.drinks], [Shots.spaniard, Shots.bayards])
        let after = try route(there, m)
        XCTAssertFalse(after.isMine(after.stops[2]))
        XCTAssertEqual(there.failures[Shots.samsVonBar], RouteWereYouThere.failed(place: "Von Bar"))
        XCTAssertTrue(there.added.isEmpty)
        XCTAssertTrue(store.nights(for: OverlapDemo.me).isEmpty, "it isn't sent again behind your back")
        XCTAssertEqual(ActivityPromptStore(defaults: defaults).answered(OverlapDemo.me), [])

        server.error = nil
        await (try tapVonBar(there, m))?.value
        XCTAssertTrue(there.failures.isEmpty)
        XCTAssertEqual(mine(m).count, 3, "a second try works")
    }

    /// As any edit with no signal: it stays, the banner has Try again, and it goes on reconnect,
    /// after a relaunch too.
    func testOfflineItStaysAndGoesLater() async throws {
        let server = Server(), first = app(server), there = RouteWereYouThereModel(prompts: prompts())
        server.error = URLError(.notConnectedToInternet)
        await (try tapVonBar(there, first))?.value
        XCTAssertEqual(mine(first).map(\.name).last, "Von Bar")
        XCTAssertTrue(there.failures.isEmpty)
        XCTAssertTrue(first.bannerRetriesNights)
        XCTAssertEqual(store.night(Shots.nightId, ownerId: OverlapDemo.me)?.unsentEdits, 1)

        server.error = nil
        let second = app(server)
        XCTAssertEqual(mine(second).map(\.name).last, "Von Bar", "the library that loaded doesn't have it yet")
        await waitUntil { store.nights(for: OverlapDemo.me).isEmpty }
        let sent = try XCTUnwrap(server.edits.last?.ordered.last)
        XCTAssertEqual(sent.name, "Von Bar")
        XCTAssertTrue(sent.savesUnranked, "or it would be left out of the insert")
    }

    func testANightThatIsNotOnTheServerCannotTakeOne() throws {
        let m = AppModel()
        XCTAssertNil(m.addUnrankedStop(UnsavedStop(id: "x", name: "Von Bar", category: .drinks), to: "e1"))
    }

    // MARK: Undo

    func testUndoTakesItOffAgain() async throws {
        let server = Server(), m = app(server), there = RouteWereYouThereModel(prompts: prompts())
        await (try tapVonBar(there, m))?.value
        let id = try XCTUnwrap(mine(m).last?.id)
        let added = try route(there, m)
        there.undo(added.stops[2], nightId: Shots.nightId, app: m)
        XCTAssertEqual(mine(m).map(\.name), ["The Spaniard", "Bayard's Ale House"])
        let after = try route(there, m)
        XCTAssertFalse(after.isMine(after.stops[2]))
        await m.serverWritesDone()
        XCTAssertEqual(server.edits.last?.removed, [id.lowercased()])
        XCTAssertEqual(m.db.items[Shots.spaniard]?.bucket, .loved, "the others are as they were")
    }

    func testUndoBeforeItWasSentNeverSendsIt() async throws {
        let server = Server(), m = app(server), there = RouteWereYouThereModel(prompts: prompts())
        let save = try tapVonBar(there, m)
        there.undo(try route(there, m).stops[2], nightId: Shots.nightId, app: m)
        await save?.value
        await m.serverWritesDone()
        XCTAssertFalse(server.edits.contains { $0.ordered.contains { $0.name == "Von Bar" } })
        XCTAssertEqual(mine(m).count, 2)
    }

    /// Undo took off a stop with its rank and photos, in one tap. Edit night removes it from then on.
    func testUndoGoesOnceTheStopIsRankedOrHasPhotos() async throws {
        let server = Server(), m = app(server), there = RouteWereYouThereModel(prompts: prompts())
        await (try tapVonBar(there, m))?.value
        let id = try XCTUnwrap(mine(m).last?.id)
        let row = try route(there, m).stops[2]
        XCTAssertTrue(there.canUndo(row, in: m.db))
        m.db.items[id]?.bucket = .loved
        XCTAssertTrue(there.justAdded(row), "Edit stays")
        XCTAssertFalse(there.canUndo(row, in: m.db))
        there.undo(row, nightId: Shots.nightId, app: m)
        XCTAssertEqual(mine(m).count, 3, "a tap that was already on its way does nothing")

        m.db.items[id]?.bucket = nil
        there.notePhotos([Shots.spaniard])
        XCTAssertTrue(there.canUndo(row, in: m.db), "another stop's")
        there.notePhotos([id])
        there.notePhotos([])
        XCTAssertFalse(there.canUndo(row, in: m.db), "sent since, and still its photo")
        there.undo(row, nightId: Shots.nightId, app: m)
        XCTAssertEqual(mine(m).count, 3)
    }

    // MARK: On the page

    private func page(_ m: AppModel, _ there: RouteWereYouThereModel) -> NightRecapView {
        NightRecapView(eveningId: Shots.nightId, model: m, isPresented: .constant(true),
                       fixture: NightPageFixture(myId: OverlapDemo.me, myInitial: "R", drawsMap: true),
                       sharedPreview: SharedNightModel(service: FakeOverlapService(), preloaded: Shots.display),
                       wereThere: there)
    }

    func testTheRowOffersItAndTurnsIntoYours() throws {
        for size in [DynamicTypeSize.large, .accessibility5] {
            // Its own outbox: the last round's unsent stop would come back with this one's app.
            store = NightOutbox(root: folder.appendingPathComponent("\(size)", isDirectory: true))
            let m = app(Server()), there = RouteWereYouThereModel(prompts: prompts())
            try ScreenElements.read(page(m, there), size: size, height: 6_000) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertEqual(labels.filter { $0.hasPrefix("I was there") }, ["I was there, Von Bar"], "\(size): \(labels)")
                XCTAssertNotNil(ScreenElements.button("Add a stop", in: elements), "\(size)")
                let button = try XCTUnwrap(ScreenElements.button("I was there, Von Bar", in: elements))
                XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 43.5, "\(size)")
                XCTAssertTrue(button.accessibilityActivate())
            }
            XCTAssertEqual(mine(m).last?.name, "Von Bar")
            try ScreenElements.read(page(m, there), size: size, height: 6_000) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertFalse(labels.contains { $0.hasPrefix("I was there") }, "\(size)")
                XCTAssertNotNil(ScreenElements.button("Edit, Von Bar", in: elements), "\(size): \(labels)")
                XCTAssertNotNil(ScreenElements.button("Undo, Von Bar", in: elements), "\(size)")
                XCTAssertTrue(labels.contains("Von Bar, 11 PM, with Sam"), "\(size): \(labels)")
            }
        }
    }

    /// A route drawn anywhere else (the share card, a screen with no actions) has no buttons.
    func testARouteWithNoActionsHasNoButtons() throws {
        try ScreenElements.read(SharedRouteList(display: Shots.display)) { elements in
            XCTAssertFalse(elements.contains { $0.accessibilityTraits.contains(.button) })
        }
    }

    func testEditOpensEditNightOnTheStop() {
        XCTAssertEqual(EditNightFocus.stop("abc").anchor, "abc")
    }
}
