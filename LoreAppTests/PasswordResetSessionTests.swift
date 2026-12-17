import XCTest
import LoreCore
@testable import LoreApp

/// A password-reset link opened while signed in. Cancel, or a link that doesn't work, must
/// leave the person signed in exactly as before: never with `isLoggedIn` true and no stored
/// session, which is the state that used to put the sample feed in front of a real user.
@MainActor
final class PasswordResetSessionTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username",
                        "push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"]
    private var saved: [String: Any] = [:]
    private var realVisits: VisitMonitoring!
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let resetUid = "44444444-4444-4444-8444-444444444444"
    private let link = URL(string: "lore://reset-password#access_token=recovery-access&expires_in=3600&refresh_token=recovery-refresh&type=recovery")!

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        UserDefaults.standard.set("old-access", forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
        UserDefaults.standard.set("tester", forKey: "sb.username")
        UserDefaults.standard.removeObject(forKey: "push.deviceToken")
        RankedCopies.removeAll()
        LocationManager.shared.clearPending()
        SupabaseAPI.shared.discardPasswordRecovery()
        // A sign-in starts visit detection: keep Core Location out of these tests.
        realVisits = LocationManager.shared.visits
        LocationManager.shared.visits = FakeVisitMonitor()
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        SupabaseAPI.shared.discardPasswordRecovery()
        LocationManager.shared.visits = realVisits
        LocationManager.shared.clearPending()
        LogDraftStore.shared.clear()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func assertOriginalSessionIntact(_ auth: AuthModel, file: StaticString = #filePath, line: UInt = #line) {
        let api = SupabaseAPI.shared
        XCTAssertEqual(api.accessToken, "old-access", file: file, line: line)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "refresh-1", file: file, line: line)
        XCTAssertEqual(api.userId, uid, file: file, line: line)
        XCTAssertEqual(api.storedUsername, "tester", file: file, line: line)
        XCTAssertTrue(api.isLoggedIn, file: file, line: line)
        XCTAssertTrue(auth.isLoggedIn, file: file, line: line)
        XCTAssertEqual(auth.isLoggedIn, api.isLoggedIn, "never half signed in", file: file, line: line)
    }

    private func requests(_ prefix: String) -> [StubNetwork.Seen] {
        StubNetwork.requests.filter { $0.path.hasPrefix(prefix) }
    }

    /// What this phone keeps for the signed-in account: a "Rank it too" copy, a detected visit
    /// waiting for the morning debrief, and a half-logged night.
    private func seedThisPhonesAccountData() {
        var flow = FlowState()
        flow.title = "Signed-in account's half-logged night"
        XCTAssertTrue(LogDraftStore.shared.save(flow))
        RankedCopies.record(source: "source-1", copy: "copy-1")
        LocationManager.shared.savePending(PendingVisit(placeName: "Signed-in account's bar", area: nil,
                                                        arrivalISO: "2026-12-10", arrivedAt: Date()))
        XCTAssertFalse(RankedCopies.all.isEmpty)
        XCTAssertNotNil(LocationManager.shared.pendingVisit)
    }

    private func assertThisPhonesAccountDataCleared(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(RankedCopies.all.isEmpty, "the last account's Rank it too copies", file: file, line: line)
        XCTAssertNil(LocationManager.shared.pendingVisit, "the last account's pending visit", file: file, line: line)
        XCTAssertNil(UserDefaults.standard.data(forKey: "lore.pendingVisit"), file: file, line: line)
        XCTAssertFalse(LogDraftStore.shared.hasDraft, "the last account's half-logged night", file: file, line: line)
    }

    /// A stub server: the reset link's user is `resetUser`, and the username lookup after the
    /// new password answers `usersStatus`.
    private func stubReset(resetUser: String, usersStatus: Int = 200, username: String = "other") {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (200, #"{"id":"\#(resetUser)"}"#) }
            if path == "/rest/v1/users" {
                return usersStatus == 200 ? (200, #"[{"username":"\#(username)"}]"#)
                                          : (usersStatus, #"{"message":"upstream error"}"#)
            }
            return (201, "")
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// Regression: the failed link used to clear the stored session while `isLoggedIn` stayed true.
    func testFailedResetLinkKeepsTheSignedInSession() async {
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (401, #"{"message":"invalid JWT"}"#) }
            if path.hasPrefix("/auth/v1/token") { return (400, #"{"error":"invalid_grant"}"#) }
            return (201, "")
        }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)

        await auth.handlePasswordResetLink(link)

        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNotNil(auth.passwordRecoveryError)
        assertOriginalSessionIntact(auth)
        XCTAssertTrue(requests("/auth/v1/token").isEmpty,
                      "The signed-in session's refresh token must not be spent on a reset token.")
    }

    /// Regression: a working link used to overwrite the stored session, and Cancel then cleared it.
    func testCancelAfterAWorkingResetLinkKeepsTheSignedInSession() async {
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            (rq.url?.path ?? "") == "/auth/v1/user" ? (200, resetUser) : (201, "")
        }
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link)

        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertEqual(requests("/auth/v1/user").map(\.auth), ["Bearer recovery-access"])
        assertOriginalSessionIntact(auth)

        auth.cancelPasswordRecovery()

        XCTAssertFalse(auth.passwordRecoveryPending)
        assertOriginalSessionIntact(auth)
    }

    func testCancelWhenSignedOutStaysSignedOut() async {
        for k in keys { UserDefaults.standard.removeObject(forKey: k) }
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            (rq.url?.path ?? "") == "/auth/v1/user" ? (200, resetUser) : (201, "")
        }
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "The reset session is not a sign-in.")
        auth.cancelPasswordRecovery()

        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertNil(SupabaseAPI.shared.accessToken)
    }

    func testNewPasswordSignsInWithTheResetSession() async throws {
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (200, resetUser) }
            if path == "/rest/v1/users" { return (200, #"[{"username":"newname"}]"#) }
            return (201, "")
        }
        let api = SupabaseAPI.shared
        try await api.beginPasswordRecovery(accessToken: "recovery-access", refreshToken: "recovery-refresh")
        try await api.setNewPassword("new-password")

        XCTAssertEqual(requests("/auth/v1/user").map(\.auth),
                       ["Bearer recovery-access", "Bearer recovery-access"],
                       "The new password is set with the reset session, not the stored one.")
        XCTAssertEqual(api.accessToken, "recovery-access")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "sb.refresh"), "recovery-refresh")
        XCTAssertEqual(api.userId, resetUid)
        XCTAssertEqual(api.storedUsername, "newname")
    }

    func testNewPasswordWithoutAResetLinkLeavesTheSessionAlone() async {
        StubNetwork.start { _ in (200, "{}") }
        let auth = AuthModel()

        let message = await auth.setNewPassword("new-password")

        XCTAssertNotNil(message)
        XCTAssertTrue(StubNetwork.requests.filter { $0.path.hasPrefix("/auth/") }.isEmpty)
        assertOriginalSessionIntact(auth)
    }

    /// The password is set, but looking up the username after it fails, which clears the stored
    /// session. The app must then show the login screen, not stay half signed in.
    func testSignInFailingAfterTheNewPasswordSignsOutFully() async {
        let resetUser = #"{"id":"\#(resetUid)"}"#
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/user" { return (200, resetUser) }
            if path == "/rest/v1/users" { return (500, #"{"message":"upstream error"}"#) }
            return (201, "")
        }
        let auth = AuthModel()
        seedThisPhonesAccountData()
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertNotNil(message)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "")
        // BB-11: back on the login screen, nothing of the signed-in account is left behind.
        assertThisPhonesAccountDataCleared()
    }

    /// BB-11, the same failure when the link was for the signed-in account itself: the stored
    /// session is gone, so the device token is removed with the old one.
    func testSignInFailingAfterResettingTheSameAccountSignsOutFully() async {
        stubReset(resetUser: uid, usersStatus: 500)
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        let auth = AuthModel()
        seedThisPhonesAccountData()
        // A photo waiting to upload. The queue isn't tied to an account, so it must still go.
        let queuedNight = "55555555-5555-4555-8555-555555555555"
        defer { StopPhotoUploads.shared.discard(nightId: queuedNight) }
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "local-1", stopName: "Bar",
                                                      sortOrder: 0, stopId: "66666666-6666-4666-8666-666666666666",
                                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])],
                                      nightId: queuedNight)
        XCTAssertFalse(StopPhotoUploads.shared.pending(for: queuedNight).isEmpty)
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertNotNil(message)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(auth.isLoggedIn)
        // The password change worked and the link was for this same account, so its half-logged
        // night stays for the next sign-in. Everything else of the account is still cleared.
        XCTAssertTrue(StopPhotoUploads.shared.pending(for: queuedNight).isEmpty, "the upload queue still goes")
        XCTAssertTrue(RankedCopies.all.isEmpty)
        XCTAssertNil(LocationManager.shared.pendingVisit)
        XCTAssertNil(UserDefaults.standard.data(forKey: "lore.pendingVisit"))
        XCTAssertEqual(LogDraftStore.shared.savedDraft()?.title, "Signed-in account's half-logged night")
        XCTAssertNil(UserDefaults.standard.string(forKey: "push.deviceToken"))
        await waitUntil { !self.requests("/rest/v1/device_tokens").isEmpty }
        XCTAssertEqual(requests("/rest/v1/device_tokens").map(\.auth), ["Bearer old-access"],
                       "This phone's push token is removed for the account that was signed in.")
    }

    /// Regression: a failed username lookup after a same-account password change used to wipe the
    /// half-logged night. The kept draft is stored with its account id, so a different account
    /// signing in on this phone does not get it back.
    func testKeptDraftOnlyReopensForItsOwnAccount() async {
        stubReset(resetUser: uid, usersStatus: 500)
        let auth = AuthModel()
        seedThisPhonesAccountData()
        await auth.handlePasswordResetLink(link)

        _ = await auth.setNewPassword("new-password")

        XCTAssertTrue(LogDraftStore.shared.hasDraft)
        guard let draft = LogDraftStore.shared.savedDraft() else { return XCTFail("the draft was wiped") }
        XCTAssertEqual(draft.ownerId, uid)
        XCTAssertTrue(LogDraftRules.canRestore(draft, ownerId: uid))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: resetUid))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: nil))
    }

    /// BB-11: signed in as one account, a reset link for another account and a new password
    /// switched the session to it, but kept the first account's cached data, push token and
    /// on-screen nights (RootView wasn't rebuilt, since `isLoggedIn` never changed).
    func testResetIntoAnotherAccountCleansUpLikeLogOut() async {
        stubReset(resetUser: resetUid)
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        let auth = AuthModel()
        seedThisPhonesAccountData()
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(SupabaseAPI.shared.userId, resetUid)
        XCTAssertEqual(auth.currentUsername, "other")
        assertThisPhonesAccountDataCleared()
        XCTAssertEqual(auth.accountSwitches, 1, "RootView is rebuilt for the new account")
        // Push ended while the first account's session was still stored.
        XCTAssertNil(UserDefaults.standard.string(forKey: "push.deviceToken"))
        await waitUntil { !self.requests("/rest/v1/device_tokens").isEmpty }
        XCTAssertEqual(requests("/rest/v1/device_tokens").map(\.auth), ["Bearer old-access"])
    }

    /// A reset link for the account that is signed in only changes its password: nothing on
    /// this phone is cleared and the app isn't rebuilt.
    func testResetOfTheSignedInAccountKeepsItsData() async {
        stubReset(resetUser: uid, username: "tester")
        UserDefaults.standard.set("device-token", forKey: "push.deviceToken")
        let auth = AuthModel()
        seedThisPhonesAccountData()
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(SupabaseAPI.shared.userId, uid)
        XCTAssertEqual(RankedCopies.copy(of: "source-1"), "copy-1")
        XCTAssertEqual(LocationManager.shared.pendingVisit?.placeName, "Signed-in account's bar")
        XCTAssertEqual(LogDraftStore.shared.savedDraft()?.title, "Signed-in account's half-logged night")
        XCTAssertEqual(auth.accountSwitches, 0)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "push.deviceToken"), "device-token")
        XCTAssertTrue(requests("/rest/v1/device_tokens").isEmpty)
    }

    func testAccountSwitchRule() {
        XCTAssertTrue(AuthModel.isAccountSwitch(wasSignedIn: true, previousUserId: uid, newUserId: resetUid))
        XCTAssertFalse(AuthModel.isAccountSwitch(wasSignedIn: true, previousUserId: uid, newUserId: uid.uppercased()))
        XCTAssertFalse(AuthModel.isAccountSwitch(wasSignedIn: false, previousUserId: nil, newUserId: resetUid))
    }
}
