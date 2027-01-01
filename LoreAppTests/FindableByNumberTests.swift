import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// "People with my number can find me", and how often the Feed sends your contacts' numbers.
/// Offline: `TrendsStub` answers for the users table.
@MainActor
final class FindableByNumberTests: XCTestCase {
    private var session: TestSession!
    private let uid = "71717171-7171-4171-8171-717171717171"
    private let api = SupabaseAPI.shared
    private var server = TrendsStub.Server()
    private var folder: URL!
    /// Where a waiting choice is kept: a suite of its own for each test.
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() async throws {
        session = .signedIn(uid, access: "test-access", refresh: "test-refresh", username: "tester")
        server = TrendsStub.Server()
        TrendsStub.start(server)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FindableByNumber-\(UUID().uuidString)")
        OfflineCopies.store = SavedCopies(root: folder)
        suite = "FindableByNumber-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    /// A saver as a fresh launch makes it. Its own timer never fires unless a test hands it a `sleep`.
    private func makeSaver(sleep: @escaping (TimeInterval) async throws -> Void = { _ in throw CancellationError() })
        -> FindableByNumberSaver {
        FindableByNumberSaver(defaults: defaults, sleep: sleep)
    }

    private func settle(until done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    override func tearDown() async throws {
        OfflineCopies.store?.clear()
        OfflineCopies.store = nil
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
        TrendsStub.stop()
        session.end()
    }

    // MARK: The setting

    func testReadsAndChangesOnlyYourOwnRow() async throws {
        server.reply = #"[{"findable_by_number":false}]"#
        let on = try await api.fetchFindableByNumber()
        XCTAssertEqual(on, false)
        let saved = try await api.setFindableByNumber(false)
        XCTAssertFalse(saved)
        XCTAssertEqual(server.requests.map(\.method), ["GET", "PATCH"])
        XCTAssertTrue(server.requests.allSatisfy { $0.query["id"] == "eq.\(uid)" && $0.query["select"] == "findable_by_number" })
        XCTAssertEqual(server.requests.last?.body.count, 1, "nothing else is sent")
        XCTAssertEqual(server.requests.last?.body["findable_by_number"] as? Bool, false)
    }

    func testNoRowInSettingsUntilTheServerHasIt() async {
        server.status = 400
        server.reply = #"{"code":"42703","message":"column users.findable_by_number does not exist"}"#
        let model = FindableByNumberModel(saver: makeSaver())
        await model.load()
        XCTAssertFalse(model.available)
        await model.set(false)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(server.requests.count, 1, "nothing to change yet")
    }

    /// The server's own no. (A reply that never comes keeps the choice: below.)
    func testAChangeThatFailsGoesBackAndSaysSo() async {
        let saver = makeSaver()
        let model = FindableByNumberModel(saver: saver)
        model.fetch = { true }
        model.save = { _ in throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "no") }
        await model.load()
        await model.set(false)
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(model.failure, FindableByNumberModel.saveFailed)
        XCTAssertNil(saver.waiting, "a refused choice isn't sent again")
        XCTAssertNil(model.note)
        model.save = { $0 }
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.failure)
    }

    /// Turned off while the page was still reading the setting again: the late answer said On.
    func testAnAnswerFromBeforeTheChangeIsDropped() async {
        let model = FindableByNumberModel(saver: makeSaver())
        model.fetch = { true }
        model.save = { $0 }
        await model.load()
        model.fetch = {
            await model.set(false)
            return true
        }
        await model.load()
        XCTAssertFalse(model.isOn)
    }

    // MARK: A reply that never comes

