import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Where offline sync (#171) and New night out's draft (#153) meet. Tapping Rank before your nights
/// have loaded turns the draft into a held night: one copy on the phone, never two, that follows
/// the edits, is put back in full, and only goes when it's ranked or discarded.
/// The real screens, in a window, with a fake server. Buttons are "tapped" with the notifications
/// `ScreenshotHarness` uses, which run the same code.
@MainActor
final class HeldNightFlowTests: XCTestCase {

    private final class FakeServer: NightSyncServer {
        let userId: String? = "11111111-1111-4111-8111-111111111111"
        var online: Bool
        private(set) var saves: [PendingNight] = []
        init(online: Bool) { self.online = online }

        static let library: AppDatabase = {
            var db = emptyDatabase()
            db.evenings["a"] = Evening(id: "a", title: "A", person: "", date: "2026-11-01", stopIds: [])
            db.eveningRank = ["a"]
            db.eveningBucket = ["a": .loved]
            return db
        }()

        func fetchMyLibrary() async throws -> MyLibrary {
            guard online else { throw URLError(.notConnectedToInternet) }
            return MyLibrary(db: Self.library, rankingColumnsAvailable: true)
        }
        func savePendingNight(_ night: PendingNight) async throws -> [String] { saves.append(night); return [] }
        func updateSavedNight(_ night: PendingNight, newTags: [PendingTag]) async throws -> [String] { [] }
        func syncRankPositions(nights: [NightRankRow], stops: [StopRankRow]) async throws {}
        func putNightPhoto(_ jpeg: Data, id: String, nightId: String) async throws -> String { "" }
        func attachNightPhoto(url: String, nightId: String, mayBeThere: Bool) async throws {}
    }

    private var folder: URL!
    private var window: UIWindow?

    override func setUp() {
        super.setUp()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("HeldNightFlowTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func draftStore() -> LogDraftStore { LogDraftStore(folder: folder, ownerId: { "user-a" }) }

    private func makeModel(online: Bool) -> AppModel {
        let server = FakeServer(online: online)
        return AppModel(server: server, store: PendingWriteStore(directory: nil, ownerId: server.userId ?? ""),
                        sleep: { _ in try await Task.sleep(nanoseconds: 3_600_000_000_000) })
    }

    private func tacos() -> FlowState {
        var flow = FlowState()
        flow.title = "Tacos"
        flow.date = "2026-12-06"
        flow.stops = [StopDraft(tmpId: IDGen.next(), name: "Taco Spot", category: .dinner, timeMinutes: 19 * 60)]
        return flow
    }

    private func show<V: View>(_ view: V) {
        let frame = CGRect(origin: .zero, size: XLLayoutProbe.phone)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let w = scene.map(UIWindow.init(windowScene:)) ?? UIWindow(frame: frame)
        w.frame = frame
        w.rootViewController = UIHostingController(rootView: view)
        w.makeKeyAndVisible()
        window = w
        settle()
    }

    private func settle(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func tap(_ button: Notification.Name) {
        NotificationCenter.default.post(name: button, object: nil)
        settle()
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(8)
        while !condition(), Date() < deadline { settle(0.05) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: Draft to held night

    /// Offline: the log screen's draft is on the phone; Rank this night moves it to a held night.
    /// Leaving both behind would bring the same night back twice.
    func testRankingBeforeTheHistoryLoadsTurnsTheDraftIntoOneHeldNight() {
        let model = makeModel(online: false)
        show(AddFlowView(model: model, auth: AuthModel(), isPresented: .constant(true),
                         didLogNight: .constant(false), prefill: tacos(), draftStore: draftStore()))
        XCTAssertTrue(draftStore().hasDraft)
        XCTAssertTrue(model.heldNights.isEmpty, "nothing is held while it's being logged")

        tap(ScreenshotHarness.tapRankNotification)

        XCTAssertEqual(model.heldNights.map(\.title), ["Tacos"])
        XCTAssertEqual(model.heldNights.first?.stops.map(\.name), ["Taco Spot"])
        XCTAssertFalse(draftStore().hasDraft, "the draft would come back as a second night")
        XCTAssertEqual(model.rankGate, .failed, "the waiting screen offers Try again")
        XCTAssertTrue(model.pendingStore.nights.isEmpty, "not ranked, so nothing to send")
    }

    /// With your nights in, Rank this night goes straight to ranking: nothing is held, and the
    /// draft stays until the night is saved.
    func testRankingWithTheHistoryLoadedHoldsNothing() {
        let model = makeModel(online: true)
        show(AddFlowView(model: model, auth: AuthModel(), isPresented: .constant(true),
                         didLogNight: .constant(false), prefill: tacos(), draftStore: draftStore()))
        waitUntil { model.libraryLoaded }

        tap(ScreenshotHarness.tapRankNotification)

        XCTAssertTrue(model.heldNights.isEmpty)
        XCTAssertTrue(draftStore().hasDraft)
    }

    /// A held night has its own copy, so it keeps no draft, leaves another night's draft alone,
    /// and keeps its own date when a reminder's date is waiting.
    func testAHeldNightOnTheLogScreenIsNotADraft() {
        let store = draftStore()
        var other = FlowState()
        other.title = "Another half-logged night"
        XCTAssertTrue(store.save(other))

        var held = tacos()
        held.heldNightId = "held-1"
        XCTAssertFalse(LogDraftSession.keepsDraft(held))
        let session = LogDraftSession(store: store)
        session.begin(&held, prefillDate: "2026-12-11")
        session.flowChanged(held)
        XCTAssertEqual(held.date, "2026-12-06")
        XCTAssertEqual(held.title, "Tacos")
        XCTAssertEqual(store.savedDraft()?.title, "Another half-logged night")
    }

    // MARK: The X on a held night

    /// A held night open on the log screen, with the history in.
    private func openHeld(_ model: AppModel, _ flow: FlowState, shown: Binding<Bool>) throws {
        let id = model.holdNight(flow)
        waitUntil { model.libraryLoaded }
        let held = try XCTUnwrap(model.heldNights.first { $0.id == id })
        show(AddFlowView(model: model, auth: AuthModel(), isPresented: shown,
                         didLogNight: .constant(false), prefill: model.flowForHeld(held), draftStore: draftStore()))
    }

    func testDiscardDeletesTheHeldNight() throws {
        let model = makeModel(online: true)
        var shown = true
        try openHeld(model, tacos(), shown: Binding(get: { shown }, set: { shown = $0 }))

        tap(ScreenshotHarness.tapCloseNotification)
        XCTAssertTrue(shown, "asks first")
        tap(ScreenshotHarness.tapKeepEditingNotification)
        XCTAssertTrue(shown)
        XCTAssertEqual(model.heldNights.count, 1)

        tap(ScreenshotHarness.tapCloseNotification)
        tap(ScreenshotHarness.tapDiscardNotification)
        XCTAssertFalse(shown)
        XCTAssertTrue(model.heldNights.isEmpty, "Discard left the night on the phone")
        XCTAssertFalse(draftStore().hasDraft)
    }

    func testKeepForLaterClosesAndKeepsTheHeldNight() throws {
        let model = makeModel(online: true)
        var shown = true
        try openHeld(model, tacos(), shown: Binding(get: { shown }, set: { shown = $0 }))

        tap(ScreenshotHarness.tapCloseNotification)
        tap(ScreenshotHarness.tapKeepForLaterNotification)
        XCTAssertFalse(shown)
        XCTAssertEqual(model.heldNights.map(\.title), ["Tacos"])
    }

    /// Nothing left to rank: closes without asking, and the held copy goes.
    func testTheXOnAHeldNightWithNoStopsDropsIt() throws {
        let model = makeModel(online: true)
        var shown = true
        var empty = tacos()
        empty.stops = []
        try openHeld(model, empty, shown: Binding(get: { shown }, set: { shown = $0 }))

        tap(ScreenshotHarness.tapCloseNotification)
        XCTAssertFalse(shown)
        XCTAssertTrue(model.heldNights.isEmpty)
    }

    // MARK: From the tabs

    /// The held night opens by itself once the history is in, filled in: the sheet used to be able
    /// to open with the prefill it had before (none). Then "+" opens it again after Keep for later.
    /// Discard reaches the held night only if that night is the one on screen.
    func testTheHeldNightOpensFilledInFromTheTabs() throws {
        StubNetwork.start { _ in (500, "") }
        defer { StubNetwork.stop() }
        let flagKey = "onboardingDone.\(SupabaseAPI.shared.userId ?? "")"
        let savedFlag = UserDefaults.standard.object(forKey: flagKey)
        defer { UserDefaults.standard.set(savedFlag, forKey: flagKey) }
        Onboarding.markDone()

        let model = makeModel(online: true)
        model.isSignedIn = { false }   // hold it first; the history arrives once the tabs are up
        model.holdNight(tacos())
        XCTAssertFalse(model.libraryLoaded)
        model.isSignedIn = { true }

        show(RootView(auth: AuthModel(), model: model))
        waitUntil { self.window?.rootViewController?.presentedViewController != nil }
        settle(1)
        XCTAssertTrue(model.libraryLoaded)
        tap(ScreenshotHarness.tapCloseNotification)
        XCTAssertNotNil(window?.rootViewController?.presentedViewController, "an empty form would just close")
        tap(ScreenshotHarness.tapKeepForLaterNotification)
        waitUntil { self.window?.rootViewController?.presentedViewController == nil }
        settle(1)
        XCTAssertEqual(model.heldNights.count, 1)
        XCTAssertNil(window?.rootViewController?.presentedViewController, "closing it doesn't reopen it")

        tap(ScreenshotHarness.openNewNightNotification)
        waitUntil { self.window?.rootViewController?.presentedViewController != nil }
        settle(1)
        tap(ScreenshotHarness.tapCloseNotification)
        tap(ScreenshotHarness.tapDiscardNotification)
        waitUntil { model.heldNights.isEmpty }
    }
}
