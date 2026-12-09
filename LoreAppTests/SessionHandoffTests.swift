import XCTest
@testable import LoreApp

/// Logging out and letting someone else sign in on the same phone must not hand them the
/// previous account's state.
@MainActor
final class SessionHandoffTests: XCTestCase {
    private let visitKey = "lore.pendingVisit"

    override func tearDown() {
        LocationManager.shared.clearPending()
        super.tearDown()
    }

    private func stageVisit() {
        let visit = PendingVisit(placeName: "Previous Account's Bar", area: "SoHo",
                                 arrivalISO: "2026-12-08T22:15:00Z")
        LocationManager.shared.pendingVisit = visit
        UserDefaults.standard.set(try? JSONEncoder().encode(visit), forKey: visitKey)
    }

    func testLogOutClearsThePreviousAccountsDetectedVisit() {
        stageVisit()
        let auth = AuthModel()
        auth.logOut()
        XCTAssertNil(LocationManager.shared.pendingVisit,
                     "the next account's morning debrief would offer the previous account's place")
        XCTAssertNil(UserDefaults.standard.data(forKey: visitKey),
                     "the visit would come back on the next launch")
    }

    func testLogOutClearsThePrefilledNightDate() {
        let auth = AuthModel()
        auth.prefillNightDate = "2026-12-08"
        auth.logOut()
        XCTAssertNil(auth.prefillNightDate)
    }

    func testLogOutKeepsAnInviteCodeOpenedForTheNextSignup() {
        // A friend opens their invite link on this phone, then the owner logs out so the
        // friend can sign up: the code has to survive the log out.
        let auth = AuthModel()
        auth.pendingInviteCode = "ABCDEFGHJKLMNPQRSTUV"
        auth.logOut()
        XCTAssertEqual(auth.pendingInviteCode, "ABCDEFGHJKLMNPQRSTUV")
    }

    func testLogOutSignsOut() {
        let auth = AuthModel()
        auth.isLoggedIn = true
        auth.currentUsername = "previous"
        auth.logOut()
        XCTAssertFalse(auth.isLoggedIn)
        XCTAssertEqual(auth.currentUsername, "")
    }
}
