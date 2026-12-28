import XCTest
import LoreCore
import SwiftUI
import LoreCore
@testable import LoreApp

/// Screenshot audit of #335: log in, password reset and Settings.
@MainActor
final class Audit335AuthTests: XCTestCase {

    private var session: TestSession!

    override func setUp() async throws {
        session = .begin()
        SupabaseAPI.shared.discardPasswordRecovery()
    }

    override func tearDown() async throws {
        SignUpStub.stop()
        SupabaseAPI.shared.discardPasswordRecovery()
        session.end()
    }

    private func link(_ query: String) throws -> URL {
        try XCTUnwrap(URL(string: PasswordResetLink.webLink + "?" + query))
    }

    private func expiredLink() -> AuthModel {
        let auth = AuthModel()
        auth.showPasswordRecoveryForScreenshot(linkProblem: AuthModel.resetLinkExpired)
        return auth
    }

    // MARK: 51, the expired reset link

    /// The sheet said "Ask for a new one." and only had Cancel.
    func testAnExpiredLinkOffersANewOneInTheSameSheet() throws {
        let auth = expiredLink()
        try ScreenElements.read(SetNewPasswordView(auth: auth)) { elements in
            XCTAssertNotNil(ScreenElements.button(SetNewPasswordView.newLinkTitle, in: elements),
                            "labels: \(ScreenElements.labels(elements))")
        }

        auth.askForNewResetLink()

        XCTAssertTrue(auth.passwordRecoveryPending, "the sheet stays up")
        try ScreenElements.read(SetNewPasswordView(auth: auth)) { elements in
            XCTAssertNotNil(ScreenElements.button("Send reset link", in: elements),
                            "labels: \(ScreenElements.labels(elements))")
        }
    }

    /// A link that only got no answer keeps Try again: it can still work.
    func testALinkThatCanBeTriedAgainIsNotReplaced() {
        let auth = AuthModel()
        auth.showPasswordRecoveryForScreenshot(linkProblem: AuthModel.resetLinkOffline, retryCode: "code")
        auth.askForNewResetLink()
        XCTAssertFalse(auth.askingForNewResetLink)
    }

    func testCancelAndAnotherBadLinkEndAsking() async throws {
        let badLink = try link("error=x")
        let auth = expiredLink()
        auth.askForNewResetLink()
        XCTAssertTrue(auth.askingForNewResetLink)
        await auth.handlePasswordResetLink(badLink)
        XCTAssertFalse(auth.askingForNewResetLink, "the new reason shows")
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkFailed)

        auth.askForNewResetLink()
        auth.cancelPasswordRecovery()
        XCTAssertFalse(auth.askingForNewResetLink)
        XCTAssertFalse(auth.passwordRecoveryPending)
    }

    /// From "Send a new link" to the password fields, with the email kept for the next time.
    func testTheNewLinkOpensThePasswordFields() async throws {
        let ok = #"{"access_token":"recovery-access","refresh_token":"recovery-refresh","user":{"id":"44444444-4444-4444-8444-444444444444"}}"#
        SignUpStub.start { seen in
            seen.path == "/auth/v1/token" ? (200, ok) : (200, "{}")
        }
        let auth = expiredLink()
        auth.askForNewResetLink()
        let message = await auth.sendPasswordResetEmail(email: "maya@example.com")
        XCTAssertNil(message)
        XCTAssertEqual(auth.lastResetEmail, "maya@example.com")

        let newLink = try link("code=new-code")
        await auth.handlePasswordResetLink(newLink)

        XCTAssertFalse(auth.askingForNewResetLink)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertTrue(auth.passwordRecoveryPending)
    }

    // MARK: 18, the message at the largest sizes

    /// "Lore is for people 18 and up." was below the screen at accessibility XL.
    func testASignUpMessageIsOnScreenAtXL() throws {
        let message = "Lore is for people 18 and up."
        let height = XLLayoutProbe.phone.height
        let form = LoginView(auth: AuthModel(), ageGateDialog: nil, error: message)
        try ScreenElements.read(form, size: .accessibility3, height: height) { elements in
            let line = try XCTUnwrap(elements.first { $0.accessibilityLabel == message },
                                     "labels: \(ScreenElements.labels(elements))")
            XCTAssertGreaterThanOrEqual(line.accessibilityFrame.minY, 0)
            XCTAssertLessThanOrEqual(line.accessibilityFrame.maxY, height)
        }
    }

    func testTheFormStartsHigherOnlyAtAccessibilitySizes() {
        XCTAssertEqual(LoginView.topSpace(at: .large), 67)
        XCTAssertLessThan(LoginView.topSpace(at: .accessibility3), 67)
    }

    // MARK: 52 and 53, Settings

    func testTheAccountRowIsLeftOutWithNoOneToName() {
        XCTAssertFalse(SettingsInfo.hasAccountLine(email: nil, username: ""))
        XCTAssertFalse(SettingsInfo.hasAccountLine(email: " ", username: " "))
        XCTAssertTrue(SettingsInfo.hasAccountLine(email: nil, username: "mayaf"))
        XCTAssertTrue(SettingsInfo.hasAccountLine(email: "maya@example.com", username: ""))
    }

    /// With the switch off it still said "Turn this off and your nights won't count toward it."
    func testTheTrendsTextFollowsTheSwitch() {
        XCTAssertTrue(WhoCanSeeCopy.explore(isPrivateAccount: false, counts: true).contains("Turn this off"))
        let off = WhoCanSeeCopy.explore(isPrivateAccount: false, counts: false)
        XCTAssertFalse(off.contains("Turn this off"))
        XCTAssertTrue(off.contains("never name anyone"))
        XCTAssertLessThanOrEqual(off.count, 200)
    }

    // MARK: 78, placeholders

    func testPlaceholdersUseTheReadableGrey() {
        XCTAssertEqual(WrappingPlaceholder(text: "you@email.com", isShown: true).color, Theme.textSecondary)
    }
}
