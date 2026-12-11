import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression test for preview round 10 (login-error-wrong-password-xl, signup-retry-1-failed-xl):
/// at accessibility text sizes the wrapping email field showed "maya.f@email.-" / "com" and
/// "dana@example.-" / "com", a hyphen that isn't in the address. A `singleLine` field (email,
/// username, phone) that wraps is now a UIKit text view whose text, and whatever is typed next,
/// use a paragraph style that can't hyphenate: character wrapping, hyphenation factor 0 and no
/// language-default hyphenation. #149's wrapping SwiftUI TextField fails
/// `testXLEmailFieldTextCannotHyphenate`: its text view lays out with word wrapping.
@MainActor
final class EmailFieldHyphenTests: XCTestCase {

    private final class Box { var value: String; init(_ v: String) { value = v } }

    private static let email = "maya.f@email.com"

    /// Every view under `root`, depth first.
    private func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap(allViews)
    }

    /// Hosts an email field like the login form's in a phone-sized window at `size` text, lets it
    /// settle, and hands `check` the views it drew.
    private func withEmailField(_ text: String, size: DynamicTypeSize, input: AppFieldInput = .email,
                                _ check: ([UIView]) -> Void) {
        let field = AppTextField(placeholder: LoginView.emailPlaceholder, text: .constant(text),
                                 singleLine: true, input: input)
            .padding(.horizontal, Theme.spaceXL)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        let host = UIHostingController(rootView: AnyView(field.environment(\.dynamicTypeSize, size)))
        let window = UIWindow(frame: CGRect(origin: .zero, size: XLLayoutProbe.phone))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        check(allViews(host.view))
        window.isHidden = true
        window.rootViewController = nil
    }

    private func assertNoHyphenation(_ style: NSParagraphStyle?, _ what: String,
                                     file: StaticString = #filePath, line: UInt = #line) {
        guard let style else {
            XCTFail("\(what): no paragraph style, so the system's hyphenation applies", file: file, line: line)
            return
        }
        XCTAssertEqual(style.lineBreakMode, .byCharWrapping, "\(what): word wrapping can hyphenate",
                       file: file, line: line)
        XCTAssertEqual(style.hyphenationFactor, 0, "\(what): hyphenation is on", file: file, line: line)
        XCTAssertFalse(style.usesDefaultHyphenation, "\(what): the language's default hyphenation is on",
                       file: file, line: line)
    }

    func testParagraphStyleCannotHyphenate() {
        assertNoHyphenation(HyphenFreeTextView.paragraphStyle, "HyphenFreeTextView.paragraphStyle")
    }

    /// The field drawn at XL lays out the email, and anything typed into it, without hyphens.
    func testXLEmailFieldTextCannotHyphenate() {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            withEmailField(Self.email, size: size) { views in
                let textViews = views.compactMap { $0 as? UITextView }
                XCTAssertEqual(textViews.count, 1, "\(size): expected one text view for the email")
                guard let view = textViews.first else { return }
                XCTAssertEqual(view.text, Self.email)
                let storage = view.textStorage
                XCTAssertGreaterThan(storage.length, 0)
                storage.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
                    assertNoHyphenation(value as? NSParagraphStyle, "\(size): text at \(range)")
                }
                assertNoHyphenation(view.typingAttributes[.paragraphStyle] as? NSParagraphStyle,
                                    "\(size): typed text")
                XCTAssertEqual(view.textContainer.lineBreakMode, .byCharWrapping, "\(size): text container")
                // Unchanged from the SwiftUI field: email keyboard, no capitals, no autocorrect,
                // and VoiceOver reads the placeholder.
                XCTAssertEqual(view.keyboardType, .emailAddress)
                XCTAssertEqual(view.autocapitalizationType, UITextAutocapitalizationType.none)
                XCTAssertEqual(view.autocorrectionType, .no)
                XCTAssertEqual(view.returnKeyType, .default)
                XCTAssertEqual(view.accessibilityLabel, LoginView.emailPlaceholder)
            }
        }
    }

    /// Standard sizes keep the one-line SwiftUI field, with the same keyboard as before.
    func testStandardSizeKeepsSwiftUIField() {
        XCTAssertFalse(AppTextField.usesHyphenFreeView(wraps: false, singleLine: true, at: .xxxLarge))
        XCTAssertTrue(AppTextField.usesHyphenFreeView(wraps: false, singleLine: true, at: .accessibility1))
        XCTAssertFalse(AppTextField.usesHyphenFreeView(wraps: true, singleLine: false, at: .accessibility5))
        XCTAssertFalse(AppTextField.usesHyphenFreeView(wraps: false, singleLine: false, at: .accessibility5))
        withEmailField(Self.email, size: .large) { views in
            XCTAssertTrue(views.compactMap { $0 as? UITextView }.isEmpty, "a text view at the default size")
            if let field = views.compactMap({ $0 as? UITextField }).first {
                XCTAssertEqual(field.keyboardType, .emailAddress)
                XCTAssertEqual(field.autocapitalizationType, UITextAutocapitalizationType.none)
                XCTAssertEqual(field.autocorrectionType, .no)
            }
        }
    }

    private func makeView(_ box: Box, input: AppFieldInput = .email, enabled: Bool = true)
        -> (UITextView, HyphenFreeTextView.Coordinator) {
        let binding = Binding(get: { box.value }, set: { box.value = $0 })
        let field = HyphenFreeTextView(text: binding, font: appFieldUIFont(at: .accessibility3),
                                       textColor: .label, tint: .systemPink, input: input, maxLines: 6)
        let coordinator = HyphenFreeTextView.Coordinator(text: binding)
        let view = HyphenFreeTextView.makeTextView()
        view.delegate = coordinator
        field.configure(view, isEnabled: enabled, coordinator: coordinator)
        return (view, coordinator)
    }

    /// Return dismisses the keyboard and never puts a line break in the value.
    func testReturnAddsNoNewline() {
        let box = Box(Self.email)
        let (view, coordinator) = makeView(box)
        let end = NSRange(location: (Self.email as NSString).length, length: 0)
        XCTAssertFalse(coordinator.textView(view, shouldChangeTextIn: end, replacementText: "\n"))
        XCTAssertFalse(coordinator.textView(view, shouldChangeTextIn: end, replacementText: "\r\n"))
        XCTAssertTrue(coordinator.textView(view, shouldChangeTextIn: end, replacementText: "x"))
        XCTAssertEqual(box.value, Self.email)
    }

    /// Pasted line breaks are flattened, and the text keeps the no-hyphen style.
    func testPastedLineBreaksFlattened() {
        let box = Box("")
        let (view, coordinator) = makeView(box)
        view.text = "maya.f@\nemail.com"
        coordinator.textViewDidChange(view)
        XCTAssertFalse(box.value.contains(where: \.isNewline))
        XCTAssertEqual(box.value, singleLineText("maya.f@\nemail.com"))
        XCTAssertEqual(view.text, box.value)
        assertNoHyphenation(view.textStorage.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
                                as? NSParagraphStyle, "flattened paste")
    }

    /// Username and phone keep their keyboards; the delete-account field keeps "Done" and stops
    /// taking text while deleting.
    func testInputTraits() {
        let (user, _) = makeView(Box("dana"), input: .username)
        XCTAssertEqual(user.keyboardType, .default)
        XCTAssertEqual(user.autocapitalizationType, UITextAutocapitalizationType.none)
        XCTAssertEqual(user.autocorrectionType, .no)
        let (phone, _) = makeView(Box("555"), input: .phone)
        XCTAssertEqual(phone.keyboardType, .phonePad)
        XCTAssertEqual(phone.autocapitalizationType, .sentences)
        XCTAssertEqual(phone.autocorrectionType, .default)
        let (confirm, _) = makeView(Box("dana"), input: AppFieldInput.username.withDoneKey, enabled: false)
        XCTAssertEqual(confirm.returnKeyType, .done)
        XCTAssertFalse(confirm.isEditable)
    }
}
