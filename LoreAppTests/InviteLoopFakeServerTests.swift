import XCTest
import LoreCore
@testable import LoreApp

/// The invite loop on the simulator tests' fake server: `pending_night_tags` and
/// `claim_pending_night_tag` as 20261213225931_pending_night_tags.sql has them, the server state
/// kept between launches, the fake address book, and a night's tags read back with names
/// (the regression the invite journey found). Offline: everything is answered in-process.
@MainActor
final class InviteLoopFakeServerTests: XCTestCase {
    private var session: TestSession?

    override func setUp() async throws {
        session = TestSession.begin()
    }

    override func tearDown() async throws {
        FakeServer.uninstall()
        session?.end()
        session = nil
    }

    @discardableResult
    private func start(_ scenario: String) -> FakeStore {
        let store = FakeServer.install(scenario: scenario)
        session?.end()
        session = TestSession.begin()
        store.applySession(to: .standard)
        return store
    }

    private func signIn(_ uid: String, username: String) {
        session?.signIn(uid, access: FakeStore.accessToken(uid), refresh: FakeStore.refreshToken(uid), username: username)
    }

    private func id(of username: String, in store: FakeStore) throws -> String {
        try XCTUnwrap(store.rows("users").first { fakeText($0["username"]) == username }.flatMap { fakeText($0["id"]) })
    }

    /// One of the signed-in account's nights on the server.
    private func logNight(_ title: String) async throws -> String {
        let id = UUID().uuidString.lowercased()
        let stop = SyncStop(id: UUID().uuidString.lowercased(), name: "Dante", category: .drinks,
                            subtype: "Bar", area: "West Village, NY", highlight: true, bucket: .loved,
                            categoryRank: 0, timeMinutes: 21 * 60, latitude: 40.73, longitude: -74.0)
        try await SupabaseAPI.shared.syncNight(id: id, title: title, person: "Sam", date: "2026-12-12",
                                               score: 8.4, bucket: .loved, rankIndex: 0, stops: [stop])
        return id
    }

