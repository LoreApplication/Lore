import XCTest
import MapKit
import LoreCore
@testable import LoreApp

/// `RecommendationPlaces`: one Apple Maps lookup per venue, cached, misses remembered. Uses a
/// fake lookup, so nothing here touches the network or MapKit's servers.
@MainActor
final class RecommendationPlacesTests: XCTestCase {

    private final class FakeLookup: RecommendationPlaceLooking {
        var found: Set<String> = []
        var itemCalls: [String] = []
        var sceneCalls = 0

        func mapItem(for recommendation: NightRecommendation) async -> MKMapItem? {
            itemCalls.append(recommendation.id)
            guard found.contains(recommendation.id) else { return nil }
            let item = MKMapItem(placemark: MKPlacemark(
                coordinate: CLLocationCoordinate2D(latitude: 40.7339, longitude: -74.0062)))
            item.name = recommendation.name
            return item
        }

        func lookAroundScene(for item: MKMapItem) async -> MKLookAroundScene? {
            sceneCalls += 1
            return nil // No imagery: the card falls back.
        }
    }

    private func rec(_ id: String) -> NightRecommendation {
        NightRecommendation(id: id, name: "Bar \(id)", neighborhood: "West Village", address: "1 Main St",
                            category: .cocktailBar, collections: [.dateNight], blurb: "A bar")
    }

    func testFoundVenueIsLookedUpOnceAndCached() async {
        let fake = FakeLookup()
        fake.found = ["a"]
        let places = RecommendationPlaces(lookup: fake)
        let first = await places.mapItem(for: rec("a"))
        let second = await places.mapItem(for: rec("a"))
        XCTAssertEqual(first?.name, "Bar a")
        XCTAssertTrue(first === second)
        XCTAssertEqual(fake.itemCalls, ["a"])
    }

    func testMissIsRememberedSoItIsNotSearchedAgain() async {
        let fake = FakeLookup()
        let places = RecommendationPlaces(lookup: fake)
        let first = await places.mapItem(for: rec("gone"))
        let second = await places.mapItem(for: rec("gone"))
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertEqual(fake.itemCalls, ["gone"])
        XCTAssertTrue(places.hasNoPhoto(rec("gone")))
    }

    func testEachVenueGetsItsOwnLookup() async {
        let fake = FakeLookup()
        fake.found = ["a", "b"]
        let places = RecommendationPlaces(lookup: fake)
        _ = await places.mapItem(for: rec("a"))
        _ = await places.mapItem(for: rec("b"))
        XCTAssertEqual(fake.itemCalls, ["a", "b"])
    }

    func testNoLookAroundMeansNoPhotoAndIsCached() async {
        let fake = FakeLookup()
        fake.found = ["a"]
        let places = RecommendationPlaces(lookup: fake)
        let scene1 = await places.lookAroundScene(for: rec("a"))
        let scene2 = await places.lookAroundScene(for: rec("a"))
        let photo = await places.photo(for: rec("a"), size: CGSize(width: 300, height: 200))
        XCTAssertNil(scene1)
        XCTAssertNil(scene2)
        XCTAssertNil(photo)
        XCTAssertEqual(fake.sceneCalls, 1)
        XCTAssertEqual(fake.itemCalls, ["a"])
        XCTAssertTrue(places.hasNoPhoto(rec("a")))
    }

    func testUnfoundVenueNeverAsksForLookAround() async {
        let fake = FakeLookup()
        let places = RecommendationPlaces(lookup: fake)
        let photo = await places.photo(for: rec("x"), size: CGSize(width: 300, height: 200))
        XCTAssertNil(photo)
        XCTAssertEqual(fake.sceneCalls, 0)
    }

    func testZeroSizeDoesNotLookAnythingUp() async {
        let fake = FakeLookup()
        fake.found = ["a"]
        let places = RecommendationPlaces(lookup: fake)
        let photo = await places.photo(for: rec("a"), size: .zero)
        XCTAssertNil(photo)
        XCTAssertTrue(fake.itemCalls.isEmpty)
        XCTAssertFalse(places.hasNoPhoto(rec("a")))
    }

    func testEveryCategoryHasATint() {
        // Exhaustive switch; this just pins that the bundled list maps cleanly.
        for rec in NightRecommendationCatalog.newYork.all {
            _ = rec.category.tint
            XCTAssertFalse(rec.category.symbolName.isEmpty)
        }
        XCTAssertFalse(NightRecommendationCatalog.newYork.all.isEmpty,
                       "the bundled JSON must ship in the app through LoreCore's resource bundle")
    }
}
