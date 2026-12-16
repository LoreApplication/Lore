import XCTest
@testable import LoreApp

/// #278 review, bug 4: the "Link my nights with friends automatically" value kept on this phone is
/// per account, so a second account that signs in doesn't inherit the first one's choice.
@MainActor
final class AutoLinkPerUserTests: XCTestCase {
    private let ana = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let ben = "BBBBBBBB-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    private func defaults() -> UserDefaults {
        let name = "autolink-per-user-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name) ?? .standard
        d.removePersistentDomain(forName: name)
        return d
    }

    func testOneAccountTurningItOffDoesNotChangeTheOtherAccount() async {
        let d = defaults()
        let anaModel = AutoLinkNightsModel(defaults: d, userId: ana, fetch: { true }, write: { $0 })
        await anaModel.set(false)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(d, userId: ana))
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(d, userId: ben), "the other account still has the default")
        XCTAssertTrue(AutoLinkNightsModel(defaults: d, userId: ben, fetch: { true }, write: { $0 }).isOn)
        XCTAssertFalse(AutoLinkNightsModel(defaults: d, userId: ana, fetch: { true }, write: { $0 }).isOn)
    }

    func testTheKeyIsPerAccountAndCaseInsensitive() {
        XCTAssertNotEqual(autoLinkNightsKey(userId: ana), autoLinkNightsKey(userId: ben))
        XCTAssertEqual(autoLinkNightsKey(userId: ben), autoLinkNightsKey(userId: ben.lowercased()))
        XCTAssertEqual(autoLinkNightsKey(userId: nil), autoLinkNightsStorageKey)
        XCTAssertEqual(autoLinkNightsKey(userId: ""), autoLinkNightsStorageKey)
    }

    func testTheOldPhoneWideValueGoesToTheFirstAccountThatReadsItAndNoOneElse() {
        let d = defaults()
        d.set(false, forKey: autoLinkNightsStorageKey)       // set before this update
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(d, userId: ana), "kept off for the account that had it")
        XCTAssertTrue(AutoLinkNightsModel.cachedValue(d, userId: ben), "not handed on to a second account")
        XCTAssertNil(d.object(forKey: autoLinkNightsStorageKey), "old key removed")
    }

    func testSignedOutReadsTheOldKey() {
        let d = defaults()
        d.set(false, forKey: autoLinkNightsStorageKey)
        XCTAssertFalse(AutoLinkNightsModel.cachedValue(d, userId: nil))
        XCTAssertNotNil(d.object(forKey: autoLinkNightsStorageKey), "signed out: nothing to hand over yet")
    }
}
