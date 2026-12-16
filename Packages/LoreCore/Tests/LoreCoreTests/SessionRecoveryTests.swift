import XCTest
@testable import LoreCore

/// Sign-in fixes from the #278 review: a lost refresh reply is retried inside Auth's reuse window,
/// a session the server refused or revoked (`refresh_token_already_used`) is not used again, and
/// the early renewal path checks for cancellation and sign-out.
///
/// These test the decision rules behind each fix. `SessionRefreshRecovery` and `EarlyRenewal` are
/// new in #298, so none of these can fail on main (#298-20): the fail-before-fix regression
/// tests are the app tests in `LoreAppTests/SignInFixesTests.swift` (and the changed ones in
/// `PushLogOutTests`); the PR body maps each fix to them.
final class SessionRecoveryTests: XCTestCase {
    private let uid = "11111111-1111-4111-8111-111111111111"

    private func step(_ failure: SessionRefreshFailure, storedRefresh: String? = "r1",
                      storedUser: String? = "11111111-1111-4111-8111-111111111111",
                      retries: Int = 0, sinceFirstTry: TimeInterval = 0.2) -> SessionRefreshStep {
        SessionRefreshRecovery.step(after: failure, sentRefresh: "r1", sentUser: uid,
                                    storedRefresh: storedRefresh, storedUser: storedUser,
                                    retries: retries, sinceFirstTry: sinceFirstTry)
    }

    // MARK: A revoked session

    /// Rule for the fix (#298 review, the revoked-session gap): `refresh_token_already_used` kept the
    /// session while its access token hadn't expired, up to about 5 minutes on a session Auth has
    /// revoked. It now signs out at once.
    func testAlreadyUsedSignsOutAtOnce() {
        XCTAssertEqual(step(.alreadyUsed), .signOut)
    }

    /// Rule for the fix (#298 review, finding 5): every request in the gap made another refresh that
    /// was bound to fail. The first already-used reply now ends the session, whatever the retry
    /// state, so there is no second one.
    func testAlreadyUsedEndsTheSessionOnTheFirstReply() {
        for retries in 0...SessionRefreshRecovery.maxLostReplyRetries {
            for since: TimeInterval in [0, 1.2, 5, 60] {
                XCTAssertEqual(step(.alreadyUsed, retries: retries, sinceFirstTry: since), .signOut,
                               "retries \(retries), \(since) s")
            }
        }
    }

    /// Rule for the fix (#298 review, finding 6): the decision read the access token's expiry against
    /// the phone's clock, so a clock running behind kept a revoked session "signed in" while every
    /// request failed. The step no longer takes a clock or an expiry at all, and a clock set back
    /// while a refresh was out (a negative elapsed time) can't buy extra retries or a longer wait.
    func testAPhoneClockThatIsWrongChangesNothing() {
        XCTAssertEqual(step(.alreadyUsed, sinceFirstTry: -3600), .signOut, "clock set back an hour")
        XCTAssertEqual(step(.refused, sinceFirstTry: -3600), .signOut)
        XCTAssertEqual(step(.replyLost, retries: 2, sinceFirstTry: -3600), .keepSession,
                       "still two retries at most")
        XCTAssertEqual(SessionRefreshRecovery.retryTimeout(sinceFirstTry: -3600),
                       SessionRefreshRecovery.reuseWindow,
                       "a negative elapsed time doesn't stretch the retry's timeout")
    }

    /// Rule for the fix: a refresh whose token changed while it was out (a newer session already
    /// stored) was dropped instead of used.
    func testNewerStoredSessionIsUsedWhateverTheFailure() {
        for failure: SessionRefreshFailure in [.alreadyUsed, .refused, .replyLost, .temporary] {
            XCTAssertEqual(step(failure, storedRefresh: "r2"), .useStoredSession, "\(failure)")
        }
        XCTAssertEqual(step(.alreadyUsed, storedRefresh: "r2", storedUser: uid.uppercased()),
                       .useStoredSession, "user ids compare without case")
    }

    func testOtherRefusalsStillSignOutAndTroubleStillKeeps() {
        XCTAssertEqual(step(.refused), .signOut)
        XCTAssertEqual(step(.temporary), .keepSession)
        XCTAssertEqual(step(.temporary, retries: 2, sinceFirstTry: 60), .keepSession,
                       "being offline never signs out")
    }

    func testLoggedOutOrSwitchedAccountDropsTheResult() {
        for failure: SessionRefreshFailure in [.alreadyUsed, .refused, .replyLost, .temporary] {
            XCTAssertEqual(step(failure, storedRefresh: nil, storedUser: nil), .sessionGone, "logged out")
            XCTAssertEqual(step(failure, storedRefresh: "", storedUser: uid), .sessionGone, "empty token")
            XCTAssertEqual(step(failure, storedRefresh: "r9", storedUser: "99999999-9999-4999-8999-999999999999"),
                           .sessionGone, "another account")
        }
    }

