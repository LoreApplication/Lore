import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Round 4 XL review: the email placeholder and the leaderboard's count beside a long name.
@MainActor
final class XLPolishRound4Tests: XCTestCase {

    /// The login screen's text width inside an email field on an iPhone 15/16 (393pt): the
    /// page's 24pt side padding and the field's 12pt inner padding on each side.
    private let emailTextWidth: CGFloat = 393 - 2 * Theme.spaceXL - 2 * Theme.spaceMD

    /// "you@example.com" carried break marks and, at accessibility XL, broke into
    /// "you@example." / "com". The placeholder is one unbroken value that fits on one line.
    func testEmailPlaceholderIsOneLineAtAccessibilityXL() {
        let placeholder = LoginView.emailPlaceholder
        XCTAssertFalse(placeholder.contains(TextBreaks.zeroWidthSpace), "no break marks in an address")
        XCTAssertFalse(placeholder.contains(where: \.isWhitespace))
        XCTAssertTrue(placeholder.contains("@"))
        let font = UIFont.preferredFont(forTextStyle: .body,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory:
                                                                            .accessibilityExtraLarge))
        let width = (placeholder as NSString).size(withAttributes: [.font: font]).width
        XCTAssertLessThan(width, emailTextWidth, "\(placeholder) is \(width)pt at AX3; the field has \(emailTextWidth)pt")
    }

    private func height<V: View>(_ view: V, at size: DynamicTypeSize) throws -> CGFloat {
        let renderer = ImageRenderer(content: view.environment(\.dynamicTypeSize, size))
        renderer.proposedSize = ProposedViewSize(width: 390, height: nil)
        renderer.scale = 1
        return try XCTUnwrap(renderer.uiImage, "didn't draw").size.height
    }

    /// At the default size "148 nights" dropped onto its own line under a long name. It now
    /// stays trailing on the name's first line: the long row is taller than a short one only
    /// by the name's extra line, not by that and a line for the count.
    func testLeaderboardCountStaysBesideALongNameAtDefaultSize() throws {
        let short = LeaderboardEntry(person: LeaderboardPerson(id: "a", username: "sam", displayName: "Sam"),
                                     rank: 2, nights: 41, average: 7.1)
        let long = LeaderboardEntry(person: LeaderboardPerson(id: "b", username: "alexandra_montgomery",
                                                              displayName: "Alexandra Montgomery-Whitfield"),
                                    rank: 1, nights: 148, average: 7.4)
        let shortHeight = try height(LeaderboardRow(entry: short, metric: .nights), at: .large)
        let longHeight = try height(LeaderboardRow(entry: long, metric: .nights), at: .large)
        let bodyLine = UIFont.preferredFont(forTextStyle: .body,
                                            compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
            .lineHeight
        XCTAssertGreaterThan(longHeight, shortHeight, "the long name still wraps")
        XCTAssertLessThan(longHeight - shortHeight, bodyLine * 1.5,
                          "long row \(longHeight) vs short \(shortHeight): the count went under the name")
    }
}
