import XCTest
@testable import LoreApp

// Bug bash harness, part 0: nothing may leave the simulator.
//
// An early CI run crashed inside the fake backend with a fake session stored. When xcodebuild
// relaunched the test host, the app sent its launch requests to the live Supabase project with
// that fake token. Three things now stop that, and this file checks them:
//
// 1. Under tests the app's Supabase base is https://lore-test.invalid (TestHost in
//    SupabaseAPI.swift), which never resolves, whatever is stored.
// 2. The test host forgets any stored session at launch, and every bug bash test clears it in
//    setUp and tearDown.
// 3. `BBNetGuard` sits behind the fake for the whole of every bug bash test. A request the fake
//    doesn't take is failed here, on the simulator, and any request to a host other than the
//    fake's is recorded; the test that made it fails.

/// Catches every http(s) request the fake doesn't answer, fails it without sending it, and records
/// any request whose host isn't the fake's.
final class BBNetGuard: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var offHost: [String] = []
    nonisolated(unsafe) private static var seenHosts: [String] = []
    nonisolated(unsafe) private static var installed = false

    /// The only host a request from the test host may go to: the fake's.
    static let fakeHost = TestHost.supabaseHost

    static func isFakeHost(_ url: URL?) -> Bool { url?.host?.lowercased() == fakeHost }

    /// Register before `BBFake.start()`: URLProtocol consults the most recently registered class
    /// first, so the fake answers while it runs and this catches everything else.
    static func install() {
        lock.withLock {
            offHost = []
            seenHosts = []
            installed = true
        }
        URLProtocol.registerClass(BBNetGuard.self)
    }

    static func uninstall() {
        URLProtocol.unregisterClass(BBNetGuard.self)
        lock.withLock { installed = false }
    }

    /// Called by the fake and by this guard for every request they see.
    static func record(_ request: URLRequest) {
        let host = request.url?.host ?? "(no host)"
        lock.withLock {
            seenHosts.append(host)
            if !isFakeHost(request.url) {
                offHost.append("\(request.httpMethod ?? "GET") \(host)\(request.url?.path ?? "")")
            }
        }
    }

    /// The requests to another host so far, and forgets them.
    static func takeOffHost() -> [String] {
        lock.withLock {
            let out = offHost
            offHost = []
            return out
        }
    }

    static var hostsSeen: [String] { lock.withLock { seenHosts } }

    /// The stored session and keychain items. Safe from any thread.
    static func wipeStoredSession() {
        TestHost.wipeStoredSession()
        for k in ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked"] {
            UserDefaults.standard.removeObject(forKey: k)
        }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard lock.withLock({ installed }) else { return false }
        let scheme = request.url?.scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.record(request)
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }

    override func stopLoading() {}
}

/// The guarantees above, checked on their own so a broken one fails by name.
final class BugBashNetworkGuardTests: XCTestCase {

    override func setUp() {
        super.setUp()
        BBNetGuard.wipeStoredSession()
        BBNetGuard.install()
    }

    override func tearDown() {
        BBNetGuard.uninstall()
        BBNetGuard.wipeStoredSession()
        super.tearDown()
    }

    func testAppKnowsItIsTheTestHost() {
        XCTAssertTrue(TestHost.isActive, "the scheme flag or XCTest's own variables must mark the test host")
    }

    func testDetectionNeedsATestSignal() {
        XCTAssertFalse(TestHost.detect(environment: [:], xctestLoaded: false), "an ordinary launch is not a test host")
        XCTAssertFalse(TestHost.detect(environment: ["LORE_TEST_HOST": "0"], xctestLoaded: false))
        XCTAssertTrue(TestHost.detect(environment: ["LORE_TEST_HOST": "1"], xctestLoaded: false))
        XCTAssertTrue(TestHost.detect(environment: ["XCTestConfigurationFilePath": "/x.xctestconfiguration"], xctestLoaded: false))
        XCTAssertTrue(TestHost.detect(environment: ["XCTestBundlePath": "/x.xctest"], xctestLoaded: false))
        XCTAssertTrue(TestHost.detect(environment: [:], xctestLoaded: true))
    }

    func testSupabaseBaseNeverResolvesUnderTests() throws {
        let url = try XCTUnwrap(URL(string: SupabaseAPI.shared.baseURL))
        XCTAssertEqual(url.host, "lore-test.invalid")
        XCTAssertFalse(SupabaseAPI.shared.baseURL.contains("supabase.co"), "the test host must never point at the live project")
    }

    func testLaunchForgetsAStoredSession() {
        let d = UserDefaults.standard
        d.set("leftover-access", forKey: "sb.access")
        d.set("leftover-refresh", forKey: "sb.refresh")
        d.set("leftover-uid", forKey: "sb.uid")
        d.set("leftover", forKey: "sb.username")
        XCTAssertTrue(SupabaseAPI.shared.isLoggedIn)
        TestHost.prepareLaunch()
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        XCTAssertNil(d.string(forKey: "sb.refresh"))
    }

    /// The incident: a fake session left stored, no fake running, and the app doing what it does
    /// at launch (send an error report, load the profile and nights). Every request must
    /// stay on the simulator and none may name another host.
    func testLeftoverSessionWithNoFakeNeverReachesAnotherHost() async {
        let d = UserDefaults.standard
        d.set("bb-access-leftover", forKey: "sb.access")
        d.set("bb-refresh-leftover", forKey: "sb.refresh")
        d.set(UUID().uuidString.lowercased(), forKey: "sb.uid")
        d.set("casey", forKey: "sb.username")

        _ = await SupabaseAPI.shared.postErrorReport(["id": UUID().uuidString])
        _ = try? await SupabaseAPI.shared.fetchMyProfile()
        _ = try? await SupabaseAPI.shared.fetchMyLibrary()

        XCTAssertFalse(BBNetGuard.hostsSeen.isEmpty, "the guard must have seen the app's requests")
        XCTAssertEqual(Set(BBNetGuard.hostsSeen), [BBNetGuard.fakeHost])
        XCTAssertEqual(BBNetGuard.takeOffHost(), [], "a request left for a host other than the fake")
    }

    /// The guard itself: a request to the live project is caught, failed and recorded.
    func testGuardCatchesARequestToTheLiveProject() async {
        let live = URL(string: "https://uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/nights?select=id")!
        do {
            _ = try await URLSession.shared.data(from: live)
            XCTFail("the request must not get an answer")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, .notConnectedToInternet, "failed by the guard, not by the network")
        }
        XCTAssertEqual(BBNetGuard.takeOffHost(), ["GET uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/nights"])
    }
}
