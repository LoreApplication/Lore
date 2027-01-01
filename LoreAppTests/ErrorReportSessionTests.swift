import XCTest
@testable import LoreApp

/// Error reports renew the session like any other request.
@MainActor
final class ErrorReportSessionTests: XCTestCase {
    private var session: TestSession!
    private let api = SupabaseAPI.shared
    private let uid = "77777777-7777-4777-8777-7777777777e3"
    private let token = "/auth/v1/token", reports = "/rest/v1/app_errors"
    private var realHold: ((String) async -> (() async -> Void))!

    override func setUp() async throws {
        session = .begin()
        await api.settleRefreshForTesting()
        realHold = SupabaseAPI.holdAppAwake
    }

    override func tearDown() async throws {
        SupabaseAPI.holdAppAwake = realHold
        StubNetwork.stop()
        await api.settleRefreshForTesting()
        session.end()
    }

    private func jwt(_ seconds: TimeInterval) -> String {
        SessionRenewalTests.jwt(exp: Date().addingTimeInterval(seconds))
    }

    /// Answers a refresh with `fresh` (nil: a 503) and a report with `report`, by its token.
    private func serve(fresh: String?, report: @escaping (String?) -> Int) {
        let account = uid, tokenPath = token
        let renewed = fresh.map {
            #"{"access_token":"\#($0)","refresh_token":"refresh-2","user":{"id":"\#(account)"}}"#
        }
        StubNetwork.start { rq in
            if rq.url?.path == tokenPath { return renewed.map { (200, $0) } ?? (503, "{}") }
            return (report(rq.value(forHTTPHeaderField: "Authorization")), "{}")
        }
    }

    func testAnExpiredTokenIsRenewedFirst() async {
        let fresh = jwt(3600)
        session.signIn(uid, access: jwt(-60), refresh: "refresh-1")
        serve(fresh: fresh) { $0 == "Bearer \(fresh)" ? 201 : 401 }
        let writes = api.nightWrites
        let outcome = await api.postErrorReport(["id": "a"])
        XCTAssertEqual(outcome, .stored)
        XCTAssertEqual(StubNetwork.requests.map(\.path), [token, reports])
        XCTAssertEqual(StubNetwork.requests.last?.auth, "Bearer \(fresh)")
        XCTAssertEqual(api.nightWrites, writes, "a report changes none of your nights")
    }

    func testATokenTheServerCallsExpiredIsRenewedAndTheReportSentAgain() async {
        let fresh = jwt(3600)
        session.signIn(uid, access: jwt(3000), refresh: "refresh-1")
        serve(fresh: fresh) { $0 == "Bearer \(fresh)" ? 201 : 401 }
        let outcome = await api.postErrorReport(["id": "a"])
        XCTAssertEqual(outcome, .stored)
        XCTAssertEqual(StubNetwork.requests.map(\.path), [reports, token, reports])
    }

    func testAReportAlreadyThereCountsAsStored() async {
        session.signIn(uid, access: jwt(3600))
        serve(fresh: nil) { _ in 409 }
        let outcome = await api.postErrorReport(["id": "a"])
        XCTAssertEqual(outcome, .stored)
        XCTAssertEqual(StubNetwork.requests.map(\.path), [reports])
    }

    private final class Seen: @unchecked Sendable { var reports: [Bool] = [] }

    /// The report waits, and neither it nor the refresh it started makes another report.
    func testAFailedRenewalKeepsTheReportAndReportsNothing() async {
        let seen = Seen()
        SupabaseAPI.holdAppAwake = { _ in
            seen.reports.append(SupabaseAPI.reportsFailures)
            return {}
        }
        session.signIn(uid, access: jwt(-60), refresh: "refresh-1")
        serve(fresh: nil) { _ in 401 }
        let outcome = await api.postErrorReport(["id": "a"])
        XCTAssertEqual(outcome, .retryLater)
        XCTAssertEqual(seen.reports, [false])
        XCTAssertTrue(SupabaseAPI.reportsFailures, "only for the report")
        XCTAssertTrue(api.isLoggedIn, "a 503 signs nobody out")
    }

    func testSignedOutItWaits() async {
        serve(fresh: nil) { _ in 201 }
        let outcome = await api.postErrorReport(["id": "a"])
        XCTAssertEqual(outcome, .retryLater)
        XCTAssertEqual(StubNetwork.requests.map(\.path), [])
    }
}
