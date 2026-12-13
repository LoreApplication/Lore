import XCTest
import SwiftUI
import CoreImage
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

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.blocked", "sb.invite"]
    private var saved: [String: Any] = [:]
    private let uid = "43434343-4343-4343-8343-434343434343"
    private let nightId = "44444444-4444-4444-8444-444444444444"
    private let token = "0123456789abcdef0123456789abcdef"
    private var server = PendingTagsStub.Server()
    private var defaults: UserDefaults!
    private let suite = "PendingNightTagsTests"

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("test-access", forKey: "sb.access")
        UserDefaults.standard.set("test-refresh", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "sb.blocked")
        UserDefaults.standard.removeObject(forKey: "sb.invite")
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        server = PendingTagsStub.Server()
        PendingTagsStub.start(server)
    }

    override func tearDown() async throws {
        PendingTagsStub.stop()
        defaults.removePersistentDomain(forName: suite)
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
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
        let person = PendingPerson(name: "Priya", phone: "(555) 201-0001")
        XCTAssertEqual(person.e164, "+15552010001")
        XCTAssertEqual(person.phoneHash, PhoneHash.sha256Hex("+15552010001"),
                       "normalized first, so every way of writing the number hashes the same")
        XCTAssertNil(PendingPerson(name: "Mom").phoneHash)
    }

    // MARK: Making the token

    func testTheRowSendsTheHashNeverTheNumberAndTheTokenGoesInTheLink() async throws {
        server.respond = { [token] method, path in
            path == "/rest/v1/pending_night_tags" && method == "POST"
                ? (201, #"[{"display_name":"Priya","token":"\#(token.uppercased())"}]"#) : nil
        }
        let maker = PendingTokenMaker(nightId: nightId)
        let priya = PendingPerson(name: "Priya", phone: "(555) 201-0001")
        let made = await maker.token(for: priya)
        XCTAssertEqual(made, token)

        let post = try XCTUnwrap(server.seen.first { $0.path == "/rest/v1/pending_night_tags" })
        XCTAssertEqual(post.method, "POST")
        XCTAssertEqual(post.body["night_id"] as? String, nightId)
        XCTAssertEqual(post.body["display_name"] as? String, "Priya")
        XCTAssertEqual(post.body["phone_hash"] as? String, PhoneHash.sha256Hex("+15552010001"))
        XCTAssertNil(post.body["token"], "the server makes the token")
        XCTAssertNil(post.body["phone"])
        XCTAssertFalse(post.body.values.contains { "\($0)".contains("555") }, "the raw number is never sent")
        XCTAssertEqual(post.prefer, "return=representation")

        guard case .share(let message) = pendingInviteAction(code: "AB12CD", name: priya.name,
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
        _ = await maker.token(for: PendingPerson(name: "Dev", phone: "+15552010002"))
        XCTAssertEqual(seen(Self.tagsPath).count, 1)

        guard case .share(let message) = pendingInviteAction(code: "AB12CD", name: "Maya", nightTitle: "Friday",
                                                             claimToken: made) else { return XCTFail() }
        XCTAssertEqual(message, "Hey Maya! " + Invite.message(code: "AB12CD"), "today's invite, no token")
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

    func testTwoPeopleNotOnLoreAddedByNumberInARow() async throws {
        let sam = SBFriend(id: "sam-id", username: "sam.k", displayName: "Sam", avatarUrl: nil)
        var state = WhoNightState(people: WhoPeople(person: "", tagged: [sam]))
        let me = "+15552010007"

        for (name, typed) in [("Priya", "(555) 201-0001"), ("Dev", "555 201 0002")] {
            guard case .ok(let clean, let e164) = phoneAddCheck(name: name, phone: typed, myPhone: me,
                                                                people: state.people,
                                                                addedPhones: state.addedPhones) else {
                return XCTFail("\(name) refused")
            }
            let results = try await ContactPickResolver.resolve([phoneCard(clean, e164)], followed: [sam],
                                                                myPhone: me, match: { _ in [] })
            XCTAssertEqual(results.map(\.outcome), [.invite(name: clean)])
            state.apply(results)
        }

        XCTAssertEqual(state.people.person, "Sam, Priya and Dev", "both names in the night's with text")
        XCTAssertEqual(state.people.tagged, [sam])
        XCTAssertEqual(state.people.icons().map(\.name), ["Sam", "Priya", "Dev"])
        XCTAssertEqual(state.waiting.map(\.name), ["Priya", "Dev"])
        XCTAssertEqual(state.waiting.map(\.phone), ["+15552010001", "+15552010002"])
        XCTAssertEqual(state.invitees.map(\.name), ["Priya", "Dev"], "both get a text at the end")
        // A third time with Dev's number is refused.
        XCTAssertEqual(phoneAddCheck(name: "Dee", phone: "+1 555 201 0002", myPhone: me,
                                     people: state.people, addedPhones: state.addedPhones),
                       .problem("That number is already on this night."))
    }

    func testANumberThatIsOnLoreIsTaggedLikeAContact() async throws {
        let jo = SBProfile(id: "jo-id", username: "jo_r", phone: nil, displayName: "Jo", bio: nil,
                           avatarUrl: nil, tasteTags: nil, inviteCode: nil, matchedPhone: "+15552010003")
        var state = WhoNightState(people: WhoPeople(person: "", tagged: []))
        let results = try await ContactPickResolver.resolve([phoneCard("Jordan", "+15552010003")], followed: [],
                                                            match: { _ in [jo] })
        state.apply(results)
        XCTAssertEqual(state.people.tagged.map(\.id), ["jo-id"])
        XCTAssertEqual(state.people.pending, [])
        XCTAssertEqual(state.invitees, [], "nobody to text: they're on Lore")
        XCTAssertEqual(state.results.first?.outcome,
                       .tag(SBFriend(id: "jo-id", username: "jo_r", displayName: "Jo", avatarUrl: nil), following: false),
                       "and Follow is offered")
    }

    func testYourOwnNumberIsNeverAdded() {
        let state = WhoNightState(people: WhoPeople(person: "", tagged: []))
        XCTAssertEqual(phoneAddCheck(name: "Me", phone: "(555) 201-0007", myPhone: "5552010007",
                                     people: state.people, addedPhones: state.addedPhones),
                       .problem("That's your own number. Add someone else's."))
    }

    func testPendingPersonStateNameOnlyInvitedAndRemoved() {
        var state = WhoNightState(people: WhoPeople(person: "Mom", tagged: []))
        XCTAssertNil(state.addNameOnly("Jordan"))
        XCTAssertEqual(state.addNameOnly(" jordan "), "jordan is already on this night.")
        XCTAssertEqual(state.addNameOnly("  "), "Add their name.")
        XCTAssertEqual(state.people.person, "Mom and Jordan")
        XCTAssertEqual(state.waiting.map(\.name), ["Mom", "Jordan"], "a typed name is waiting too")
        XCTAssertEqual(state.invitees, [], "no numbers, so no texts at the end")

        state.pending["jordan"]?.invited = true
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
            ContactPickResult(contact: phoneCard("Priya", "+15552010001"), outcome: .invite(name: "Priya")),
            ContactPickResult(contact: phoneCard("Dev", "+15552010002"), outcome: .invite(name: "Dev")),
        ])
        state.pending["priya"]?.invited = true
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

    func testClaimedShowsTheNightAndClearsTheToken() async throws {
        store.save(token)
        server.respond = { method, path in
            path == "/rest/v1/rpc/claim_pending_night_tag" && method == "POST"
                ? (200, #"[{"status":"claimed","night_id":"44444444-4444-4444-8444-444444444444","night_title":"Friday at Trick Dog"}]"#)
                : nil
        }
        let outcome = await NightClaimRunner.run(store: store)
        XCTAssertEqual(outcome, .claimed(notice: "You were added to Friday at Trick Dog"))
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
        XCTAssertEqual(later, .claimed(notice: "You were added to a night"))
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
    }

    func testSignedInClaimBeforeTheMigrationShowsNothing() async {
        store.save(token)
        server.respond = { [self] _, path in
            path == "/rest/v1/rpc/claim_pending_night_tag" ? missingFunction() : nil
        }
        let auth = AuthModel()
        await auth.claimPendingNight(store: store)
        XCTAssertNil(auth.claimedNightNotice, "fails silently")
        XCTAssertEqual(store.current(), token)
    }

    func testSignedOutNothingIsClaimed() async {
        store.save(token)
        UserDefaults.standard.removeObject(forKey: "sb.access")
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)
        await auth.claimPendingNight(store: store)
        XCTAssertTrue(seen(Self.claimPath).isEmpty)
        XCTAssertEqual(store.current(), token, "kept for after sign-up")
    }

    func testLogOutDropsAnUnclaimedToken() {
        let standard = PendingClaimStore()
        standard.save(token)
        AuthModel().logOut()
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
    private let icons = WhoPeople(person: "Sam, Jordan, Priya Shah and Dev",
                                  tagged: [SBFriend(id: "s", username: "sam.k", displayName: "Sam", avatarUrl: nil),
                                           SBFriend(id: "j", username: "jordanlee", displayName: "Jordan", avatarUrl: nil)])
        .icons(invited: ["priya shah"])

    private func row() -> some View {
        WhoIconRow(icons: icons, onRemove: { _ in }) { Button("Add by name") {} }
    }

    func testFourPeopleAndPlusFitOneLineAtTheDefaultSize() {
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

/// "Add by name": where the address-book search leads, the QR code, and the claim token on log out.
@MainActor
final class AddPersonPathsTests: XCTestCase {
    private let jordan = PickedContact(id: "c1", givenName: "Jordan", fullName: "Jordan Lee", phones: ["(555) 201-0004"])
    private let jordan2 = PickedContact(id: "c2", givenName: "Jordan", fullName: "Jordan Park", phones: ["555 201 0005"])

    func testContactsOffGoesStraightToTheOtherWays() {
        XCTAssertEqual(AddPersonSheet.nextStage(afterSearch: nil), .options(contactsOff: true))
    }

    func testNotInContacts() {
        XCTAssertEqual(AddPersonSheet.nextStage(afterSearch: []), .options(contactsOff: false))
    }

    func testOneMatchIsConfirmed() {
        XCTAssertEqual(AddPersonSheet.nextStage(afterSearch: [jordan]), .confirm(jordan))
        XCTAssertEqual(contactConfirmLine(name: jordan.title, phone: jordan.textPhone),
                       "Jordan Lee · (555) 201-0004 — use this?")
    }

    func testSeveralMatchesArePicked() {
        XCTAssertEqual(AddPersonSheet.nextStage(afterSearch: [jordan, jordan2]), .pick([jordan, jordan2]))
    }

    func testYourOwnCardFromAddByNameIsLeftOut() {
        XCTAssertTrue(ContactPickResolver.notMine([jordan], myPhone: "+15552010004").isEmpty)
        XCTAssertEqual(ContactPickResolver.notMine([jordan2], myPhone: "+15552010004").map(\.id), ["c2"])
    }

    func testTheQRCodeReadsBackAsTheLinkWithTheToken() throws {
        let link = Invite.link(code: "AB12CD", claimToken: "0123456789abcdef0123456789abcdef")
        let image = try XCTUnwrap(InviteQR.image(for: link))
        let ci = try XCTUnwrap(CIImage(image: image))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let decoded = detector.features(in: ci).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(decoded, [link])
    }

}
