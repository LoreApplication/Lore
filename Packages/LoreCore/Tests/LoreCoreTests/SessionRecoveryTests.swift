import XCTest
@testable import LoreCore

/// Sign-in fixes from the #278 review: a lost refresh reply doesn't sign anyone out, and the early
/// renewal path checks for cancellation and sign-out like the retry path does.
final class SessionRecoveryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let uid = "11111111-1111-4111-8111-111111111111"

    private func step(_ failure: SessionRefreshFailure, storedRefresh: String? = "r1",
                      storedUser: String? = "11111111-1111-4111-8111-111111111111",
                      accessExpiresIn: TimeInterval? = -60, retries: Int = 0,
                      sinceFirstTry: TimeInterval = 0.2) -> SessionRefreshStep {
        SessionRefreshRecovery.step(after: failure, sentRefresh: "r1", sentUser: uid,
                                    storedRefresh: storedRefresh, storedUser: storedUser,
                                    storedAccessExpiry: accessExpiresIn.map { now.addingTimeInterval($0) },
                                    retries: retries, sinceFirstTry: sinceFirstTry, now: now)
    }

    // MARK: Lost refresh reply

    /// Regression: `refresh_token_already_used` signed out even while the access token still worked.
    func testAlreadyUsedKeepsTheSessionWhileTheAccessTokenWorks() {
        XCTAssertEqual(step(.alreadyUsed, accessExpiresIn: 240), .keepSession)
    }

    func testAlreadyUsedSignsOutOnlyWhenNothingCanBeRecovered() {
        XCTAssertEqual(step(.alreadyUsed, accessExpiresIn: -60), .signOut, "access token expired")
        XCTAssertEqual(step(.alreadyUsed, accessExpiresIn: 0), .signOut, "expires right now")
        XCTAssertEqual(step(.alreadyUsed, accessExpiresIn: nil), .signOut, "unreadable access token")
    }

    /// Regression: a refresh whose token changed while it was out (a newer session already
    /// stored) was dropped instead of used.
    func testNewerStoredSessionIsUsedWhateverTheFailure() {
        for failure: SessionRefreshFailure in [.alreadyUsed, .refused, .replyLost, .temporary] {
            XCTAssertEqual(step(failure, storedRefresh: "r2"), .useStoredSession, "\(failure)")
        }
        XCTAssertEqual(step(.alreadyUsed, storedRefresh: "r2", storedUser: uid.uppercased()),
                       .useStoredSession, "user ids compare without case")
    }

    /// Regression: a lost reply wasn't retried, so the next try came after the reuse window and
    /// got `refresh_token_already_used`.
    func testLostReplyIsRetriedInsideTheReuseWindow() {
        XCTAssertEqual(step(.replyLost), .retryNow)
        XCTAssertEqual(step(.replyLost, retries: 1, sinceFirstTry: 1.5), .retryNow, "a second try")
        XCTAssertEqual(step(.replyLost, retries: 2, sinceFirstTry: 3), .keepSession, "at most two retries")
        XCTAssertEqual(SessionRefreshRecovery.maxLostReplyRetries, 2)
    }

    /// A timeout comes after ~60 s: a retry then can only be told "already used", and would hold
    /// every request waiting on the refresh for another minute.
    func testNoRetryOnceTheReuseWindowHasPassed() {
        XCTAssertEqual(step(.replyLost, sinceFirstTry: 60), .keepSession)
        XCTAssertEqual(step(.replyLost, sinceFirstTry: 9.5), .keepSession, "the retry would land after 10 s")
        XCTAssertEqual(step(.replyLost, sinceFirstTry: 8.5), .retryNow)
    }

    func testOtherRefusalsStillSignOutAndTroubleStillKeeps() {
        XCTAssertEqual(step(.refused), .signOut)
        XCTAssertEqual(step(.refused, accessExpiresIn: 240), .signOut, "a revoked token is final")
        XCTAssertEqual(step(.temporary), .keepSession)
    }

    func testLoggedOutOrSwitchedAccountDropsTheResult() {
        for failure: SessionRefreshFailure in [.alreadyUsed, .refused, .replyLost, .temporary] {
            XCTAssertEqual(step(failure, storedRefresh: nil, storedUser: nil), .sessionGone, "logged out")
            XCTAssertEqual(step(failure, storedRefresh: "", storedUser: uid), .sessionGone, "empty token")
            XCTAssertEqual(step(failure, storedRefresh: "r9", storedUser: "99999999-9999-4999-8999-999999999999"),
                           .sessionGone, "another account")
        }
    }

    // MARK: Early renewal

    /// Regression: the early renewal sent the request even when it was cancelled while waiting.
    func testCancelledRequestIsNotSentAfterAnEarlyRenewal() {
        XCTAssertEqual(EarlyRenewal.step(isCancelled: true, sentUser: uid, storedToken: "a2", storedUser: uid), .stop)
    }

    /// Regression: a sign-out while the request waited sent it anyway, with the old token.
    func testSignOutWhileWaitingStopsTheRequest() {
        XCTAssertEqual(EarlyRenewal.step(isCancelled: false, sentUser: uid, storedToken: nil, storedUser: nil), .stop)
        XCTAssertEqual(EarlyRenewal.step(isCancelled: false, sentUser: uid, storedToken: "", storedUser: uid), .stop)
        XCTAssertEqual(EarlyRenewal.step(isCancelled: false, sentUser: uid, storedToken: "other",
                                         storedUser: "99999999-9999-4999-8999-999999999999"), .stop,
                       "another account signed in")
    }

    func testRequestGoesWithTheNewestStoredToken() {
        XCTAssertEqual(EarlyRenewal.step(isCancelled: false, sentUser: uid, storedToken: "a2", storedUser: uid),
                       .send(bearer: "a2"))
        XCTAssertEqual(EarlyRenewal.step(isCancelled: false, sentUser: uid.uppercased(), storedToken: "a1",
                                         storedUser: uid), .send(bearer: "a1"),
                       "a failed renewal still sends, with the token it has")
    }
}
