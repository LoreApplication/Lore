import XCTest
@testable import LoreCore

final class ShareCardDateTests: XCTestCase {
    func testIncludesTheYear() {
        XCTAssertTrue(formatShareCardDate("2026-12-06").hasSuffix("2026"))
        XCTAssertTrue(formatShareCardDate("2026-12-06").contains("6"))
        XCTAssertTrue(formatShareCardDate("2025-01-31").hasSuffix("2025"))
    }

    func testNonISOInputComesBackUnchanged() {
        XCTAssertEqual(formatShareCardDate("2h"), "2h")
        XCTAssertEqual(formatShareCardDate(""), "")
        XCTAssertEqual(formatShareCardDate("Dec 6"), "Dec 6")
    }

    func testShortLabelIsUnchanged() {
        // The feed and lists keep the short "Dec 6"; only the share card adds the year.
        XCTAssertFalse(formatDateLabel("2026-12-06").contains("2026"))
    }
}
