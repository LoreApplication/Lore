import XCTest
@testable import LoreApp

/// MapKit's terms: Apple's Maps logo and Legal link must stay visible. Explore's sheet covers
/// the map's bottom, so the map's bottom margin follows the sheet.
final class ExploreLegalTests: XCTestCase {
    func testTheLegalLinkSitsAboveTheSheet() {
        XCTAssertEqual(ExploreView.legalInset(sheet: 190, total: 800), 190)
    }

    func testATallSheetNeverPushesItOffScreen() {
        XCTAssertEqual(ExploreView.legalInset(sheet: 760, total: 800), 560, accuracy: 0.01)
        XCTAssertEqual(ExploreView.legalInset(sheet: -5, total: 800), 0)
    }
}
