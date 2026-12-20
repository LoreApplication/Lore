import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression test for BB-43: on the login screen, iOS Password AutoFill didn't fill the saved
/// email and password after Face ID. No field on the form said what it held: the password
/// field had no content type, and the email field (a UITextField at standard text sizes, the
/// `HyphenFreeTextView` UITextView at accessibility sizes) wasn't marked as the user name. Now
/// the email is `.username` on both kinds of view, the password is `.password` when logging in
/// and `.newPassword` when signing up, and sign-up's Lore username is `.nickname`, so AutoFill
/// never saves the handle as the account's user name. Before the fix every check on the drawn
/// form fails (each content type is nil).
@MainActor
final class PasswordAutoFillTests: XCTestCase {

    /// One text input the form drew: a UITextField or an editable UITextView.
    private struct Input {
        let view: UIView
        let contentType: UITextContentType?
        let keyboard: UIKeyboardType
        let secure: Bool
    }

    /// Hosts `view` in a phone-sized window at `size` text, lets it settle, and returns every
    /// text input it drew, top to bottom.
    private func inputs<V: View>(_ view: V, size: DynamicTypeSize) -> [Input] {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 2_400)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let found: [Input] = all(host.view).compactMap { v in
            if let field = v as? UITextField {
                return Input(view: field, contentType: field.textContentType, keyboard: field.keyboardType,
                             secure: field.isSecureTextEntry)
            }
            if let text = v as? UITextView, text.isEditable {
                return Input(view: text, contentType: text.textContentType, keyboard: text.keyboardType,
                             secure: text.isSecureTextEntry)
            }
            return nil
        }
        return found.sorted { $0.view.convert($0.view.bounds, to: window).minY
                              < $1.view.convert($1.view.bounds, to: window).minY }
    }

    private func signInForm() -> LoginView { LoginView(auth: AuthModel()) }

    /// An invite code waiting opens the form on sign-up (`applyPendingInvite`).
    private func signUpForm() -> LoginView {
        let auth = AuthModel()
        auth.pendingInviteCode = "TESTCODE"
        return LoginView(auth: auth)
    }

    // MARK: The configured types

    func testLoginFieldInputs() {
        // The email keeps its keyboard and typing traits, and is the AutoFill user name.
        XCTAssertEqual(LoginView.emailInput.contentType, .username)
        XCTAssertEqual(LoginView.emailInput.keyboard, .emailAddress)
        XCTAssertEqual(LoginView.emailInput.capitals, UITextAutocapitalizationType.none)
        XCTAssertFalse(LoginView.emailInput.autocorrects)
        // The Lore username is never the AutoFill user name.
        XCTAssertEqual(LoginView.usernameInput.contentType, .nickname)
        XCTAssertNotEqual(LoginView.usernameInput.contentType, .username)
        XCTAssertEqual(LoginView.usernameInput.capitals, UITextAutocapitalizationType.none)
        XCTAssertFalse(LoginView.usernameInput.autocorrects)
        XCTAssertEqual(LoginView.passwordContentType(.signIn), .password)
        XCTAssertEqual(LoginView.passwordContentType(.signUp), .newPassword)
    }

    /// The shared inputs other screens use are unchanged: no content type.
    func testSharedInputsSetNoContentType() {
        XCTAssertNil(AppFieldInput.email.contentType)
        XCTAssertNil(AppFieldInput.username.contentType)
        XCTAssertNil(AppFieldInput.phone.contentType)
        XCTAssertNil(AppFieldInput.username.withDoneKey.contentType)
    }

    /// The UIKit text view drawn at accessibility sizes gets the content type too.
    func testHyphenFreeTextViewSetsContentType() {
        var value = "maya.f@email.com"
        let binding = Binding(get: { value }, set: { value = $0 })
        for (input, expected) in [(LoginView.emailInput, UITextContentType.username),
                                  (LoginView.usernameInput, .nickname)] {
            let field = HyphenFreeTextView(text: binding, font: appFieldUIFont(at: .accessibility3),
                                           textColor: .label, tint: .systemPink, input: input, maxLines: 6)
            let coordinator = HyphenFreeTextView.Coordinator(text: binding)
            let view = HyphenFreeTextView.makeTextView()
            field.configure(view, isEnabled: true, coordinator: coordinator)
            XCTAssertEqual(view.textContentType, expected)
            XCTAssertEqual(view.keyboardType, input.keyboard)
        }
        let field = HyphenFreeTextView(text: binding, font: appFieldUIFont(at: .accessibility3),
                                       textColor: .label, tint: .systemPink, input: .email, maxLines: 6)
        let view = HyphenFreeTextView.makeTextView()
        field.configure(view, isEnabled: true, coordinator: HyphenFreeTextView.Coordinator(text: binding))
        XCTAssertNil(view.textContentType, "a field with no content type stays untagged")
    }

    // MARK: The drawn form

    /// Log in: the email is the user name and the password is `.password`, at standard and
    /// accessibility sizes (UITextField and UITextView email fields).
    func testSignInFormIsTaggedForAutoFill() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let fields = inputs(signInForm(), size: size)
            XCTAssertEqual(fields.count, 2, "\(size): expected the email and password fields")
            let email = try XCTUnwrap(fields.first { !$0.secure }, "\(size): no email field")
            let password = try XCTUnwrap(fields.first { $0.secure }, "\(size): no password field")
            XCTAssertEqual(email.contentType, .username, "\(size): email isn't the AutoFill user name")
            XCTAssertEqual(email.keyboard, .emailAddress, "\(size)")
            XCTAssertEqual(password.contentType, .password, "\(size): password isn't tagged .password")
            // `inputs` lists the fields top to bottom.
            XCTAssertTrue(fields.first?.view === email.view, "\(size): the user name field comes first")
        }
        // The email is the same kind of view as before: a UITextField at standard sizes, the
        // wrapping UIKit text view at accessibility sizes (#149).
        XCTAssertTrue(inputs(signInForm(), size: .large).first { !$0.secure }?.view is UITextField)
        XCTAssertTrue(inputs(signInForm(), size: .accessibility3).first { !$0.secure }?.view is UITextView)
    }

    /// Sign up: only the email is the user name (so iOS saves email + new password), the Lore
    /// username is `.nickname`, and the password is `.newPassword`.
    func testSignUpFormSavesEmailNotUsername() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let fields = inputs(signUpForm(), size: size)
            // Email, username, phone, password. Open sign-up: no invite code box, even when a link
            // brought a code.
            XCTAssertEqual(fields.count, 4, "\(size): expected the sign-up form's four fields")
            let userNames = fields.filter { $0.contentType == .username }
            XCTAssertEqual(userNames.count, 1, "\(size): exactly one field is the AutoFill user name")
            XCTAssertEqual(userNames.first?.keyboard, .emailAddress, "\(size): the user name field is the email")
            XCTAssertTrue(userNames.first.map { $0.view === fields.first?.view } ?? false,
                          "\(size): the user name field is the email at the top")
            XCTAssertEqual(fields.filter { $0.contentType == .nickname }.count, 1,
                           "\(size): the Lore username is tagged .nickname")
            let password = try XCTUnwrap(fields.first { $0.secure }, "\(size): no password field")
            XCTAssertEqual(password.contentType, .newPassword, "\(size)")
        }
    }

    /// Open sign-up: someone who came on their own gets the same four fields, and no invite code
    /// wall (the form used to start with an Invite code box it wouldn't send without).
    func testColdSignUpFormHasNoInviteCodeBox() {
        let fields = inputs(LoginView(auth: AuthModel(), startsOn: .signUp), size: .large)
        XCTAssertEqual(fields.count, 4, "email, username, phone, password")
        XCTAssertEqual(fields.first?.contentType, .username, "the email is first, nothing above it")
    }

    /// The reset screen's two fields are new passwords, as before.
    func testSetNewPasswordFieldsAreNewPassword() {
        let fields = inputs(SetNewPasswordView(auth: AuthModel()), size: .large)
        XCTAssertEqual(fields.count, 2)
        for field in fields {
            XCTAssertTrue(field.secure)
            XCTAssertEqual(field.contentType, .newPassword)
        }
    }
}
