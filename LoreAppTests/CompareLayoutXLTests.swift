import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Ben's #134 review (compare-friends at XL): "Share the comparison" covered Sam's card, so
/// "It was fine" was hidden. The cards now scroll in a view that stops above the button.
@MainActor
final class CompareLayoutXLTests: XCTestCase {

    private let sides = [CompareSide(name: "noah", position: 1, bucket: .loved, isMe: true),
                         CompareSide(name: "Sam", position: 4, bucket: .fine, isMe: false),
                         CompareSide(name: "Priya", position: nil, bucket: nil, isMe: false)]

    private func page(share: Bool) -> some View {
        XLLayoutProbe.flowPage(
            CompareLayout(title: "Tacos and a long walk", subtitle: "Dec 6 · you and Sam and Priya were there",
                          onClose: {}, onShare: share ? {} : nil) {
                CompareCards(sides: sides)
            })
    }

    func testShareButtonNeverCoversACard() {
        for size in [DynamicTypeSize.large, .accessibility3] {
            XLLayoutProbe.assertButtonsBelowScroll(page(share: true), size: size, "\(size)")
        }
    }

    /// At XL the cards are taller than the screen, so they scroll (Sam's card is reachable).
    func testCardsScrollAtXL() throws {
        let main = try XCTUnwrap(XLLayoutProbe.scrollViews(page(share: true), size: .accessibility3).first)
        XCTAssertGreaterThan(main.contentHeight, main.frame.height)
    }

    /// With nothing to share, there's no button and the cards use the whole page.
    func testNoShareButtonWithoutAnAction() throws {
        let main = try XCTUnwrap(XLLayoutProbe.scrollViews(page(share: false), size: .large).first)
        XCTAssertGreaterThan(main.frame.maxY, XLLayoutProbe.phone.height - XLLayoutProbe.pagePadding - 2)
    }
}
