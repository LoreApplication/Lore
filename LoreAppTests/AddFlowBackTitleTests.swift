import XCTest
import LoreCore
@testable import LoreApp

/// Launch bug bash: the made-up night name written in when ranking began stayed in the field
/// after going back to the details, so changing the date saved a Saturday as "Ben's Friday night".
final class AddFlowBackTitleTests: XCTestCase {
    func testTheMadeUpNameGoesBackToBeingThePlaceholder() {
        let friday = "2026-12-11"
        let made = autoTitle(date: friday, username: "ben")
        XCTAssertEqual(AddFlowView.titleBackOnDetails(made, date: friday, username: "ben"), "")
        XCTAssertEqual(AddFlowView.titleBackOnDetails(LogNightView.newYearsEveName, date: "2026-12-31",
                                                      username: "ben"), "")
    }

    func testATypedNameIsKept() {
        XCTAssertEqual(AddFlowView.titleBackOnDetails("Holiday crawl", date: "2026-12-11", username: "ben"),
                       "Holiday crawl")
    }
}
