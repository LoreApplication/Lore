import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Round-4 XL check: in the recap sheet the card's headline was cut to "3 nights out, 7…" at
/// AX3. The card now keeps every line at full height; the sheet scrolls instead.
@MainActor
final class WeeklyRecapCardXLTests: XCTestCase {

    private let recap = WeeklyRecap(weekStart: "2026-11-30", weekEnd: "2026-12-06", nights: 3, stops: 7,
                                    best: RecapBest(title: "WV Holiday Bar Crawl", position: 1, total: 12),
                                    newSpots: ["Dante", "Lucien"], people: ["Sam", "Nia", "Jordan", "Mo"])

    /// The card's width in the sheet on an iPhone 15: 393pt less the sheet's 18pt each side.
    private let width: CGFloat = 393 - 36

    /// With the streak line in the footer (Dec 17 2026), so it's measured too.
    private func cardHeight(offered height: CGFloat, size: DynamicTypeSize) -> CGFloat {
        let card = WeeklyRecapCard(recap: recap, streak: 3).environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: card)
            .sizeThatFits(in: CGSize(width: width, height: height)).height
    }

    /// Offered less height than it needs, the card used to drop lines (the headline became one
    /// truncated line). It must keep its full height so nothing is cut off.
    func testCardNeverTradesLinesForHeight() {
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let full = cardHeight(offered: .greatestFiniteMagnitude, size: size)
            let squeezed = cardHeight(offered: full * 0.6, size: size)
            XCTAssertEqual(squeezed, full, accuracy: 0.5, "\(size): the card shrank and cut text off")
        }
    }

    /// The shared image draws the whole card: at least as tall as the card laid out on its own.
    /// (Rendered at 3x like a phone; at 1x each text line rounds up to whole points, a few
    /// points in all, so the image is compared at the same scale the hosting controller uses.)
    func testShareImageHoldsTheWholeCard() throws {
        let image = try XCTUnwrap(WeeklyRecapView.shareImage(recap: recap, streak: 3,
                                                              colorScheme: .light, scale: 3))
        let card = UIHostingController(rootView: WeeklyRecapCard(recap: recap, streak: 3))
            .sizeThatFits(in: CGSize(width: WeeklyRecapView.shareCardWidth, height: .greatestFiniteMagnitude))
        let padding = 2 * Theme.spaceXL
        XCTAssertEqual(image.size.width, WeeklyRecapView.shareCardWidth + padding, accuracy: 1)
        XCTAssertGreaterThanOrEqual(image.size.height, card.height + padding - 0.5, "the image cuts the card off")
        XCTAssertLessThanOrEqual(image.size.height, card.height + padding + 6, "the image has a gap under the card")
    }
}
