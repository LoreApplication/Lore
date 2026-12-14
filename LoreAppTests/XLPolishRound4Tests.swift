import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Round 4 XL review: the email placeholder. (Its friend leaderboard row test went with the
/// leaderboard, cut Dec 12.)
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
}
