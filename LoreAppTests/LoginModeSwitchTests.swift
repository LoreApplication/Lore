import XCTest
@testable import LoreApp

/// Regression (Ben, on his phone): Log in with an email that has no account fails; tapping
/// "Don't have an account? Sign up" then opened the sign-up form with the email AND the typed
/// password already filled in. Switching keeps the email and clears the password.
final class LoginModeSwitchTests: XCTestCase {
    func testSwitchKeepsTheEmailAndClearsThePassword() {
        let next = LoginView.formAfterSwitch(email: "sam@example.com", password: "hunter22")
        XCTAssertEqual(next.email, "sam@example.com")
        XCTAssertEqual(next.password, "")
    }

    func testEmptyFormStaysEmpty() {
        let next = LoginView.formAfterSwitch(email: "", password: "")
        XCTAssertEqual(next.email, "")
        XCTAssertEqual(next.password, "")
    }
}
