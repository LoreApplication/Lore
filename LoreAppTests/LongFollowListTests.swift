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
}
