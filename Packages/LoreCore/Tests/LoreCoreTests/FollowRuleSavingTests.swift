import XCTest
@testable import LoreCore

/// "Who can follow you?" at sign-up: nobody may ever believe they're private while anyone can follow them.
/// The server is made up; nothing leaves the phone.
@MainActor
final class FollowRuleSavingTests: XCTestCase {
    private let suite = "FollowRuleSavingTests"
    private var defaults: UserDefaults!
    private var server: Server!
    private var me: String? = "u1"

    private struct Lost: Error {}

    /// The account's setting, and what goes wrong on the way to it.
    @MainActor
    private final class Server {
        var isPrivate = false
        var offline = false
        /// The change lands and its answer is lost.
        var losesAnswers = false
        var writes: [Bool] = []
        var beforeWrite: ((Bool) async -> Void)?

        func save(_ on: Bool) async throws -> Bool {
            await beforeWrite?(on)
            if offline { throw Lost() }
            writes.append(on)
            isPrivate = on
            if losesAnswers { throw Lost() }
            return on
        }
        func read() throws -> Bool? {
            if offline { throw Lost() }
            return isPrivate
        }
    }

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        server = Server()
        me = "u1"
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    /// A new one is Lore opened again: only what's in `defaults` is left.
    private func saver() -> FollowRuleSaving {
        let server = server!
        return FollowRuleSaving(save: { try await server.save($0) }, read: { try await server.read() },
                                userId: { [unowned self] in self.me }, unsaved: UnsavedPrivateChoice(defaults: defaults))
    }

    private func model(_ s: FollowRuleSaving, new: Bool = true, patience: Double = 2) -> FollowRulePage {
        FollowRulePage(saver: s, isNewAccount: new, patience: patience)
    }

    // MARK: Anyone on Lore

    func testAnyoneIsPickedAlreadyAndSendsNothing() async {
        server.offline = true
        let m = model(saver())
        XCTAssertEqual(m.picked, .anyone, "before any answer, and with no connection")
        await m.load()
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertEqual(server.writes, [])
        XCTAssertFalse(m.couldNotCheck, "a new account is what the page says")
    }

    // MARK: People you approve

    func testApproveIsSavedBeforeGoingOn() async {
        let s = saver(), m = model(s)
        m.pick(.approved)
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertTrue(server.isPrivate)
        XCTAssertFalse(s.isWaiting)
    }

    func testNoSignalSaysSoAndKeepsTrying() async {
        server.offline = true
        let s = saver(), m = model(s)
        m.pick(.approved)
        let on = await m.goOn()
        XCTAssertFalse(on, "it doesn't go on by itself")
        XCTAssertEqual(m.phase, .notSaved(.approved))
        XCTAssertTrue(s.isWaiting, "the feed and Settings say so too")
        await s.retry()
        XCTAssertTrue(s.isWaiting)
        server.offline = false
        await s.retry()
        XCTAssertFalse(s.isWaiting)
        XCTAssertTrue(server.isPrivate)
        await s.retry()
        XCTAssertEqual(server.writes, [true], "once it's saved, nothing more is sent")
    }

    /// iOS closed Lore while it was saving, or right after.
    func testLoreClosedHalfwayGoesOnWhereItWas() async {
        server.offline = true
        let first = model(saver())
        first.pick(.approved)
        _ = await first.goOn()

        let s = saver(), again = model(s)
        XCTAssertTrue(s.isWaiting)
        XCTAssertEqual(again.picked, .approved)
        await again.load()
        XCTAssertEqual(again.picked, .approved)
        server.offline = false
        await s.retry()
        XCTAssertTrue(server.isPrivate)
    }

    /// Saved, closed, and opened again with no signal: the page can't say "Anyone" over a private account.
    func testASavedChoiceIsNotShownAsAnyoneLater() async {
        let first = model(saver())
        first.pick(.approved)
        _ = await first.goOn()
        server.offline = true
        let again = model(saver())
        XCTAssertNil(again.picked)
        await again.load()
        XCTAssertNil(again.picked)
        XCTAssertTrue(again.couldNotCheck)
    }

    /// "Yes" from the server isn't enough when the account reads as open.
    func testOnlyTheServersOwnReadCounts() async {
        let s = saver()
        s.save = { $0 }
        let m = model(s)
        m.pick(.approved)
        let on = await m.goOn()
        XCTAssertFalse(on)
        XCTAssertTrue(s.isWaiting)
    }

    func testALostAnswerIsReadBack() async {
        server.losesAnswers = true
        let s = saver(), m = model(s)
        m.pick(.approved)
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertFalse(s.isWaiting)
        XCTAssertEqual(server.writes, [true])
    }

