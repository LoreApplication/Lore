import XCTest
import LoreCore
@testable import LoreApp

/// This phone's push-token row as a stub server holds it, so a test can run a release the phone
/// gave up on after a register, as a real server can (#298 B1). Changed under its own lock: the
/// stub's handler and a timer touch it off the main actor.
private final class ServerRow: @unchecked Sendable {
    private let lock = NSLock()
    private var present = false
    private var registers = 0

    var isPresent: Bool { lock.withLock { present } }
    /// Stores the row. Returns how many registers the server has run, this one included.
    func register() -> Int { lock.withLock { present = true; registers += 1; return registers } }
    /// A release lands: the row is gone.
    func release() { lock.withLock { present = false } }
}

/// #298 review, Ben's final calls:
/// - #298-10: a push-token delete a log out couldn't finish is finished at the next app launch with
///   nobody signed in, by the token alone (`release_device_token`), not only at the next sign-in.
/// - #298-16: a request a sign-out cancelled shows no fallback error, and a cancelled account delete
///   never reads as deleted.
/// Ben's second review of #298:
/// - B1: a launch release still out when someone signs in is waited for, and cancelled if slow,
///   before sign-in goes on, so it can't land after sign-in registers this phone's token.
/// - B1, server side: a cancel on the phone can't recall a release the server already has. A
///   register sent while a release is in doubt is sent again once that release can no longer land.
/// - B2, B3: signed-out screens (log in, sign up, reset email, new password) never take a cancelled
///   request for success or show nothing: they show their own "Couldn't …" sentence.
/// - O2: the launch release goes out with the anon key as its bearer and the token as `p_token`.
/// - N1: a cancel during the final delete of an account is never `stopped` (nothing deleted) or
///   `deleted`: it may have gone through, so it shows the "can't tell yet" sentence.
@MainActor
final class LaunchPushDeleteAndCancelTests: XCTestCase {
    /// An in-memory Keychain (#173), signed out to start; `raw` sets the session one part at a time.
    private var testSession: TestSession!
    private var raw: RawSession!
    private var savedReleaseGrace: TimeInterval = 0
    private var savedSettle: TimeInterval = 0
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let token = String(repeating: "ab", count: 32)

    override func setUp() async throws {
        testSession = .begin(also: ["push.deviceToken", "push.pendingDelete", SupabaseAPI.signOutUnfinishedKey])
        raw = RawSession()
        savedReleaseGrace = PushManager.launchReleaseGrace
        savedSettle = PushManager.lateReleaseSettle
        // Short, so a release in doubt here never outlives the test.
        PushManager.lateReleaseSettle = 1
        PushManager.shared.resetForTesting()
        SupabaseAPI.shared.discardPasswordRecovery()
    }

    override func tearDown() async throws {
        // Before the stub goes: a second register left waiting must never reach a real network.
        PushManager.shared.resetForTesting()
        SlowStubNetwork.stop()
        PushManager.launchReleaseGrace = savedReleaseGrace
        PushManager.lateReleaseSettle = savedSettle
        SupabaseAPI.shared.discardPasswordRecovery()
        raw = nil
        testSession.end()
    }

