import XCTest
@testable import LoreApp

final class AppTextFieldLabelTests: XCTestCase {
    func testLabelWinsOverPlaceholder() {
        XCTAssertEqual(appTextFieldAccessibilityLabel(label: "Night name", placeholder: "Friday night"), "Night name")
    }

    func testBlankOrMissingLabelFallsBackToPlaceholder() {
        XCTAssertEqual(appTextFieldAccessibilityLabel(label: nil, placeholder: "Friday night"), "Friday night")
        XCTAssertEqual(appTextFieldAccessibilityLabel(label: "  ", placeholder: "Friday night"), "Friday night")
    }
}
