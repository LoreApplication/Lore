import XCTest
import SwiftUI
@testable import LoreApp

/// Two things the first-hour screenshots showed at the largest text sizes.
@MainActor
final class FirstHourXLTests: XCTestCase {

    private func size(_ view: some View, _ text: DynamicTypeSize) -> CGSize {
        XLLayoutProbe.fittingSize(view, width: 329, size: text)
    }

    /// The X and back arrow grew past their 34pt circle, so the circle cut off their ends.
    func testHeaderIconsStayInsideTheirCircle() {
        func diagonal(_ view: some View, _ text: DynamicTypeSize) -> CGFloat {
            let fit = size(view, text)
            return hypot(fit.width, fit.height)
        }
        for name in ["xmark", "arrow.left"] {
            for text in DynamicTypeSize.allCases {
                XCTAssertLessThanOrEqual(diagonal(StepHeaderIcon(systemName: name), text), 34, "\(name) at \(text)")
            }
            XCTAssertGreaterThan(diagonal(Image(systemName: name), .accessibility3), 34,
                                 "an uncapped \(name) doesn't fit, so the cap is what keeps it in")
        }
    }

    /// "Hide" was drawn over the end of "3 of 4". One line at the usual size, two when one is too
    /// narrow (329pt is the card's inside width on a 393pt phone).
    func testGetStartedHeaderTakesASecondLineWhenItNeedsOne() {
        let header = GetStartedHeader(done: 3, total: 4) {}
        let hide = size(GetStartedHideButton {}, .large).height
        XCTAssertEqual(size(header, .large).height, hide, accuracy: 1)
        for text in [DynamicTypeSize.accessibility3, .accessibility5] {
            let fit = size(header, text)
            XCTAssertGreaterThan(fit.height, size(GetStartedHideButton {}, text).height + 20, "two lines at \(text)")
            XCTAssertLessThanOrEqual(fit.width, 329, "inside the card at \(text)")
        }
    }
}
