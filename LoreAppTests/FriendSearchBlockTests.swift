import XCTest
@testable import LoreApp

/// BB-4 (1): friend search sent what was typed straight into an ILIKE pattern, so `_` and `%`
/// matched any character. They're escaped now, and the query string is encoded so `+`, `&`
/// and friends reach PostgREST as typed.
final class FriendSearchEscapeTests: XCTestCase {

    func testWildcardsAndBackslashAreEscaped() {
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter("a_b"), #"ilike.*a\_b*"#)
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter("100%"), #"ilike.*100\%*"#)
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter(#"back\slash"#), #"ilike.*back\\slash*"#)
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter(#"_%\"#), #"ilike.*\_\%\\*"#)
    }

    func testPlainQueryIsUnchanged() {
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter("riley"), "ilike.*riley*")
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter("  riley \n"), "ilike.*riley*")
    }

    /// PostgREST turns every `*` into `%`, so a typed `*` can't be sent: it would match anything.
    func testStarsAreDropped() {
        XCTAssertEqual(SupabaseAPI.usernameSearchFilter("ri*ley"), "ilike.*riley*")
        XCTAssertNil(SupabaseAPI.usernameSearchFilter("**"))
        XCTAssertNil(SupabaseAPI.usernameSearchFilter("   "))
    }

