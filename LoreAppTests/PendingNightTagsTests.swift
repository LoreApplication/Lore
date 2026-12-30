import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// A fake Supabase for `pending_night_tags` and `claim_pending_night_tag`: records each request
/// and answers from `respond`. Offline: nothing leaves the test.
final class PendingTagsStub: URLProtocol {
    struct Seen {
        let method: String
        let path: String
        let query: String
        let body: [String: Any]
        let prefer: String?
    }

    final class Server: @unchecked Sendable {
        var seen: [Seen] = []
        /// (method, path) -> (status, JSON body). Anything not answered is 200 "[]".
        var respond: (String, String) -> (Int, String)? = { _, _ in nil }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var server: Server?

    static func start(_ server: Server) {
        lock.withLock { self.server = server }
        NoNetwork.on
        URLProtocol.registerClass(PendingTagsStub.self)
    }

    static func stop() {
        URLProtocol.unregisterClass(PendingTagsStub.self)
        lock.withLock { server = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path ?? ""
        let body = Self.bodyData(request)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var status = 200
        var reply = "[]"
        Self.lock.withLock {
            guard let s = Self.server else { return }
            s.seen.append(Seen(method: method, path: path, query: request.url?.query ?? "", body: body,
                               prefer: request.value(forHTTPHeaderField: "Prefer")))
            if let answer = s.respond(method, path) { (status, reply) = answer }
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(_ r: URLRequest) -> Data? {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return nil }
        s.open()
        defer { s.close() }
        var d = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            d.append(buf, count: n)
        }
        return d
    }
}

/// People added to a night who aren't on Lore yet: the number's hash, the claim token in their
/// invite, the people on "Who was there?" and claiming the night after joining.
@MainActor
final class PendingNightTagsTests: XCTestCase {

    private var session: TestSession!
    private let uid = "43434343-4343-4343-8343-434343434343"
    private let nightId = "44444444-4444-4444-8444-444444444444"
    private let token = "0123456789abcdef0123456789abcdef"
    private var server = PendingTagsStub.Server()
    private var defaults: UserDefaults!
    private let suite = "PendingNightTagsTests"

    override func setUp() async throws {
        // Clears sb.blocked and sb.invite too.
        session = .signedIn(uid)
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server = PendingTagsStub.Server()
        PendingTagsStub.start(server)
    }

    override func tearDown() async throws {
        PendingTagsStub.stop()
        defaults.removePersistentDomain(forName: suite)
        session.end()
    }

    private var store: PendingClaimStore { PendingClaimStore(defaults: defaults) }

    private static let tagsPath = "/rest/v1/pending_night_tags"
    private static let claimPath = "/rest/v1/rpc/claim_pending_night_tag"

    /// Requests to one path. Other code (error reports, a load left running by an earlier test)
    /// can reach the stub too, so the tests count only the requests they are about.
    private func seen(_ path: String, _ method: String? = nil) -> [PendingTagsStub.Seen] {
        server.seen.filter { $0.path == path && (method == nil || $0.method == method) }
    }

