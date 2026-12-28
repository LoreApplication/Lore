import XCTest
@testable import LoreCore

final class RatingAskTests: XCTestCase {
    private func due(_ nights: Int = 3, version: String = "1.0.1", last: String? = nil, else other: Bool = false) -> Bool {
        RatingAsk.isDue(ownNights: nights, version: version, lastAskedVersion: last, somethingElseDue: other)
    }

    func testAsksOnceYouHaveAFewNights() {
        XCTAssertFalse(due(0))
        XCTAssertFalse(due(2))
        XCTAssertTrue(due(3))
        XCTAssertTrue(due(40))
    }

    func testAsksOncePerVersion() {
        XCTAssertFalse(due(last: "1.0.1"))
        XCTAssertTrue(due(version: "1.1", last: "1.0.1"))
        XCTAssertFalse(due(version: ""))
    }

    func testWhatsNewGoesFirst() {
        XCTAssertFalse(due(else: true))
    }
}
