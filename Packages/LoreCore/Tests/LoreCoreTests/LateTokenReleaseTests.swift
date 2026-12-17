import XCTest
@testable import LoreCore

/// #298 B1, the server side: a launch `release_device_token` the phone stopped waiting for may
/// still run on the server and delete the row a sign-in just registered. The app tests
/// (`LaunchPushDeleteAndCancelTests`) cover the race end to end; these cover the rules.
final class LateTokenReleaseTests: XCTestCase {

    // MARK: What a reply says

    func testA2xxReplyMeansTheReleaseIsOver() {
        XCTAssertEqual(TokenReleaseOutcome(replyStatus: 200), .released)
        XCTAssertEqual(TokenReleaseOutcome(replyStatus: 204), .released)
        XCTAssertFalse(TokenReleaseOutcome(replyStatus: 204).mayLandLater)
    }

    /// PGRST202 (function not applied), a bad key or a bad body: the server ran nothing.
    func testA4xxReplyMeansNothingWasOrWillBeDeleted() {
        for status in [400, 401, 403, 404, 409, 422, 429] {
            XCTAssertEqual(TokenReleaseOutcome(replyStatus: status), .refused, "\(status)")
            XCTAssertFalse(TokenReleaseOutcome(replyStatus: status).mayLandLater, "\(status)")
        }
    }

    /// No reply (offline, timed out, cancelled while out) settles nothing.
    func testNoReplyMayStillLand() {
        XCTAssertEqual(TokenReleaseOutcome(replyStatus: nil), .unknown)
        XCTAssertTrue(TokenReleaseOutcome(replyStatus: nil).mayLandLater)
    }

    /// A gateway's 502/503/504 or a 408 can come while the database is still working on it.
    func testATimeoutOrGatewayReplyMayStillLand() {
        for status in [408, 500, 502, 503, 504] {
            XCTAssertEqual(TokenReleaseOutcome(replyStatus: status), .unknown, "\(status)")
            XCTAssertTrue(TokenReleaseOutcome(replyStatus: status).mayLandLater, "\(status)")
        }
    }

    func testOddStatusesAreTreatedAsInDoubt() {
        XCTAssertEqual(TokenReleaseOutcome(replyStatus: 100), .unknown)
        XCTAssertEqual(TokenReleaseOutcome(replyStatus: 302), .unknown)
    }

    func testAReleaseNeverSentCantLand() {
        XCTAssertFalse(TokenReleaseOutcome.notSent.mayLandLater)
    }

    // MARK: When a register must be sent again

    func testTheDeadlineIsTheSettleAfterThePhoneStoppedWaiting() {
        XCTAssertEqual(LateTokenRelease.deadline(stoppedWaitingAt: 100, current: nil), 100 + LateTokenRelease.settle)
        XCTAssertEqual(LateTokenRelease.deadline(stoppedWaitingAt: 100, settle: 5, current: nil), 105)
    }

    /// Sign-in gives up on a release (deadline A), and the cancelled request then ends a little
    /// later (deadline B): the later one counts. An older, earlier deadline never shortens it.
    func testTheLaterDeadlineIsKept() {
        let first = LateTokenRelease.deadline(stoppedWaitingAt: 100, settle: 30, current: nil)
        XCTAssertEqual(LateTokenRelease.deadline(stoppedWaitingAt: 101, settle: 30, current: first), 131)
        XCTAssertEqual(LateTokenRelease.deadline(stoppedWaitingAt: 90, settle: 30, current: first), 130)
    }

    func testARegisterBeforeTheDeadlineIsSentAgain() {
        XCTAssertTrue(LateTokenRelease.needsSecondRegister(registerStartedAt: 100, deadline: 130))
        XCTAssertTrue(LateTokenRelease.needsSecondRegister(registerStartedAt: 129.999, deadline: 130))
    }

    /// Any late release has landed by then, so the register stands. This is also what stops the
    /// second register from asking for a third.
    func testARegisterAtOrAfterTheDeadlineStands() {
        XCTAssertFalse(LateTokenRelease.needsSecondRegister(registerStartedAt: 130, deadline: 130))
        XCTAssertFalse(LateTokenRelease.needsSecondRegister(registerStartedAt: 500, deadline: 130))
    }

    func testNoReleaseInDoubtMeansNoSecondRegister() {
        XCTAssertFalse(LateTokenRelease.needsSecondRegister(registerStartedAt: 100, deadline: nil))
    }

    func testTheSettleIsLongerThanTheReleaseTakesToReachTheServer() {
        // A request that left the phone reaches the database in seconds; the settle must be well
        // past that, and short enough that the second register comes while the app is likely open.
        XCTAssertGreaterThanOrEqual(LateTokenRelease.settle, 20)
        XCTAssertLessThanOrEqual(LateTokenRelease.settle, 60)
    }
}