    /// A server that takes a minute: the page says it isn't saved, and stops saying so when it is.
    func testASlowSaveDoesNotHoldThePage() async {
        let gate = Gate()
        server.beforeWrite = { _ in await gate.wait() }
        let s = saver(), m = model(s, patience: 0.2)
        m.pick(.approved)
        let on = await m.goOn()
        XCTAssertFalse(on)
        XCTAssertEqual(m.phase, .notSaved(.approved))
        XCTAssertTrue(s.isWaiting)
        gate.open()
        await settle { !s.isWaiting }
        XCTAssertTrue(server.isPrivate)
        m.saverChanged(isWaiting: s.isWaiting)
        XCTAssertEqual(m.phase, .picking)
    }

    // MARK: Changing your mind

    func testBackToAnyoneIsSentAndNeverUndone() async {
        let s = saver(), m = model(s)
        m.pick(.approved)
        _ = await m.goOn()
        m.pick(.anyone)
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertEqual(server.writes, [true, false])
        await s.retry()
        XCTAssertFalse(server.isPrivate)
    }

    func testAnyoneThatFailsSaysSoAndIsNotRetried() async {
        let s = saver(), m = model(s)
        m.pick(.approved)
        _ = await m.goOn()
        server.offline = true
        m.pick(.anyone)
        let on = await m.goOn()
        XCTAssertFalse(on)
        XCTAssertEqual(m.phase, .notSaved(.anyone))
        server.offline = false
        await s.retry()
        XCTAssertTrue(server.isPrivate, "nothing opens an account by itself")
    }

    /// Approved, Anyone, Approved while the first is still out: it ends private, whatever lands when.
    func testTheLastChoiceWins() async {
        let gate = Gate()
        server.beforeWrite = { _ in await gate.wait() }
        let s = saver()
        async let first = s.makePrivate()
        await settle { s.isWaiting }
        async let second = s.makeOpen()
        await settle { !s.isWaiting }
        async let third = s.makePrivate()
        await settle { s.isWaiting }
        gate.open()
        let answers = await (first, second, third)
        XCTAssertFalse(answers.1, "the older Anyone never went out")
        XCTAssertTrue(answers.2)
        XCTAssertTrue(server.isPrivate)
        XCTAssertFalse(server.writes.contains(false))
        XCTAssertFalse(s.isWaiting)
    }

    /// Settings is newer: an answer from sign-up isn't sent over it.
    func testSettingsTakesOver() async {
        server.offline = true
        let s = saver()
        _ = await s.makePrivate()
        await s.letGo()
        server.offline = false
        await s.retry()
        XCTAssertEqual(server.writes, [])
        XCTAssertFalse(s.isWaiting)
    }

    // MARK: Another phone, another account

    /// A private account signing in on a new phone: the page opens on what it has, and going on keeps it.
    func testANewPhoneKeepsAPrivateAccount() async {
        server.isPrivate = true
        let m = model(saver(), new: false)
        XCTAssertNil(m.picked, "nothing is claimed before the server has said")
        await m.load()
        XCTAssertEqual(m.picked, .approved)
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertEqual(server.writes, [])
        XCTAssertTrue(server.isPrivate)
    }

    func testANewPhoneWithNoSignalChangesNothing() async {
        server.isPrivate = true
        server.offline = true
        let m = model(saver(), new: false)
        await m.load()
        XCTAssertNil(m.picked)
        XCTAssertTrue(m.couldNotCheck)
        server.offline = false
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertTrue(server.isPrivate)
    }

    /// The setting came in after a tap: the tap stays.
    func testATapIsNotOverruledByTheAnswer() async {
        server.isPrivate = true
        let m = model(saver(), new: false)
        m.pick(.anyone)
        await m.load()
        XCTAssertEqual(m.picked, .anyone)
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertEqual(server.writes, [false], "picked by hand over a private account, so it's sent")
    }

    /// The same with the setting never read: the tap still counts.
    func testATapOnAnyoneCountsWhenTheSettingIsUnknown() async {
        server.isPrivate = true
        let m = model(saver(), new: false)
        m.pick(.anyone)
        let on = await m.goOn()
        XCTAssertTrue(on)
        XCTAssertFalse(server.isPrivate)
    }

    func testAnotherAccountIsNeverChanged() async {
        server.offline = true
        let s = saver()
        _ = await s.makePrivate()
        me = "u2"
        server.offline = false
        await s.retry()
        XCTAssertFalse(s.isWaiting)
        XCTAssertEqual(server.writes, [])
        me = "u1"
        await s.retry()
        XCTAssertEqual(server.writes, [true], "back in the first one, it's sent")
    }

    /// Someone else signed in while it was out.
    func testAnAnswerForSomeoneElseDoesNotCount() async {
        server.beforeWrite = { [unowned self] _ in self.me = "u2" }
        let s = saver()
        let saved = await s.makePrivate()
        XCTAssertFalse(saved)
        XCTAssertTrue(UnsavedPrivateChoice(defaults: defaults).waits("u1"))
    }

    // MARK: Helpers

    @MainActor
    private final class Gate {
        private var isOpen = false
        func open() { isOpen = true }
        func wait() async { while !isOpen { try? await Task.sleep(nanoseconds: 5_000_000) } }
    }

    private func settle(_ done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done())
    }
}
