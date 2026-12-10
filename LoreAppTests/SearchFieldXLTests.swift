import XCTest
import SwiftUI
@testable import LoreApp

/// Round-4 XL check: the search field's placeholder ("Search nights, people and places") stayed at
/// the standard size at AX3 even with a scaled font on the field, because UIKit draws its own
/// placeholder at the standard size. It is now SwiftUI Text, so it grows and wraps at XL.
@MainActor
final class SearchFieldXLTests: XCTestCase {

    /// The search bar's width on an iPhone 15: 393pt less 16pt each side.
    private let width: CGFloat = 393 - 32

    private func height(query: String, size: DynamicTypeSize) -> CGFloat {
        let field = SearchField(query: .constant(query)).environment(\.dynamicTypeSize, size)
        let host = UIHostingController(rootView: field)
        return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
    }

    /// At AX3 the placeholder is too long for one line at body size, so an empty bar must be
    /// taller than one with a single typed letter. With the tiny UIKit placeholder it was the same
    /// height, which is how the round-4 shot looked.
    func testPlaceholderGrowsAndWrapsAtAccessibilityXL() {
        let empty = height(query: "", size: .accessibility3)
        let typed = height(query: "a", size: .accessibility3)
        XCTAssertGreaterThan(empty, typed + 20, "the placeholder didn't grow at AX3 (\(empty) vs \(typed))")
    }

    /// At the standard size the placeholder fits on one line, so the bar looks as before.
    func testDefaultSizeIsOneLine() {
        XCTAssertEqual(height(query: "", size: .large), height(query: "a", size: .large), accuracy: 0.5)
    }
}
