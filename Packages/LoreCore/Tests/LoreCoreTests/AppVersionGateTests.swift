import XCTest
@testable import LoreCore

final class AppVersionGateTests: XCTestCase {

    func testBelowTheMinimumMustUpdate() {
        XCTAssertTrue(AppVersionGate.mustUpdate(current: "1.0", minimum: "1.0.1"))
        XCTAssertTrue(AppVersionGate.mustUpdate(current: "1.0.9", minimum: "1.1"))
        XCTAssertTrue(AppVersionGate.mustUpdate(current: "1.9", minimum: "1.10"))
        XCTAssertTrue(AppVersionGate.mustUpdate(current: "1.2.3", minimum: "2"))
    }

    func testAtOrAboveTheMinimumDoesNot() {
        XCTAssertFalse(AppVersionGate.mustUpdate(current: "1.0.1", minimum: "1.0.1"))
        XCTAssertFalse(AppVersionGate.mustUpdate(current: "1.0", minimum: "1.0.0"))
        XCTAssertFalse(AppVersionGate.mustUpdate(current: "1.10", minimum: "1.9"))
        XCTAssertFalse(AppVersionGate.mustUpdate(current: "2.0", minimum: "1.9.9"))
    }

    /// The seeded value "0" never blocks.
    func testTheSeededZeroNeverBlocks() {
        XCTAssertFalse(AppVersionGate.mustUpdate(current: "1.0", minimum: "0"))
        XCTAssertFalse(AppVersionGate.mustUpdate(current: "0.1", minimum: "0"))
    }

    /// Fail open: anything missing or unreadable never blocks.
    func testUnreadableValuesNeverBlock() {
        for bad in [nil, "", "  ", "abc", "1..2", "1.2.", ".1", "1.2.3.4.5", "1.0-beta", "v2", "１.０", "9999999"] {
            XCTAssertFalse(AppVersionGate.mustUpdate(current: "1.0", minimum: bad), String(describing: bad))
            XCTAssertFalse(AppVersionGate.mustUpdate(current: bad, minimum: "99"), String(describing: bad))
        }
    }

    func testReadsTheValueFromThePostgrestReply() {
        XCTAssertEqual(AppVersionGate.minimum(fromResponse: Data(#"[{"value":" 1.0.1 "}]"#.utf8)), "1.0.1")
        XCTAssertNil(AppVersionGate.minimum(fromResponse: Data("[]".utf8)))
        XCTAssertNil(AppVersionGate.minimum(fromResponse: Data(#"[{"value":""}]"#.utf8)))
        XCTAssertNil(AppVersionGate.minimum(fromResponse: Data(#"[{"value":2}]"#.utf8)))
        XCTAssertNil(AppVersionGate.minimum(fromResponse: Data(#"{"message":"relation does not exist"}"#.utf8)))
        XCTAssertNil(AppVersionGate.minimum(fromResponse: Data("not json".utf8)))
    }

    func testAppStoreLinkIsAnAppStoreURL() {
        XCTAssertEqual(AppStoreLink.url.absoluteString, "https://apps.apple.com/app/id6844849858")
    }
}
