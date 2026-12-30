import XCTest
import LoreCore
@testable import LoreApp

/// The ambassador seal on the phone: it comes only from the server, the welcome shows once and never
/// over another screen, and nothing shows until the migration is applied.
@MainActor
final class AmbassadorTests: XCTestCase {
    private var session: TestSession!
    private var defaults: UserDefaults!
    private var folder: URL!
    private let suite = "AmbassadorTests"
    private let sam = "0de00000-0000-4000-8000-0000000000d1"
    private let ava = "0de00000-0000-4000-8000-0000000000d2"

    private struct Offline: Error {}

    private final class Server {
        var answer: SBAmbassador? = SBAmbassador(ambassador: true, welcomeDue: true)
        var offline = false
        var told = 0
        var missed = 0
        var user = ""
    }

    /// What else is up, and how often it was asked.
    @MainActor private final class Screens {
        var calm = false
        private(set) var asked = 0
        func isCalm() -> Bool {
            asked += 1
            return calm
        }
    }

    override func setUp() async throws {
        session = .signedIn(sam)
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Ambassador-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        OfflineCopies.clear()
        OfflineCopies.store = nil
        StubNetwork.stop()
        UserDefaults().removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
        session.end()
    }

    private func store(_ server: Server) -> AmbassadorStore {
        let s = AmbassadorStore(defaults: defaults)
        server.user = sam
        s.currentUser = { server.user }
        s.fetch = { _ in
            if server.offline { throw Offline() }
            return server.answer
        }
        s.tell = {
            if server.offline {
                server.missed += 1
                throw Offline()
            }
            server.told += 1
            server.answer?.welcomeDue = false
        }
        return s
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    /// Opens Lore with nothing else up, and closes the welcome if it came. Whether it did.
    private func open(_ s: AmbassadorStore) async -> Bool {
        await s.refresh()
        let showing = Task { await s.present(pause: 20_000_000) { true } }
        if s.isWelcomeDue {
            await waitUntil { s.open }
            s.appeared()
        }
        await showing.value
        let came = s.onScreen
        s.closed()
        return came
    }

    // MARK: The welcome

    func testTheWelcomeShowsOnce() async {
        let server = Server()
        let s = store(server)
        let first = await open(s)
        XCTAssertTrue(first)
        XCTAssertTrue(s.isMine)
        await waitUntil { server.told == 1 }
        let second = await open(s)
        XCTAssertFalse(second)
        let anotherPhone = await open(store(server))
        XCTAssertFalse(anotherPhone, "the server knows")
    }

    /// The connection went as it came up: still once, and the server hears later.
    func testItStaysOnceWhenTheServerCouldntBeTold() async {
        let server = Server()
        let s = store(server)
        await s.refresh()
        server.offline = true
        s.appeared()
        s.closed()
        await waitUntil { server.missed == 1 }
        XCTAssertEqual(server.answer?.welcomeDue, true)
        server.offline = false
        let again = await open(store(server))
        XCTAssertFalse(again)
        XCTAssertEqual(server.told, 1)
        XCTAssertEqual(server.answer?.welcomeDue, false)
    }

    func testItWaitsForOtherScreens() async {
        let server = Server()
        let s = store(server)
        await s.refresh()
        let screens = Screens()
        let showing = Task { await s.present(pause: 5_000_000) { screens.isCalm() } }
        await waitUntil { screens.asked > 3 }
        XCTAssertFalse(s.open, "something else is up")
        XCTAssertEqual(server.told, 0)
        screens.calm = true
        await waitUntil { s.open }
        s.appeared()
        await showing.value
        XCTAssertTrue(s.isPresenting)
    }

    func testTakenAwayWhileItWaitsItNeverShows() async {
        let server = Server()
        let s = store(server)
        await s.refresh()
        let showing = Task { await s.present(pause: 5_000_000) { false } }
        server.answer = .no
        await s.refresh()
        await showing.value
        XCTAssertFalse(s.open)
        XCTAssertFalse(s.isMine, "and the seal goes quietly")
        XCTAssertEqual(server.told, 0)
    }

    func testAnotherAccountOnThePhoneHasItsOwn() async {
        let server = Server()
        let s = store(server)
        _ = await open(s)
        server.user = ava
        XCTAssertFalse(s.isMine, "Sam's seal never shows on Ava's profile")
        server.answer = .no
        let came = await open(s)
        XCTAssertFalse(came)
        XCTAssertFalse(s.isMine)
    }

    // MARK: Offline

    func testTheSealIsThereWithNoConnectionAndTheWelcomeWaits() async {
        OfflineCopies.store = SavedCopies(root: folder)
        let server = Server()
        await store(server).refresh()
        server.offline = true
        let reopened = store(server)
        await reopened.refresh()
        XCTAssertTrue(reopened.isMine)
        XCTAssertFalse(reopened.isWelcomeDue)
    }

    // MARK: The server's answer

    func testNothingShowsUntilTheMigrationIsApplied() async throws {
        StubNetwork.start { _ in (404, #"{"code":"PGRST202","message":"Could not find the function"}"#) }
        let answer = try await SupabaseAPI.shared.fetchAmbassador(sam)
        XCTAssertEqual(answer, .no)
    }

    func testReadsTheServersAnswer() async throws {
        StubNetwork.start { _ in (200, #"[{"ambassador":true,"welcome_due":null}]"#) }
        let friend = try await SupabaseAPI.shared.fetchAmbassador(ava)
        XCTAssertEqual(friend, SBAmbassador(ambassador: true, welcomeDue: false))
        // Blocked either way: no row.
        StubNetwork.start { _ in (200, "[]") }
        let blocked = try await SupabaseAPI.shared.fetchAmbassador(ava)
        XCTAssertEqual(blocked, .no)
    }

    /// Everything the app itself can say about the seal is that the welcome was seen, with nothing in it.
    func testTheAppNeverAsksForTheSeal() async throws {
        StubNetwork.start { _ in (204, "") }
        try await SupabaseAPI.shared.ambassadorWelcomed()
        XCTAssertEqual(StubNetwork.requests.map { $0.path }, ["/rest/v1/rpc/ambassador_welcomed"])
    }
}
