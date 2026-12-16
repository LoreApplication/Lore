import XCTest
import SwiftUI
@testable import LoreApp

/// Regression test for preview round 9 (login-error-wrong-password-xl, signup-error-unfinished-xl):
/// at accessibility text sizes the typed email showed as "maya.f@email.co…", so after "That email
/// and password don't match." the person couldn't check what they typed. One-value fields
/// (`singleLine`: email, username, phone) now wrap typed text at accessibility sizes, and stay
/// one line at standard sizes. Their placeholder still never wraps.
@MainActor
final class EmailFieldXLTests: XCTestCase {

    /// The login form's field width on an iPhone 15: 393pt less the form's 24pt side padding.
    private let width = XLLayoutProbe.phone.width - 2 * Theme.spaceXL

    private let shortEmail = "a@b.co"
    private let longEmail = "maya.f@email.com"
    private let veryLongEmail = "maya.fernandez-whitaker@longcompanyname.com"

    private func height(_ text: String, size: DynamicTypeSize) -> CGFloat {
        let field = AppTextField(placeholder: LoginView.emailPlaceholder, text: .constant(text), singleLine: true)
        return XLLayoutProbe.fittingSize(field, width: width, size: size).height
    }

    func testLongEmailWrapsAtAccessibilitySizes() {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let short = height(shortEmail, size: size)
            let long = height(longEmail, size: size)
            XCTAssertGreaterThan(long, short + 20,
                                 "\(size): the typed email should wrap, not be cut (\(short) vs \(long))")
        }
    }

    func testStandardSizeStaysOneLine() {
        let short = height(shortEmail, size: .large)
        let long = height(veryLongEmail, size: .large)
        XCTAssertEqual(short, long, accuracy: 0.5, "the field should stay one line at the default size")
    }

    func testOnlyOneValueFieldsGainWrappingAtXL() {
        XCTAssertTrue(AppTextField.typedTextWraps(wraps: false, singleLine: true, at: .accessibility1))
        XCTAssertFalse(AppTextField.typedTextWraps(wraps: false, singleLine: true, at: .xxxLarge))
        XCTAssertFalse(AppTextField.typedTextWraps(wraps: false, singleLine: false, at: .accessibility5))
        XCTAssertTrue(AppTextField.typedTextWraps(wraps: true, singleLine: false, at: .large))
    }
}
