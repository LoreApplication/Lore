import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Regression (PR 254, reported by Noah's side): a night could be lost if Lore was closed on
/// "Which stop made the night?". The ranking was done, but the ranked night lived only in
/// `RankSession` until a pick or Skip, so closing the app there dropped it. Now leaving the
/// screen on that moment saves the night as ranked (as Skip), kept on the phone until the server
/// has it, so it is back in your nights after a relaunch.
///
/// Offline: a local library, a fake server that is unreachable, and `StubNetwork`. A "relaunch"
/// is a new `AppModel` on the same kept-nights folder.
@MainActor
final class BestStopAppCloseTests: XCTestCase {

    /// The server can't be reached, so the phone's kept copy is the night's only copy.
    private final class OfflineServer: EditNightServer, @unchecked Sendable {
        private let lock = NSLock()
        private var _calls = 0
        var calls: Int { lock.withLock { _calls } }
        func syncNight(id: String, title: String, person: String, date: String, score: Double?, bucket: Bucket?,
                       rankIndex: Int?, stops: [SyncStop], taggedFromNightId: String?) async throws -> [String] {
            lock.withLock { _calls += 1 }
            throw URLError(.notConnectedToInternet)
        }
        func updateNight(id: String, title: String, person: String, date: String) async throws {}
        func saveEditedStops(nightId: String, ordered: [SyncStop]) async throws {}
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {
            throw URLError(.notConnectedToInternet)
        }
        func saveRankedNewStop(_ params: AddStopWithRankParams) async throws {}
        func markWantToTryDone(matching stops: [(name: String, placeId: String?)]) async throws {}
    }

    /// The rank step as the add flow shows it, with the scene's phase under the test's control.
    private final class Box: ObservableObject {
        @Published var flow: FlowState
        @Published var phase: ScenePhase = .active
        init(_ flow: FlowState) { self.flow = flow }
    }

    private struct Host: View {
        @ObservedObject var box: Box
        let session: RankSession
        let model: AppModel
        var onNightSaved: (() -> Void)? = nil
        var body: some View {
            RankStepView(flow: $box.flow, session: session, model: model, onNightSaved: onNightSaved)
                .environment(\.scenePhase, box.phase)
        }
    }

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var savedDefaults: [String: Any] = [:]
    private let account = "66666666-6666-4666-8666-666666666666"
    private var folder: URL!
    private var store: UnsentNightStore!
    private var window: UIWindow?

    override func setUp() async throws {
        for k in keys { savedDefaults[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(account, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        StubNetwork.start { _ in (200, "[]") }
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("BestStopAppCloseTests-\(UUID().uuidString)", isDirectory: true)
        store = UnsentNightStore(folder: folder)
    }

    override func tearDown() async throws {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        StubNetwork.stop()
        try? FileManager.default.removeItem(at: folder)
        for k in keys {
            if let v = savedDefaults[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    // MARK: Made-up data

    /// Two older nights, each with a drinks and a dinner stop.
    private func library() -> MyLibrary {
        var db = emptyDatabase()
        let a = "a1111111-1111-4111-8111-111111111111", b = "b2222222-2222-4222-8222-222222222222"
        db.evenings[a] = Evening(id: a, title: "Oysters, then a secret disco", person: "", date: "2026-11-27",
                                 stopIds: ["d1", "c1"])
        db.evenings[b] = Evening(id: b, title: "Karaoke for Kemi", person: "", date: "2026-12-01",
                                 stopIds: ["d2", "c2"])
        db.items["d1"] = Venue(id: "d1", name: "Attaboy", category: .drinks, eveningId: a, bucket: .loved)
        db.items["c1"] = Venue(id: "c1", name: "Via Carota", category: .dinner, eveningId: a, bucket: .loved)
        db.items["d2"] = Venue(id: "d2", name: "Old Town Bar", category: .drinks, eveningId: b, bucket: .fine)
        db.items["c2"] = Venue(id: "c2", name: "Joe's Pizza", category: .dinner, eveningId: b, bucket: .fine)
        db.catRanks[.drinks] = ["d1", "d2"]
        db.catRanks[.dinner] = ["c1", "c2"]
        db.eveningRank = [a, b]
        db.eveningBucket = [a: .loved, b: .fine]
        return MyLibrary(db: db, rankingColumnsAvailable: true)
    }

    /// The night being logged: two stops, so the best-stop moment opens after the ranking.
    private func barCrawl() -> FlowState {
        var f = FlowState()
        f.phase = "rank"
        f.title = "WV Holiday Bar Crawl"
        f.date = "2026-12-12"
        f.stops = [StopDraft(tmpId: "t1", name: "Holiday Tap Room", category: .drinks, timeMinutes: 20 * 60),
                   StopDraft(tmpId: "t2", name: "Hilltop Diner", category: .dinner, timeMinutes: 23 * 60)]
        return f
    }

    /// A launch: a new model on the kept-nights folder, with the server's library loaded.
    private func launch(_ server: OfflineServer) -> AppModel {
        let m = AppModel(unsentStore: store)
        m.editNightServer = server
        m.finishLoad(library(), editsAtStart: 0)
        return m
    }

    /// Answers the whole ranking (Loved it, and the new one wins every face-off).
    private func rankAll(_ s: RankSession) {
        for _ in 0..<40 where !s.bestStopOpen && !s.finished {
            guard let r = s.ranker else { return XCTFail("the capped flow") }
            switch r.step {
            case .gut, .nightGut: s.beginSearch(.loved)
            default: s.answerCompare(newIsBetter: true)
            }
        }
    }

    private func show(_ view: some View) async {
        let frame = CGRect(origin: .zero, size: XLLayoutProbe.phone)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let w = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: frame)
        w.frame = frame
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        w.layoutIfNeeded()
        window = w
        await settle()
    }

    /// Lets SwiftUI run its updates (the main actor is free while this waits).
    private func settle() async {
        try? await Task.sleep(nanoseconds: 500_000_000)
    }

    // MARK: The regression

    /// Lore is backgrounded (and then closed) on the pick screen: the night is kept on the phone
    /// as ranked, and the next launch has it in your nights, in the place it was ranked.
    func testANightSurvivesTheAppClosingOnThePickScreen() async throws {
        let server = OfflineServer()
        let first = launch(server)
        let session = try XCTUnwrap(first.newNightRankSession(barCrawl()), "the library is loaded")
        rankAll(session)
        session.climbs = []
        XCTAssertTrue(session.bestStopOpen, "on Which stop made the night?")
        let box = Box(barCrawl())
        await show(Host(box: box, session: session, model: first))
        XCTAssertTrue(store.nights(for: account).isEmpty, "nothing saved before leaving the screen")

        // Swiped up to the app switcher, then out of Lore.
        box.phase = .inactive
        await settle()
        box.phase = .background
        await settle()
        // The night joins your ranked nights when it is saved, not before.
        let rankedAt = try XCTUnwrap(session.work.eveningRank.firstIndex(of: session.eveningId))

        let kept = store.nights(for: account)
        XCTAssertEqual(kept.map(\.nightId), [session.eveningId], "kept on the phone before the app is closed")
        XCTAssertEqual(kept.first?.evening.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(kept.first?.stops.map(\.name), ["Holiday Tap Room", "Hilltop Diner"])
        XCTAssertEqual(kept.first?.bucket, .loved, "ranked, as answered")
        XCTAssertEqual(kept.first?.highlights, [], "saved as Skip: no best stop")
        XCTAssertTrue(session.finished)
        XCTAssertFalse(session.bestStopOpen)
        XCTAssertEqual(box.flow.phase, "reveal", "coming back shows Saved, not the pick again")

        // Back to Lore and out again: saved once only.
        box.phase = .active
        await settle()
        box.phase = .background
        await settle()
        await first.serverWritesDone()
        XCTAssertEqual(server.calls, 1, "one save, not one per trip out of Lore")
        XCTAssertEqual(store.nights(for: account).count, 1)

        // The app is closed. Next launch: the night is back in your nights, in its place.
        let second = launch(server)
        XCTAssertEqual(second.db.evenings[session.eveningId]?.title, "WV Holiday Bar Crawl")
        XCTAssertEqual(second.db.eveningRank.firstIndex(of: session.eveningId), rankedAt)
        XCTAssertEqual(second.db.eveningBucket[session.eveningId], .loved)
        let stops = second.db.evenings[session.eveningId]?.stopIds ?? []
        XCTAssertEqual(stops.count, 2)
        for id in stops {
            let v = try XCTUnwrap(second.db.items[id])
            XCTAssertNotNil(v.bucket, "\(v.name) keeps its rank")
            XCTAssertEqual(second.db.catRanks[v.category]?.contains(id), true, "\(v.name) is in its list")
        }
        await second.serverWritesDone()
    }

    /// New night out's draft goes in the same step that saves the night on leaving, not on a
    /// later screen change, so a closed app never brings the saved night back as a draft too
    /// ("Picked up where you left off", then logged twice).
    func testTheDraftGoesWhenTheNightIsSavedOnLeaving() async throws {
        let drafts = LogDraftStore(folder: folder.appendingPathComponent("LogDraft", isDirectory: true),
                                   ownerId: { [account] in account })
        let draft = LogDraftSession(store: drafts)
        var typed = barCrawl()
        typed.phase = "log"
        draft.begin(&typed, prefillDate: nil)
        XCTAssertTrue(drafts.hasDraft, "the night's details are a draft while it's ranked")

        let model = launch(OfflineServer())
        let session = try XCTUnwrap(model.newNightRankSession(barCrawl()))
        rankAll(session)
        session.climbs = []
        XCTAssertTrue(session.bestStopOpen)
        let box = Box(barCrawl())
        await show(Host(box: box, session: session, model: model, onNightSaved: { draft.nightSaved() }))
        XCTAssertTrue(drafts.hasDraft, "still a draft on the pick screen")

        box.phase = .inactive
        await settle()

        XCTAssertEqual(store.nights(for: account).map(\.nightId), [session.eveningId], "the night is kept")
        XCTAssertFalse(drafts.hasDraft, "and is no longer a draft")
        await model.serverWritesDone()
    }

    /// Only the best-stop moment saves on leaving: mid-ranking the night isn't ranked yet (New
    /// night out's draft keeps its details), and a night already saved isn't saved again.
    func testLeavingTheScreenSavesOnlyFromTheMoment() throws {
        let s = RankSession(flow: barCrawl(), db: library().db)
        XCTAssertFalse(s.appLeftScreen(), "first gut take still to give")
        XCTAssertFalse(s.finished)

        rankAll(s)
        XCTAssertTrue(s.bestStopOpen)
        XCTAssertTrue(s.appLeftScreen())
        XCTAssertTrue(s.finished)
        XCTAssertFalse(s.bestStopOpen)
        XCTAssertTrue(s.work.highlights.isEmpty)
        XCTAssertNil(try XCTUnwrap(s.result).bestStopId)
        XCTAssertFalse(s.appLeftScreen(), "already saved")
    }
}
