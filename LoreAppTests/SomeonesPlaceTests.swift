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
        XCTAssertEqual(draft.stops[0].name, DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertTrue(draft.stops[0].isPrivatePlace)
        XCTAssertEqual(draft.stops[0].alternatives.map(\.name), ["Bar Pisellino", "Dante"])
        XCTAssertEqual(draft.stops[0].options.map(\.place.name), ["Bar Pisellino", "Dante"], "one tap back")
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.first?.subtype, PrivatePlace.subtype)
        XCTAssertNil(flow.stops.first?.latitude)
        XCTAssertNil(flow.stops.first?.longitude)
    }

    private func asking() -> AutoDraftModel {
        let at = Date(timeIntervalSince1970: 1_797_000_000)
        let review = AutoDraftModel.ReviewStop(id: "s1", name: "Bar Pisellino", category: .drinks, area: nil,
                                               latitude: 40.7337, longitude: -74.0059, arrival: at,
                                               departure: at.addingTimeInterval(7200), fromVisit: true,
                                               photoIds: [], isSure: false)
        return AutoDraftModel(nightDate: "2026-12-12", readyStops: [review], sources: FixtureNightDraftSources())
    }

    /// "Search another place" on the draft: the stop becomes the place that was found.
    func testAPlaceSearchedOnTheDraftReplacesTheStop() {
        let draft = asking()
        draft.pickSearched("s1", ImportPlace(name: "Dante", category: .drinks, latitude: 40.7290, longitude: -74.0003))
        XCTAssertEqual(draft.stops[0].name, "Dante")
        XCTAssertEqual(draft.stops[0].latitude, 40.7290)
        XCTAssertTrue(draft.stops[0].confirmed)
        XCTAssertEqual(draft.stops[0].alternatives.map(\.name), ["Bar Pisellino"], "the guess can be picked again")
    }

    /// Someone's place added from the search keeps the name typed for it, and still no map spot.
    func testSomeonesPlaceFromTheDraftsSearchHasNoSpot() async throws {
        let draft = asking()
        draft.pickSearched("s1", ImportPlace(name: "Sam's place", category: .other, subtype: PrivatePlace.subtype,
                                             latitude: 40.7337, longitude: -74.0059))
        XCTAssertEqual(draft.stops[0].name, "Sam's place")
        XCTAssertTrue(draft.stops[0].isPrivatePlace)
        let made = await draft.makeFlow()
        let flow = try XCTUnwrap(made)
        XCTAssertEqual(flow.stops.first?.subtype, PrivatePlace.subtype)
        XCTAssertNil(flow.stops.first?.latitude)
    }

    /// A house party changed to a bar isn't offered back from the list, where it would come back as
    /// a place with a map spot.
    func testAHousePartyChangedToAPlaceLeavesNoSpotBehind() {
        let draft = asking()
        draft.makeSomeonesPlace("s1")
        draft.pickSearched("s1", ImportPlace(name: "Dante", category: .drinks, latitude: 40.7290, longitude: -74.0003))
        XCTAssertFalse(draft.stops[0].isPrivatePlace)
        XCTAssertEqual(draft.stops[0].alternatives.map(\.name), ["Bar Pisellino"], "never someone's place")
    }
}
