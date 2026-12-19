import XCTest
@testable import LoreApp

/// #335 finding 178: how many people a friend follows, beside "Following" on their profile
/// (`friend_following_count`). Network calls go to `StubNetwork`; nothing leaves the test.
@MainActor
final class FriendFollowingCountTests: XCTestCase {

    private let me = "11111111-1111-4111-8111-111111111111"
    private let riley = "55555555-5555-4555-8555-555555555555"
    private let path = "/rest/v1/rpc/friend_following_count"
    private var session: TestSession!

    override func setUp() async throws {
        session = .signedIn(me)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    /// Riley's profile, followed or not, with this answer for the count.
    private func serve(following: Bool, status: Int = 200, count: String) {
        let profile = #"[{"id":"\#(riley)","username":"riley","i_follow":\#(following)}]"#
        let countPath = path
        StubNetwork.start { rq in
            switch rq.url?.path {
            case "/rest/v1/rpc/friend_profile": return (200, profile)
            case countPath: return (status, count)
            default: return (200, "[]")
            }
        }
    }

    private func loaded() async -> FriendProfileModel {
        let model = FriendProfileModel(ref: FriendRef(id: riley, username: "riley"))
        await model.load()
        return model
    }

    func testSomeoneYouFollowShowsTheirCount() async {
        serve(following: true, count: "12")
        let model = await loaded()
        XCTAssertEqual(model.state, .following)
        XCTAssertEqual(model.followingCount, 12)
    }

    func testSomeoneYouDontFollowIsNotAskedAbout() async {
        serve(following: false, count: "12")
        let model = await loaded()
        XCTAssertNil(model.followingCount)
        XCTAssertFalse(StubNetwork.requests.contains { $0.path == path })
    }

    /// Until the migration is applied, and when the server gives no number, the profile loads as
    /// before with no count.
    func testNoNumberFromTheServerLeavesTheProfileAsItWas() async {
        serve(following: true, status: 404, count: #"{"code":"PGRST202","message":"no function"}"#)
        let before = await loaded()
        XCTAssertFalse(before.loadFailed)
        XCTAssertNil(before.followingCount)

        serve(following: true, count: "null")
        let none = await loaded()
        XCTAssertFalse(none.loadFailed)
        XCTAssertNil(none.followingCount)
    }
}
