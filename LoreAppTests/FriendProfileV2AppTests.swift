import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Someone else's profile (Dec 24 2026): everyone they go out with, with `circle` behind it, and a
/// sheet that opens small only when you have nights together. Network calls go to `StubNetwork`.
@MainActor
final class FriendProfileV2AppTests: XCTestCase {

    private var session: TestSession!
    private let me = "0de00000-0000-4000-8000-0000000000e0"
    private let sam = "0de00000-0000-4000-8000-0000000000e1"
    private let dante = "0de00000-0000-4000-8000-0000000000e2"
    private let blocked = "0de00000-0000-4000-8000-0000000000e3"
    private let peoplePath = "/rest/v1/rpc/profile_people"
    private let circlePath = "/rest/v1/rpc/circle"

    override func setUp() async throws {
        session = .signedIn(me)
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private func reply(_ ids: [String]) -> String {
        let members = ids.map { "{\"user_id\": \"\($0)\", \"username\": \"someone\", \"nights_together\": 1}" }
        return "{\"user_id\": \"\(sam)\", \"members\": [" + members.joined(separator: ",") + "], \"private_count\": 1}"
    }

    private func serve(people: (Int, String), circle: (Int, String)) {
        let peoplePath = self.peoplePath, circlePath = self.circlePath
        StubNetwork.start { rq in
            if rq.url?.path == peoplePath { return people }
            if rq.url?.path == circlePath { return circle }
            return (204, "")
        }
    }

    private func asked(_ path: String) -> Int { StubNetwork.requests.filter { $0.path == path }.count }

    // MARK: - Everyone

    func testEveryoneComesFromProfilePeople() async throws {
        UserDefaults.standard.set([blocked], forKey: "sb.blocked")
        serve(people: (200, reply([dante, blocked, sam])), circle: (200, reply([])))
        let answer = try await SupabaseAPI.shared.fetchPeopleOrCircle(userId: sam)
        XCTAssertEqual(answer?.members.map(\.userId), [dante], "never them, nor someone blocked on this phone")
        XCTAssertEqual(answer?.privateCount, 1)
        XCTAssertEqual(asked(circlePath), 0)
    }

    func testFallsBackToTheirCircle() async throws {
        serve(people: (404, #"{"code":"PGRST202","message":"Could not find the function"}"#), circle: (200, reply([dante])))
        let answer = try await SupabaseAPI.shared.fetchPeopleOrCircle(userId: sam)
        XCTAssertEqual(answer?.members.map(\.userId), [dante])
        XCTAssertEqual(asked(circlePath), 1)
    }

    /// Null means you can't see that profile: that's the answer, so `circle` isn't asked instead.
    func testNullIsAnAnswer() async throws {
        serve(people: (200, "null"), circle: (200, reply([dante])))
        let answer = try await SupabaseAPI.shared.fetchPeopleOrCircle(userId: sam)
        XCTAssertNil(answer)
        XCTAssertEqual(asked(circlePath), 0)
    }

    func testTheListKeepsMoreThanEight() async {
        let members = (0..<40).map {
            CircleMember(userId: "u\($0)", username: "u\($0)", nightsTogether: 1, weight: 1)
        }
        let model = CircleModel(userId: sam, fetch: { _ in
            CirclePayload(userId: nil, members: members, edges: [], privateCount: 0)
        })
        await model.load()
        XCTAssertEqual(model.circle.members.count, 40)
    }

    // MARK: - Small or whole

    func testNightsOnThisPhoneOpenTheSmallSheet() {
        let snapshot = MyNightsSnapshot.shared
        let (db, userId) = (snapshot.db, snapshot.userId)
        defer { snapshot.db = db; snapshot.userId = userId }
        snapshot.db = ProfileShots.rileyDatabase
        snapshot.userId = ProfileShots.rileyId

        XCTAssertFalse(ProfilePopup.opening(FriendRef(id: ProfileShots.samId))?.nightIds.isEmpty ?? true)
        XCTAssertNil(ProfilePopup.opening(FriendRef(id: ProfileShots.samId, opensFull: true)), "View full profile")
        XCTAssertNil(ProfilePopup.opening(FriendRef(id: ProfileShots.leeId)), "no nights together")
        XCTAssertNil(ProfilePopup.opening(FriendRef(id: ProfileShots.rileyId)), "you")
    }

    /// Everything on the small sheet fits the height it opens at, with one night and with more.
    func testTheSmallSheetFits() {
        let rows = (1...3).map {
            FriendSharedNightRow(id: "n\($0)", title: "WV Holiday Bar Crawl", date: "2026-12-12", coverURL: nil, score: "9.0")
        }
        for count in [1, 3] {
            let shown = Array(rows.prefix(count))
            let popup = ProfilePopup(nightIds: Set(shown.map(\.id)))
            let view = FriendTogetherPopup(popup: popup, friendFirstName: "Sam", nights: count, rows: shown, bar: {
                FriendSlimBar(id: "s", name: "Sam Okafor", username: "samokafor", initial: "S", avatarURL: nil, follow: nil)
            }, onOpenNight: { _ in }, onExpand: {})
            let height = XLLayoutProbe.fittingSize(view, width: 393, size: .large).height
            // 56: the navigation bar with Done.
            XCTAssertLessThanOrEqual(height + 56, popup.height(textScale: 1))
        }
    }
}
