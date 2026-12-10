import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Ben's #134 review (compare-friends at XL): "Share the comparison" covered Sam's card, so
/// "It was fine" was hidden. Round 4 (XL review of run 48468060008): even as a bar under the scroll
/// view, the button took a fifth of the screen at XL and cut Sam's card. The screen now uses
/// `ScreenWithActions`: a bar under the cards at standard sizes, and at accessibility sizes the
/// button comes after the cards inside the scroll view.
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

    /// Standard sizes: the button is in a bar below the scroll view, never on top of a card.
    func testShareButtonSitsBelowTheCardsAtStandardSizes() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XLLayoutProbe.assertButtonsBelowScroll(page(share: true), size: size, "\(size)")
        }
    }

    /// Accessibility sizes: nothing is pinned. The scroll view runs to the bottom of the page and
    /// the button scrolls in after the cards (the content is taller by at least the button).
    func testShareButtonScrollsAfterTheCardsAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let withShare = try XCTUnwrap(XLLayoutProbe.scrollViews(page(share: true), size: size).first)
            let without = try XCTUnwrap(XLLayoutProbe.scrollViews(page(share: false), size: size).first)
            let pageBottom = XLLayoutProbe.phone.height - XLLayoutProbe.pagePadding
            XCTAssertGreaterThan(withShare.frame.maxY, pageBottom - 2,
                                 "\(size): a pinned bar still takes the bottom of the screen (\(withShare.frame))")
            XCTAssertLessThan(withShare.bottomInset, 1, "\(size): content is inset under a pinned bar")
            XCTAssertGreaterThanOrEqual(withShare.contentHeight, without.contentHeight + 44,
                                        "\(size): the share button isn't inside the scroll view")
        }
    }

    /// At XL the cards are taller than the screen, so they scroll (Sam's card is reachable).
    func testCardsScrollAtXL() throws {
        let main = try XCTUnwrap(XLLayoutProbe.scrollViews(page(share: true), size: .accessibility3).first)
        XCTAssertGreaterThan(main.contentHeight, main.frame.height)
    }

    /// With nothing to share, there's no button (and no empty bar) and the cards use the whole
    /// page, at standard and accessibility sizes.
    func testNoShareButtonWithoutAnAction() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let main = try XCTUnwrap(XLLayoutProbe.scrollViews(page(share: false), size: size).first)
            XCTAssertGreaterThan(main.frame.maxY, XLLayoutProbe.phone.height - XLLayoutProbe.pagePadding - 2,
                                 "\(size)")
        }
    }
}