    func testQueryEncodingKeepsPostgRESTPunctuationAndEncodesDelimiters() {
        XCTAssertEqual(SupabaseAPI.queryEncoded("in.(a,b)"), "in.(a,b)")
        XCTAssertEqual(SupabaseAPI.queryEncoded("ilike.*x*"), "ilike.*x*")
        XCTAssertEqual(SupabaseAPI.queryEncoded("a+b&c=d;e#f"), "a%2Bb%26c%3Dd%3Be%23f")
        XCTAssertEqual(SupabaseAPI.queryEncoded(#"\_%"#), "%5C_%25")
        XCTAssertEqual(SupabaseAPI.queryEncoded("a b"), "a%20b")
    }

    /// `queryEncoded` is written out by hand (no unencoded fallback); it must agree byte for byte
    /// with Foundation's encoding for the same allowed set.
    func testQueryEncodedMatchesFoundationsEncoding() {
        let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&=;#"))
        let samples = ["in.(a,b)", "ilike.*x*", "a+b&c=d;e#f", #"\_%"#, "a b", "caf\u{E9}",
                       "\u{1F378} night", "lore://reset-password", "x?y/z@w!$'~-", "%20", ""]
        for text in samples {
            XCTAssertEqual(SupabaseAPI.queryEncoded(text),
                           text.addingPercentEncoding(withAllowedCharacters: allowed), text)
        }
    }

    /// Ben's review of BB-4: the request shapes the app really sends. `makeURL` leaves each query
    /// as written and encodes only `+` and `;`, and every value decodes back to what was sent.
    func testMakeURLLeavesRealRequestShapesUnchanged() throws {
        let a = "11111111-1111-4111-8111-111111111111"
        let b = "22222222-2222-4222-8222-222222222222"
        let tagEmbed = "night_id,stop_id,tagged:users!night_tags_tagged_user_id_fkey(id,username,display_name,avatar_url)"
        let cases: [(path: String, params: [String: String], query: String)] = [
            // Feed: the authors filter and the richest embedded select.
            ("/rest/v1/nights", ["user_id": "in.(\(a),\(b))"], "user_id=in.(\(a),\(b))"),
            ("/rest/v1/nights", ["select": "*,stops(*),night_photos(url,stop_id),night_tags(tagged_user_id)"],
             "select=*,stops(*),night_photos(url,stop_id),night_tags(tagged_user_id)"),
            // Tagged people: an embed with an alias (`:`) and a named foreign key (`!`).
            ("/rest/v1/night_tags", ["select": tagEmbed], "select=" + tagEmbed),
            // Follow requests either way round.
            ("/rest/v1/follow_requests", ["or": "(requester_id.eq.\(a),target_id.eq.\(a))"],
             "or=(requester_id.eq.\(a),target_id.eq.\(a))"),
            // Auth: the query written into the path.
            ("/auth/v1/token?grant_type=password", [:], "grant_type=password"),
            ("/auth/v1/token?grant_type=refresh_token", [:], "grant_type=refresh_token"),
            ("/auth/v1/recover", ["redirect_to": SupabaseAPI.passwordResetRedirect],
             "redirect_to=lore://reset-password"),
            // A timestamp with an offset: a bare + would reach the server as a space.
            ("/rest/v1/nights", ["created_at": "gte.2026-12-10T21:00:00+00:00"],
             "created_at=gte.2026-12-10T21:00:00%2B00:00"),
            // A bare ; would split the value.
            ("/rest/v1/public_profiles", ["username": "ilike.*a;b*"], "username=ilike.*a%3Bb*"),
        ]
        for c in cases {
            let url = SupabaseAPI.shared.makeURL(c.path, params: c.params)
            let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
            let parts = c.path.split(separator: "?", maxSplits: 1).map(String.init)
            XCTAssertEqual(comps.path, parts[0], c.path)
            XCTAssertEqual(comps.percentEncodedQuery, c.query, c.path)

            // As written, apart from + and ;.
            let written = parts.count > 1 ? parts[1] : c.params.map { "\($0.key)=\($0.value)" }.joined()
            let unescaped = c.query.replacingOccurrences(of: "%2B", with: "+")
                .replacingOccurrences(of: "%3B", with: ";")
            XCTAssertEqual(unescaped, written, c.path)

            // The server reads back exactly what was sent.
            for (name, value) in c.params {
                XCTAssertEqual(comps.queryItems?.first { $0.name == name }?.value, value, c.path)
            }
        }
    }

    /// End to end: the request the app sends for a search with wildcards and delimiters in it.
    func testSearchRequestCarriesTheEscapedPattern() async throws {
        let keys = ["sb.access", "sb.uid", "sb.blocked"]
        var saved: [String: Any] = [:]
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        defer {
            StubNetwork.stop()
            for k in keys {
                if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
                else { UserDefaults.standard.removeObject(forKey: k) }
            }
        }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("11111111-1111-4111-8111-111111111111", forKey: "sb.uid")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")

        let seen = SeenURLs()
        StubNetwork.start { rq in
            if let url = rq.url { seen.add(url) }
            return (200, "[]")
        }
        _ = try await SupabaseAPI.shared.searchUsers(#"a_b%c\d+e&f"#)

        let url = try XCTUnwrap(seen.all.first { $0.path == "/rest/v1/public_profiles" })
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = comps.queryItems ?? []
        // Explore v1: username OR real name, each value quoted for PostgREST's or=(…) list, so its
        // backslashes are doubled once more inside the quotes.
        XCTAssertNil(items.first { $0.name == "username" })
        XCTAssertEqual(items.first { $0.name == "or" }?.value,
                       #"(username.ilike."*a\\_b\\%c\\\\d+e&f*",display_name.ilike."*a\\_b\\%c\\\\d+e&f*")"#)
        XCTAssertEqual(items.first { $0.name == "id" }?.value, "neq.11111111-1111-4111-8111-111111111111")
        XCTAssertEqual(items.first { $0.name == "limit" }?.value, "20")
        let raw = try XCTUnwrap(comps.percentEncodedQuery)
        XCTAssertTrue(raw.contains("or=(username.ilike.%22*a%5C%5C_b%5C%5C%25c%5C%5C%5C%5Cd%2Be%26f*%22,display_name.ilike."), raw)
        XCTAssertFalse(raw.contains("+"), "a bare + reads as a space on the server")
    }

    private final class SeenURLs: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        func add(_ url: URL) { lock.withLock { urls.append(url) } }
        var all: [URL] { lock.withLock { urls } }
    }
}

/// BB-4 (2): after blocking someone, their profile said "Couldn't load this profile." with
/// Try again, because `friend_profile` hides a blocked account. It shows a blocked state with
/// Unblock now.
@MainActor
final class FriendProfileBlockedTests: XCTestCase {

    private let me = "11111111-1111-4111-8111-111111111111"
    private let riley = "55555555-5555-4555-8555-555555555555"
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked"]
    private var saved: [String: Any] = [:]
    private var server = BlockServer()

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set("refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(me, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        server = BlockServer()
        let s = server
        StubNetwork.start { rq in s.handle(rq) }
        // Start every test from an empty published list.
        await BlockList.shared.refresh()
    }

    override func tearDown() async throws {
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
        // Publish the restored list (the stub answers the server check with an error, so the
        // saved list stays), then take the stub down.
        server.blocksStatus = 500
        await BlockList.shared.refresh()
        StubNetwork.stop()
    }

    /// Blocks `riley` on this phone, the way the Report sheet's block leaves it.
    private func blockLocally() async {
        UserDefaults.standard.set([riley], forKey: "sb.blocked")
        server.blockedRows = [riley]
        await BlockList.shared.refresh()
        XCTAssertTrue(BlockList.shared.contains(riley))
    }

    private func model() -> FriendProfileModel {
        FriendProfileModel(ref: FriendRef(id: riley, username: "riley", displayName: "Riley"))
    }

    /// Regression: this showed "Couldn't load this profile." with Try again.
    func testBlockedProfileShowsBlockedState() async {
        await blockLocally()
        server.profileBody = "[]"   // friend_profile returns nothing across a block
        let m = model()

        await m.load()

        XCTAssertTrue(m.blocked)
        XCTAssertFalse(m.loadFailed)
        XCTAssertFalse(m.loading)
        XCTAssertNil(m.profile)
        XCTAssertEqual(m.blockedText, "You blocked @riley.")
        XCTAssertTrue(m.posts.isEmpty)
        XCTAssertFalse(server.paths.contains("/rest/v1/rpc/friend_profile"),
                       "a profile blocked on this phone isn't asked for")
    }

    /// Blocked on another device: the list here is stale, so the failed load checks the server's.
    func testBlockMadeElsewhereIsFoundAfterTheLoadFails() async {
        server.blockedRows = [riley]
        server.profileBody = "[]"
        let m = model()

        await m.load()

        XCTAssertTrue(m.blocked)
        XCTAssertFalse(m.loadFailed)
        XCTAssertTrue(BlockList.shared.contains(riley))
    }

    /// Someone who isn't blocked still gets the plain failure and Try again.
    func testFailureForSomeoneNotBlockedStillSaysCouldntLoad() async {
        server.profileStatus = 500
        server.profileBody = #"{"message":"boom"}"#
        let m = model()

        await m.load()

        XCTAssertFalse(m.blocked)
        XCTAssertTrue(m.loadFailed)
    }

    func testUnblockLoadsTheProfile() async {
        await blockLocally()
        let m = model()
        await m.load()
        XCTAssertTrue(m.blocked)

        server.profileBody = #"[{"id":"\#(riley)","username":"riley","display_name":"Riley","is_private":true}]"#
        await m.unblock()

        XCTAssertFalse(m.blocked)
        XCTAssertFalse(m.loadFailed)
        XCTAssertNil(m.actionError)
        XCTAssertFalse(BlockList.shared.contains(riley))
        XCTAssertEqual(m.profile?.username, "riley")
        XCTAssertTrue(m.isPrivate)
        XCTAssertTrue(server.deletedBlock)
    }

    func testUnblockFailureKeepsTheBlockedStateWithASentence() async {
        await blockLocally()
        let m = model()
        await m.load()

        server.deleteStatus = 500
        await m.unblock()

        XCTAssertTrue(m.blocked)
        XCTAssertEqual(m.actionError, "Couldn't unblock that account. Try again.")
    }

    /// Blocking from a night's menu while the page is open switches it to the blocked state.
    func testBlockWhileOpenSwitchesToBlocked() async {
        server.profileBody = #"[{"id":"\#(riley)","username":"riley","i_follow":false}]"#
        let m = model()
        await m.load()
        XCTAssertFalse(m.blocked)
        XCTAssertNotNil(m.profile)

        await m.blockListChanged([riley])

        XCTAssertTrue(m.blocked)
        XCTAssertNil(m.profile)

        await m.blockListChanged([])
        XCTAssertFalse(m.blocked)
        XCTAssertNotNil(m.profile)
    }

    /// Review nit: a block that lands while the profile is still loading must win. `reload()`
    /// used to fill in the profile that came back after `blockListChanged` had shown the block.
    func testBlockWhileProfileIsLoadingStaysBlocked() async throws {
        server.profileBody = #"[{"id":"\#(riley)","username":"riley","i_follow":false}]"#
        let arrived = expectation(description: "friend_profile asked for")
        arrived.assertForOverFulfill = false
        let gate = DispatchSemaphore(value: 0)
        // Hold friend_profile's reply (on the stub's thread) until the block has landed.
        server.beforeProfile = {
            arrived.fulfill()
            _ = gate.wait(timeout: .now() + 10)
        }
        let m = model()
        let loading = Task { await m.load() }
        await fulfillment(of: [arrived], timeout: 10)

        await m.blockListChanged([riley])
        XCTAssertTrue(m.blocked)
        gate.signal()
        await loading.value

        XCTAssertTrue(m.blocked)
        XCTAssertNil(m.profile)
        XCTAssertFalse(m.loading)
        XCTAssertFalse(m.loadFailed)
    }

    /// Review nit: the blocked page dropped none of an earlier action's error sentence.
    func testBlockClearsAnEarlierActionError() async {
        await blockLocally()
        let m = model()
        await m.load()
        server.deleteStatus = 500
        await m.unblock()
        XCTAssertNotNil(m.actionError)

        // Unblocked on another device; the page loads the profile.
        server.blockedRows = []
        await BlockList.shared.refresh()
        XCTAssertFalse(BlockList.shared.contains(riley))
        server.profileBody = #"[{"id":"\#(riley)","username":"riley","i_follow":false}]"#
        await m.blockListChanged([])
        XCTAssertFalse(m.blocked)

        // Then blocked again: the old "Couldn't unblock" sentence goes with the profile.
        await m.blockListChanged([riley])
        XCTAssertTrue(m.blocked)
        XCTAssertNil(m.actionError)
    }

    func testBlockedTextWithoutAUsername() {
        let m = FriendProfileModel(ref: FriendRef(id: riley))
        XCTAssertEqual(m.blockedText, "You blocked this account.")
    }
}

/// The parts of the server these tests talk to. The stub calls `handle` off the main thread.
private final class BlockServer: @unchecked Sendable {
    private let lock = NSLock()
    private var _profileStatus = 200
    private var _profileBody = "[]"
    private var _blockedRows: [String] = []
    private var _blocksStatus = 200
    private var _deleteStatus = 204
    private var _deleted = false
    private var _paths: [String] = []
    private var _beforeProfile: (() -> Void)?

    var profileStatus: Int { get { lock.withLock { _profileStatus } } set { lock.withLock { _profileStatus = newValue } } }
    var profileBody: String { get { lock.withLock { _profileBody } } set { lock.withLock { _profileBody = newValue } } }
    var blockedRows: [String] { get { lock.withLock { _blockedRows } } set { lock.withLock { _blockedRows = newValue } } }
    var blocksStatus: Int { get { lock.withLock { _blocksStatus } } set { lock.withLock { _blocksStatus = newValue } } }
    var deleteStatus: Int { get { lock.withLock { _deleteStatus } } set { lock.withLock { _deleteStatus = newValue } } }
    var deletedBlock: Bool { lock.withLock { _deleted } }
    var paths: [String] { lock.withLock { _paths } }
    /// Runs before friend_profile is answered, outside the lock (a test can hold the reply here).
    var beforeProfile: (() -> Void)? { get { lock.withLock { _beforeProfile } } set { lock.withLock { _beforeProfile = newValue } } }

    func handle(_ rq: URLRequest) -> (Int, String) {
        if rq.url?.path == "/rest/v1/rpc/friend_profile", let hold = beforeProfile { hold() }
        return lock.withLock {
            let path = rq.url?.path ?? ""
            _paths.append(path)
            switch (rq.httpMethod ?? "GET", path) {
            case (_, "/rest/v1/rpc/friend_profile"):
                return (_profileStatus, _profileBody)
            case ("DELETE", "/rest/v1/blocks"):
                if _deleteStatus < 300 { _deleted = true; _blockedRows = [] }
                return (_deleteStatus, "")
            case (_, "/rest/v1/blocks"):
                guard _blocksStatus < 300 else { return (_blocksStatus, #"{"message":"down"}"#) }
                let rows = _blockedRows.map { #"{"blocked_id":"\#($0)"}"# }.joined(separator: ",")
                return (200, "[\(rows)]")
            default:
                return (200, "[]")
            }
        }
    }
}
