import XCTest
import LoreCore
@testable import LoreApp

/// The two overlapping-nights bugs the #278 bug bash found with the flag on (fixed on #277):
/// 1. A second Add within the Undo window dropped the first add's write.
/// 2. An add that failed after its sheet (or the morning debrief) closed was silent, and was kept
///    nowhere to send again.
/// Everything runs on `FakeOverlapService` and a store in a temporary folder (no network).
@MainActor
final class OverlapAddSafetyTests: XCTestCase {
    private let me = OverlapDemo.me

    private let lebain = OverlapSuggestion(sourceNightId: OverlapDemo.samsNight.nightId, stopId: "s-lebain",
                                           friendName: "Sam", placeName: "Le Bain",
                                           timeMinutes: 23 * 60 + 20, date: OverlapDemo.samsNight.date)

    private func freshSeen() -> OverlapSeen {
        let name = "overlap-add-safety-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return OverlapSeen(defaults: defaults)
    }

    private func tempOutbox() -> OverlapAddOutbox {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("overlap-adds-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return OverlapAddOutbox(store: PendingStopAddStore(folder: dir))
    }

    private func kept(_ outbox: OverlapAddOutbox) -> [String] {
        outbox.store?.adds(for: me).map(\.stopId) ?? []
    }

    /// Lets the banner's main-actor hop run: until `done`, and a moment more for anything that shouldn't come.
    private func settle(until done: () -> Bool = { true }) async throws {
        await Until.eventually(done)
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    // MARK: Bug 1: a double Add within the Undo window

    func testTwoAddsWithinTheUndoWindowBothGoOut() async {
        let service = FakeOverlapService()
        service.addLatency = 50_000_000
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion, lebain],
                                            seen: freshSeen(), outbox: tempOutbox())
        model.undoWindow = 300_000_000
        model.retryDelays = []
        let first = Task { await model.accept(OverlapDemo.suggestion) }
        await Until.eventually { model.done != nil }
        let second = Task { await model.accept(lebain) }
        await first.value
        await second.value
        XCTAssertEqual(Set(service.added.map { $0.stopId }), ["s-pisellino", "s-lebain"],
                       "the second Add must not call off the first one's write")
        XCTAssertEqual(service.added.count, 2)
        // The server makes your night for the date if you have none, so two adds sent at once
        // could each make one and split the first off (CI caught the parallel writes).
        XCTAssertEqual(service.mostAddsAtOnce, 1, "one add at a time, so both land on one night")
        XCTAssertTrue(model.suggestions.isEmpty)
    }

