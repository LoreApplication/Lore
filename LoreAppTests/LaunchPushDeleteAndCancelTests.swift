import XCTest
@testable import LoreApp

/// #298 review, Ben's final calls:
/// - #298-10: a push-token delete a log out couldn't finish is finished at the next app launch with
///   nobody signed in, by the token alone (`release_device_token`), not only at the next sign-in.
/// - #298-16: a request a sign-out cancelled shows no fallback error, and a cancelled account delete
///   never reads as deleted.
@MainActor
final class LaunchPushDeleteAndCancelTests: XCTestCase {
    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "push.deviceToken",
                        "push.pendingDelete", SupabaseAPI.signOutUnfinishedKey]
    private var saved: [String: Any] = [:]
    private let uid = "11111111-1111-4111-8111-111111111111"
    private let token = String(repeating: "ab", count: 32)

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        for k in keys { UserDefaults.standard.removeObject(forKey: k) }
    }

    override func tearDown() async throws {
        SlowStubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func waitUntil(_ condition: () -> Bool,
                           file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(condition(), "timed out", file: file, line: line)
    }

    // MARK: #298-10: finish the push-token delete at launch

    func testLaunchWithNobodySignedInDeletesTheRowByTokenAndClearsTheRecord() async {
        PendingPushTokenDelete(token: token, userId: uid).save()
        SlowStubNetwork.start { _ in .init(status: 204) }

        await PushManager.shared.finishPendingTokenDeleteAtLaunch()

        let sent = SlowStubNetwork.requests
        XCTAssertEqual(sent.map(\.method), ["POST"])
        XCTAssertEqual(sent.map(\.path), ["/rest/v1/rpc/release_device_token"])
        XCTAssertNil(PendingPushTokenDelete.load())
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
        UserDefaults.standard.set("access", forKey: "sb.access")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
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
        UserDefaults.standard.set(fresh, forKey: "sb.access")
        UserDefaults.standard.set("refresh-1", forKey: "sb.refresh")
        UserDefaults.standard.set(uid, forKey: "sb.uid")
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
        XCTAssertNotNil(UserDefaults.standard.string(forKey: "sb.refresh"))
    }

    func testStoppedDeleteHasItsOwnSentenceNotTheOfflineOne() {
        XCTAssertNotEqual(DeleteAccountError.stopped.errorDescription,
                          DeleteAccountError.offline(filesRemoved: false).errorDescription)
    }
}
