import XCTest
@testable import LoreApp

/// The Private account switch (Settings and Profile, `AccountPrivacyModel`) against reloads and
/// saves that answer late. Each server call waits at a gate the test opens, so the order is fixed:
/// no network, no timing. A late reload (Settings reloads when Follow requests closes) must not
/// undo a flip, a failed reload must not lock the switch, and a flip made while a save is on its
/// way must not be dropped.
@MainActor
final class AccountPrivacyRaceTests: XCTestCase {

    /// One held server answer: the call waits here until the test opens it. Main actor, so the
    /// waiter is stored before `entered` says the call has arrived.
    @MainActor
    private final class Gate {
        private var waiter: CheckedContinuation<Bool, Error>?
        private(set) var entered = 0

        func wait() async throws -> Bool {
            try await withCheckedThrowingContinuation { continuation in
                waiter = continuation
                entered += 1
            }
        }

        func open(_ value: Bool) {
            waiter?.resume(returning: value)
            waiter = nil
        }

    }

    /// What the model sent to the server, in order.
    @MainActor
    private final class Sent {
        private(set) var values: [Bool] = []
        func add(_ on: Bool) -> Int {
            values.append(on)
            return values.count
        }
    }

    /// A model that has loaded "private" from the server, with no waiting requests.
    private func loadedPrivate() async -> AccountPrivacyModel {
        let model = AccountPrivacyModel()
        model.fetch = { true }
        model.save = { $0 }
        model.fetchIncomingCount = { 0 }
        await model.load()
        XCTAssertTrue(model.available)
        XCTAssertTrue(model.isPrivate)
        return model
    }

