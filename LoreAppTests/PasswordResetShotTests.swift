import XCTest
import SwiftUI
@testable import LoreApp

/// The password reset screens in the CI screenshot tour (`PasswordResetShot`): each name sets up
/// the state it says, with no network, and the sheets show what the shots are meant to show.
@MainActor
final class PasswordResetShotTests: XCTestCase {

    override func setUp() async throws {
        SupabaseAPI.shared.discardPasswordRecovery()
    }

    override func tearDown() async throws {
        SupabaseAPI.shared.discardPasswordRecovery()
    }

    func testTheShotNamesAreTheOnesTheTourRuns() {
        XCTAssertEqual(PasswordResetShot.allCases.map(\.rawValue),
                       ["forgot-password", "forgot-password-sent", "new-password",
                        "new-password-link-retry", "new-password-link-expired"])
        XCTAssertNil(PasswordResetShot(rawValue: "login-failed"))
    }

    func testTheResetPasswordShotsLeaveTheNewPasswordSheetDown() {
        for shot in [PasswordResetShot.forgot, .forgotSent] {
            let auth = AuthModel()
            shot.apply(to: auth)
            XCTAssertFalse(auth.passwordRecoveryPending, shot.rawValue)
            XCTAssertNil(auth.passwordRecoveryError, shot.rawValue)
        }
    }

    func testAWorkingLinkShowsThePasswordFields() {
        let auth = AuthModel()
        PasswordResetShot.newPassword.apply(to: auth)
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertNil(auth.resetCodeToRetry)
    }

    func testTheRetryShotOffersTryAgain() throws {
        let auth = AuthModel()
        PasswordResetShot.linkRetry.apply(to: auth)
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkOffline)
        XCTAssertNotNil(auth.resetCodeToRetry)

        try ScreenElements.read(SetNewPasswordView(auth: auth)) { elements in
            XCTAssertNotNil(ScreenElements.button("Try again", in: elements),
                            "labels: \(ScreenElements.labels(elements))")
            XCTAssertTrue(ScreenElements.labels(elements).contains(AuthModel.resetLinkOffline))
        }
    }

    func testTheExpiredShotHasNoTryAgain() throws {
        let auth = AuthModel()
        PasswordResetShot.linkExpired.apply(to: auth)
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkExpired)
        XCTAssertNil(auth.resetCodeToRetry)

        try ScreenElements.read(SetNewPasswordView(auth: auth)) { elements in
            XCTAssertNil(ScreenElements.button("Try again", in: elements))
            XCTAssertTrue(ScreenElements.labels(elements).contains(AuthModel.resetLinkExpired))
        }
    }

    func testTheForgotPasswordShotOpensResetPasswordWithTheEmail() {
        let view = LoginView(auth: AuthModel(), resetEmail: PasswordResetShot.email)
        XCTAssertTrue(view.showReset)
    }

    func testTheSentShotSaysTheLinkWentOut() throws {
        let sheet = ForgotPasswordView(auth: AuthModel(), sentTo: PasswordResetShot.email,
                                       isPresented: .constant(true))
        try ScreenElements.read(sheet) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertNotNil(ScreenElements.button("Send again", in: elements), "labels: \(labels)")
            XCTAssertNotNil(ScreenElements.button("Done", in: elements), "labels: \(labels)")
            XCTAssertTrue(labels.contains { $0.contains("we sent a reset link to that address") }, "labels: \(labels)")
        }
    }
}
