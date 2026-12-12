import XCTest
@testable import LoreCore

/// M3: the reset link's code is only good with a verifier that never left this phone.
final class PasswordResetPKCETests: XCTestCase {

    private var store = MemorySecrets()
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        store = MemorySecrets()
        now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private func verifiers() -> ResetVerifierStore {
        ResetVerifierStore(store: store, now: { [unowned self] in self.now })
    }

    // MARK: PKCE

    /// RFC 7636, appendix B.
    func testChallengeMatchesTheRFCVector() {
        XCTAssertEqual(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testVerifiersAreLongURLSafeAndDifferent() {
        let made = (0..<200).map { _ in PKCE.makeVerifier() }
        XCTAssertEqual(Set(made).count, made.count)
        for v in made {
            XCTAssertEqual(v.count, 43)
            XCTAssertNotNil(v.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression), v)
            XCTAssertEqual(PKCE.challenge(for: v).count, 43)
        }
    }

    func testBase64URLUsesTheURLAlphabetWithoutPadding() {
        XCTAssertEqual(PKCE.base64URL(Data([0xFB, 0xFF, 0xFE])), "-__-")
        XCTAssertEqual(PKCE.base64URL(Data([0x01])), "AQ")
    }

    // MARK: The verifier

    /// The app is often closed while the person reads their email.
    func testTheVerifierSurvivesARelaunch() {
        let asked = verifiers().begin()
        XCTAssertEqual(verifiers().take(), asked)
    }

    func testTheVerifierIsUsedOnce() {
        let v = verifiers()
        _ = v.begin()
        XCTAssertNotNil(v.take())
        XCTAssertNil(v.take())
        XCTAssertNil(verifiers().take(), "nor after a relaunch")
        XCTAssertTrue(store.items.isEmpty)
    }

    func testTheVerifierExpires() {
        _ = verifiers().begin()
        now += ResetVerifierStore.lifetime - 1
        XCTAssertNotNil(verifiers().pending)
        now += 1
        XCTAssertNil(verifiers().pending)
        XCTAssertNil(verifiers().take())
        XCTAssertTrue(store.items.isEmpty, "an expired one is deleted")
    }

    func testTheVerifierExpiresEvenWhenTheClockGoesBack() {
        _ = verifiers().begin()
        now -= ResetVerifierStore.lifetime
        XCTAssertNil(verifiers().take())
    }

    func testANewRequestReplacesTheLast() {
        let v = verifiers()
        let first = v.begin(), second = v.begin()
        XCTAssertNotEqual(first.verifier, second.verifier)
        XCTAssertEqual(v.take(), second)
        XCTAssertNil(v.take())
    }

    func testPutBackNeverReplacesANewerRequest() throws {
        let v = verifiers()
        _ = v.begin()
        let used = try XCTUnwrap(v.take())
        v.putBack(used)
        XCTAssertEqual(v.take(), used)
        let newer = v.begin()
        v.putBack(used)
        XCTAssertEqual(v.take(), newer)
    }

    func testUndoAndClear() {
        let v = verifiers()
        let first = v.begin()
        let second = v.begin()
        v.undo(second, restoring: first)
        XCTAssertEqual(verifiers().pending, first)
        v.undo(first, restoring: nil)
        XCTAssertNil(v.pending)
        _ = v.begin()
        v.clear()
        XCTAssertTrue(store.items.isEmpty)
    }

    /// The "Reset password" sheet closed and used again while the first request was still out: the
    /// first one's refusal, arriving last, must not take the second one's verifier.
    func testUndoNeverReplacesANewerRequest() {
        let v = verifiers()
        let refused = v.begin(), newer = v.begin()
        v.undo(refused, restoring: nil)
        XCTAssertEqual(v.take(), newer)
    }

    /// If the Keychain refuses, the reset still works while the app stays open.
    func testAFailedWriteStillWorksUntilTheAppQuits() {
        store.failsWrites = true
        let v = verifiers()
        let asked = v.begin()
        XCTAssertEqual(v.take(), asked)
        XCTAssertNil(v.take())
    }
}
