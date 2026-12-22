import XCTest
import CoreLocation
@testable import LoreApp

/// BB-10: Core Location reports authorization every time the location manager is created,
/// including at launch on the login screen, and that started visit detection again after a
/// log out (#150). A visit detected then was saved and greeted the next account. Both now
/// need a signed-in session.
@MainActor
final class SignedOutVisitTests: XCTestCase {

    private var session: TestSession!
    private var realVisits: VisitMonitoring!
    private var realIsSignedIn: (() -> Bool)!
    private var fake: FakeVisitMonitor!

    override func setUp() async throws {
        session = .begin(also: ["push.deviceToken", "lore.rankedCopies", "lore.pendingVisit"])
        realVisits = LocationManager.shared.visits
        realIsSignedIn = LocationManager.shared.isSignedIn
        fake = FakeVisitMonitor()
        fake.authorizationStatus = .authorizedWhenInUse
        LocationManager.shared.visits = fake
        LocationManager.shared.clearPending()
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        SignUpStub.stop()
        LocationManager.shared.visits = realVisits
        LocationManager.shared.isSignedIn = realIsSignedIn
        LocationManager.shared.clearPending()
        session.end()
    }

    private func storeSession() {
        session.signIn("11111111-1111-4111-8111-111111111111")
    }

    func testAuthorizationAfterLogOutDoesNotStartMonitoring() async {
        storeSession()
        StubNetwork.start { _ in (500, "") }
        LocationManager.shared.startMonitoring()
        XCTAssertTrue(fake.monitoring)

        await AuthModel().logOut()
        XCTAssertFalse(fake.monitoring)

        // Next launch on the login screen: Core Location reports the permission again.
        LocationManager.shared.authorizationChanged(.authorizedWhenInUse)
        XCTAssertFalse(fake.monitoring, "No visit detection while signed out.")
        LocationManager.shared.authorizationChanged(.authorizedAlways)
        XCTAssertFalse(fake.monitoring)
    }

    func testAuthorizationWhileSignedInStartsMonitoring() {
        storeSession()
        LocationManager.shared.authorizationChanged(.authorizedWhenInUse)
        XCTAssertTrue(fake.monitoring)
    }

    func testVisitWhileSignedOutIsNotSaved() async {
        XCTAssertFalse(SupabaseAPI.shared.isLoggedIn)
        // Returns before the place lookup, so nothing reaches the network.
        await LocationManager.shared.visitDetected(
            coord: CLLocationCoordinate2D(latitude: 40.7, longitude: -74.0),
            arrival: Date().addingTimeInterval(-3600), dwell: 3600)
        XCTAssertNil(LocationManager.shared.pendingVisit)
        XCTAssertNil(UserDefaults.standard.data(forKey: "lore.pendingVisit"))
    }

    /// Core Location's "arrival unknown" is distantPast: it used to save a visit in year 1.
    func testVisitWithNoKnownArrivalIsNotSaved() async {
        storeSession()
        LocationManager.shared.isSignedIn = { true }
        await LocationManager.shared.visitDetected(
            coord: CLLocationCoordinate2D(latitude: 40.7, longitude: -74.0),
            arrival: .distantPast, dwell: Date().timeIntervalSince(.distantPast))
        XCTAssertNil(LocationManager.shared.pendingVisit)
    }

    /// A good visit is kept when one with no known arrival comes after it.
    func testAnUnknownArrivalNeverReplacesAKnownOne() {
        let arrived = Date().addingTimeInterval(-3600)
        LocationManager.shared.savePending(PendingVisit(placeName: "Dante", area: nil, arrivalISO: "2026-12-21",
                                                        arrivedAt: arrived))
        LocationManager.shared.savePending(PendingVisit(placeName: "Somewhere", area: nil, arrivalISO: "0001-01-01",
                                                        arrivedAt: .distantPast))
        LocationManager.shared.savePending(PendingVisit(placeName: "Elsewhere", area: nil, arrivalISO: "2026-12-21"))
        XCTAssertEqual(LocationManager.shared.pendingVisit?.placeName, "Dante")
    }

    func testVisitIsDroppedWhenTheSeamSaysSignedOut() async {
        storeSession()
        LocationManager.shared.isSignedIn = { false }
        await LocationManager.shared.visitDetected(
            coord: CLLocationCoordinate2D(latitude: 40.7, longitude: -74.0),
            arrival: Date().addingTimeInterval(-3600), dwell: 3600)
        XCTAssertNil(LocationManager.shared.pendingVisit)
        LocationManager.shared.startMonitoring()
        XCTAssertFalse(fake.monitoring)
    }

    func testSignInWithLocationAllowedStartsMonitoring() async {
        let server = FakeSignUpServer()
        server.loginExists = true
        server.profileUsername = "dana"
        SignUpStub.start { server.handle($0) }
        LocationManager.shared.authorizationChanged(.authorizedWhenInUse)
        XCTAssertFalse(fake.monitoring, "Signed out at first.")

        let auth = AuthModel()
        let message = await auth.signIn(email: "dana@example.com", password: "hunter22")

        XCTAssertNil(message)
        XCTAssertTrue(auth.isLoggedIn)
        XCTAssertTrue(fake.monitoring, "Signing in starts visit detection when location is allowed.")
    }
}
