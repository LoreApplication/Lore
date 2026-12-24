import XCTest
@testable import LoreApp

/// Someone who follows several hundred people: the feed's older nights and friends' places are asked
/// for in parts, so no address is too long to send. Offline: `CoverStub` answers every request.
@MainActor
final class LongFollowListTests: XCTestCase {
    private var session: TestSession!
    private let api = SupabaseAPI.shared
    private let follows = (0..<250).map { String(format: "c0c0c0c0-0000-4000-8000-%012d", $0 + 1000) }

    override func setUp() async throws {
        session = .signedIn("c0c0c0c0-0000-4000-8000-000000000001")
        CoverStub.start()
    }

    override func tearDown() async throws {
        CoverStub.stop()
        session.end()
    }

    private func night(_ id: String, _ createdAt: String) -> String {
        #"{"id":"\#(id)","user_id":"\#(follows[0])","title":"Smalls","person":"","date":"2026-12-19","score":null,"created_at":"\#(createdAt)","stops":[]}"#
    }

    private func nightRequests() -> [CoverStub.Seen] { CoverStub.requests.filter { $0.path == "/rest/v1/nights" } }

    func testSeveralListsReadAsOneNewestFirst() {
        func stamp(_ id: String, _ at: String) -> SupabaseAPI.NightStamp { .init(id: id, createdAt: at) }
        let lists = [[stamp("a", "2026-12-20T02:00:00.5+00:00"), stamp("d", "2026-12-18T02:00:00+00:00")],
                     [stamp("b", "2026-12-20T02:00:00.123+00:00"), stamp("c", "2026-12-20T02:00:00+00:00")]]
        XCTAssertEqual(SupabaseAPI.newest(lists, offset: 0, limit: 3), ["a", "b", "c"])
        XCTAssertEqual(SupabaseAPI.newest(lists, offset: 3, limit: 3), ["d"])
        XCTAssertEqual(SupabaseAPI.newest(lists, offset: 4, limit: 3), [])
    }

    func testALongFollowListIsAskedForInParts() async throws {
        let first = follows[0], last = follows[249]
        let older = "c0c0c0c0-0000-4000-8000-0000000000a1", newer = "c0c0c0c0-0000-4000-8000-0000000000a2"
        let olderRow = night(older, "2026-12-18T02:00:00+00:00"), newerRow = night(newer, "2026-12-19T02:00:00+00:00")
        CoverStub.reply = { s in
            guard s.path == "/rest/v1/nights" else { return (200, "[]") }
            if s.query["select"] == "id,created_at" {
                let people = s.query["user_id"] ?? ""
                return (200, people.contains(first) ? "[\(olderRow)]" : people.contains(last) ? "[\(newerRow)]" : "[]")
            }
            return (200, s.query["id"] == "in.(\(newer),\(older))" ? "[\(newerRow),\(olderRow)]" : "[]")
        }
        let nights = try await api.fetchFeed(followedIds: follows, offset: 0)
        XCTAssertEqual(nights.map(\.id), [newer, older])
        let asked = nightRequests().compactMap { $0.query["user_id"] }
        XCTAssertEqual(asked.count, 3)
        XCTAssertTrue(asked.allSatisfy { $0.split(separator: ",").count <= SupabaseAPI.maxAuthorsPerRequest })
    }

    func testAShortFollowListIsStillOneRequest() async throws {
        _ = try await api.fetchFeed(followedIds: Array(follows.prefix(100)), offset: 20)
        XCTAssertEqual(nightRequests().count, 1)
        XCTAssertEqual(nightRequests().first?.query["offset"], "20")
    }

