import XCTest
import SwiftUI
@testable import LoreApp

/// Regression test for #134's XL check: the night-name placeholder ("e.g. Tacos and a long walk")
/// was cut off at accessibility text sizes, because UIKit's placeholder stays one line tall.
/// AppTextField now draws its placeholder as wrapping SwiftUI Text, so an empty field grows to
/// fit it at XL, and stays exactly one line tall at the default size.
@MainActor
final class AppTextFieldPlaceholderTests: XCTestCase {

    /// The night-name field's width on an iPhone 15: 393pt less the flow's 18pt side padding.
    private let width: CGFloat = 393 - 36

    private func height(text: String, wraps: Bool, size: DynamicTypeSize) -> CGFloat {
        let field = AppTextField(placeholder: "e.g. Tacos and a long walk", text: .constant(text), wraps: wraps)
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: field)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    func testPlaceholderWrapsAtAccessibilityXL() {
        for wraps in [true, false] {
            let empty = height(text: "", wraps: wraps, size: .accessibility3)
            let oneLine = height(text: "Tacos", wraps: wraps, size: .accessibility3)
            XCTAssertGreaterThan(empty, oneLine + 20,
                                 "wraps: \(wraps): the placeholder should wrap onto a second line at XL text")
        }
    }

    func testDefaultSizeUnchanged() {
        for wraps in [true, false] {
            let empty = height(text: "", wraps: wraps, size: .large)
            let oneLine = height(text: "Tacos", wraps: wraps, size: .large)
            XCTAssertEqual(empty, oneLine, accuracy: 0.5,
                           "wraps: \(wraps): an empty field should be one line tall at the default size")
        }
    }

    // MARK: One-line placeholders and field text size (round 4)

    private func fieldHeight(placeholder: String, text: String, singleLine: Bool,
                             size: DynamicTypeSize) -> CGFloat {
        let field = AppTextField(placeholder: placeholder, text: .constant(text), singleLine: singleLine)
            .environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: field)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// "you@example.com" broke mid-address ("you@example. / com") at AX4/AX5. Email, username
    /// and phone fields keep their placeholder on one line, scaled down instead.
    func testSingleLinePlaceholderNeverWraps() {
        for size in [DynamicTypeSize.accessibility4, .accessibility5] {
            let empty = fieldHeight(placeholder: "you@example.com", text: "", singleLine: true, size: size)
            let typed = fieldHeight(placeholder: "you@example.com", text: "a", singleLine: true, size: size)
            XCTAssertLessThanOrEqual(empty, typed + 1, "\(size): the email placeholder wrapped")
        }
        // Free-text fields still wrap their placeholder (the address would break without the option).
        let wrapped = fieldHeight(placeholder: "you@example.com", text: "", singleLine: false, size: .accessibility5)
        let typed = fieldHeight(placeholder: "you@example.com", text: "a", singleLine: false, size: .accessibility5)
        XCTAssertGreaterThan(wrapped, typed + 20, "the wrapping placeholder should still wrap at AX5")
    }

    /// The typed text is drawn by UIKit, which ignored the screen's Dynamic Type size, so a
    /// field's text stayed small while the screen around it grew.
    func testTypedTextFollowsDynamicTypeSize() {
        XCTAssertEqual(Theme.contentSizeCategory(.large), .large)
        XCTAssertEqual(Theme.contentSizeCategory(.accessibility3), .accessibilityExtraLarge)
        XCTAssertEqual(Theme.contentSizeCategory(.accessibility5), .accessibilityExtraExtraExtraLarge)
        let standard = fieldHeight(placeholder: "Your name", text: "Sam", singleLine: true, size: .large)
        let xl = fieldHeight(placeholder: "Your name", text: "Sam", singleLine: true, size: .accessibility3)
        XCTAssertGreaterThan(xl, standard + 15, "typed text didn't grow at AX3 (\(standard) vs \(xl))")
    }
}
