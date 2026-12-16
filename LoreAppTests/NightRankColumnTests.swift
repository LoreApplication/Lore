import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The Nights list's rank column (#116, preview round 9): every card's title starts at the same
/// x whether the rank is a trophy, "#12" or "#105", and every trophy is visible on a card.
@MainActor
final class NightRankColumnTests: XCTestCase {
    private let standardSizes: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]

    private func width(rank: Int, at size: DynamicTypeSize) -> CGFloat {
        XLLayoutProbe.fittingSize(NightRankColumn(rank: rank), width: XLLayoutProbe.phone.width, size: size).width
    }

    /// Was a 24pt minimum that "#12" and "#105" widened, so each card's title started further
    /// right than the one above it.
    func testColumnIsTheSameWidthForTrophyTwoAndThreeDigitsAtStandardSizes() {
        for size in standardSizes {
            let trophy = width(rank: 1, at: size)
            XCTAssertGreaterThan(trophy, 24, "\(size): the column is sized for \"#105\"")
            XCTAssertEqual(width(rank: 3, at: size), trophy, accuracy: 0.5, "\(size): #3 trophy")
            XCTAssertEqual(width(rank: 12, at: size), trophy, accuracy: 0.5, "\(size): #12")
            XCTAssertEqual(width(rank: 105, at: size), trophy, accuracy: 0.5, "\(size): #105")
        }
    }

    /// The width follows Dynamic Type, so "#105" still fits when the text grows.
    func testColumnScalesWithDynamicType() {
        XCTAssertGreaterThan(width(rank: 105, at: .xxxLarge), width(rank: 105, at: .large) + 4)
        XCTAssertGreaterThan(width(rank: 105, at: .accessibility3), width(rank: 105, at: .xxxLarge) + 4)
        // Same width for every rank at an accessibility size too (there the card stacks and the
        // column sits above the title).
        XCTAssertEqual(width(rank: 1, at: .accessibility3), width(rank: 105, at: .accessibility3), accuracy: 0.5)
    }

    /// A 4-digit rank widens its own column instead of truncating to "#1…".
    func testFourDigitRankIsNotCut() {
        XCTAssertGreaterThan(width(rank: 1000, at: .large), width(rank: 105, at: .large) + 1)
    }

    // MARK: Trophy contrast

    private func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> (red: Double, green: Double, blue: Double) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    /// The "Birthday crawl" card's #3 trophy was `Theme.border`, about 1.3:1 on the card. Every
    /// trophy now clears 3:1 (WCAG 1.4.11, icons) against the card surface in light and dark.
    func testTrophiesClearThreeToOneOnTheCard() throws {
        for rank in 1...3 {
            let ink = try XCTUnwrap(NightRankColumn.trophyColor(rank: rank), "rank \(rank) has a trophy")
            for style in [UIUserInterfaceStyle.light, .dark] {
                let ratio = Contrast.ratio(rgb(ink, style), rgb(Theme.surface, style))
                XCTAssertGreaterThanOrEqual(ratio, 3, "trophy \(rank) in \(style == .dark ? "dark" : "light"): \(ratio)")
            }
        }
        XCTAssertNil(NightRankColumn.trophyColor(rank: 4), "#4 and below show a number")
    }

    /// Ben's call: every trophy is the rose of the #1 trophy.
    func testTrophiesMatchTheRoseAccent() throws {
        for rank in 1...3 {
            let ink = try XCTUnwrap(NightRankColumn.trophyColor(rank: rank))
            for style in [UIUserInterfaceStyle.light, .dark] {
                let got = rgb(ink, style), want = rgb(Theme.accent, style)
                XCTAssertEqual(got.red, want.red, accuracy: 0.01, "trophy \(rank)")
                XCTAssertEqual(got.green, want.green, accuracy: 0.01, "trophy \(rank)")
                XCTAssertEqual(got.blue, want.blue, accuracy: 0.01, "trophy \(rank)")
            }
        }
    }
}
