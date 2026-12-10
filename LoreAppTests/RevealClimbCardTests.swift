import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The reveal's ranking list at accessibility text (XL review, reveal-scores-locked): "#3" and the
/// up arrow took columns beside the title, so "Noah's Friday night" stacked one word per line. At
/// accessibility sizes the rank and arrow now sit on a line above the title, which gets the full
/// row width. Standard sizes keep everything on one line.
@MainActor
final class RevealClimbCardTests: XCTestCase {
    /// The reveal's content width on a phone (393 minus 18pt each side).
    private let pageWidth: CGFloat = 357
    private let climb = RevealClimb(title: "Karaoke on 2nd Ave", wasPosition: 3, nowPosition: 4)

    private func card(title: String) -> RevealClimbCard {
        RevealClimbCard(position: 3, title: title, climb: climb)
    }

    func testRankGoesAboveTheTitleOnlyAtAccessibilitySizes() {
        XCTAssertTrue(RevealClimbCard.ranksAboveTitle(at: .accessibility1))
        XCTAssertTrue(RevealClimbCard.ranksAboveTitle(at: .accessibility3))
        XCTAssertTrue(RevealClimbCard.ranksAboveTitle(at: .accessibility5))
        XCTAssertFalse(RevealClimbCard.ranksAboveTitle(at: .large))
        XCTAssertFalse(RevealClimbCard.ranksAboveTitle(at: .xxxLarge))
    }

    /// At AX3 "Noah's Friday night" takes at most two lines (it took three, one word each, beside
    /// "#3" and the arrow). Compared with a one-word title, the card grows by at most one line.
    func testTitleGetsTheFullWidthAtAX3() {
        let body = UIFont.preferredFont(
            forTextStyle: .body,
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraLarge)).lineHeight
        let long = XLLayoutProbe.fittingSize(card(title: "Noah's Friday night"), width: pageWidth,
                                             size: .accessibility3)
        let short = XLLayoutProbe.fittingSize(card(title: "Noah's"), width: pageWidth, size: .accessibility3)
        XCTAssertLessThanOrEqual(long.width, pageWidth + 1)
        XCTAssertLessThan(long.height - short.height, body * 1.5,
                          "the title wrapped more than once: \(long.height) vs \(short.height)")
    }

    /// Standard text: the title fits on the rank's line, as before.
    func testStandardSizeStaysOnOneLine() {
        let body = UIFont.preferredFont(
            forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).lineHeight
        let long = XLLayoutProbe.fittingSize(card(title: "Noah's Friday night"), width: pageWidth, size: .large)
        let short = XLLayoutProbe.fittingSize(card(title: "Noah's"), width: pageWidth, size: .large)
        XCTAssertEqual(long.height, short.height, accuracy: 1)
        // Rank, title and arrow share a line, so each row is one title line plus "New" / "Was #3"
        // (2pt apart) inside 12pt padding, and the rows have a 1pt rule between them. A rank line
        // above each title would add a body line per row.
        let caption = UIFont.preferredFont(
            forTextStyle: .caption1, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large)).lineHeight
        let oneLineRows = 2 * (body + caption + 2 + 2 * Theme.spaceMD) + 1
        XCTAssertLessThan(long.height, oneLineRows + body * 0.5, "\(long.height) vs \(oneLineRows)")
    }
}