    func testAMorningAddAndAnAddToMyNightNeverGoAtOnce() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.addLatency = 50_000_000
        let outbox = tempOutbox()
        let morning = MorningSuggestionsModel(service: service, preloaded: [lebain], seen: freshSeen(),
                                              meId: { self.me }, outbox: outbox)
        morning.undoWindow = 0
        morning.retryDelays = []
        let sheet = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                      service: service, meId: { self.me }, outbox: outbox)
        sheet.undoWindow = 0
        sheet.retryDelays = []
        await sheet.load()
        async let fromSheet: Void = sheet.addAll()
        async let fromMorning: Void = morning.accept(lebain)
        _ = await (fromSheet, fromMorning)
        XCTAssertEqual(service.mostAddsAtOnce, 1)
        XCTAssertTrue(service.added.map { $0.stopId }.contains("s-pisellino"))
        XCTAssertTrue(kept(outbox).isEmpty, "everything landed")
    }

    func testNotMeOnAnotherSuggestionKeepsAnAddInItsWindow() async {
        let service = FakeOverlapService()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion, lebain],
                                            seen: freshSeen())
        model.undoWindow = 300_000_000
        model.retryDelays = []
        let adding = Task { await model.accept(OverlapDemo.suggestion) }
        await Until.eventually { model.done != nil }
        model.dismiss(lebain)
        await adding.value
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
    }

    func testUndoAfterTwoAddsCallsOffOnlyTheLast() async {
        let service = FakeOverlapService()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion, lebain],
                                            seen: freshSeen())
        model.undoWindow = 300_000_000
        model.retryDelays = []
        let first = Task { await model.accept(OverlapDemo.suggestion) }
        await Until.eventually { model.done != nil }
        let second = Task { await model.accept(lebain) }
        await Until.eventually { model.done?.suggestion == lebain }
        model.undo()
        await first.value
        await second.value
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"], "the first add still lands")
        XCTAssertEqual(model.suggestions, [lebain], "the undone one is back")
    }

    func testAddUndoAddWritesOnce() async {
        let service = FakeOverlapService()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen())
        model.undoWindow = 300_000_000
        model.retryDelays = []
        let first = Task { await model.accept(OverlapDemo.suggestion) }
        await Until.eventually { model.done != nil }
        model.undo()
        let again = Task { await model.accept(OverlapDemo.suggestion) }
        await first.value
        await again.value
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
    }

    // MARK: Bug 2: kept from the tap, and a failure shows after the sheet closes

    func testAnAddIsKeptFromTheTapUntilItLands() async {
        let service = FakeOverlapService()
        let outbox = tempOutbox()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen(),
                                            meId: { self.me }, outbox: outbox)
        model.undoWindow = 300_000_000
        model.retryDelays = []
        let adding = Task { await model.accept(OverlapDemo.suggestion) }
        await Until.eventually { model.done != nil }
        XCTAssertEqual(kept(outbox), ["s-pisellino"], "on disk before the Undo window ends")
        await adding.value
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
        XCTAssertTrue(kept(outbox).isEmpty, "landed: nothing left to keep")
    }

    func testUndoKeepsNothing() async {
        let service = FakeOverlapService()
        let outbox = tempOutbox()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen(),
                                            meId: { self.me }, outbox: outbox)
        model.undoWindow = 300_000_000
        let adding = Task { await model.accept(OverlapDemo.suggestion) }
        await Until.eventually { model.done != nil }
        model.undo()
        await adding.value
        XCTAssertTrue(service.added.isEmpty)
        XCTAssertTrue(kept(outbox).isEmpty)
    }

    func testAMorningAddThatFailsShowsOnTheBannerAndIsKept() async throws {
        let service = FakeOverlapService()
        service.failAdds = true
        let outbox = tempOutbox()
        let app = AppModel(overlapAdds: outbox)
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen(),
                                            meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = [0]
        await model.accept(OverlapDemo.suggestion)
        try await settle { app.syncMessage != nil }
        XCTAssertEqual(app.syncMessage, "Bar Pisellino didn't save to your night. offline",
                       "shown on the app's banner, not only on the debrief")
        XCTAssertTrue(app.bannerRetriesNights, "with Try again")
        XCTAssertEqual(kept(outbox), ["s-pisellino"], "kept for the next try")

        // The connection comes back: the kept add goes, and its line leaves the banner.
        service.failAdds = false
        let landed = await outbox.retryKept(ownerId: me, service: service, announce: true, retryDelays: [],
                                            isSignedIn: { _ in true })
        try await settle { landed == 1 && app.syncMessage == nil }
        XCTAssertEqual(landed, 1)
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
        XCTAssertTrue(kept(outbox).isEmpty)
        XCTAssertNil(app.syncMessage)
    }

    func testAnAddToMyNightThatFailsAfterTheSheetClosesShowsOnTheBanner() async throws {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.failAdds = true
        let outbox = tempOutbox()
        let app = AppModel(overlapAdds: outbox)
        var model: AddToMyNightModel? = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                                          service: service, meId: { self.me }, outbox: outbox)
        model?.undoWindow = 300_000_000
        model?.retryDelays = [0]
        await model?.load()
        let adding = Task { [model] in await model?.addAll() }
        await Until.eventually { model?.phase == .added }
        XCTAssertEqual(Set(kept(outbox)), ["s-pisellino", "s-lebain"], "kept from the tap")
        // Done: the sheet closes while the write waits out its window.
        model = nil
        await adding.value
        try await settle { app.syncMessage?.components(separatedBy: "\n").count == 2 }
        let lines = app.syncMessage?.components(separatedBy: "\n") ?? []
        XCTAssertEqual(Set(lines), ["Bar Pisellino didn't save to your night. offline",
                                    "Le Bain didn't save to your night. offline"])
        XCTAssertTrue(app.bannerRetriesNights)
        XCTAssertEqual(Set(kept(outbox)), ["s-pisellino", "s-lebain"], "nothing lost")
    }

    func testOneStopFailingDoesntHoldBackTheOthers() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        service.failAddsFirst = 1
        let outbox = tempOutbox()
        let model = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                      service: service, meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = []
        await model.load()
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-lebain"], "the second stop still went")
        XCTAssertEqual(model.phase, .failed)
        XCTAssertEqual(kept(outbox), ["s-pisellino"], "only the failed one is kept")
        await model.addAll()
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-lebain", "s-pisellino"], "Try again sends just that one")
        XCTAssertEqual(model.phase, .added)
        XCTAssertTrue(kept(outbox).isEmpty)
    }

    func testKeptAddsGoAgainAfterARelaunch() async {
        let service = FakeOverlapService()
        service.failAdds = true
        let outbox = tempOutbox()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen(),
                                            meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = []
        await model.accept(OverlapDemo.suggestion)

        guard let folder = outbox.store?.folder else { return XCTFail("no store") }
        let relaunched = OverlapAddOutbox(store: PendingStopAddStore(folder: folder))
        service.failAdds = false
        let landed = await relaunched.retryKept(ownerId: me, service: service, announce: true, retryDelays: [],
                                                isSignedIn: { _ in true })
        XCTAssertEqual(landed, 1)
        XCTAssertEqual(service.added.map { $0.stopId }, ["s-pisellino"])
        XCTAssertTrue(relaunched.store?.adds(for: me).isEmpty ?? false)
    }

    func testAKeptAddNeverGoesUnderAnotherAccount() async {
        let service = FakeOverlapService()
        service.failAdds = true
        let outbox = tempOutbox()
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion], seen: freshSeen(),
                                            meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = []
        await model.accept(OverlapDemo.suggestion)
        service.failAdds = false
        let signedOut = await outbox.retryKept(ownerId: me, service: service, announce: true, retryDelays: [],
                                               isSignedIn: { _ in false })
        XCTAssertEqual(signedOut, 0)
        let otherAccount = await outbox.retryKept(ownerId: OverlapDemo.sam, service: service, announce: true,
                                                  retryDelays: [], isSignedIn: { _ in true })
        XCTAssertEqual(otherAccount, 0)
        XCTAssertTrue(service.added.isEmpty)
        XCTAssertEqual(kept(outbox), ["s-pisellino"], "still kept for when this account signs in")
    }

    func testAnAccountSwitchInTheUndoWindowSendsNothing() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let outbox = tempOutbox()
        var account = me
        let model = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                      service: service, meId: { account }, outbox: outbox)
        model.undoWindow = 300_000_000
        model.retryDelays = []
        await model.load()
        let adding = Task { await model.addAll() }
        await Until.eventually { model.phase == .added }
        account = OverlapDemo.sam
        await adding.value
        XCTAssertTrue(service.added.isEmpty, "never sent as the next account")
        XCTAssertFalse(outbox.hasFailures, "not on the next account's banner")
        XCTAssertEqual(Set(kept(outbox)), ["s-pisellino", "s-lebain"], "kept for its own account")
    }

    func testAServerWithoutTheFunctionKeepsNothing() async {
        let service = FakeOverlapService(nights: [OverlapDemo.samsNight])
        let outbox = tempOutbox()
        let model = AddToMyNightModel(sourceNightId: OverlapDemo.samsNight.nightId, ownerName: "Sam",
                                      service: service, meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = []
        await model.load()
        service.missingFunctions = true
        await model.addAll()
        XCTAssertTrue(model.fallbackToRankItToo)
        XCTAssertTrue(kept(outbox).isEmpty, "it could never land, so nothing waits to be sent")
        XCTAssertFalse(outbox.hasFailures)
    }

    func testEveryFailedAddStaysOnTheBannerUntilItLands() async throws {
        let service = FakeOverlapService()
        service.failAdds = true
        let outbox = tempOutbox()
        let app = AppModel(overlapAdds: outbox)
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion, lebain],
                                            seen: freshSeen(), meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = []
        await model.accept(OverlapDemo.suggestion)
        try await settle { app.syncMessage != nil }
        await model.accept(lebain)
        try await settle { app.syncMessage?.components(separatedBy: "\n").count == 2 }
        XCTAssertTrue(app.bannerRetriesNights)
        XCTAssertEqual(app.syncMessage?.components(separatedBy: "\n"),
                       ["Bar Pisellino didn't save to your night. offline",
                        "Le Bain didn't save to your night. offline"], "a second failure doesn't push out the first")

        // Try again: both go, and the banner clears once both have landed.
        service.failAdds = false
        let landed = await outbox.retryKept(ownerId: me, service: service, announce: true, retryDelays: [],
                                            isSignedIn: { _ in true })
        try await settle { landed == 2 && app.syncMessage == nil }
        XCTAssertEqual(landed, 2)
        XCTAssertNil(app.syncMessage)
        XCTAssertFalse(outbox.hasFailures)
    }

    /// Regression (#315): a failed add of a friend's stop replaced an unsaved night's "saved only on this
    /// phone" with its own line. Both stay on the banner.
    func testAFailedAddKeepsTheSavedOnlyOnThisPhoneLine() async throws {
        let service = FakeOverlapService()
        service.failAdds = true
        let outbox = tempOutbox()
        let app = AppModel(overlapAdds: outbox)
        let draftsLine = AppModel.keptDraftsLine(1)
        app.report([draftsLine], offerRetry: true)
        let model = MorningSuggestionsModel(service: service, preloaded: [OverlapDemo.suggestion],
                                            seen: freshSeen(), meId: { self.me }, outbox: outbox)
        model.undoWindow = 0
        model.retryDelays = []
        await model.accept(OverlapDemo.suggestion)
        try await settle()

        XCTAssertEqual(app.syncMessage?.components(separatedBy: "\n"),
                       [draftsLine, "Bar Pisellino didn't save to your night. offline"])
        XCTAssertTrue(app.bannerRetriesNights)
    }
}