    /// Lets the tasks the test started run until `done` is true (or about two seconds pass).
    private func until(_ done: () -> Bool) async {
        var tries = 0
        while !done() && tries < 2000 {
            tries += 1
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        let reached = done()
        XCTAssertTrue(reached, "the held call was reached")
    }

    // The PrivateAccountTests sim failure: the reload started when Follow requests closed reads
    // "private", the person switches to public, then that read's answer lands.
    func testAReloadThatReadBeforeAFlipDoesNotUndoIt() async {
        let model = await loadedPrivate()
        let read = Gate()
        model.fetch = { try await read.wait() }
        let reload = Task { await model.load() }
        await until { read.entered == 1 }

        await model.set(false)
        XCTAssertFalse(model.isPrivate, "switched to public")

        read.open(true)
        await reload.value
        XCTAssertFalse(model.isPrivate, "the stale read doesn't switch it back")
        XCTAssertTrue(model.available)
        XCTAssertNil(model.failure)
    }

    // The same, with the read answering while the save is still on its way.
    func testAReloadAnsweringDuringASaveDoesNotUndoTheFlip() async {
        let model = await loadedPrivate()
        let read = Gate()
        let write = Gate()
        model.fetch = { try await read.wait() }
        model.save = { _ in try await write.wait() }

        let reload = Task { await model.load() }
        await until { read.entered == 1 }
        let flip = Task { await model.set(false) }
        await until { write.entered == 1 }

        read.open(true)
        await reload.value
        XCTAssertFalse(model.isPrivate, "the stale read doesn't switch it back mid-save")

        write.open(false)
        await flip.value
        XCTAssertFalse(model.isPrivate)
        XCTAssertFalse(model.saving)
    }

    // A reload that starts after the flip has saved reads the new setting and shows it.
    func testAReloadAfterTheSaveStillApplies() async {
        let model = await loadedPrivate()
        await model.set(false)
        model.fetch = { true }   // changed elsewhere (another phone)
        await model.load()
        XCTAssertTrue(model.isPrivate, "a fresh read is still shown")
    }

    // A reload that fails (no connection for a moment) keeps the switch working: disabling it
    // would swallow the next tap.
    func testAFailedReloadKeepsTheSwitchUsable() async {
        let model = await loadedPrivate()
        model.fetch = { throw URLError(.notConnectedToInternet) }
        await model.load()
        XCTAssertTrue(model.available, "the switch stays on")
        XCTAssertNil(model.note)
        XCTAssertTrue(model.isPrivate, "at the last known setting")

        await model.set(false)
        XCTAssertFalse(model.isPrivate, "and a flip still goes through")
    }

    // A first load that fails still says why the switch can't be used.
    func testAFailedFirstLoadExplains() async {
        let model = AccountPrivacyModel()
        model.fetch = { throw URLError(.notConnectedToInternet) }
        model.fetchIncomingCount = { 0 }
        await model.load()
        XCTAssertFalse(model.available)
        XCTAssertEqual(model.note, AccountPrivacyModel.loadFailed)
    }

    // #335 finding 63: private accounts are always on, so an answer without the setting is a setting
    // that didn't load, never "Private accounts aren't switched on yet."
    func testAnAnswerWithoutTheSettingReadsAsNotLoaded() async {
        let model = AccountPrivacyModel()
        model.fetch = { nil }
        model.fetchIncomingCount = { 0 }
        await model.load()
        XCTAssertFalse(model.available)
        XCTAssertEqual(model.note, AccountPrivacyModel.loadFailed)
    }

    // A refusal from the server (LORE2 carries that old sentence) shows the app's own words.
    func testAServerRefusalNeverShowsItsOwnSentence() async {
        let model = await loadedPrivate()
        model.save = { _ in
            throw SupabaseAPI.Err.http(status: 400, code: "LORE2", message: "Private accounts aren't switched on yet.")
        }
        await model.set(false)
        XCTAssertTrue(model.isPrivate)
        XCTAssertEqual(model.failure, AccountPrivacyModel.saveFailed)
    }

    // Flip to public, then back to private before the first save answers: the second flip is
    // shown at once and sent after the first, so the server ends private.
    func testAFlipDuringASaveIsQueuedNotDropped() async {
        let model = await loadedPrivate()
        let write = Gate()
        let sent = Sent()
        model.save = { on in
            if await sent.add(on) == 1 { return try await write.wait() }
            return on
        }

        let first = Task { await model.set(false) }
        await until { write.entered == 1 }
        XCTAssertTrue(model.saving)

        await model.set(true)
        XCTAssertTrue(model.isPrivate, "the second flip shows straight away")

        write.open(false)
        await first.value
        XCTAssertEqual(sent.values, [false, true], "both flips reach the server, in order")
        XCTAssertTrue(model.isPrivate)
        XCTAssertFalse(model.saving)
    }

    // PrivateAccountTests: a quick tap while Settings is busy. The switch has to move on this
    // turn, before any save Task runs, or the tap is lost and the control snaps back.
    func testAFlipShowsOnThisTurnBeforeTheSaveStarts() async {
        let model = await loadedPrivate()
        let write = Gate()
        model.save = { _ in try await write.wait() }

        model.flip(false)
        XCTAssertFalse(model.isPrivate, "the tap shows at once")

        await until { write.entered == 1 }
        XCTAssertTrue(model.saving)
        write.open(false)
        await until { !model.saving }
        XCTAssertFalse(model.isPrivate)
    }

    // The same tap while a save is already on its way: it still shows, and is sent after.
    func testAFlipWhileSavingShowsAtOnce() async {
        let model = await loadedPrivate()
        let write = Gate()
        let sent = Sent()
        model.save = { on in
            if await sent.add(on) == 1 { return try await write.wait() }
            return on
        }

        model.flip(false)
        await until { write.entered == 1 }
        model.flip(true)
        XCTAssertTrue(model.isPrivate, "the second tap shows while the first save is out")

        write.open(false)
        await until { !model.saving }
        XCTAssertEqual(sent.values, [false, true])
        XCTAssertTrue(model.isPrivate)
    }

    // A save that fails puts the switch back to what the server last said.
    func testAFailedSaveGoesBackToTheServersSetting() async {
        let model = await loadedPrivate()
        model.save = { _ in throw URLError(.notConnectedToInternet) }
        await model.set(false)
        XCTAssertTrue(model.isPrivate)
        XCTAssertEqual(model.failure, AccountPrivacyModel.saveFailed)
        XCTAssertFalse(model.saving)
    }
}
