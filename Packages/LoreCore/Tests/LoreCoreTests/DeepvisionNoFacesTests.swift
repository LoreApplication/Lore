import XCTest
@testable import LoreCore

/// Deepvision V6 isn't told about faces: not in what it weighs, not in what it asks or tells Lore's server, not in
/// the harness's report. Every list here is the whole list, so a new field stops a test. A new hint is fine:
/// add it, unless it comes from faces (Hydra V2's count stays on the phone; see `HydraBoundaryTests`).
final class DeepvisionNoFacesTests: XCTestCase {
    func testTheHintsAreNotAboutFaces() {
        XCTAssertEqual(DeepvisionSignal.allCases.map(\.rawValue),
                       ["gps", "hour", "yourPlaces", "ocr", "calendar", "crowd", "colocation", "motion", "altitude", "kind", "scene",
                        "sequence", "hours", "textKind"])
        XCTAssertEqual(Mirror(reflecting: DeepvisionSignals.none).children.compactMap(\.label),
                       ["photoText", "plans", "witnessed", "crowd", "level", "visit", "scene", "stay", "enrichments", "transit"])
        // The scene is what kind of picture it is, from Vision's classifier. A count of people isn't one of its answers.
        XCTAssertEqual(Mirror(reflecting: StopScene(scores: [:], photoCount: 1)).children.compactMap(\.label), ["scores", "photoCount", "vehicle"])
    }

    func testAFriendToTagIsOnlyWhoTheServerFound() {
        let offered = Deepvision.TagSuggestion(friend: ColocatedFriend(userId: "u1", username: "mia"))
        XCTAssertEqual(Mirror(reflecting: offered).children.compactMap(\.label), ["friend"])
    }

    /// The other two questions have their whole payload checked where they're tested:
    /// `DeepvisionFeedbackTests.testThePayloadIsOnlyWhatItSaysItIs` and
    /// `DeepvisionCrowdTests.testTheQuestionIsRoundedBatchedAndInLocalTime`.
    func testTheHoursQuestionIsOnlyPlaces() throws {
        let place = ImportPlace(name: "Corner Bar", category: .drinks, latitude: 40.729, longitude: -74.001)
        let body = PlaceEnrichmentQuery([PlaceEnrichmentRequest(place)]).body
        XCTAssertEqual(Array(body.keys), ["candidates"])
        let first = try XCTUnwrap((body["candidates"] as? [[String: Any]])?.first)
        XCTAssertEqual(first.keys.sorted(), ["lat", "lng", "name"])
    }

    func testTheHarnessHasNoFacesInItsOptionsOrItsReport() throws {
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["night", "--no-faces"]), "there's nothing to turn off")
        XCTAssertFalse(DeepvisionHarnessOptions.usage.lowercased().contains("face"))

        let start = Date(timeIntervalSince1970: 1_796_000_000)
        let photos = (0..<3).map {
            ImportPhoto(id: "p\($0)", takenAt: start.addingTimeInterval(Double($0) * 600), latitude: 40.729, longitude: -74.001, accuracy: 20)
        }
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let report = DeepvisionReport(DeepvisionNight.stops(photos: photos, timeZone: zone).map { DeepvisionNight.resolve($0, candidates: []) },
                                      photoCount: 3)
        XCTAssertEqual(report.stops.count, 1)
        let written = (String(decoding: try report.json(), as: UTF8.self) + report.text()).lowercased()
        XCTAssertFalse(written.contains("face") || written.contains("companion"), written)
    }
}