    private func waitUntil(_ condition: () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: #298-10: finish the push-token delete at launch

    func testLaunchWithNobodySignedInDeletesTheRowByTokenAndClearsTheRecord() async throws {
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { _ in .init(status: 204) }

        await PushManager.shared.finishPendingTokenDeleteAtLaunch()

        let sent = SlowStubNetwork.requests
        XCTAssertEqual(sent.map(\.method), ["POST"])
        XCTAssertEqual(sent.map(\.path), ["/rest/v1/rpc/release_device_token"])
        XCTAssertNil(PendingPushTokenDelete.load())
        // O2: nobody is signed in, so the bearer is the anon key (the same key as `apikey`), and
        // the body is the token alone.
        let release = try XCTUnwrap(sent.first)
        let apikey = try XCTUnwrap(release.apikey)
        XCTAssertFalse(apikey.isEmpty)
        XCTAssertEqual(release.auth, "Bearer \(apikey)")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(release.body.utf8)) as? [String: String])
        XCTAssertEqual(body, ["p_token": token])
    }

    func testLaunchKeepsTheRecordWhenTheServerCantTakeIt() async {
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { _ in .init(status: 404, body: #"{"code":"PGRST202","message":"not found"}"#) }

        await PushManager.shared.finishPendingTokenDeleteAtLaunch()

        XCTAssertEqual(PendingPushTokenDelete.load(), PendingPushTokenDelete(token: token, userId: uid),
                       "still there for the next launch or sign-in")
    }

    /// With someone signed in, the sign-in path decides (same account deletes, another drops the
    /// record). Deleting by token here could remove a row that account has just taken over.
    func testLaunchDoesNothingWhileSomeoneIsSignedIn() async {
        raw.access = "access"
        raw.uid = uid
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { _ in .init(status: 204) }

        await PushManager.shared.finishPendingTokenDeleteAtLaunch()

        XCTAssertTrue(SlowStubNetwork.requests.isEmpty)
        XCTAssertNotNil(PendingPushTokenDelete.load())
    }

    func testLaunchWithNoRecordSendsNothing() async {
        SlowStubNetwork.start { _ in .init(status: 204) }
        await PushManager.shared.finishPendingTokenDeleteAtLaunch()
        XCTAssertTrue(SlowStubNetwork.requests.isEmpty)
    }

    // MARK: B1: a launch release that lands late

    private static let release = "POST /rest/v1/rpc/release_device_token"
    private static let signInDelete = "DELETE /rest/v1/device_tokens"

    /// The same account signs in while the launch release is still out. Returns the launch task
    /// and when sign-in started.
    private func signInDuringTheLaunchRelease(releaseDelay: TimeInterval) async -> (Task<Void, Never>, Date) {
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/rpc/release_device_token"
                ? .init(status: 204, delay: releaseDelay) : .init(status: 204)
        }
        let launch = Task { await PushManager.shared.finishPendingTokenDeleteAtLaunch() }
        await waitUntil { SlowStubNetwork.events.contains("start \(Self.release)") }
        raw.access = "old-access"
        raw.refresh = "refresh-1"
        raw.uid = uid
        let signedInAt = Date()
        PushManager.shared.sessionDidStart()
        return (launch, signedInAt)
    }

    /// Regression (B1): sign-in went on at once, so a slow launch release could land after sign-in
    /// registered this phone's token and delete that row. Now sign-in waits up to the grace, then
    /// cancels the release: its reply never lands, and only then does sign-in go on.
    func testSignInCancelsASlowLaunchReleaseBeforeGoingOn() async {
        PushManager.launchReleaseGrace = 0.3
        let (launch, started) = await signInDuringTheLaunchRelease(releaseDelay: 10)

        await waitUntil { SlowStubNetwork.events.contains("start \(Self.signInDelete)") }
        let wentOnAfter = Date().timeIntervalSince(started)
        await launch.value
        await waitUntil { SlowStubNetwork.events.contains("cancel \(Self.release)") }

        XCTAssertGreaterThanOrEqual(wentOnAfter, 0.3, "sign-in waited for the release first")
        XCTAssertLessThan(wentOnAfter, 5, "and didn't wait for its 10 s reply")
        XCTAssertFalse(SlowStubNetwork.events.contains("finish \(Self.release)"), "the release never lands")
        // The cancelled release kept the record; the same account's sign-in deleted the row with
        // its own session and cleared it.
        await waitUntil { PendingPushTokenDelete.load() == nil }
    }

    /// B1: a release that answers within the grace is waited for: it lands before sign-in goes on.
    func testSignInWaitsForALaunchReleaseThatAnswersInTime() async {
        PushManager.launchReleaseGrace = 3
        let (launch, _) = await signInDuringTheLaunchRelease(releaseDelay: 0.3)

        await waitUntil { SlowStubNetwork.events.contains("start \(Self.signInDelete)") }
        await launch.value

        let events = SlowStubNetwork.events
        let landed = events.firstIndex(of: "finish \(Self.release)")
        let wentOn = events.firstIndex(of: "start \(Self.signInDelete)")
        XCTAssertNotNil(landed)
        XCTAssertLessThan(landed ?? .max, wentOn ?? .min, "the release landed before sign-in went on")
        XCTAssertFalse(events.contains("cancel \(Self.release)"))
    }

    // MARK: B1, the server side: a release the phone stopped waiting for can still run

    private static let register = "POST /rest/v1/rpc/register_device_token"
    /// What iOS hands over for this phone: the same token as the pending record (`token`).
    private var deviceTokenData: Data { Data(repeating: 0xab, count: 32) }

    private func registers() -> [SlowStubNetwork.Seen] {
        SlowStubNetwork.requests.filter { $0.path == "/rest/v1/rpc/register_device_token" }
    }

    /// The same account signs in now (its session is stored and sign-in tells PushManager).
    private func signInNow() {
        raw.access = "old-access"
        raw.refresh = "refresh-1"
        raw.uid = uid
        PushManager.shared.sessionDidStart()
    }

    /// Signs in after a launch release that `releaseReply` answers, and lets the first register go
    /// through. Every other request gets a 200.
    private func signInAfterALaunchRelease(answered releaseReply: SlowStubNetwork.Reply) async {
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { rq in
            (rq.url?.path ?? "") == "/rest/v1/rpc/release_device_token" ? releaseReply : .init(status: 200)
        }
        await PushManager.shared.finishPendingTokenDeleteAtLaunch()
        // The release is over on the phone, so sign-in has nothing to wait for and the upload can
        // go at once. (Sign-in's own delete of a record still there runs beside it.)
        signInNow()
        PushManager.shared.didRegister(deviceToken: deviceTokenData)
        await waitUntil { SlowStubNetwork.events.contains("finish \(Self.register)") }
    }

    /// Regression (B1, server side): sign-in cancelled the slow launch release, but cancelling on the
    /// phone can't recall a request the server already has. Here the server runs it just after
    /// sign-in's register and deletes the row that register stored. Before the fix nothing put the
    /// row back: no pushes until the next launch. Now the register is sent again once the release
    /// can no longer land, and the row is there.
    func testARegisterRacedByACancelledReleaseIsSentAgainAndTheRowIsBack() async {
        PushManager.launchReleaseGrace = 0.2
        PushManager.lateReleaseSettle = 1.5
        let row = ServerRow()
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case "/rest/v1/rpc/release_device_token":
                // The phone never hears back.
                return .init(status: 204, delay: 10)
            case "/rest/v1/rpc/register_device_token":
                if row.register() == 1 {
                    // The release the phone gave up on runs on the server right after it.
                    DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { row.release() }
                }
                return .init(status: 200)
            default:
                return .init(status: 204)
            }
        }
        let launch = Task { await PushManager.shared.finishPendingTokenDeleteAtLaunch() }
        await waitUntil { SlowStubNetwork.events.contains("start \(Self.release)") }
        signInNow()
        await launch.value
        await waitUntil { SlowStubNetwork.events.contains("start \(Self.signInDelete)") }
        let gaveUpAt = Date()
        // Sign-in gave up on it; its reply never reaches the phone.
        await waitUntil { SlowStubNetwork.events.contains("cancel \(Self.release)") }

        // iOS hands over the token; the first register goes out and lands.
        PushManager.shared.didRegister(deviceToken: deviceTokenData)
        await waitUntil { SlowStubNetwork.events.contains("finish \(Self.register)") }
        await waitUntil { !row.isPresent }
        XCTAssertEqual(registers().count, 1, "not sent again at once: the release may still land")

        await waitUntil { registers().count == 2 }
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(gaveUpAt), 0.75,
                                    "the second register waited until the release could no longer land")
        await waitUntil { row.isPresent }
        XCTAssertEqual(registers().map(\.auth), ["Bearer old-access", "Bearer old-access"])
        XCTAssertEqual(registers().last?.body.contains(token), true)

        // And only once more: the second started after the deadline, so it stands.
        await PushManager.shared.settleForTesting()
        XCTAssertEqual(registers().count, 2)
        XCTAssertTrue(row.isPresent, "the phone's row is on the server")
    }

    /// A release that ended with no reply that settles it (here a gateway's 504) before anyone
    /// signed in may still land after that sign-in's register too.
    func testAReleaseLeftInDoubtBeforeSignInStillGetsASecondRegister() async {
        PushManager.lateReleaseSettle = 1.5
        await signInAfterALaunchRelease(answered: .init(status: 504, body: #"{"message":"upstream timeout"}"#))

        XCTAssertEqual(registers().count, 1)
        await waitUntil { registers().count == 2 }
    }

    /// The server answered the release: it is over, so one register is enough.
    func testAReleaseTheServerAnsweredNeedsNoSecondRegister() async {
        PushManager.lateReleaseSettle = 0.3
        await signInAfterALaunchRelease(answered: .init(status: 204))

        await PushManager.shared.settleForTesting()
        XCTAssertEqual(registers().count, 1)
    }

    /// The function isn't on the server yet (PGRST202): nothing ran, nothing can land.
    func testAReleaseTheServerRefusedNeedsNoSecondRegister() async {
        PushManager.lateReleaseSettle = 0.3
        await signInAfterALaunchRelease(answered: .init(status: 404, body: #"{"code":"PGRST202","message":"not found"}"#))

        await PushManager.shared.settleForTesting()
        XCTAssertEqual(registers().count, 1)
    }

    /// A second register waiting for a release in doubt is for the session it followed. Log out
    /// cancels it, so it never re-adds a row log out just deleted (BB-38).
    func testLogOutCancelsASecondRegisterThatIsWaiting() async {
        PushManager.lateReleaseSettle = 1.5
        await signInAfterALaunchRelease(answered: .init(status: 504))
        XCTAssertEqual(registers().count, 1)

        await waitUntil { PushManager.shared.secondRegisterForTesting != nil }
        let waiting = PushManager.shared.secondRegisterForTesting
        await PushManager.shared.sessionWillEnd()
        await waiting?.value   // ends at once: log out cancelled it
        await PushManager.shared.settleForTesting()

        XCTAssertEqual(registers().count, 1, "the session it was for has ended")
    }

    // MARK: B2, B3: signed-out screens never take a cancelled request for success

    /// Starts `action`, cancels it once one of `requests` ("METHOD /path") is out, and returns
    /// what it returned.
    private func cancelOnceSent<T: Sendable>(_ requests: Set<String>,
                                             _ action: @escaping @MainActor () async -> T) async -> T {
        let work = Task { await action() }
        await waitUntil {
            SlowStubNetwork.events.contains { $0.hasPrefix("start ") && requests.contains(String($0.dropFirst(6))) }
        }
        work.cancel()
        return await work.value
    }

    /// Regression (B2): a cancelled reset-email request returned nil, which the screen shows as
    /// "we sent it a link".
    func testACancelledResetEmailIsNotReportedAsSent() async {
        SlowStubNetwork.start { _ in .init(status: 200, body: "{}", delay: 10) }
        let model = AuthModel()

        let message = await cancelOnceSent(["POST /auth/v1/recover"]) {
            await model.sendPasswordResetEmail(email: "dante@example.com")
        }

        XCTAssertEqual(message, "Couldn't send the reset email. Try again.")
    }

    /// B2: a cancelled log in shows the screen's sentence, not nothing, and nobody is signed in.
    func testACancelledLogInShowsASentence() async {
        SlowStubNetwork.start { _ in .init(status: 200, body: "{}", delay: 10) }
        let model = AuthModel()

        let message = await cancelOnceSent(["POST /auth/v1/token"]) {
            await model.signIn(email: "dante@example.com", password: "hunter22")
        }

        XCTAssertEqual(message, "Couldn't log in. Try again.")
        XCTAssertFalse(model.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
    }

    /// B2: the same for sign up, whichever of its steps was out.
    func testACancelledSignUpShowsASentence() async {
        SlowStubNetwork.start { _ in .init(status: 200, body: "true", delay: 10) }
        let model = AuthModel()
        // Open sign-up: no code (a cold sign-up), so the first step is the username check.
        let steps: Set<String> = ["POST /rest/v1/rpc/username_is_available", "POST /auth/v1/signup"]

        let message = await cancelOnceSent(steps) {
            await model.signUp(email: "dante@example.com", password: "hunter22", username: "dante",
                               phone: nil, inviteCode: "")
        }

        XCTAssertNotNil(message, "never nothing")
        XCTAssertFalse(model.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
    }

    /// Regression (B3): a cancelled new-password save returned nil. The sheet stayed up with no
    /// sentence and the button back to "Save and log in": a silent dead end. Now it says so.
    func testACancelledNewPasswordSaveShowsASentence() async {
        let resetUid = "44444444-4444-4444-8444-444444444444"
        let exchanged = #"{"access_token":"recovery-access","refresh_token":"recovery-refresh","user":{"id":"\#(resetUid)"}}"#
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            // The link's code is swapped for the reset session at once (#173: PKCE, no tokens in
            // the link)...
            case "/auth/v1/token": return .init(status: 200, body: exchanged)
            // ...and setting the password is held back.
            case "/auth/v1/user": return .init(status: 200, body: #"{"id":"\#(resetUid)"}"#, delay: 10)
            default: return .init(status: 500)
            }
        }
        // A reset was asked for on this phone, so its link's code can be used here.
        _ = SupabaseAPI.shared.resetVerifiers.begin()
        let model = AuthModel()
        await model.handlePasswordResetLink(URL(string: PasswordResetLink.webLink + "?code=reset-code")!)
        XCTAssertTrue(model.passwordRecoveryPending)
        XCTAssertNil(model.passwordRecoveryError)

        let message = await cancelOnceSent(["PUT /auth/v1/user"]) {
            await model.setNewPassword("new-password")
        }

        XCTAssertEqual(message, "Couldn't set your new password. Try again.")
        XCTAssertTrue(model.passwordRecoveryPending, "the sheet is still up, now with the sentence")
        XCTAssertFalse(model.isLoggedIn)
    }

    // MARK: #298-16: a request a sign-out cancelled

    func testCancellationIsToldFromARealFailure() {
        XCTAssertTrue(isStoppedBySignOut(CancellationError()))
        XCTAssertTrue(isStoppedBySignOut(URLError(.cancelled)))
        XCTAssertFalse(isStoppedBySignOut(URLError(.notConnectedToInternet)))
        XCTAssertFalse(isStoppedBySignOut(URLError(.timedOut)))
        XCTAssertFalse(isStoppedBySignOut(DeleteAccountError.offline(filesRemoved: false)))
    }

    /// Regression: a cancelled delete was reported as "No connection. Nothing was deleted." (a
    /// fallback error). It is now `.stopped`: nothing to show, and never `.deleted`.
    func testACancelledAccountDeleteIsStoppedNotDeletedAndShowsNoError() async {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        raw.access = fresh
        raw.refresh = "refresh-1"
        raw.uid = uid
        UserDefaults.standard.set("tester", forKey: "sb.username")
        let renewed = #"{"access_token":"\#(fresh)","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
        SlowStubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") { return .init(status: 200, body: renewed) }
            return .init(status: 200, body: "[]", delay: 10)
        }
        let model = AuthModel()

        let delete = Task { await model.deleteAccount() }
        await waitUntil { SlowStubNetwork.requests.contains { $0.path == "/rest/v1/rpc/delete_my_account" } }
        delete.cancel()
        let result = await delete.value

        XCTAssertEqual(result, .stopped)
        XCTAssertNotEqual(result, .deleted)
        if case .failed = result { XCTFail("a cancelled delete is not a failure to show") }
        XCTAssertTrue(model.isLoggedIn, "nothing on the phone changed")
        XCTAssertNotNil(raw.refresh)
    }

    /// N1: a cancel during the final `delete_my_account` call can't tell whether the delete went
    /// through. It is never `stopped` (which says nothing was deleted) or `deleted`: it shows the
    /// "can't tell yet" sentence, and nothing on the phone changes.
    func testACancelDuringTheFinalDeleteIsUnconfirmedNotStopped() async {
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        raw.access = fresh
        raw.refresh = "refresh-1"
        raw.uid = uid
        UserDefaults.standard.set("tester", forKey: "sb.username")
        let renewed = #"{"access_token":"\#(fresh)","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
        final class Count: @unchecked Sendable { var deleteCalls = 0 }
        let count = Count()
        // Called under SlowStubNetwork's lock, one request at a time.
        SlowStubNetwork.start { rq in
            switch rq.url?.path ?? "" {
            case let p where p.hasPrefix("/auth/v1/token"): return .init(status: 200, body: renewed)
            case "/rest/v1/rpc/list_my_account_files": return .init(status: 200, body: "[]")
            case "/rest/v1/rpc/delete_my_account":
                // The dry run answers; the final call is held back until the test cancels it.
                count.deleteCalls += 1
                return count.deleteCalls == 1 ? .init(status: 200, body: "") : .init(status: 200, body: "", delay: 10)
            // "Is the account still there?" can't be answered either.
            default: return .init(status: 500)
            }
        }
        let model = AuthModel()

        let delete = Task { await model.deleteAccount() }
        await waitUntil {
            SlowStubNetwork.requests.filter { $0.path == "/rest/v1/rpc/delete_my_account" }.count == 2
        }
        delete.cancel()
        let result = await delete.value

        XCTAssertEqual(result, .failed(DeleteAccountError.unconfirmed.errorDescription ?? ""))
        XCTAssertNotEqual(result, .stopped)
        XCTAssertNotEqual(result, .deleted)
        XCTAssertTrue(model.isLoggedIn, "nothing on the phone changed")
        XCTAssertNotNil(raw.refresh)
    }

    /// Settings and the delete page close while the signed-in app is still under them. The login screen
    /// used to replace the app with both still up.
    func testADeletedAccountsSheetsCloseBeforeTheLoginScreen() async throws {
        // The delete wipes every preference: put this test host's back.
        let bundle = try XCTUnwrap(Bundle.main.bundleIdentifier)
        let before = UserDefaults.standard.persistentDomain(forName: bundle) ?? [:]
        defer { UserDefaults.standard.setPersistentDomain(before, forName: bundle) }
        let fresh = SessionRenewalTests.jwt(exp: Date().addingTimeInterval(3600))
        raw.access = fresh
        raw.refresh = "refresh-1"
        raw.uid = uid
        let renewed = #"{"access_token":"\#(fresh)","refresh_token":"refresh-2","user":{"id":"\#(uid)"}}"#
        SlowStubNetwork.start { rq in
            if (rq.url?.path ?? "").hasPrefix("/auth/v1/token") { return .init(status: 200, body: renewed) }
            return .init(status: 200, body: "[]")
        }
        let model = AuthModel()
        // Its nights on the Home Screen.
        let realWidget = HomeWidget.store
        HomeWidget.store = try HomeWidgetAppTests.temporaryStore()
        defer { HomeWidget.store = realWidget }
        HomeWidget.store.update { $0 = .example }
        var loggedInAsTheyClose: Bool?
        var sessionAsTheyClose: String?
        var finishesNextLaunch = false

        let result = await model.deleteAccount(closeSheets: {
            loggedInAsTheyClose = model.isLoggedIn
            sessionAsTheyClose = SupabaseAPI.shared.accessToken
            finishesNextLaunch = UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey)
        })

        XCTAssertEqual(result, .deleted)
        XCTAssertEqual(loggedInAsTheyClose, true, "the app under the sheets is still there")
        XCTAssertNil(sessionAsTheyClose, "but the session is already off the phone")
        XCTAssertTrue(finishesNextLaunch, "closed at that moment, the next launch clears the rest")
        XCTAssertFalse(model.isLoggedIn)
        XCTAssertNil(HomeWidget.store.read(), "a deleted account's nights leave the Home Screen")
        XCTAssertFalse(UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey))
    }

    func testStoppedDeleteHasItsOwnSentenceNotTheOfflineOne() {
        XCTAssertNotEqual(DeleteAccountError.stopped.errorDescription,
                          DeleteAccountError.offline(filesRemoved: false).errorDescription)
    }
}
