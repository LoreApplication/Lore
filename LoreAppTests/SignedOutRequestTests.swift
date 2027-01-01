import XCTest
import LoreCore
@testable import LoreApp

/// A request that needs the signed-in account never goes out without one.
@MainActor
final class SignedOutRequestTests: XCTestCase {
    private var session: TestSession!
    private let api = SupabaseAPI.shared

    override func setUp() async throws {
        session = .begin()
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    func testAPrivateReadOrWriteFailsHere() async {
        for (method, path) in [("GET", "/rest/v1/nights"), ("PATCH", "/rest/v1/nights"),
                               ("POST", "/storage/v1/object/sign/night-photos")] {
            do {
                _ = try await api.call(path, method: method)
                XCTFail("\(method) \(path) was sent")
            } catch SupabaseAPI.Err.notSignedIn {
                // As it should.
            } catch {
                XCTFail("\(error)")
            }
        }
        XCTAssertEqual(StubNetwork.requests.map(\.path), [])
    }

    func testWhatAnyoneMayAskStillGoes() async {
        _ = await api.fetchMinimumIOSVersion()
        _ = await api.usernameIsFree("dana")
        _ = await api.releaseDeviceToken("device-token")
        XCTAssertEqual(StubNetwork.requests.map(\.path), [
            "/rest/v1/app_config", "/rest/v1/rpc/username_is_available", "/rest/v1/rpc/release_device_token"])
        XCTAssertEqual(Set(StubNetwork.requests.map(\.auth)), ["Bearer \(api.anon)"])
    }

    func testItReadsPlainlyAndIsTriedAgain() {
        let error = SupabaseAPI.Err.notSignedIn
        XCTAssertEqual(plainMessage(error, fallback: "Try again."), "You're not signed in. Log in and try again.")
        XCTAssertEqual(sendFailureKind(error), .passing, "a waiting night isn't given up on")
    }
}

/// Unit tests can't reach the live project, with or without a stub.
final class LiveServerBlockTests: XCTestCase {
    func testItIsOnFromLaunchAndCoversTheLiveHost() throws {
        XCTAssertTrue(LiveServerBlock.isOn)
        XCTAssertTrue(LiveServerBlock.isInstalled, "before anything in the app can ask")
        let live = try XCTUnwrap(URL(string: SupabaseAPI.liveBase + "/rest/v1/nights"))
        XCTAssertTrue(LiveServerBlock.canInit(with: URLRequest(url: live)))
        let fake = try XCTUnwrap(URL(string: FakeServer.baseURL + "/rest/v1/nights"))
        XCTAssertFalse(LiveServerBlock.canInit(with: URLRequest(url: fake)))
    }

    func testItRefusesOnThePhoneWithoutSayingOffline() async throws {
        // A session of its own, holding only the block.
        let only = URLSessionConfiguration.ephemeral
        only.protocolClasses = [LiveServerBlock.self]
        let live = try XCTUnwrap(URL(string: SupabaseAPI.liveBase + "/rest/v1/nights"))
        do {
            _ = try await URLSession(configuration: only).data(from: live)
            XCTFail("the live project answered")
        } catch {
            XCTAssertEqual((error as? URLError)?.code, LiveServerBlock.refusal.code)
            XCTAssertFalse(ConnectionWatch.isConnectionError(error))
        }
    }

    @MainActor
    func testAStubIsAskedFirst() async throws {
        let session = TestSession.signedIn("77777777-7777-4777-8777-7777777777e2")
        StubNetwork.start { _ in (200, "[]") }
        defer {
            StubNetwork.stop()
            session.end()
        }
        _ = try await SupabaseAPI.shared.call("/rest/v1/nights")
        XCTAssertEqual(StubNetwork.requests.map(\.path), ["/rest/v1/nights"])
    }
}
