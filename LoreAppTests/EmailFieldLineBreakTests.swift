import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression test for preview round 11 (login-error-wrong-password-xl): at accessibility sizes
/// the email field wrapped at whatever character filled the line, "maya.f@email.co" / "m", one
/// letter alone on the second line. Lines now end after "@" (or ".", and "_" or "-" in the
/// username), chosen by `AddressLineBreaks` and laid out by `AddressLineBreakContainer`, with
/// nothing added to the value. #149's head before this fix fails every test here: its text view
/// is TextKit 2 with plain character wrapping.
@MainActor
final class EmailFieldLineBreakTests: XCTestCase {

    /// The login form's text width on an iPhone 15: 393pt, less the form's 24pt side padding,
    /// less the field's 12pt padding.
    private let width = XLLayoutProbe.phone.width - 2 * Theme.spaceXL - 2 * Theme.spaceMD

    private final class Box { var value: String; init(_ v: String) { value = v } }

    /// The lines `view` laid its text out in, read from its line fragments.
    private func lines(_ view: UITextView) -> [String] {
        let layout = view.layoutManager
        layout.ensureLayout(for: view.textContainer)
        let glyphs = layout.glyphRange(for: view.textContainer)
        let text = view.textStorage.string as NSString
        var found: [String] = []
        layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, glyphRange, _ in
            let chars = layout.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            found.append(text.substring(with: chars))
        }
        return found
    }

    /// The field's text view on its own, `width` points wide, at `size` text.
    private func textView(_ text: String, size: DynamicTypeSize) -> UITextView {
        let box = Box(text)
        let binding = Binding(get: { box.value }, set: { box.value = $0 })
        let field = HyphenFreeTextView(text: binding, font: appFieldUIFont(at: size), textColor: .label,
                                       tint: .systemPink, input: .email, maxLines: 6)
        let view = HyphenFreeTextView.makeTextView()
        field.configure(view, isEnabled: true, coordinator: HyphenFreeTextView.Coordinator(text: binding))
        view.frame = CGRect(x: 0, y: 0, width: width, height: 2_000)
        view.textContainer.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        view.layoutIfNeeded()
        return view
    }

    private func assertNoLoneCharacter(_ got: [String], _ what: String,
                                       file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(got.contains { $0.trimmingCharacters(in: .whitespaces).count == 1 },
                       "\(what): a line holds one character: \(got)", file: file, line: line)
    }

    /// The fix's requirement: TextKit 1, with the line-ending container.
    func testTextViewIsTextKit1WithAddressContainer() {
        let view = textView("maya.f@email.com", size: .accessibility3)
        XCTAssertNil(view.textLayoutManager, "TextKit 2 has no per-line hook to end a line after the @")
        XCTAssertTrue(view.textContainer is AddressLineBreakContainer)
    }

    /// Round 11's address, at a fixed width: "maya.f@" / "email.com" at AX3 and AX5.
    func testEmailBreaksAfterTheAtAtFixedWidth() {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let got = lines(textView("maya.f@email.com", size: size))
            XCTAssertEqual(got.first, "maya.f@", "\(size): first line should end right after the @: \(got)")
            XCTAssertEqual(got, ["maya.f@", "email.com"], "\(size)")
            assertNoLoneCharacter(got, "\(size)")
            XCTAssertEqual(got.joined(), "maya.f@email.com", "\(size): nothing added to the value")
        }
    }

    func testSecondAddressBreaksAfterTheAt() {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let got = lines(textView("dana@example.com", size: size))
            XCTAssertEqual(got.first, "dana@", "\(size): \(got)")
            assertNoLoneCharacter(got, "\(size)")
            XCTAssertEqual(got.joined(), "dana@example.com", "\(size)")
        }
    }

    /// A domain wider than the field breaks between characters inside it, with no lone letter.
    func testLongPieceFallsBackToCharactersWithoutALoneLetter() {
        let email = "maya.fernandez-whitaker@longcompanyname.com"
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let got = lines(textView(email, size: size))
            XCTAssertGreaterThan(got.count, 2, "\(size): \(got)")
            assertNoLoneCharacter(got, "\(size)")
            XCTAssertEqual(got.joined(), email, "\(size)")
            XCTAssertTrue(got.contains { $0.hasSuffix("@") }, "\(size): a line should end after the @: \(got)")
        }
    }

    /// The field as the login form draws it: AppTextField in a phone-sized window.
    func testLoginFormEmailFieldBreaksAfterTheAt() {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            let field = AppTextField(placeholder: LoginView.emailPlaceholder, text: .constant("maya.f@email.com"),
                                     singleLine: true, input: .email)
                .padding(.horizontal, Theme.spaceXL)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            let host = UIHostingController(rootView: AnyView(field.environment(\.dynamicTypeSize, size)))
            let window = UIWindow(frame: CGRect(origin: .zero, size: XLLayoutProbe.phone))
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
            let views = all(host.view).compactMap { $0 as? UITextView }
            XCTAssertEqual(views.count, 1, "\(size)")
            if let view = views.first {
                let got = lines(view)
                XCTAssertEqual(got, ["maya.f@", "email.com"], "\(size)")
                assertNoLoneCharacter(got, "\(size)")
            }
            window.isHidden = true
            window.rootViewController = nil
        }
    }

    /// Typing the "@" moves the first line's end to it: every line is laid out again.
    func testTypingRelaysEarlierLines() {
        let box = Box("maya.f")
        let binding = Binding(get: { box.value }, set: { box.value = $0 })
        let field = HyphenFreeTextView(text: binding, font: appFieldUIFont(at: .accessibility5), textColor: .label,
                                       tint: .systemPink, input: .email, maxLines: 6)
        let coordinator = HyphenFreeTextView.Coordinator(text: binding)
        let view = HyphenFreeTextView.makeTextView()
        view.delegate = coordinator
        field.configure(view, isEnabled: true, coordinator: coordinator)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 2_000)
        view.textContainer.size = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        XCTAssertEqual(lines(view), ["maya.f"])
        view.textStorage.append(NSAttributedString(string: "@email.com",
                                                   attributes: HyphenFreeTextView.attributes(
                                                       font: appFieldUIFont(at: .accessibility5), color: .label)))
        coordinator.textViewDidChange(view)
        XCTAssertEqual(box.value, "maya.f@email.com")
        XCTAssertEqual(lines(view), ["maya.f@", "email.com"])
    }
}
