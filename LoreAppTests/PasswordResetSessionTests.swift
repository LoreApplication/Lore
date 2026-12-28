import XCTest
import LoreCore
@testable import LoreApp

/// A password-reset link opened while signed in. Cancel, or a link that doesn't work, must
/// leave the person signed in exactly as before: never with `isLoggedIn` true and no stored
/// session, which is the state that used to put the sample feed in front of a real user.
@MainActor
final class PasswordResetSessionTests: XCTestCase {

    private var session: TestSession!
    private var realVisits: VisitMonitoring!
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let resetUid = "44444444-4444-4444-8444-444444444444"
    private let link = URL(string: PasswordResetLink.webLink + "?code=reset-code")!

    /// The Home Screen widget's file, in a folder of this test's.
    private var realWidget: WidgetSnapshotStore!

    override func setUp() async throws {
        realWidget = HomeWidget.store
        HomeWidget.store = try HomeWidgetAppTests.temporaryStore()
        session = .signedIn(uid, access: "old-access", refresh: "refresh-1",
                            also: ["push.deviceToken", "lore.rankedCopies", "lore.pendingVisit",
                                   NightDraftEditStore.key])
        // A reset was asked for on this phone.
        _ = SupabaseAPI.shared.resetVerifiers.begin()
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
        HomeWidget.clear()
        HomeWidget.store = realWidget
        session.end()
    }

    /// The server's reply to the code: a session for `user`.
    private func resetSession(_ user: String) -> String {
        #"{"access_token":"recovery-access","refresh_token":"recovery-refresh","user":{"id":"\#(user)"}}"#
    }

    private func assertOriginalSessionIntact(_ auth: AuthModel, file: StaticString = #filePath, line: UInt = #line) {
        let api = SupabaseAPI.shared
        XCTAssertEqual(api.accessToken, "old-access", file: file, line: line)
        XCTAssertEqual(session.refreshToken, "refresh-1", file: file, line: line)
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
        HomeWidget.store.update { $0 = .example }
        XCTAssertNotNil(HomeWidget.store.read())
        XCTAssertFalse(RankedCopies.all.isEmpty)
        XCTAssertNotNil(LocationManager.shared.pendingVisit)
    }

    private func assertThisPhonesAccountDataCleared(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(RankedCopies.all.isEmpty, "the last account's Rank it too copies", file: file, line: line)
        XCTAssertNil(LocationManager.shared.pendingVisit, "the last account's pending visit", file: file, line: line)
        XCTAssertNil(UserDefaults.standard.data(forKey: "lore.pendingVisit"), file: file, line: line)
        XCTAssertFalse(LogDraftStore.shared.hasDraft, "the last account's half-logged night", file: file, line: line)
        XCTAssertNil(HomeWidget.store.read(), "the last account's nights on the Home Screen", file: file, line: line)
    }

    /// A stub server: the reset link's user is `resetUser`, and the username lookup after the
    /// new password answers `usersStatus`.
    private func stubReset(resetUser: String, usersStatus: Int = 200, username: String = "other") {
        let exchanged = resetSession(resetUser)
        StubNetwork.start { rq in
            let path = rq.url?.path ?? ""
            if path == "/auth/v1/token" { return (200, exchanged) }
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
            (rq.url?.path ?? "") == "/auth/v1/token"
                ? (400, #"{"code":400,"error_code":"bad_code_verifier","msg":"nope"}"#) : (201, "")
        }
        let auth = AuthModel()
        XCTAssertTrue(auth.isLoggedIn)

        await auth.handlePasswordResetLink(link)

        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertEqual(auth.passwordRecoveryError, AuthModel.resetLinkExpired)
        assertOriginalSessionIntact(auth)
        XCTAssertEqual(requests("/auth/v1/token").count, 1,
                       "Only the code's exchange: the signed-in session's refresh token isn't spent on it.")
    }

    /// Regression: a working link used to overwrite the stored session, and Cancel then cleared it.
    func testCancelAfterAWorkingResetLinkKeepsTheSignedInSession() async {
        stubReset(resetUser: resetUid)
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link)

        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertEqual(requests("/auth/v1/token").count, 1)
        XCTAssertNotEqual(requests("/auth/v1/token").first?.auth, "Bearer old-access",
                          "The exchange doesn't go out as the signed-in account.")
        assertOriginalSessionIntact(auth)

        auth.cancelPasswordRecovery()

        XCTAssertFalse(auth.passwordRecoveryPending)
        assertOriginalSessionIntact(auth)
    }

