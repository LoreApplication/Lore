import XCTest
@testable import LoreApp

/// The log in and sign up forms say what's missing themselves. An empty form used to go to the
/// server, which answered with its own words ("Anonymous sign-ins are disabled").
final class AccountFormTests: XCTestCase {

    private func signUp(_ email: String = "maya@example.com", code: String = "LORE42", username: String = "maya",
                        password: String = "long-enough") -> String? {
        AccountForm.signUpProblem(email: email, inviteCode: code, username: username, password: password)
    }

    func testAFilledInFormIsSent() {
        XCTAssertNil(signUp())
        XCTAssertNil(signUp(password: "123456"), "six characters is enough")
        XCTAssertNil(AccountForm.logInProblem(email: " maya@example.com ", password: "x"),
                     "an old short password can still log in")
    }

    func testEachMissingFieldIsNamedFromTheTopDown() {
        XCTAssertEqual(signUp("", code: "", username: "", password: ""), "Enter your email.")
        XCTAssertEqual(signUp("  ", code: ""), "Enter your email.")
        XCTAssertEqual(signUp(code: " ", username: ""), "Enter your invite code. A friend on Lore can send you theirs.")
        XCTAssertEqual(signUp(username: " ", password: ""), "Choose a username.")
        XCTAssertEqual(signUp(password: ""), "Choose a password.")
        XCTAssertEqual(signUp(password: "12345"), "Use at least 6 characters for your password.")
        XCTAssertEqual(AccountForm.logInProblem(email: "", password: ""), "Enter your email.")
        XCTAssertEqual(AccountForm.logInProblem(email: "maya@example.com", password: ""), "Enter your password.")
    }

    func testAnEmailWithNoAtSignIsCaughtHere() {
        let expected = "That email address doesn't look right. Check it and try again."
        XCTAssertEqual(signUp("maya.example.com"), expected)
        XCTAssertEqual(AccountForm.logInProblem(email: "maya", password: "x"), expected)
    }

    /// A log in for an account that doesn't exist, then "Sign up": the email comes along, the
    /// mistyped password doesn't, so it can't become the new account's password unchosen.
    func testSwitchingToSignUpKeepsTheEmailButNotThePassword() {
        let failedLogIn: AccountForm.Fields = (.signIn, "maya@example.com", "mistyped-pw")
        let signUp = AccountForm.switching(to: .signUp, from: failedLogIn)
        XCTAssertEqual(signUp.mode, .signUp)
        XCTAssertEqual(signUp.email, "maya@example.com")
        XCTAssertEqual(signUp.password, "")
        XCTAssertEqual(AccountForm.signUpProblem(email: signUp.email, inviteCode: "LORE42", username: "maya",
                                                 password: signUp.password),
                       "Choose a password.", "sign up asks for a password of its own")
    }

    /// Back to log in from sign up: a password chosen for the new account doesn't come along.
    func testSwitchingBackToLogInDropsTheSignUpPassword() {
        let logIn = AccountForm.switching(to: .signIn, from: (.signUp, "maya@example.com", "new-account-pw"))
        XCTAssertEqual(logIn.mode, .signIn)
        XCTAssertEqual(logIn.email, "maya@example.com")
        XCTAssertEqual(logIn.password, "")
    }

    /// An invite link or sign-up notice that arrives while sign up is already showing changes nothing.
    func testShowingTheFormAlreadyOnScreenKeepsWhatWasTyped() {
        let typing: AccountForm.Fields = (.signUp, "maya@example.com", "half-typed")
        let after = AccountForm.switching(to: .signUp, from: typing)
        XCTAssertEqual(after.mode, .signUp)
        XCTAssertEqual(after.password, "half-typed")
    }

    /// Someone who came in through a link already has a code, so they aren't told to ask for one.
    func testTheInviteCaptionFollowsWhereTheCodeCameFrom() {
        let ask = "Lore is invite-only. Ask a friend for their code."
        XCTAssertEqual(AccountForm.inviteCaption(code: "", fromLink: ""), ask)
        XCTAssertEqual(AccountForm.inviteCaption(code: "LORE42", fromLink: ""), ask)
        XCTAssertEqual(AccountForm.inviteCaption(code: "LORE42", fromLink: "LORE42"), "Filled in from your invite link.")
        XCTAssertEqual(AccountForm.inviteCaption(code: "OTHER1", fromLink: "LORE42"), ask, "typed over")
    }
}
