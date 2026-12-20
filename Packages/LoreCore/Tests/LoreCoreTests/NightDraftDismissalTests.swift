import XCTest
@testable import LoreCore

/// "Not a night out" stays said (#370): a dismissed night isn't offered again unless new photos
/// turn up in its window.
final class NightDraftDismissalTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    private let photos = ["a", "b", "c", "d"]

    func testNothingDismissedOffersEverything() {
        let d = NightDraftDismissals()
        XCTAssertFalse(d.isDismissed(nightDate: "2026-12-12", photoIds: photos))
        XCTAssertFalse(d.isDismissed(nightDate: "2026-12-12", photoIds: []))
    }

    func testADismissedNightStaysDismissedWithTheSamePhotos() {
        var d = NightDraftDismissals()
        d.dismiss(nightDate: "2026-12-12", photoIds: photos, at: now)
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: photos))
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: photos.reversed()), "order doesn't matter")
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: ["a", "b"]), "photos deleted since don't bring it back")
        XCTAssertFalse(d.isDismissed(nightDate: "2026-12-13", photoIds: photos), "only that night")
    }

    func testAFewNewPhotosDontBringItBackButEnoughDo() {
        var d = NightDraftDismissals()
        d.dismiss(nightDate: "2026-12-12", photoIds: photos, at: now)
        XCTAssertEqual(NightDraftDismissals.newPhotosToOfferAgain, 3)
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: photos + ["e", "f"]))
        XCTAssertEqual(d.newPhotoCount(nightDate: "2026-12-12", photoIds: photos + ["e", "f", "g"]), 3)
        XCTAssertFalse(d.isDismissed(nightDate: "2026-12-12", photoIds: photos + ["e", "f", "g"]))
    }

    func testDismissingAgainKeepsEveryPhotoSeen() {
        var d = NightDraftDismissals()
        d.dismiss(nightDate: "2026-12-12", photoIds: photos, at: now)
        d.dismiss(nightDate: "2026-12-12", photoIds: ["e", "f", "g"], at: now.addingTimeInterval(60))
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: photos + ["e", "f", "g"]))
        XCTAssertEqual(d.byNight["2026-12-12"]?.photoIds, ["a", "b", "c", "d", "e", "f", "g"])
    }

    func testAVisitsOnlyNightComesBackOnlyWithPhotos() {
        var d = NightDraftDismissals()
        d.dismiss(nightDate: "2026-12-12", photoIds: [], at: now)
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: []))
        XCTAssertTrue(d.isDismissed(nightDate: "2026-12-12", photoIds: ["x"]))
        XCTAssertFalse(d.isDismissed(nightDate: "2026-12-12", photoIds: ["x", "y", "z"]))
    }

    func testOldAnswersAreDroppedAndItRoundTrips() throws {
        var d = NightDraftDismissals()
        d.dismiss(nightDate: "2026-10-01", photoIds: photos, at: now)
        d.dismiss(nightDate: "2026-12-12", photoIds: photos, at: now.addingTimeInterval(NightDraftDismissals.keptFor + 1))
        XCTAssertNil(d.byNight["2026-10-01"])
        XCTAssertNotNil(d.byNight["2026-12-12"])
        let data = try XCTUnwrap(d.encoded())
        XCTAssertEqual(NightDraftDismissals.decoded(data), d)
        XCTAssertEqual(NightDraftDismissals.decoded(Data("nope".utf8)), NightDraftDismissals())
        XCTAssertEqual(NightDraftDismissals.decoded(nil), NightDraftDismissals())
    }
}