    func testFriendsPlacesAreAskedForInPartsNewestFirst() async throws {
        let first = follows[0], last = follows[249]
        let older = night("c0c0c0c0-0000-4000-8000-0000000000a1", "2026-12-18T02:00:00+00:00")
        let newer = night("c0c0c0c0-0000-4000-8000-0000000000a2", "2026-12-19T02:00:00+00:00")
        let followRows = "[" + follows.map { #"{"following_id":"\#($0)"}"# }.joined(separator: ",") + "]"
        CoverStub.reply = { s in
            if s.path == "/rest/v1/follows" { return (200, followRows) }
            let people = s.query["user_id"] ?? ""
            return (200, people.contains(first) ? "[\(older)]" : people.contains(last) ? "[\(newer)]" : "[]")
        }
        let nights = try await api.fetchMapNights(friends: true)
        XCTAssertEqual(nights.map(\.date).count, 2)
        XCTAssertEqual(nights.first?.id, "c0c0c0c0-0000-4000-8000-0000000000a2")
        XCTAssertEqual(nightRequests().count, 3)
    }

    /// `clip_takes` links nights to users a second way, so an unqualified `users(...)` in a nights
    /// read is refused (PGRST201): the map and a place's page couldn't load. Names come on their own.
    func testTheMapReadNamesNoAmbiguousUsersAndStillNamesFriends() async throws {
        let friend = follows[0]
        let row = night("c0c0c0c0-0000-4000-8000-0000000000a1", "2026-12-18T02:00:00+00:00")
        CoverStub.reply = { s in
            switch s.path {
            case "/rest/v1/follows": return (200, #"[{"following_id":"\#(friend)"}]"#)
            case "/rest/v1/public_profiles": return (200, #"[{"id":"\#(friend)","username":"noah"}]"#)
            case "/rest/v1/nights":
                return s.query["select"]?.contains("users(") == true
                    ? (300, #"{"code":"PGRST201","message":"Could not embed"}"#) : (200, "[\(row)]")
            default: return (200, "[]")
            }
        }
        let nights = try await api.fetchMapNights(friends: true)
        XCTAssertEqual(nights.first?.users?.username, "noah")
        XCTAssertFalse(nightRequests().contains { $0.query["select"]?.contains("users(") == true })
    }

    private func people(_ s: CoverStub.Seen, _ key: String) -> Int { (s.query[key] ?? "").split(separator: ",").count }

    func testExploreAsksForFriendsNightsInPartsNewestFirst() async throws {
        let first = follows[0], last = follows[249]
        let older = night("c0c0c0c0-0000-4000-8000-0000000000a1", "2026-12-18T02:00:00+00:00")
        let newer = night("c0c0c0c0-0000-4000-8000-0000000000a2", "2026-12-19T02:00:00+00:00")
        let followRows = "[" + follows.map { #"{"following_id":"\#($0)"}"# }.joined(separator: ",") + "]"
        CoverStub.reply = { s in
            if s.path == "/rest/v1/follows" { return (200, followRows) }
            let people = s.query["user_id"] ?? ""
            return (200, people.contains(first) ? "[\(older)]" : people.contains(last) ? "[\(newer)]" : "[]")
        }
        let page = try await api.fetchExploreNights(since: "2026-12-01")
        XCTAssertEqual(page.nights.map(\.id), ["c0c0c0c0-0000-4000-8000-0000000000a2", "c0c0c0c0-0000-4000-8000-0000000000a1"])
        XCTAssertEqual(nightRequests().count, 3)
        XCTAssertTrue(nightRequests().allSatisfy { people($0, "user_id") <= SupabaseAPI.maxAuthorsPerRequest })
    }

    /// Matching a whole contact list.
    func testFollowStatesOfManyPeopleAreAskedForInParts() async throws {
        let first = follows[0], last = follows[249]
        CoverStub.reply = { s in
            let following = s.query["following_id"] ?? "", target = s.query["target_id"] ?? ""
            if following.contains(first) { return (200, #"[{"following_id":"\#(first)"}]"#) }
            if following.contains(last) { return (200, #"[{"following_id":"\#(last)"}]"#) }
            if target.contains(last) {
                return (200, #"[{"requester_id":"x","target_id":"\#(last)","created_at":"2026-12-19T02:00:00+00:00"}]"#)
            }
            return (200, "[]")
        }
        let following = try await api.followingAmong(follows)
        let asked = try await api.requestedAmong(follows)
        XCTAssertEqual(following, [first, last])
        XCTAssertEqual(asked, [last])
        XCTAssertEqual(CoverStub.requests.count, 6)
        XCTAssertTrue(CoverStub.requests.allSatisfy { people($0, "following_id") <= 100 && people($0, "target_id") <= 100 })
    }

    /// `night_social_summary` answers for the first 200 ids only.
    func testReactionsOfManyNightsAreAskedForInParts() async throws {
        _ = try await api.fetchNightSocial(nightIds: follows)
        let sizes = CoverStub.requests.compactMap { (($0.body as? [String: Any])?["p_night_ids"] as? [String])?.count }
        XCTAssertEqual(sizes, [200, 50])
    }

    /// The tag picker and your own nights stopped at the 1,000 rows one request returns.
    func testTheTagPickerAndYourNightsReadPastOneThousandRows() async throws {
        let ids = (0..<1001).map { String(format: "c0c0c0c0-0000-4000-8000-%012d", $0 + 5000) }
        let mine = (0..<1001).map { night(String(format: "c0c0c0c0-0000-4000-8001-%012d", $0), "2026-12-18T02:00:00+00:00") }
        CoverStub.reply = { s in
            let from = Int(s.query["offset"] ?? "0") ?? 0
            switch s.path {
            case "/rest/v1/follows":
                return (200, "[" + ids.dropFirst(from).prefix(1000).map { #"{"following_id":"\#($0)"}"# }.joined(separator: ",") + "]")
            case "/rest/v1/nights":
                return (200, "[" + mine.dropFirst(from).prefix(1000).joined(separator: ",") + "]")
            case "/rest/v1/public_profiles":
                let last = ids[1000]
                return (200, s.query["id"]?.contains(last) == true ? #"[{"id":"\#(last)","username":"noah"}]"# : "[]")
            default: return (200, "[]")
            }
        }
        let friends = try await api.fetchTaggableFriends()
        XCTAssertEqual(friends.map(\.username), ["noah"], "the 1,001st person you follow")
        let nights = try await api.fetchMyNights()
        XCTAssertEqual(nights.count, 1001)
    }

    /// One tagged person deleting their account refused the whole batch, so nobody's tag ever saved.
    func testAGoneAccountDoesNotHoldBackEveryoneElsesTag() async throws {
        let gone = follows[0], here = follows[1]
        let nightId = "c0c0c0c0-0000-4000-8000-0000000000a1"
        CoverStub.reply = { s in
            guard s.path == "/rest/v1/night_tags" else { return (200, "[]") }
            let tagged = (s.body as? [[String: Any]] ?? []).compactMap { $0["tagged_user_id"] as? String }
            return tagged.contains(gone)
                ? (409, #"{"code":"23503","message":"insert or update on table \"night_tags\" violates foreign key constraint \"night_tags_tagged_user_id_fkey\""}"#)
                : (201, "")
        }
        func tag(_ id: String) -> PendingNightTag { PendingNightTag(taggedUserId: id, stopIndex: nil) }
        let both = await api.sendNightTags([tag(gone), tag(here)], nightId: nightId, taggedBy: "me")
        XCTAssertNil(both.failureLine)
        XCTAssertTrue(both.left.isEmpty, "\(both.left)")
        XCTAssertEqual(CoverStub.requests.filter { $0.path == "/rest/v1/night_tags" }.count, 3)
        let alone = await api.sendNightTags([tag(gone)], nightId: nightId, taggedBy: "me")
        XCTAssertNil(alone.failureLine)
        XCTAssertTrue(alone.left.isEmpty)
    }

    /// The night itself not being there yet is no reason to drop a tag.
    func testATagWhoseNightIsMissingIsKept() async throws {
        CoverStub.reply = { s in
            s.path == "/rest/v1/night_tags"
                ? (409, #"{"code":"23503","message":"violates foreign key constraint \"night_tags_night_id_fkey\""}"#) : (200, "[]")
        }
        let t = PendingNightTag(taggedUserId: follows[0], stopIndex: nil)
        let r = await api.sendNightTags([t], nightId: "c0c0c0c0-0000-4000-8000-0000000000a1", taggedBy: "me")
        XCTAssertEqual(r.left.count, 1)
        XCTAssertNotNil(r.failureLine)
    }
}
