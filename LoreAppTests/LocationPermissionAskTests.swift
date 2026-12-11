import XCTest
import CoreLocation
@testable import LoreApp

/// BB-24: the only When In Use ask was a launch task that ran while signed in, so someone who
/// opened the app signed out and then signed up or signed in was never asked, and visit
/// detection never started for them. Signing in, signing up and launching signed in now all ask
/// (once, while the phone hasn't answered), and only for a signed-in session.
@MainActor
final class LocationPermissionAskTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username", "sb.invite", "sb.blocked",
                        "push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"]
    private var saved: [String: Any] = [:]
    private var realVisits: VisitMonitoring!
    private var realIsSignedIn: (() -> Bool)!
    private var fake: FakeVisitMonitor!

    override func setUp() async throws {
        for k in keys {
            saved[k] = UserDefaults.standard.object(forKey: k)
            UserDefaults.standard.removeObject(forKey: k)
        }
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
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private func startServer(loginExists: Bool) -> FakeSignUpServer {
        let server = FakeSignUpServer()
        server.loginExists = loginExists
        if loginExists { server.profileUsername = "dana" }
        SignUpStub.start { server.handle($0) }
        return server
    }

    func testSignInAsksForLocation() async {
        _ = startServer(loginExists: true)
        let auth = AuthModel()
        XCTAssertFalse(auth.isLoggedIn)

        let message = await auth.signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(fake.permissionRequests, 1, "Signing in asks for When In Use location.")
        XCTAssertFalse(fake.monitoring, "Nothing starts until the person answers.")

        // They allow it: Core Location reports the change and visit detection starts.
        fake.authorizationStatus = .authorizedWhenInUse
        LocationManager.shared.authorizationChanged(.authorizedWhenInUse)
        XCTAssertTrue(fake.monitoring)
    }

    func testSignUpAsksForLocation() async {
        _ = startServer(loginExists: false)
        let auth = AuthModel()

        let message = await auth.signUp(email: "dana@example.com", password: "hunter22", username: "dana",
                                        phone: nil, inviteCode: "MAYA2345")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertEqual(fake.permissionRequests, 1, "Signing up asks for When In Use location.")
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

    /// The launch task (LoreApp) for someone already signed in keeps asking.
    func testSessionStartWhileSignedInAsks() {
        LocationManager.shared.isSignedIn = { true }
        LocationManager.shared.sessionDidStart()
        XCTAssertEqual(fake.permissionRequests, 1)
    }

    func testSignedOutIsNeverAsked() {
        LocationManager.shared.isSignedIn = { false }
        LocationManager.shared.requestPermission()
        LocationManager.shared.sessionDidStart()
        XCTAssertEqual(fake.permissionRequests, 0, "The login screen doesn't ask for location.")
    }
}