    /// The save's reply was lost (offline, a timeout): the switch went back on its own.
    func testALostReplyKeepsTheChoice() async {
        let saver = makeSaver()
        let model = FindableByNumberModel(saver: saver)
        model.fetch = { true }
        model.save = { _ in throw URLError(.networkConnectionLost) }
        await model.load()
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.failure)
        XCTAssertFalse(model.saving)
        XCTAssertEqual(model.note, FindableByNumberModel.notSavedYet)
        await model.load()
        XCTAssertFalse(model.isOn, "reading the page again keeps the choice")
    }

    func testTheChoiceIsWrittenDownBeforeItIsSent() async {
        let saver = makeSaver()
        var keptWhenSent: Bool?
        saver.save = { keptWhenSent = saver.waiting; return $0 }
        let model = FindableByNumberModel(saver: saver)
        model.fetch = { true }
        await model.load()
        await model.set(false)
        XCTAssertEqual(keptWhenSent, false)
        XCTAssertNil(saver.waiting, "cleared once the server confirms")
        XCTAssertNil(model.note)
    }

    func testAfterARelaunchTheChoiceIsStillThereAndIsSentWhenTheConnectionReturns() async {
        var server = true
        var online = true
        func make() -> (FindableByNumberSaver, FindableByNumberModel) {
            let saver = makeSaver()
            saver.save = { if !online { throw URLError(.notConnectedToInternet) }; server = $0; return $0 }
            let model = FindableByNumberModel(saver: saver)
            model.fetch = { if !online { throw URLError(.notConnectedToInternet) }; return server }
            return (saver, model)
        }
        let (_, first) = make()
        await first.load()
        online = false
        await first.set(false)
        XCTAssertFalse(first.isOn)

        let (saver, again) = make()
        XCTAssertTrue(again.available, "the row is there with no answer from the server")
        XCTAssertFalse(again.isOn)
        await again.load()
        XCTAssertFalse(again.isOn)
        XCTAssertEqual(again.note, FindableByNumberModel.notSavedYet)

        online = true
        await again.load()
        XCTAssertFalse(again.isOn, "the server's old value doesn't replace a waiting choice")
        XCTAssertTrue(server)

        await saver.retry()
        XCTAssertFalse(server)
        XCTAssertFalse(again.isOn)
        XCTAssertNil(again.note)
        XCTAssertNil(saver.waiting)
        let (_, later) = make()
        await later.load()
        XCTAssertFalse(later.isOn)
        XCTAssertNil(later.note)
    }

    /// The same, through the real requests.
    func testTheRealRequestsKeepTheChoiceUntilTheServerAnswers() async {
        let saver = makeSaver()
        let model = FindableByNumberModel(saver: saver)
        server.reply = #"[{"findable_by_number":true}]"#
        await model.load()
        server.lost = true
        await model.set(false)
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.failure)
        XCTAssertEqual(saver.waiting, false)

        server.lost = false
        server.status = 503
        server.reply = #"{"message":"upstream is down"}"#
        await saver.retry()
        XCTAssertEqual(saver.waiting, false)
        server.status = 200
        server.reply = "<html>Sign in to this network</html>"
        await saver.retry()
        XCTAssertEqual(saver.waiting, false)

        server.reply = #"[{"findable_by_number":false}]"#
        await saver.retry()
        XCTAssertNil(saver.waiting)
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.note)
        XCTAssertEqual(server.requests.last?.method, "PATCH")
        XCTAssertEqual(server.requests.last?.body["findable_by_number"] as? Bool, false)
    }

    /// The server says no to a choice that was waiting: the switch goes back and says so.
    func testARefusedRetryGoesBackAndSaysSo() async {
        let saver = makeSaver()
        saver.save = { _ in throw URLError(.timedOut) }
        let model = FindableByNumberModel(saver: saver)
        model.fetch = { true }
        await model.load()
        await model.set(false)
        saver.save = { _ in throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "no") }
        await saver.retry()
        XCTAssertTrue(model.isOn)
        XCTAssertEqual(model.failure, FindableByNumberModel.saveFailed)
        XCTAssertNil(model.note)
        XCTAssertNil(saver.waiting)
    }

    func testOnlyTheServersOwnNoCountsAsNo() {
        func refused(_ status: Int) -> Bool {
            FindableByNumberSaver.isRefusal(SupabaseAPI.Err.http(status: status, code: nil, message: ""))
        }
        XCTAssertEqual([400, 403, 404].filter(refused), [400, 403, 404])
        XCTAssertEqual([401, 408, 425, 429, 500, 502, 503, 504].filter(refused), [])
        XCTAssertTrue(FindableByNumberSaver.isRefusal(SupabaseAPI.Err.api(FindableByNumberModel.saveFailed)))
        XCTAssertFalse(FindableByNumberSaver.isRefusal(URLError(.timedOut)))
        XCTAssertFalse(FindableByNumberSaver.isRefusal(CancellationError()))
    }

    /// A read asked for before a waiting choice landed answers after it.
    func testAReadFromBeforeTheRetryLandedIsDropped() async {
        let saver = makeSaver()
        saver.save = { _ in throw URLError(.timedOut) }
        let model = FindableByNumberModel(saver: saver)
        model.fetch = { true }
        await model.load()
        await model.set(false)
        saver.save = { $0 }
        model.fetch = {
            await saver.retry()
            return true
        }
        await model.load()
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.note)
    }

    /// An older try is still out when the choice changes: one request at a time, and the newest lands last.
    func testTheNewestChoiceLandsLast() async {
        for olderLands in [true, false] {
            let saver = makeSaver()
            var server = true
            var sent: [Bool] = []
            var out = 0, most = 0
            var held: CheckedContinuation<Void, Never>?
            saver.save = { on in
                sent.append(on)
                let call = sent.count
                out += 1
                most = max(most, out)
                defer { out -= 1 }
                if call == 1 { throw URLError(.timedOut) }
                if call == 2 {
                    await withCheckedContinuation { held = $0 }
                    if !olderLands { throw URLError(.timedOut) }
                }
                server = on
                return on
            }
            let model = FindableByNumberModel(saver: saver)
            model.fetch = { true }
            await model.load()
            await model.set(false)
            let older = Task { await saver.retry() }
            await settle { held != nil }
            let newer = Task { await model.set(true) }
            await settle { saver.waiting == true }
            XCTAssertEqual(sent, [false, false], "nothing else goes while one is out")
            held?.resume()
            await older.value
            await newer.value
            XCTAssertEqual(sent, [false, false, true])
            XCTAssertEqual(most, 1)
            XCTAssertTrue(server)
            XCTAssertTrue(model.isOn)
            XCTAssertNil(model.note)
            XCTAssertNil(saver.waiting)
        }
    }

    func testAWaitingChoiceStaysWithItsAccount() async {
        let other = "72727272-7272-4272-8272-727272727272"
        var sent: [Bool] = []
        let saver = makeSaver()
        saver.save = { sent.append($0); throw URLError(.notConnectedToInternet) }
        let model = FindableByNumberModel(saver: saver)
        model.fetch = { true }
        await model.load()
        await model.set(false)
        sent = []

        SupabaseAPI.shared.clearSession()
        await saver.retry()
        session.signIn(other)
        await saver.retry()
        let theirs = FindableByNumberModel(saver: saver)
        theirs.fetch = { true }
        await theirs.load()
        XCTAssertTrue(theirs.isOn)
        XCTAssertNil(theirs.note)
        XCTAssertEqual(sent, [], "nothing goes while its account is away")

        session.signIn(uid)
        saver.save = { sent.append($0); return $0 }
        await saver.retry()
        XCTAssertEqual(sent, [false])
        XCTAssertNil(saver.waiting)
    }

    /// Log out while a try is out: its failure isn't taken for the server's no.
    func testLogOutMidRequestKeepsTheChoice() async {
        let saver = makeSaver()
        saver.save = { _ in
            SupabaseAPI.shared.clearSession()
            throw SupabaseAPI.Err.api("Not signed in.")
        }
        await saver.choose(false)
        XCTAssertNil(saver.waiting, "nobody is signed in")
        session.signIn(uid)
        XCTAssertEqual(saver.waiting, false)
    }

    func testTheWaitBetweenTriesGrowsAndIsCapped() async {
        var waits: [TimeInterval] = []
        var tries = 0
        let saver = makeSaver(sleep: { waits.append($0) })
        saver.save = { tries += 1; if tries <= 10 { throw URLError(.timedOut) }; return $0 }
        await saver.choose(false)
        await settle { saver.waiting == nil }
        XCTAssertNil(saver.waiting)
        XCTAssertEqual(tries, 11)
        XCTAssertEqual(waits.count, 10, "a wait before every try after the first")
        for (n, wait) in waits.enumerated() {
            let full = min(300, 5 * pow(2, Double(n)))
            XCTAssertTrue((full / 2...full).contains(wait), "try \(n + 2) waited \(wait)")
        }
    }

    /// RootView's modifier: with Settings never opened, Lore opening and the connection coming back send it.
    func testLoreSendsAWaitingChoiceOnItsOwn() async {
        var tries = 0
        var online = false
        let saver = makeSaver()
        saver.save = { _ in throw URLError(.notConnectedToInternet) }
        await saver.choose(false)
        saver.save = { tries += 1; if !online { throw URLError(.notConnectedToInternet) }; return $0 }

        let view = Text("Lore").modifier(FindableByNumberHost(saver: saver))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true; window.rootViewController = nil }
        window.layoutIfNeeded()
        await settle { tries > 0 }
        XCTAssertGreaterThan(tries, 0, "tried as Lore opened")
        XCTAssertEqual(saver.waiting, false)

        try? await Task.sleep(nanoseconds: 200_000_000)
        online = true
        NotificationCenter.default.post(name: ConnectionWatch.cameBack, object: nil)
        await settle { saver.waiting == nil }
        XCTAssertNil(saver.waiting)
    }

    // MARK: The Feed's contacts

    private final class Asked: @unchecked Sendable { var phones: [[String]] = [] }

    private func profile(_ id: String) -> SBProfile {
        SBProfile(id: id, username: "sam.k", phone: nil, displayName: "Sam", bio: nil, avatarUrl: nil, tasteTags: nil,
                  inviteCode: nil, matchedPhone: "+15552010003")
    }

    func testTheFeedAsksAboutYourContactsOnceNotAtEveryLaunch() async throws {
        let asked = Asked()
        let match: ContactsOnLore.Matcher = { asked.phones.append($0); return [self.profile("sam-id")] }
        let first = await ContactsOnLore.forFeed(phones: { ["+15552010003"] }, match: match)
        let again = await ContactsOnLore.forFeed(phones: { ["+15552010003"] }, match: match)
        XCTAssertEqual(first.map(\.id), ["sam-id"])
        XCTAssertEqual(again.map(\.id), ["sam-id"])
        XCTAssertEqual(asked.phones.count, 1)
        XCTAssertNil(again.first?.matchedPhone, "no number is kept")
    }

    func testAFailedCheckIsTriedAgainAndSetupsAnswerIsUsed() async {
        struct Offline: Error {}
        let none = await ContactsOnLore.forFeed(phones: { ["+15552010003"] }, match: { _ in throw Offline() })
        XCTAssertTrue(none.isEmpty)
        // Setup checked them, hashed: the Feed needn't send them again.
        ContactsOnLore.keepForFeed([profile("sam-id")], owner: uid)
        let kept = await ContactsOnLore.forFeed(phones: { XCTFail("not read"); return [] }, match: { _ in throw Offline() })
        XCTAssertEqual(kept.map(\.id), ["sam-id"])
        // Someone blocked leaves it at once.
        OfflineCopies.drop(["SAM-ID"])
        let after = await ContactsOnLore.forFeed(phones: { [] }, match: { _ in [] })
        XCTAssertTrue(after.isEmpty)
    }

    func testANumbersSpellingsAreSentTogether() {
        let sent = ContactSync.inOrder(["+12125550102", "2125550101", "12125550102", "+12125550101", "2125550102", "12125550101"])
        XCTAssertEqual(sent.map { String($0.suffix(1)) }, ["1", "1", "1", "2", "2", "2"],
                       "one batch, so the server counts each number once")
    }
}
