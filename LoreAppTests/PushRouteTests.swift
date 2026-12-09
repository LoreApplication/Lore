import XCTest
import LoreCore
@testable import LoreApp

/// Payload → route for a tapped notification. The payload shape comes from
/// supabase/functions/push-notify: `{"aps": ..., "type": ..., "night_id": ...}`.
final class PushRouteTests: XCTestCase {
    private let nightId = "0B7E3C2A-1D4F-4A9B-8C6E-2F1A3B4C5D6E"

    func testFriendNightOpensFeed() {
        let route = PushRoute(userInfo: ["type": "friend_night", "night_id": nightId])
        XCTAssertEqual(route, .feedNight(nightId: nightId.lowercased()))
    }

    func testNightTagOpensFeed() {
        let route = PushRoute(userInfo: ["type": "night_tag", "night_id": nightId.lowercased()])
        XCTAssertEqual(route, .feedNight(nightId: nightId.lowercased()))
    }

    func testTestPushHasNoRoute() {
        // The setup check from docs/push-notifications.md sends type "test" and no night.
        XCTAssertNil(PushRoute(userInfo: ["type": "test"]))
    }

    func testUnknownTypeHasNoRoute() {
        XCTAssertNil(PushRoute(userInfo: ["type": "something_new", "night_id": nightId]))
    }

    func testMissingOrMalformedNightIdHasNoRoute() {
        XCTAssertNil(PushRoute(userInfo: ["type": "friend_night"]))
        XCTAssertNil(PushRoute(userInfo: ["type": "friend_night", "night_id": "id1001"]))
        XCTAssertNil(PushRoute(userInfo: ["type": "friend_night", "night_id": 42]))
        XCTAssertNil(PushRoute(userInfo: [:]))
    }
}