    // MARK: Account deletion after its refresh

    /// Rule for the fix (#298 review, finding 7): account deletion went ahead after its refresh was
    /// refused, on a session Auth had revoked (with up to an hour left on its access token).
    func testAccountDeletionStopsWhenItsRefreshWasRefused() {
        XCTAssertFalse(SessionRefreshRecovery.mayGoAhead(refreshRefused: true, startedUser: uid,
                                                         storedRefresh: "r1", storedUser: uid),
                       "even if the session were still stored")
        XCTAssertFalse(SessionRefreshRecovery.mayGoAhead(refreshRefused: true, startedUser: uid,
                                                         storedRefresh: nil, storedUser: nil))
    }

    func testAccountDeletionStopsWhenTheSessionIsGoneOrSwitched() {
        XCTAssertFalse(SessionRefreshRecovery.mayGoAhead(refreshRefused: false, startedUser: uid,
                                                         storedRefresh: nil, storedUser: nil), "logged out")
        XCTAssertFalse(SessionRefreshRecovery.mayGoAhead(refreshRefused: false, startedUser: uid,
                                                         storedRefresh: "", storedUser: uid), "empty token")
        XCTAssertFalse(SessionRefreshRecovery.mayGoAhead(refreshRefused: false, startedUser: uid,
                                                         storedRefresh: "r9",
                                                         storedUser: "99999999-9999-4999-8999-999999999999"),
                       "another account")
    }

    func testAccountDeletionGoesAheadOnARenewedOrKeptSession() {
        XCTAssertTrue(SessionRefreshRecovery.mayGoAhead(refreshRefused: false, startedUser: uid,
                                                        storedRefresh: "r2", storedUser: uid), "renewed")
        XCTAssertTrue(SessionRefreshRecovery.mayGoAhead(refreshRefused: false, startedUser: uid.uppercased(),
                                                        storedRefresh: "r1", storedUser: uid),
                      "kept (offline): the delete's own requests say whether it works")
    }

    // MARK: Lost refresh reply

    /// Rule for the fix: a lost reply wasn't retried, so the next try came after the reuse window and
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

    /// Rule for the fix (#298 review, finding 12): a retry kept the default 60 s timeout, so one that
    /// hung held every request waiting on the refresh for a minute. It now gets what is left of
    /// the reuse window.
    ///
    /// Rule for the fix (#298 re-review, N2): the pause was subtracted a second time, though the elapsed
    /// time is read after the pause, so a retry gave up about a second before the window closed.
    func testARetryOnlyWaitsForWhatIsLeftOfTheReuseWindow() {
        // Read when the retry goes out: 0.2 s first try + the 1 s pause.
        XCTAssertEqual(SessionRefreshRecovery.retryTimeout(sinceFirstTry: 1.2), 8.8, accuracy: 0.001)
        XCTAssertEqual(SessionRefreshRecovery.retryTimeout(sinceFirstTry: 5), 5, accuracy: 0.001,
                       "the window's end, not a second before it")
        XCTAssertEqual(SessionRefreshRecovery.retryTimeout(sinceFirstTry: 9.5),
                       SessionRefreshRecovery.minRetryTimeout, "never less than the floor")
    }

    /// Rule for the fix (#298 re-review, N3): the first try kept URLSession's 60 s timeout, longer than
    /// the ~30 s background hold, so a slow reply could still be lost to a suspension.
    func testTheFirstTryFinishesInsideTheBackgroundHold() {
        XCTAssertLessThan(SessionRefreshRecovery.firstTryTimeout, 30)
        XCTAssertGreaterThan(SessionRefreshRecovery.firstTryTimeout, SessionRefreshRecovery.reuseWindow,
                             "a slow but working network still gets its answer")
    }

    // MARK: Early renewal

    /// Rule for the fix: the early renewal sent the request even when it was cancelled while waiting.
    func testCancelledRequestIsNotSentAfterAnEarlyRenewal() {
        XCTAssertEqual(EarlyRenewal.step(isCancelled: true, sentUser: uid, storedToken: "a2", storedUser: uid), .stop)
    }

    /// Rule for the fix: a sign-out while the request waited sent it anyway, with the old token. A
    /// refused renewal now takes the session off the phone, so this also stops a request that
    /// would otherwise go out with the revoked token.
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
                       "a renewal that failed for a passing reason still sends, with the token it has")
    }
}