    func testCancelWhenSignedOutStaysSignedOut() async {
        SupabaseAPI.shared.clearSession()
        stubReset(resetUser: resetUid)
        let auth = AuthModel()

        await auth.handlePasswordResetLink(link)
        XCTAssertTrue(auth.passwordRecoveryPending)
        XCTAssertNil(auth.passwordRecoveryError)
        XCTAssertTrue(session.keychain.isEmpty, "The reset session is held in memory only.")
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn, "The reset session is not a sign-in.")
        auth.cancelPasswordRecovery()

        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertNil(SupabaseAPI.shared.accessToken)
    }

    func testNewPasswordSignsInWithTheResetSession() async throws {
        stubReset(resetUser: resetUid, username: "newname")
        let api = SupabaseAPI.shared
        try await api.beginPasswordRecovery(code: "reset-code")
        try await api.setNewPassword("new-password")

        XCTAssertEqual(requests("/auth/v1/user").map(\.auth), ["Bearer recovery-access"],
                       "The new password is set with the reset session, not the stored one.")
        XCTAssertEqual(api.accessToken, "recovery-access")
        XCTAssertEqual(session.refreshToken, "recovery-refresh")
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
        stubReset(resetUser: resetUid, usersStatus: 500)
        let auth = AuthModel()
        seedThisPhonesAccountData()
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertEqual(message, passwordChangedMessage, "the password did change (launch audit #87)")
        // Saving again: still not the link's fault.
        let again = await auth.setNewPassword("new-password")
        XCTAssertEqual(again, passwordChangedMessage)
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
        // A photo waiting to upload leaves the queue, as at log out: it waits for its own account.
        let queuedNight = "55555555-5555-4555-8555-555555555555"
        defer {
            StopPhotoUploads.shared.discard(nightId: queuedNight)
            StopPhotoUploads.shared.forgetKept(ownerId: uid)
        }
        StopPhotoUploads.shared.stage([StopPhotoGroup(localStopId: "local-1", stopName: "Bar", sortOrder: 0,
                                                      stopId: "66666666-6666-4666-8666-666666666666",
                                                      jpegs: [Data([0xFF, 0xD8, 0xFF, 0xD9])])],
                                      nightId: queuedNight)
        XCTAssertFalse(StopPhotoUploads.shared.pending(for: queuedNight).isEmpty)
        await auth.handlePasswordResetLink(link)

        let message = await auth.setNewPassword("new-password")

        XCTAssertNotNil(message)
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertFalse(auth.isLoggedIn)
        // Everything goes except what this same account was logging (#233).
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

    /// Regression (#233): a failed username lookup after a same-account password change wiped the
    /// half-logged night. The one that's kept only ever opens for its own account.
    func testKeptDraftOnlyReopensForItsOwnAccount() async throws {
        stubReset(resetUser: uid, usersStatus: 500)
        let auth = AuthModel()
        seedThisPhonesAccountData()
        NightDraftEditStore().save(NightDraftEdits(ownerId: uid, date: "2026-12-12", title: "Friday"))
        await auth.handlePasswordResetLink(link)

        _ = await auth.setNewPassword("new-password")

        XCTAssertFalse(auth.isLoggedIn)
        let draft = try XCTUnwrap(LogDraftStore.shared.savedDraft(), "the draft was wiped")
        XCTAssertEqual(draft.ownerId, uid)
        XCTAssertTrue(LogDraftRules.canRestore(draft, ownerId: uid))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: resetUid))
        XCTAssertFalse(LogDraftRules.canRestore(draft, ownerId: nil))
        // What was changed on the morning draft, the same way.
        XCTAssertEqual(NightDraftEditStore(userId: { self.uid }).load("2026-12-12")?.title, "Friday")
        XCTAssertNil(NightDraftEditStore(userId: { self.resetUid }).load("2026-12-12"))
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
        XCTAssertEqual(HomeWidget.store.read(), .example)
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
