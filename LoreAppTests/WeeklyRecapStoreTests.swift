import XCTest
@testable import LoreApp

/// Which weekly recap cards were closed is kept per signed-in user. Uses a throwaway
/// UserDefaults suite, so no real flags are read or changed.
final class WeeklyRecapStoreTests: XCTestCase {
    private let suiteName = "WeeklyRecapStoreTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testClosingTheCardHidesThatWeekForThatUser() {
        XCTAssertFalse(WeeklyRecapStore.isDismissed("2026-11-30", userId: "user-a", defaults: defaults))
        WeeklyRecapStore.dismiss("2026-11-30", userId: "user-a", defaults: defaults)
        XCTAssertTrue(WeeklyRecapStore.isDismissed("2026-11-30", userId: "user-a", defaults: defaults))
        XCTAssertFalse(WeeklyRecapStore.isDismissed("2026-12-07", userId: "user-a", defaults: defaults))
    }

    /// Regression: the key was global, so on a shared phone one account closing the card
    /// hid it for the other.
    func testAnotherAccountStillSeesTheCard() {
        WeeklyRecapStore.dismiss("2026-11-30", userId: "user-a", defaults: defaults)
        XCTAssertFalse(WeeklyRecapStore.isDismissed("2026-11-30", userId: "user-b", defaults: defaults))
        XCTAssertNotEqual(WeeklyRecapStore.key(userId: "user-a"), WeeklyRecapStore.key(userId: "user-b"))
    }

    func testSignedOutSavesNothing() {
        XCTAssertNil(WeeklyRecapStore.key(userId: nil))
        XCTAssertNil(WeeklyRecapStore.key(userId: ""))
        WeeklyRecapStore.dismiss("2026-11-30", userId: nil, defaults: defaults)
        XCTAssertFalse(WeeklyRecapStore.isDismissed("2026-11-30", userId: nil, defaults: defaults))
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("lore.weeklyRecap") }.isEmpty)
    }
}
