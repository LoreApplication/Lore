import XCTest
import LoreCore
@testable import LoreApp

/// "Someone's place" (a friend's home, a house party): saved as a private place with no map spot.
@MainActor
final class SomeonesPlaceTests: XCTestCase {
    private func stop(subtype: String?, lat: Double? = 40.7233, lng: Double? = -74.0030) -> SyncStop {
        SyncStop(id: "11111111-1111-4111-8111-111111111111", name: "House party", category: .other,
                 subtype: subtype, area: nil, highlight: false, bucket: .loved, categoryRank: 0,
                 timeMinutes: 22 * 60, latitude: lat, longitude: lng)
    }

    func testANewSomeonesPlaceIsSavedPrivateWithNoCoordinates() {
        let row = stopRowBody(stop(subtype: PrivatePlace.subtype), nightId: "n", sortOrder: 0, includeRanking: true)
        XCTAssertEqual(row["place_kind"] as? String, "private")
        XCTAssertNil(row["latitude"])
        XCTAssertNil(row["longitude"])
        XCTAssertEqual(row["name"] as? String, "House party")
    }

    func testAVenueIsUnchanged() {
        let row = stopRowBody(stop(subtype: "Cocktail bar"), nightId: "n", sortOrder: 0, includeRanking: true)
        XCTAssertNil(row["place_kind"])
        XCTAssertEqual(row["latitude"] as? Double, 40.7233)
    }

    /// An edit never changes place_kind (the server allows it only on insert here) or sends coordinates.
    func testAnEditOfSomeonesPlaceSendsNoPlaceKindOrSpot() {
        let patch = stopDetailPatch(stop(subtype: PrivatePlace.subtype), sortOrder: 1)
        XCTAssertNil(patch["place_kind"])
        XCTAssertNil(patch["latitude"])
    }

    func testTheDraftsSomeonesPlaceKeepsPhotosAndDropsTheSpot() async throws {
        let at = Date(timeIntervalSince1970: 1_797_000_000)
        let review = AutoDraftModel.ReviewStop(id: "s1", name: "Bar Pisellino", category: .drinks, area: "West Village",
                                               latitude: 40.7337, longitude: -74.0059, arrival: at,
                                               departure: at.addingTimeInterval(7200), fromVisit: true,
                                               photoIds: [], isSure: true,
                                               alternatives: [DraftPlaceCandidate(name: "Dante", category: .drinks,
                                                                                  latitude: 40.7290, longitude: -74.0003)])
        let draft = AutoDraftModel(nightDate: "2026-12-12", readyStops: [review], sources: FixtureNightDraftSources())
        draft.makeSomeonesPlace("s1")
        XCTAssertEqual(draft.stops[0].name, "House party")
        XCTAssertTrue(draft.stops[0].isPrivatePlace)
        XCTAssertTrue(draft.stops[0].alternatives.isEmpty)
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.first?.subtype, PrivatePlace.subtype)
        XCTAssertNil(flow.stops.first?.latitude)
        XCTAssertNil(flow.stops.first?.longitude)
    }
}
