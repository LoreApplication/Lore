import XCTest
import LoreCore
@testable import LoreApp

/// App Review 1.2: Report and Block are wherever someone else's night shows. Explore's open night (the
/// review notes send the reviewer there) and "Noah added you to a night" had neither.
@MainActor
final class AppReviewModerationTests: XCTestCase {
    private let nightId = "77777777-7777-4777-8777-777777777777"
    private let ownerId = "55555555-5555-4555-8555-555555555555"

    private func route(_ kind: ExploreRouteKind) -> ExploreRoute {
        ExploreRoute(id: "r", kind: kind, nightId: nightId, ownerId: ownerId, ownerUsername: "sam",
                     title: "WV Holiday Bar Crawl", stops: [])
    }

    func testAFriendsNightOpenOnExploreCanBeReported() throws {
        let target = try XCTUnwrap(ExploreView.moderationTarget(route(.friend)))
        guard case let .night(id, owner, name) = target else { return XCTFail("expected a night, got \(target)") }
        XCTAssertEqual(id, nightId)
        XCTAssertEqual(owner, ownerId)
        XCTAssertEqual(name, "sam")
    }

    func testYourOwnNightAndACrowdRouteOfferNothing() {
        XCTAssertNil(ExploreView.moderationTarget(route(.mine)))
        XCTAssertNil(ExploreView.moderationTarget(route(.crowd)))
        XCTAssertNil(ExploreView.moderationTarget(nil))
    }

    func testTheNightYouWereAddedToCanBeReported() {
        let night = AddedNight(nightId: nightId, ownerId: ownerId, ownerName: "Sam", ownerUsername: "sam",
                               title: "WV Holiday Bar Crawl", date: "2026-12-12", people: nil, stops: [], photoURLs: [])
        guard case let .night(id, owner, name) = night.moderationTarget else { return XCTFail("expected a night") }
        XCTAssertEqual(id, nightId)
        XCTAssertEqual(owner, ownerId)
        XCTAssertEqual(name, "sam")
        XCTAssertEqual(night.moderationTarget.reportLabel, "Report night")
    }
}
