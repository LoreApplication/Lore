import XCTest
import LoreCore

/// The real Keychain store, on the simulator's own Keychain, under a name only this test uses.
/// Every other test uses `FakeKeychain`.
///
/// CI and scripts/test.sh build unsigned (`CODE_SIGNING_ALLOWED=NO`), and iOS gives an unsigned
/// app no Keychain: every call fails with -34018. There this checks the failure is reported, not
/// taken for "nothing stored". A signed build (Xcode, Cmd+U) runs the round trip.
final class KeychainStoreTests: XCTestCase {

    private let store = KeychainStore(service: "com.noahbutler.LoreApp.tests")
    private let key = "round-trip"
    private let missingEntitlement: Int32 = -34018

    override func tearDown() {
        try? store.delete(key)
        super.tearDown()
    }

    func testRoundTripOrAReportedFailure() throws {
        do {
            try store.write(Data("one".utf8), for: key)
        } catch let error as SecretStoreError {
            XCTAssertEqual(error.status, missingEntitlement)
            XCTAssertThrowsError(try store.read(key), "an unreadable Keychain is not an empty one")
            XCTAssertThrowsError(try store.delete(key))
            return
        }
        XCTAssertEqual(try store.read(key), Data("one".utf8))
        try store.write(Data("two".utf8), for: key)
        XCTAssertEqual(try store.read(key), Data("two".utf8), "written again in place")
        XCTAssertNil(try store.read("something-else"))
        try store.delete(key)
        XCTAssertNil(try store.read(key))
        XCTAssertNoThrow(try store.delete(key), "deleting nothing is fine")
    }
}