    private func missingFunction() -> (Int, String) {
        (404, #"{"code":"PGRST202","message":"Could not find the function public.claim_pending_night_tag(token) in the schema cache"}"#)
    }

    // MARK: The number's hash

    func testPhoneHashIsSHA256HexOfE164() {
        // The same vector is in supabase/tests/pending_night_tags.sql.
        XCTAssertEqual(PhoneHash.sha256Hex("+15552010001"),
                       "74be353cde383ad65d836254153b9d25613fb7fbf989d172a643ce170e44791d")
        let person = PendingPerson(name: "Nia", phone: "(555) 201-0001")
        XCTAssertEqual(person.e164, "+15552010001")
        XCTAssertEqual(person.phoneHash, PhoneHash.sha256Hex("+15552010001"),
                       "normalized first, so every way of writing the number hashes the same")
        XCTAssertNil(PendingPerson(name: "Mom").phoneHash)
    }

    // MARK: Making the token

    func testTheRowSendsTheHashNeverTheNumberAndTheTokenGoesInTheLink() async throws {
        server.respond = { [token] method, path in
            path == "/rest/v1/pending_night_tags" && method == "POST"
                ? (201, #"[{"display_name":"Nia","token":"\#(token.uppercased())"}]"#) : nil
        }
        let maker = PendingTokenMaker(nightId: nightId)
        let nia = PendingPerson(name: "Nia", phone: "(555) 201-0001")
        let made = await maker.token(for: nia)
        XCTAssertEqual(made, token)

        let post = try XCTUnwrap(server.seen.first { $0.path == "/rest/v1/pending_night_tags" })
        XCTAssertEqual(post.method, "POST")
        XCTAssertEqual(post.body["night_id"] as? String, nightId)
        XCTAssertEqual(post.body["display_name"] as? String, "Nia")
        XCTAssertEqual(post.body["phone_hash"] as? String, PhoneHash.sha256Hex("+15552010001"))
        XCTAssertNil(post.body["token"], "the server makes the token")
        XCTAssertNil(post.body["phone"])
        XCTAssertFalse(post.body.values.contains { "\($0)".contains("555") }, "the raw number is never sent")
        XCTAssertEqual(post.prefer, "return=representation")

        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah",
                                                             nightTitle: "Friday", claimToken: made) else {
            return XCTFail("expected a share")
        }
        XCTAssertTrue(message.contains("invite.html?code=AB12CD&t=\(token)"))
    }

    func testOneRowPerPersonEvenWhenAskedTwice() async {
        server.respond = { [token] method, path in
            path == "/rest/v1/pending_night_tags" && method == "POST"
                ? (201, #"[{"display_name":"Dev","token":"\#(token)"}]"#) : nil
        }
        let maker = PendingTokenMaker(nightId: nightId)
        let dev = PendingPerson(name: "Dev", phone: "+15552010002")
        async let a = maker.token(for: dev)
        async let b = maker.token(for: dev)
        let (first, second) = await (a, b)
        XCTAssertEqual(first, token)
        XCTAssertEqual(second, token)
        _ = await maker.token(for: dev)
        XCTAssertEqual(seen(Self.tagsPath, "POST").count, 1)
    }

    func testBeforeTheMigrationTheInviteFallsBackToThePlainLink() async {
        server.respond = { _, path in
            path == "/rest/v1/pending_night_tags"
                ? (404, #"{"code":"PGRST205","message":"Could not find the table 'public.pending_night_tags' in the schema cache"}"#)
                : nil
        }
        let maker = PendingTokenMaker(nightId: nightId)
        let made = await maker.token(for: PendingPerson(name: "Maya", phone: "+15552010003"))
        XCTAssertNil(made)
        XCTAssertTrue(maker.unavailable, "stops asking this session")
        XCTAssertNil(maker.holdUp(for: PendingPerson(name: "Maya")), "the plain link still goes")
        _ = await maker.token(for: PendingPerson(name: "Dev", phone: "+15552010002"))
        XCTAssertEqual(seen(Self.tagsPath).count, 1)

        guard case .share(let message) = pendingInviteAction(code: "AB12CD", senderName: "Noah", nightTitle: "Friday",
                                                             claimToken: made) else { return XCTFail() }
        XCTAssertEqual(message, nightInviteMessage(senderName: "Noah", nightTitle: "Friday",
                                                   link: Invite.link(code: "AB12CD"), holdsSpot: false),
                       "the night's text with the plain link, no token")
    }

    /// Regression: right after ranking, the night can still be on its way to the server, which refuses
    /// the row. The text went out anyway, with a link that had no night in it.
    func testAnInviteWaitsForTheNightToReachTheServer() async {
        var asked = 0
        let maker = PendingTokenMaker(nightId: nightId) { [token] _, _, _ in
            asked += 1
            if asked < 3 { throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "refused") }
            return token
        }
        maker.waitsForTheNight = [0, 0, 0]
        let nia = PendingPerson(name: "Nia")
        let made = await maker.token(for: nia)
        XCTAssertEqual(made, token)
        XCTAssertEqual(asked, 3)
        XCTAssertNil(maker.holdUp(for: nia), "it can go")
    }

    func testAnInviteWithNoSpotYetIsHeldBackAndCanBeTriedAgain() async {
        var saved = false
        let maker = PendingTokenMaker(nightId: nightId) { [token] _, _, _ in
            guard saved else { throw SupabaseAPI.Err.http(status: 403, code: "42501", message: "refused") }
            return token
        }
        maker.waitsForTheNight = [0]
        let nia = PendingPerson(name: "Nia")
        let early = await maker.token(for: nia)
        XCTAssertNil(early)
        XCTAssertEqual(maker.holdUp(for: nia), PendingTokenMaker.notHeldLine)
        XCTAssertNil(maker.holdUp(for: PendingPerson(name: "Dev")), "only theirs")
        saved = true
        let later = await maker.token(for: nia)
        XCTAssertEqual(later, token)
        XCTAssertNil(maker.holdUp(for: nia))
    }

    func testOfflineHoldsTheInviteBackToo() async {
        let maker = PendingTokenMaker(nightId: nightId) { _, _, _ in throw URLError(.notConnectedToInternet) }
        let nia = PendingPerson(name: "Nia")
        _ = await maker.token(for: nia)
        XCTAssertNotNil(maker.holdUp(for: nia))
    }

    /// The invite inbox sends many people at once, each for their own night: a person's own night
    /// wins over the one the maker was made for.
    func testAPersonsOwnNightIsTheOneTheirTokenIsMadeFor() async throws {
        let other = "55555555-5555-4555-8555-555555555555"
        server.respond = { [token] method, path in
            path == "/rest/v1/pending_night_tags" && method == "POST"
                ? (201, #"[{"display_name":"Leo","token":"\#(token)"}]"#) : nil
        }
        let maker = PendingTokenMaker(nightId: nightId)
        var leo = PendingPerson(name: "Leo")
        leo.nightId = other
        _ = await maker.token(for: leo)
        _ = await maker.token(for: PendingPerson(name: "Maya"))
        let posts = seen(Self.tagsPath, "POST")
        XCTAssertEqual(posts.count, 2)
        XCTAssertEqual(posts.first?.body["night_id"] as? String, other, "Leo's own night")
        XCTAssertEqual(posts.last?.body["night_id"] as? String, nightId, "the maker's night, for someone with none")
        // With no night on the maker, a person's own night still makes their token.
        let bare = PendingTokenMaker(nightId: nil)
        var nia = PendingPerson(name: "Nia")
        nia.nightId = other
        let made = await bare.token(for: nia)
        XCTAssertEqual(made, token)
    }

    func testNoNightOnTheServerNoToken() async {
        for id in [nil, "id1001"] as [String?] {
            let made = await PendingTokenMaker(nightId: id).token(for: PendingPerson(name: "Dev"))
            XCTAssertNil(made)
        }
        XCTAssertTrue(seen(Self.tagsPath).isEmpty)
    }

    func testRemovingSomeoneDeletesTheirRow() async {
        server.respond = { [token] method, path in
            path == "/rest/v1/pending_night_tags" && method == "POST"
                ? (201, #"[{"display_name":"Dev","token":"\#(token)"}]"#) : nil
        }
        let maker = PendingTokenMaker(nightId: nightId)
        _ = await maker.token(for: PendingPerson(name: "Dev"))
        var deleted: [String] = []
        await maker.forget("dev") { deleted.append($0) }
        XCTAssertEqual(deleted, [token])
        await maker.forget("dev") { deleted.append($0) }
        XCTAssertEqual(deleted, [token], "only once")
    }

    func testDeleteGoesToTheRowByToken() async {
        await SupabaseAPI.shared.deletePendingNightTag(token: token)
        let del = seen(Self.tagsPath, "DELETE").first
        XCTAssertEqual(del?.path, "/rest/v1/pending_night_tags")
        XCTAssertEqual(del?.query, "token=eq.\(token)")
    }

    // MARK: The people on "Who was there?"

    private func phoneCard(_ name: String, _ e164: String) -> PickedContact {
        PickedContact(id: "phone:" + e164, nickname: name, fullName: name, phones: [e164])
    }

    func testTwoPeopleNotOnLoreFromContactsInARow() async throws {
        let sam = SBFriend(id: "sam-id", username: "sam.k", displayName: "Sam", avatarUrl: nil)
        var state = WhoNightState(people: WhoPeople(person: "", tagged: [sam]))
        let me = "+15552010007"

        for (name, e164) in [("Nia", "+15552010001"), ("Dev", "+15552010002")] {
            let results = try await ContactPickResolver.resolve([phoneCard(name, e164)], followed: [sam],
                                                                myPhone: me, match: { _ in [] })
            XCTAssertEqual(results.map(\.outcome), [.invite(name: name)])
            state.apply(results)
        }

        XCTAssertEqual(state.people.person, "Sam, Nia and Dev", "both names in the night's with text")
        XCTAssertEqual(state.people.tagged, [sam])
        XCTAssertEqual(state.people.icons().map(\.name), ["Sam", "Nia", "Dev"])
        XCTAssertEqual(state.waiting.map(\.name), ["Nia", "Dev"])
        XCTAssertEqual(state.waiting.map(\.phone), ["+15552010001", "+15552010002"])
        XCTAssertEqual(state.invitees.map(\.name), ["Nia", "Dev"], "both get the night after saving")
        // Search no longer offers a card with Dev's number, or your own.
        let cards = [WhoContact(id: "d2", name: "Dev Patel", phone: "(555) 201-0002"),
                     WhoContact(id: "me", name: "Devon Me", phone: "(555) 201-0007")]
        let found = whoSearch("dev", friends: [], past: [], contacts: cards, onNight: state.people,
                              addedPhones: state.addedPhones + [me])
        XCTAssertEqual(found.contacts, [])
    }

    func testANumberThatIsOnLoreIsTaggedOnceYouSaySo() async throws {
        let jo = SBProfile(id: "jo-id", username: "jo_r", phone: nil, displayName: "Jo", bio: nil,
                           avatarUrl: nil, tasteTags: nil, inviteCode: nil, matchedPhone: "+15552010003")
        var state = WhoNightState(people: WhoPeople(person: "", tagged: []))
        let results = try await ContactPickResolver.resolve([phoneCard("Jordan", "+15552010003")], followed: [],
                                                            match: { _ in [jo] })
        state.apply(results)
        XCTAssertEqual(state.people.tagged, [])
        state.confirm(try XCTUnwrap(state.unconfirmed.first))
        XCTAssertEqual(state.people.tagged.map(\.id), ["jo-id"])
        XCTAssertEqual(state.people.pending, [])
        XCTAssertEqual(state.invitees, [], "nobody to text: they're on Lore")
        XCTAssertEqual(state.results.first?.outcome,
                       .tag(SBFriend(id: "jo-id", username: "jo_r", displayName: "Jo", avatarUrl: nil), following: false),
                       "and Follow is offered")
    }

    func testPendingPersonStateNameOnlyInvitedAndRemoved() {
        var state = WhoNightState(people: WhoPeople(person: "Mom", tagged: []))
        XCTAssertNil(state.addNameOnly("Jordan"))
        XCTAssertEqual(state.addNameOnly(" jordan "), "jordan is already on this night.")
        XCTAssertEqual(state.addNameOnly("  "), "Add their name.")
        XCTAssertEqual(state.people.person, "Mom and Jordan")
        XCTAssertEqual(state.waiting.map(\.name), ["Mom", "Jordan"], "a typed name is waiting too")
        XCTAssertEqual(state.invitees.map(\.name), ["Mom", "Jordan"],
                       "names on their own get the night too, by the share sheet")
        XCTAssertEqual(state.invitees.map(\.phone), [nil, nil])

        state.pending["jordan"]?.invited = true
        XCTAssertEqual(state.invitees.map(\.name), ["Mom"], "not twice")
        XCTAssertEqual(state.people.icons(invited: state.invitedKeys).map(\.kind),
                       [.pending(invited: false), .pending(invited: true)])

        state.remove(WhoIcon(pending: "Jordan"))
        XCTAssertEqual(state.people.person, "Mom")
        XCTAssertNil(state.pending["jordan"])
    }

    func testRemovingALoreUserDropsTheirMatchedCard() {
        let jo = SBFriend(id: "jo-id", username: "jo_r", displayName: "Jo", avatarUrl: nil)
        var state = WhoNightState(people: WhoPeople(person: "", tagged: []))
        state.apply([ContactPickResult(contact: phoneCard("Jo", "+15552010003"), outcome: .tag(jo, following: false))])
        state.remove(WhoIcon(lore: jo))
        XCTAssertEqual(state.people.tagged, [])
        XCTAssertTrue(state.results.isEmpty)
        XCTAssertEqual(state.people.person, "")
    }

    func testInviteesSkipAnyoneAlreadyInvited() {
        var state = WhoNightState(people: WhoPeople(person: "", tagged: []))
        state.apply([
            ContactPickResult(contact: phoneCard("Nia", "+15552010001"), outcome: .invite(name: "Nia")),
            ContactPickResult(contact: phoneCard("Dev", "+15552010002"), outcome: .invite(name: "Dev")),
        ])
        state.pending["nia"]?.invited = true
        XCTAssertEqual(state.invitees.map(\.name), ["Dev"])
    }

    // MARK: The token from a link

    func testTheStoreKeepsAValidTokenForThirtyDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.save(token.uppercased(), now: now)
        XCTAssertEqual(store.current(now: now), token)
        XCTAssertEqual(store.current(now: now.addingTimeInterval(29 * 24 * 3600)), token)
        XCTAssertNil(store.current(now: now.addingTimeInterval(31 * 24 * 3600)), "too old: dropped")
        XCTAssertNil(store.current(now: now), "and gone")
        store.save("not a token", now: now)
        XCTAssertNil(store.current(now: now))
    }

    // MARK: Claiming after sign-up or log-in

    func testNothingToClaim() async {
        let outcome = await NightClaimRunner.run(store: store) { _ in
            XCTFail("asked the server with no token")
            return .refused
        }
        XCTAssertEqual(outcome, .nothing)
    }

    /// A second invite link opened while the first claim is out is kept for its own turn.
    func testASecondLinkDuringAClaimIsKept() async throws {
        store.save(token)
        let first = try XCTUnwrap(store.current())
        let second = String(first.reversed())
        let kept = store
        _ = await NightClaimRunner.run(store: store) { _ in
            kept.save(second)
            return .refused
        }
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(store.current(), second)
    }

    func testClaimedShowsTheNightAndClearsTheToken() async throws {
        store.save(token)
        server.respond = { method, path in
            path == "/rest/v1/rpc/claim_pending_night_tag" && method == "POST"
                ? (200, #"[{"status":"claimed","night_id":"44444444-4444-4444-8444-444444444444","night_title":"Friday at Trick Dog"}]"#)
                : nil
        }
        let outcome = await NightClaimRunner.run(store: store)
        XCTAssertEqual(outcome, .claimed(notice: "You were added to Friday at Trick Dog",
                                         nightId: "44444444-4444-4444-8444-444444444444"))
        XCTAssertNil(store.current())
        let call = try XCTUnwrap(server.seen.first { $0.path == "/rest/v1/rpc/claim_pending_night_tag" })
        XCTAssertEqual(call.body["token"] as? String, token)
        XCTAssertEqual(seen(Self.claimPath).count, 1, "claimed once")
    }

    func testRefusedClearsTheTokenAndShowsNothing() async {
        store.save(token)
        server.respond = { _, path in
            path == "/rest/v1/rpc/claim_pending_night_tag" ? (200, #"[{"status":"invalid","night_id":null,"night_title":null}]"#) : nil
        }
        let outcome = await NightClaimRunner.run(store: store)
        XCTAssertEqual(outcome, .refused)
        XCTAssertNil(store.current())
    }

    func testBeforeTheMigrationTheTokenIsKeptQuietly() async {
        store.save(token)
        server.respond = { [self] _, path in
            path == "/rest/v1/rpc/claim_pending_night_tag" ? missingFunction() : nil
        }
        let outcome = await NightClaimRunner.run(store: store)
        XCTAssertEqual(outcome, .keptForLater)
        XCTAssertEqual(store.current(), token, "kept for a later try")

        // Later, once the function exists, the same token is claimed.
        server.respond = { _, path in
            path == "/rest/v1/rpc/claim_pending_night_tag"
                ? (200, #"[{"status":"claimed","night_id":"44444444-4444-4444-8444-444444444444","night_title":null}]"#) : nil
        }
        let later = await NightClaimRunner.run(store: store)
        XCTAssertEqual(later, .claimed(notice: "You were added to a night",
                                       nightId: "44444444-4444-4444-8444-444444444444"))
        XCTAssertNil(store.current())
    }

    func testOfflineKeepsTheToken() async {
        store.save(token)
        let outcome = await NightClaimRunner.run(store: store) { _ in throw URLError(.notConnectedToInternet) }
        XCTAssertEqual(outcome, .keptForLater)
        XCTAssertEqual(store.current(), token)
    }

    func testSignedInClaimShowsTheNotice() async {
        store.save(token)
        server.respond = { _, path in
            path == "/rest/v1/rpc/claim_pending_night_tag"
                ? (200, #"[{"status":"claimed","night_id":"44444444-4444-4444-8444-444444444444","night_title":"Friday at Trick Dog"}]"#)
                : nil
        }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)
        await auth.claimPendingNight(store: store)
        XCTAssertEqual(auth.claimedNightNotice, "You were added to Friday at Trick Dog")
        // "Noah added you to a night" opens on it (AddedNightSheet.swift).
        XCTAssertEqual(auth.claimedNightId, "44444444-4444-4444-8444-444444444444")
    }

    func testSignedInClaimBeforeTheMigrationShowsNothing() async {
        store.save(token)
        server.respond = { [self] _, path in
            path == "/rest/v1/rpc/claim_pending_night_tag" ? missingFunction() : nil
        }
        let auth = AuthModel()
        await auth.claimPendingNight(store: store)
        XCTAssertNil(auth.claimedNightNotice, "fails silently")
        XCTAssertNil(auth.claimedNightId)
        XCTAssertEqual(store.current(), token)
    }

    func testSignedOutNothingIsClaimed() async {
        store.save(token)
        SupabaseAPI.shared.clearSession()
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)
        await auth.claimPendingNight(store: store)
        XCTAssertTrue(seen(Self.claimPath).isEmpty)
        XCTAssertEqual(store.current(), token, "kept for after sign-up")
    }

    func testLogOutDropsAnUnclaimedToken() async {
        let standard = PendingClaimStore()
        standard.save(token)
        await AuthModel().logOut()
        XCTAssertNil(standard.current(), "the next person to sign in here doesn't get it")
    }

    // MARK: Later, from the night

    func testFetchListsUnclaimedUnexpiredRows() async throws {
        server.respond = { [token] method, path in
            path == "/rest/v1/pending_night_tags" && method == "GET"
                ? (200, #"[{"display_name":"Dev","token":"\#(token)","expires_at":"2999-01-01T00:00:00+00:00"},"# +
                        #"{"display_name":"Old","token":"\#(token)","expires_at":"2001-01-01T00:00:00.5+00:00"}]"#)
                : nil
        }
        let rows = await SupabaseAPI.shared.fetchPendingNightTags(nightId: nightId)
        XCTAssertEqual(rows.map(\.displayName), ["Dev"])
        let get = try XCTUnwrap(seen(Self.tagsPath, "GET").first)
        XCTAssertTrue(get.query.contains("claimed_at=is.null"))
        XCTAssertTrue(get.query.contains("night_id=eq.\(nightId)"))
    }
}

/// The icon row at large text: it wraps onto more lines rather than running off the edge.
@MainActor
final class WhoIconRowLayoutTests: XCTestCase {
    private let icons = WhoPeople(person: "Sam, Jordan, Nia Brooks and Dev",
                                  tagged: [SBFriend(id: "s", username: "sam.k", displayName: "Sam", avatarUrl: nil),
                                           SBFriend(id: "j", username: "jordanlee", displayName: "Jordan", avatarUrl: nil)])
        .icons(invited: ["nia brooks"])

    private func row() -> some View {
        WhoIconRow(icons: icons, onRemove: { _ in })
    }

    func testFourPeopleFitOneLineAtTheDefaultSize() {
        let fit = XLLayoutProbe.fittingSize(row(), width: 357, size: .large)
        XCTAssertLessThan(fit.height, 44 * 2 + 40, "one line: \(fit)")
        XCTAssertLessThanOrEqual(fit.width, 357)
    }

    func testTheRowWrapsAtAccessibilitySizes() {
        let standard = XLLayoutProbe.fittingSize(row(), width: 357, size: .large)
        let xl = XLLayoutProbe.fittingSize(row(), width: 357, size: .accessibility5)
        XCTAssertGreaterThan(xl.height, standard.height * 1.8, "wrapped onto more lines: \(xl) vs \(standard)")
        XCTAssertLessThanOrEqual(xl.width, 357, "never wider than the screen")
    }
}

/// A card added from "From Contacts" or search: your own card is never added.
@MainActor
final class WhoContactPathsTests: XCTestCase {
    private let jordan = PickedContact(id: "c1", givenName: "Jordan", fullName: "Jordan Lee", phones: ["(555) 201-0004"])
    private let jordan2 = PickedContact(id: "c2", givenName: "Jordan", fullName: "Jordan Park", phones: ["555 201 0005"])

    func testYourOwnCardIsLeftOut() {
        XCTAssertTrue(ContactPickResolver.notMine([jordan], myPhone: "+15552010004").isEmpty)
        XCTAssertEqual(ContactPickResolver.notMine([jordan2], myPhone: "+15552010004").map(\.id), ["c2"])
    }

    /// A search result is matched as the picker's card would be: its name and every number.
    func testASearchCardIsTheSameAsAPickedOne() {
        let card = PickedContact(id: "c3", fullName: "Jenna Park", phones: ["(555) 201-0011", "555 201 0099"],
                                 textPhone: "(555) 201-0011")
        XCTAssertEqual(card.name, "Jenna")
        XCTAssertEqual(card.title, "Jenna Park")
        XCTAssertEqual(card.textPhone, "(555) 201-0011")
        XCTAssertEqual(ContactPickResolver.phones(of: [card]).isEmpty, false)
    }
}
