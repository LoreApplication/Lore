import XCTest
import LoreCore
@testable import LoreApp

/// Maps import's on-phone state: the Want to try card and the Review list, per account.
@MainActor
final class MapsImportStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "MapsImportStoreTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testCardShowsUntilDismissedOrImportedPerAccount() {
        let mine = MapsImportStore(defaults: defaults, userId: "me")
        let other = MapsImportStore(defaults: defaults, userId: "someone-else")
        XCTAssertTrue(mine.showsCard)
        mine.cardDismissed = true
        XCTAssertFalse(mine.showsCard)
        XCTAssertTrue(other.showsCard, "another account on this phone still gets the card")
        other.importDone = true
        XCTAssertFalse(other.showsCard)
    }

    func testReviewKeepsEachSpotOnceAndForgetsSkipped() {
        let store = MapsImportStore(defaults: defaults, userId: "me")
        let lucali = SavedSpot(name: "Lucali", link: "http://maps.google.com/?cid=55555")
        let dante = SavedSpot(name: "Dante", latitude: 40.7302, longitude: -74.0006)
        store.addToReview([lucali, dante])
        store.addToReview([lucali])
        XCTAssertEqual(store.review.map(\.name), ["Lucali", "Dante"])
        store.removeFromReview(lucali)
        XCTAssertEqual(store.review.map(\.name), ["Dante"])
        store.removeFromReview(dante)
        XCTAssertTrue(store.review.isEmpty)
        XCTAssertTrue(MapsImportStore(defaults: defaults, userId: "other").review.isEmpty)
    }

    func testKnownPlacesIncludeYourSpotsAndTheCuratedList() {
        let spot = Venue(id: "v1", name: "Dante", category: .drinks, eveningId: "n1",
                         latitude: 40.7302, longitude: -74.0006)
        let known = MapsImportModel.knownPlaces(spots: [spot])
        XCTAssertEqual(known.first?.name, "Dante")
        XCTAssertTrue(known.contains { $0.name == "Employees Only" }, "the curated NYC list")
    }

    func testSaveRouterHoldsTheSharedPlace() {
        let router = MapsSaveRouter()
        let place = MapsLink.incoming(URL(string: "lore://save?name=Dante&ll=40.7302,-74.0006")!)
        XCTAssertNotNil(place)
        router.open(place!)
        XCTAssertEqual(router.request?.place.name, "Dante")
        XCTAssertEqual(IncomingLinks.mapsPlace(URL(string: "lore://save?name=Dante")!)?.name, "Dante")
        XCTAssertNil(IncomingLinks.mapsPlace(URL(string: "lore://invite/ABC123")!))
    }
}