    /// A raw request as `uid` (nil: signed out), for what the app never sends.
    private func send(_ store: FakeStore, _ method: String, _ path: String, as uid: String?,
                      body: [String: Any]? = nil) -> FakeReply {
        // Writes answer with the rows they made, as the app asks (`return=representation`).
        var headers: [String: String] = ["Content-Type": "application/json", "Prefer": "return=representation"]
        if let uid { headers["Authorization"] = "Bearer \(FakeStore.accessToken(uid))" }
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) } ?? Data()
        return store.handle(method: method, url: URL(string: FakeServer.baseURL + path)!, headers: headers, body: data)
    }

    private func claim(_ store: FakeStore, _ token: String, as uid: String?) throws -> [String: Any] {
        let reply = send(store, "POST", "/rest/v1/rpc/claim_pending_night_tag", as: uid, body: ["token": token])
        XCTAssertEqual(reply.status, 200)
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: reply.body) as? [[String: Any]])
        XCTAssertEqual(rows.count, 1, "claim_pending_night_tag returns one row")
        return rows.first ?? [:]
    }

    // MARK: The loop through the real SupabaseAPI

    /// 20261228200000_invite_private_accounts.sql: a private account's code asks to follow them. The
    /// sign-up finishes all the same, and the app shows Requested.
    func testAPrivateAccountsCodeSendsARequestAndSignUpFinishes() async throws {
        let store = start("noah")
        let noah = try id(of: "noah", in: store)
        _ = try await SupabaseAPI.shared.setAccountPrivate(true)
        session?.end()
        session = TestSession.begin()
        try await SupabaseAPI.shared.signUp(email: "sam.okafor@fake.lore", password: FakeSeed.password,
                                            username: "samokafor", phone: nil, inviteCode: "NOAHFAKE9")
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
        let following = try await SupabaseAPI.shared.followingAmong([noah])
        let requested = try await SupabaseAPI.shared.requestedAmong([noah])
        XCTAssertTrue(following.isEmpty)
        XCTAssertEqual(requested.map { $0.lowercased() }, [noah.lowercased()])
    }

    /// Noah adds Sam (not on Lore) to a night and gets a token; Sam signs up with Noah's code
    /// and claims it; Noah then reads Sam as joined, and as tagged on the night with his name.
    func testInvitedFriendSignsUpClaimsAndShowsOnTheInvitersNight() async throws {
        let store = start("noah")
        let noah = try id(of: "noah", in: store)
        let nightId = try await logNight("West Village crawl")
        let phoneHash = PhoneHash.sha256Hex("+12125550177")
        let token = try await SupabaseAPI.shared.createPendingNightTag(nightId: nightId, displayName: "Sam",
                                                                       phoneHash: phoneHash)
        XCTAssertNotNil(Invite.normalizedClaimToken(token), "A 32-hex token from the server")
        let waiting = await SupabaseAPI.shared.fetchPendingNightTags(nightId: nightId)
        XCTAssertEqual(waiting, [SBPendingNightTag(displayName: "Sam", token: token, expiresAt: waiting.first?.expiresAt)])
        XCTAssertNotNil(waiting.first?.expiresAt)

        // Sam's phone: a new account with Noah's code (the link's code), then the claim.
        session?.end()
        session = TestSession.begin()
        try await SupabaseAPI.shared.signUp(email: "sam.okafor@fake.lore", password: FakeSeed.password,
                                            username: "samokafor", phone: nil, inviteCode: "NOAHFAKE9")
        let sam = try XCTUnwrap(SupabaseAPI.shared.userId)
        let status = try await SupabaseAPI.shared.claimPendingNightTag(token: token)
        // The claim names Noah's night, so "Noah added you to a night" opens on it (#323).
        guard case .claimed(let title, let claimedNight) = status else { return XCTFail("\(status)") }
        XCTAssertEqual(title, "West Village crawl")
        XCTAssertEqual(claimedNight?.lowercased(), nightId.lowercased(), "the inviter's night")
        XCTAssertEqual(nightClaimNotice(status), "You were added to West Village crawl")
        // Again: the same answer, and nothing more written.
        let again = try await SupabaseAPI.shared.claimPendingNightTag(token: token)
        XCTAssertEqual(again, status)
        let tags = store.rows("night_tags").filter { fakeText($0["night_id"]) == nightId }
        XCTAssertEqual(tags.count, 1)
        XCTAssertEqual(fakeText(tags.first?["tagged_user_id"]), sam)
        XCTAssertEqual(fakeText(tags.first?["tagged_by"]), noah, "Tagged as Noah would have tagged him")
        XCTAssertNil(fakeText(tags.first?["stop_id"]), "The whole night")
        // The claimer reads no invite rows (only the inviter does).
        let samReads = await SupabaseAPI.shared.fetchClaimedNightInvites()
        XCTAssertTrue(samReads.isEmpty)
        // Sam follows Noah (the invite), so the night is in Sam's feed with Sam on it.
        let feed = try await SupabaseAPI.shared.fetchFeed(followedIds: [noah], offset: 0)
        let night = try XCTUnwrap(feed.first { $0.id == nightId })
        XCTAssertTrue(night.nightTags?.contains { $0.taggedUserId?.lowercased() == sam.lowercased() } ?? false)

        // Noah's phone again.
        session?.end()
        session = TestSession.begin()
        signIn(noah, username: "noah")
        let joined = await SupabaseAPI.shared.fetchClaimedNightInvites()
        XCTAssertEqual(joined.map(\.claimedBy), [sam])
        XCTAssertEqual(joined.first?.displayName, "Sam")
        let open = await SupabaseAPI.shared.fetchPendingNightTags(nightId: nightId)
        XCTAssertTrue(open.isEmpty, "Claimed: no longer waiting to join")
        let onNight = try await SupabaseAPI.shared.fetchNightTags(nightIds: [nightId])
        XCTAssertEqual(onNight[nightId]?.map(\.friend.username), ["samokafor"])
    }

    /// Regression: a night's tags read back without names. The tagged account came from a
    /// `users` embed, which RLS limits to your own row (users_select_own, on live too), so
    /// everyone else was dropped: nobody tagged showed on your night after a relaunch, or in
    /// Your people. Names now come from `public_profiles`.
    func testNightTagsOfOtherPeopleComeBackWithTheirNames() async throws {
        let store = start("regular")
        let maya = try id(of: "maya", in: store)
        let leo = try id(of: "leo", in: store)
        let nightId = try await logNight("Tagged night")
        let failed = await SupabaseAPI.shared.addNightTags(friendIds: [maya, leo], nightId: nightId)
        XCTAssertNil(failed)
        let tags = try await SupabaseAPI.shared.fetchNightTags(nightIds: [nightId])
        XCTAssertEqual(Set(tags[nightId]?.map(\.friend.username) ?? []), ["maya", "leo"])
        XCTAssertEqual(tags[nightId]?.first { $0.friend.username == "maya" }?.friend.displayName, "Maya Chen")
        // The same through what Profile and the night page use.
        let fetched = await NightTagFetch.load(nightIds: [nightId])
        guard case .loaded(let byNight) = fetched else {
            return XCTFail("Tags should load")
        }
        XCTAssertEqual(byNight[nightId]?.count, 2)
    }

    // MARK: pending_night_tags, as the migration has it

    func testOnlyTheNightsOwnerAddsAndOnlyTheInviterReads() throws {
        let store = FakeServer.install(scenario: "regular")
        let alex = try XCTUnwrap(FakeSeed.make("regular").signedInUserId)
        let maya = try id(of: "maya", in: store)
        let alexNight = try XCTUnwrap(store.rows("nights").first { fakeText($0["user_id"]) == alex }.flatMap { fakeText($0["id"]) })

        // Someone else's night: refused (RLS).
        XCTAssertEqual(send(store, "POST", "/rest/v1/pending_night_tags", as: maya,
                            body: ["night_id": alexNight, "display_name": "Sam"]).status, 403)
        // Signed out: refused.
        XCTAssertEqual(send(store, "POST", "/rest/v1/pending_night_tags", as: nil,
                            body: ["night_id": alexNight, "display_name": "Sam"]).status, 401)
        // Column grants: no token, inviter, expiry or claim from the app.
        for column in ["token", "inviter_id", "expires_at", "claimed_by", "claimed_at"] {
            let reply = send(store, "POST", "/rest/v1/pending_night_tags", as: alex,
                             body: ["night_id": alexNight, "display_name": "Sam", column: "x"])
            XCTAssertEqual(reply.status, 403, column)
        }
        // Checks: a name of 1 to 80 characters, a 64-hex phone hash.
        XCTAssertEqual(send(store, "POST", "/rest/v1/pending_night_tags", as: alex,
                            body: ["night_id": alexNight, "display_name": "  "]).status, 400)
        XCTAssertEqual(send(store, "POST", "/rest/v1/pending_night_tags", as: alex,
                            body: ["night_id": alexNight, "display_name": "Sam", "phone_hash": "+12125550177"]).status, 400)

        let ok = send(store, "POST", "/rest/v1/pending_night_tags?select=display_name,token", as: alex,
                      body: ["night_id": alexNight, "display_name": "Sam",
                             "phone_hash": PhoneHash.sha256Hex("+12125550177")])
        XCTAssertEqual(ok.status, 201)
        let row = try XCTUnwrap(store.rows("pending_night_tags").first)
        XCTAssertEqual(fakeText(row["inviter_id"]), alex, "inviter_id defaults to the caller")
        XCTAssertNotNil(Invite.normalizedClaimToken(fakeText(row["token"]) ?? ""))
        XCTAssertNotNil(fakeText(row["expires_at"]))
        XCTAssertNil(fakeText(row["claimed_by"]))

        // Only the inviter reads it, and nobody updates it.
        let mine = try JSONSerialization.jsonObject(with: send(store, "GET", "/rest/v1/pending_night_tags?select=token", as: alex).body) as? [Any]
        XCTAssertEqual(mine?.count, 1)
        let theirs = try JSONSerialization.jsonObject(with: send(store, "GET", "/rest/v1/pending_night_tags?select=token", as: maya).body) as? [Any]
        XCTAssertEqual(theirs?.count, 0)
        XCTAssertEqual(send(store, "PATCH", "/rest/v1/pending_night_tags?night_id=eq.\(alexNight)", as: alex,
                            body: ["display_name": "Samuel"]).status, 403)
    }

    func testAtMostFiftyPeopleWaitPerNight() throws {
        let store = FakeServer.install(scenario: "regular")
        let alex = try XCTUnwrap(FakeSeed.make("regular").signedInUserId)
        let night = try XCTUnwrap(store.rows("nights").first { fakeText($0["user_id"]) == alex }.flatMap { fakeText($0["id"]) })
        for i in 0..<50 {
            XCTAssertEqual(send(store, "POST", "/rest/v1/pending_night_tags", as: alex,
                                body: ["night_id": night, "display_name": "Friend \(i)"]).status, 201)
        }
        let over = send(store, "POST", "/rest/v1/pending_night_tags", as: alex, body: ["night_id": night, "display_name": "One more"])
        XCTAssertEqual(over.status, 400)
        XCTAssertTrue(String(decoding: over.body, as: UTF8.self).contains("54000"))
    }

    // MARK: claim_pending_night_tag, branch by branch

    func testClaimAnswersAsTheMigrationDoes() throws {
        let store = FakeServer.install(scenario: "regular")
        let alex = try XCTUnwrap(FakeSeed.make("regular").signedInUserId)
        let maya = try id(of: "maya", in: store)
        let leo = try id(of: "leo", in: store)
        let night = try XCTUnwrap(store.rows("nights").first { fakeText($0["user_id"]) == alex })
        let nightId = try XCTUnwrap(fakeText(night["id"]))
        func newToken() throws -> String {
            let reply = send(store, "POST", "/rest/v1/pending_night_tags?select=token", as: alex,
                             body: ["night_id": nightId, "display_name": "Sam"])
            let rows = try JSONSerialization.jsonObject(with: reply.body) as? [[String: Any]]
            return try XCTUnwrap(rows?.first?["token"] as? String)
        }

        // Signed out: an error, not a row.
        XCTAssertEqual(send(store, "POST", "/rest/v1/rpc/claim_pending_night_tag", as: nil, body: ["token": "x"]).status, 401)
        // Not a token, or no such token.
        XCTAssertEqual(try claim(store, "nope", as: maya)["status"] as? String, "invalid")
        XCTAssertEqual(try claim(store, String(repeating: "a", count: 32), as: maya)["status"] as? String, "invalid")
        // The inviter's own link.
        let own = try newToken()
        XCTAssertEqual(try claim(store, own, as: alex)["status"] as? String, "own")

        // Claimed, with the title (a public night Maya may read), case and spaces forgiven.
        let first = try claim(store, "  " + own.uppercased() + " ", as: maya)
        XCTAssertEqual(first["status"] as? String, "claimed")
        XCTAssertEqual(first["night_id"] as? String, nightId)
        XCTAssertEqual(first["night_title"] as? String, fakeText(night["title"]))
        // Claimed again by Maya: the same, nothing written. By anyone else: invalid.
        let tagsBefore = store.count("night_tags")
        XCTAssertEqual(try claim(store, own, as: maya)["status"] as? String, "claimed")
        XCTAssertEqual(store.count("night_tags"), tagsBefore)
        XCTAssertEqual(try claim(store, own, as: leo)["status"] as? String, "invalid")

        // Expired.
        let old = try newToken()
        var rows = store.rows("pending_night_tags")
        let i = try XCTUnwrap(rows.firstIndex { fakeText($0["token"]) == old })
        rows[i]["expires_at"] = FakeStore.isoTimestamp(Date().addingTimeInterval(-60))
        try restore(store, table: "pending_night_tags", rows: rows)
        XCTAssertEqual(try claim(store, old, as: leo)["status"] as? String, "expired")

        // A block either way reads as unknown, and writes nothing.
        let blockedToken = try newToken()
        XCTAssertEqual(send(store, "POST", "/rest/v1/blocks", as: alex,
                            body: ["blocker_id": alex, "blocked_id": leo]).status, 201)
        let tagsBeforeBlock = store.count("night_tags")
        let blocked = try claim(store, blockedToken, as: leo)
        XCTAssertEqual(blocked["status"] as? String, "invalid")
        XCTAssertTrue(blocked["night_title"] is NSNull)
        XCTAssertEqual(store.count("night_tags"), tagsBeforeBlock)
    }

    /// A private night is still claimed, without its title.
    func testPrivateNightIsClaimedWithoutItsTitle() throws {
        let store = FakeServer.install(scenario: "regular")
        let alex = try XCTUnwrap(FakeSeed.make("regular").signedInUserId)
        let maya = try id(of: "maya", in: store)
        let nightId = try XCTUnwrap(store.rows("nights").first { fakeText($0["user_id"]) == alex }.flatMap { fakeText($0["id"]) })
        XCTAssertEqual(send(store, "PATCH", "/rest/v1/nights?id=eq.\(nightId)", as: alex, body: ["visibility": "private"]).status, 200)
        let reply = send(store, "POST", "/rest/v1/pending_night_tags?select=token", as: alex,
                         body: ["night_id": nightId, "display_name": "Sam"])
        let token = try XCTUnwrap((try JSONSerialization.jsonObject(with: reply.body) as? [[String: Any]])?.first?["token"] as? String)
        let row = try claim(store, token, as: maya)
        XCTAssertEqual(row["status"] as? String, "claimed")
        XCTAssertTrue(row["night_title"] is NSNull)
    }

    // MARK: Kept between launches, and the fake address book

    func testServerStateCarriesOverToTheNextLaunch() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fake-state-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let first = FakeServer.install(scenario: "noah")
        let noah = try id(of: "noah", in: first)
        let night = try XCTUnwrap(first.rows("nights").first { fakeText($0["user_id"]) == noah }.flatMap { fakeText($0["id"]) })
        XCTAssertEqual(send(first, "POST", "/rest/v1/pending_night_tags", as: noah,
                            body: ["night_id": night, "display_name": "Sam"]).status, 201)
        XCTAssertEqual(send(first, "POST", "/auth/v1/signup", as: nil,
                            body: ["email": "sam.okafor@fake.lore", "password": FakeSeed.password]).status, 200)
        first.saveState(to: file)

        // Another phone: the signed-out scenario, with what the first one wrote.
        let second = FakeServer.install(scenario: "new")
        XCTAssertEqual(second.count("pending_night_tags"), 0)
        XCTAssertTrue(second.loadState(from: file))
        XCTAssertEqual(second.count("pending_night_tags"), 1)
        XCTAssertEqual(second.rows("users").count, first.rows("users").count)
        let login = send(second, "POST", "/auth/v1/token?grant_type=password", as: nil,
                         body: ["email": "sam.okafor@fake.lore", "password": FakeSeed.password])
        XCTAssertEqual(login.status, 200, "The account made on the first launch can log in")
        // No file yet: the scenario's own data stays.
        XCTAssertFalse(second.loadState(from: file.appendingPathExtension("missing")))
    }

    func testFakeAddressBook() {
        let contacts = FakeServer.parseContacts("Sam Okafor:+12125550177; Jake : (212) 555-0178;broken;:+1")
        XCTAssertEqual(contacts.map(\.name), ["Jake", "Sam Okafor"], "Sorted by name, bad entries dropped")
        XCTAssertEqual(contacts.last?.phone, "+12125550177")
        XCTAssertEqual(contacts.last?.allPhones, ["+12125550177"])
        XCTAssertNil(FakeServer.contacts, "No address book unless the launch asks for one")
    }

    // MARK: Helpers

    /// Puts rows back as a test arranged them (an expiry in the past), through a saved state.
    private func restore(_ store: FakeStore, table: String, rows: [FakeRow]) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("fake-edit-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        store.saveState(to: file)
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var tables = try XCTUnwrap(json["tables"] as? [String: Any])
        tables[table] = rows
        json["tables"] = tables
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        XCTAssertTrue(store.loadState(from: file))
    }
}
