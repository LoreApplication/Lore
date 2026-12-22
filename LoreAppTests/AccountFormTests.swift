import XCTest
@testable import LoreApp

/// The log in and sign up forms say what's missing themselves. An empty form used to go to the
/// server, which answered with its own words ("Anonymous sign-ins are disabled").
final class AccountFormTests: XCTestCase {

    private func signUp(_ email: String = "maya@example.com", username: String = "maya",
                        password: String = "long-enough") -> String? {
        AccountForm.signUpProblem(email: email, username: username, password: password)
    }

    func testAFilledInFormIsSent() {
        XCTAssertNil(signUp())
        XCTAssertNil(signUp(password: "123456"), "six characters is enough")
        XCTAssertNil(AccountForm.logInProblem(email: " maya@example.com ", password: "x"),
                     "an old short password can still log in")
    }

    func testEachMissingFieldIsNamedFromTheTopDown() {
        XCTAssertEqual(signUp("", username: "", password: ""), "Enter your email.")
        XCTAssertEqual(signUp("  "), "Enter your email.")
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
        XCTAssertEqual(AccountForm.signUpProblem(email: signUp.email, username: "maya",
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

    /// Open sign-up: someone who came on their own has no code, and the form never asks for one.
    func testSignUpNeedsNoInviteCode() {
        XCTAssertNil(signUp(), "email, username and password are the whole form")
        XCTAssertNil(AccountForm.signUpCode(fromLink: ""), "no link: a normal sign-up, no code sent")
        XCTAssertNil(AccountForm.signUpCode(fromLink: " \n"))
    }

    /// Someone who came through a friend's link still sends that link's code, so the friend is credited.
    func testALinksCodeIsStillSentForTheCredit() {
        XCTAssertEqual(AccountForm.signUpCode(fromLink: "AB12CD"), "AB12CD")
        XCTAssertEqual(AccountForm.signUpCode(fromLink: " AB12CD "), "AB12CD")
    }
}
