import XCTest
import CoreLocation
@testable import LoreApp

/// Signing in, signing up and launching never put iOS's location prompt up by themselves (Noah,
/// Dec 23: ask only when it's relevant): first run asks after its own screen, and later a row does
/// (`PermissionNudgeRule`). What's already allowed still starts visit detection (BB-24).
@MainActor
final class LocationPermissionAskTests: XCTestCase {

    private var session: TestSession!
    private var realVisits: VisitMonitoring!
    private var realIsSignedIn: (() -> Bool)!
    private var fake: FakeVisitMonitor!

    override func setUp() async throws {
        session = .begin(also: ["push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"])
        realVisits = LocationManager.shared.visits
        realIsSignedIn = LocationManager.shared.isSignedIn
        fake = FakeVisitMonitor()
        // A phone that has never been asked.
        fake.authorizationStatus = .notDetermined
        LocationManager.shared.visits = fake
        LocationManager.shared.clearPending()
    }

    override func tearDown() async throws {
        SignUpStub.stop()
        LocationManager.shared.visits = realVisits
        LocationManager.shared.isSignedIn = realIsSignedIn
        LocationManager.shared.clearPending()
        session.end()
    }

    private func startServer(loginExists: Bool) -> FakeSignUpServer {
        let server = FakeSignUpServer()
        server.loginExists = loginExists
        if loginExists { server.profileUsername = "dana" }
        SignUpStub.start { server.handle($0) }
        return server
    }

    func testSignInDoesNotAskAndStartsOnceAllowed() async {
        _ = startServer(loginExists: true)
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)

        let message = await auth.signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(fake.permissionRequests, 0, "Signing in never asks by itself.")
        XCTAssertFalse(fake.monitoring, "Nothing starts until the person answers.")

        // They allow it: Core Location reports the change and visit detection starts.
        fake.authorizationStatus = .authorizedWhenInUse
        LocationManager.shared.authorizationChanged(.authorizedWhenInUse)
        XCTAssertTrue(fake.monitoring)
    }

    func testSignUpDoesNotAsk() async {
        _ = startServer(loginExists: false)
        let auth = AuthModel()

        let message = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                        phone: nil, inviteCode: "MAYA2345")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(fake.permissionRequests, 0, "First run asks, after its own screen.")
    }

    func testFailedSignInDoesNotAsk() async {
        _ = startServer(loginExists: true)
        let message = await AuthModel().signIn(email: "dana@example.com", password: "wrong-password")

        XCTAssertNotNil(message)
        XCTAssertEqual(fake.permissionRequests, 0)
    }

    func testAnsweredPhoneIsNotAskedAgain() async {
        _ = startServer(loginExists: true)
        fake.authorizationStatus = .denied

        let message = await AuthModel().signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertNil(message)
        XCTAssertEqual(fake.permissionRequests, 0, "iOS shows the prompt once; a denied phone isn't asked again.")
        XCTAssertFalse(fake.monitoring)
    }

    func testAlreadyAllowedSignInStartsMonitoringWithoutAsking() async {
        _ = startServer(loginExists: true)
        fake.authorizationStatus = .authorizedWhenInUse

        _ = await AuthModel().signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertEqual(fake.permissionRequests, 0)
        XCTAssertTrue(fake.monitoring)
    }

    func testLaunchWhileSignedInDoesNotAsk() {
        LocationManager.shared.isSignedIn = { true }
        LocationManager.shared.sessionDidStart()
        XCTAssertEqual(fake.permissionRequests, 0)
    }

    func testSignedOutIsNeverAsked() {
        LocationManager.shared.isSignedIn = { false }
        LocationManager.shared.askFromNudge()
        LocationManager.shared.sessionDidStart()
        XCTAssertEqual(fake.permissionRequests, 0, "The login screen doesn't ask for location.")
    }
}
