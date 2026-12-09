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
}
