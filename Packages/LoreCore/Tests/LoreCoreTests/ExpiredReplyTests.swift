import XCTest
@testable import LoreCore

/// What a request does with a 401 (`ExpiredReply`), alone and when many go out with one token
/// that has just run out.
final class ExpiredReplyTests: XCTestCase {

    private func step(sent: String = "old", user: String? = "A", stored: String?, storedUser: String? = "a",
                      mayRefresh: Bool = true) -> ExpiredReplyStep {
        ExpiredReply.step(sentToken: sent, sentUser: user, storedToken: stored, storedUser: storedUser,
                          mayRefresh: mayRefresh)
    }

    func testItsOwnTokenIsStillStoredSoItRefreshesOnce() {
        XCTAssertEqual(step(stored: "old"), .refresh)
        XCTAssertEqual(step(stored: "old", mayRefresh: false), .giveUp)
    }

    /// The bug: a request whose 401 came back after another had renewed the session was handed the
    /// 401, though a good token was already stored. It is sent again, refresh used up or not.
    func testAnotherRequestAlreadyRenewedSoItGoesAgainWithTheNewToken() {
        XCTAssertEqual(step(stored: "new"), .resend(bearer: "new"))
        XCTAssertEqual(step(stored: "new", mayRefresh: false), .resend(bearer: "new"))
    }

    func testItNeverGoesOutAsAnotherAccount() {
        XCTAssertEqual(step(stored: "bens", storedUser: "b"), .stop)
        XCTAssertEqual(step(stored: "old", storedUser: nil), .stop)
    }

    func testSignedOutHandsBackTheReply() {
        XCTAssertEqual(step(stored: nil, storedUser: nil), .giveUp)
        XCTAssertEqual(step(stored: "", storedUser: nil), .giveUp)
    }

    /// 60 writes out at once when the token runs out, over a slow server that answers in any
    /// order: every one lands once, on one refresh, and the single-use refresh token is spent once.
    func testManyWritesOutWhenTheTokenRunsOutAllLandOnOneRefresh() async {
        for round in 0..<8 {
            let server = SessionServer()
            let client = SessionClient(server: server)
            let saved = await withTaskGroup(of: Bool.self) { group -> Int in
                for i in 0..<60 { group.addTask { await client.write("w\(i)") } }
                var n = 0
                for await ok in group where ok { n += 1 }
                return n
            }
            XCTAssertEqual(saved, 60, "round \(round)")
            let rows = await server.rows
            XCTAssertEqual(rows.count, 60)
            XCTAssertTrue(rows.values.allSatisfy { $0 == 1 }, "none saved twice")
            let refreshes = await server.refreshes
            XCTAssertEqual(refreshes, 1)
        }
    }

    /// The account changes while writes wait on the refresh: none goes out as the new account.
    func testASwitchWhileWritesWaitSendsNoneOfThemAsTheNewAccount() async {
        let server = SessionServer()
        let client = SessionClient(server: server)
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<30 { group.addTask { _ = await client.write("w\(i)") } }
            group.addTask {
                try? await Task.sleep(nanoseconds: 500_000)
                await client.signIn(user: "b", token: "b-token")
            }
        }
        let asB = await server.wroteAs["b"]
        XCTAssertNil(asB)
    }
}

/// Accepts writes sent with the current token; the first token has already run out.
private actor SessionServer {
    private var good = "a-1"
    private(set) var refreshes = 0
    private(set) var rows: [String: Int] = [:]
    private(set) var wroteAs: [String: Int] = [:]

    func write(_ key: String, bearer: String) async -> Int {
        try? await Task.sleep(nanoseconds: UInt64.random(in: 0...1_500_000))
        if bearer == "b-token" { wroteAs["b", default: 0] += 1; return 201 }
        guard bearer == good else { return 401 }
        rows[key, default: 0] += 1
        return 201
    }
    func refresh() async -> String {
        try? await Task.sleep(nanoseconds: 300_000)
        refreshes += 1
        good = "a-\(refreshes)"
        return good
    }
}

/// `SupabaseAPI.send`'s order of steps: send, read the 401, ask `ExpiredReply`, one shared refresh.
private actor SessionClient {
    private let server: SessionServer
    private var token = "a-0"
    private var user = "a"
    private var refreshing: Task<Void, Never>?

    init(server: SessionServer) { self.server = server }

    func signIn(user: String, token: String) { self.user = user; self.token = token }

    func write(_ key: String) async -> Bool {
        var bearer = token
        let mine = user
        var mayRefresh = true
        while true {
            if await server.write(key, bearer: bearer) != 401 { return true }
            var next = ExpiredReply.step(sentToken: bearer, sentUser: mine, storedToken: token, storedUser: user,
                                         mayRefresh: mayRefresh)
            if next == .refresh {
                mayRefresh = false
                await refresh(replacing: bearer)
                next = ExpiredReply.step(sentToken: bearer, sentUser: mine, storedToken: token, storedUser: user,
                                         mayRefresh: false)
            }
            guard case .resend(let fresh) = next else { return false }
            bearer = fresh
        }
    }

    private func refresh(replacing stale: String) async {
        if let refreshing { return await refreshing.value }
        guard token == stale else { return }
        let mine = user
        let task = Task {
            let fresh = await server.refresh()
            if user == mine { token = fresh }
        }
        refreshing = task
        await task.value
        refreshing = nil
    }
}
