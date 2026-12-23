import XCTest
@testable import LoreCore

/// The search's map snapped to a new place at every pause in typing (`StopSearchCamera`).
final class StopSearchCameraTests: XCTestCase {
    private func model(_ spots: (Double, Double)...) -> StopSearchMapModel {
        StopSearchMapModel(spots: spots.map { .init(name: "Dante", latitude: $0.0, longitude: $0.1) })
    }
    private let home = PlaceSearchCity(area: "New York, NY", latitude: 40.7288, longitude: -74.0018)!.mapRegion!
    private var suggestionsOnly: StopSearchMapModel { StopSearchMapModel(spots: [.init(name: "Dante", street: "New York, NY")]) }

    private func holds(_ pin: StopSearchMapModel.Pin, _ r: ListsMapRegion) -> Bool {
        abs(pin.latitude - r.centerLatitude) <= r.latitudeDelta / 2 && abs(pin.longitude - r.centerLongitude) <= r.longitudeDelta / 2
    }

    func testTypingNeverMovesTheMap() {
        var camera = StopSearchCamera()
        XCTAssertEqual(camera.start(at: home), home)
        // "Da", "Dan", "Dant", "Dante": other places, far places, none, then suggestions with no pins.
        for results in [model((40.7302, -74.0005)), model((40.6782, -73.9442), (40.8500, -73.8800)), model((34.05, -118.24)),
                        model(), suggestionsOnly, model((40.7302, -74.0005), (40.7367, -74.0061))] {
            XCTAssertNil(camera.resultsChanged(results))
            XCTAssertEqual(camera.region, home)
        }
    }

    func testTheMapStaysUpWhileAnswersComeAndGo() {
        var camera = StopSearchCamera()
        _ = camera.start(at: home)
        for results in [model(), suggestionsOnly, model((40.7302, -74.0005)), model()] {
            XCTAssertTrue(camera.showsMap(results, isSearching: true, accessibilitySize: false, voiceOver: false))
        }
        XCTAssertFalse(camera.showsMap(model(), isSearching: false, accessibilitySize: false, voiceOver: false))
        XCTAssertFalse(camera.showsMap(model(), isSearching: true, accessibilitySize: true, voiceOver: false))
        XCTAssertFalse(camera.showsMap(model(), isSearching: true, accessibilitySize: false, voiceOver: true))
    }

    func testWhereThePersonLeftTheMapIsKept() {
        var camera = StopSearchCamera()
        _ = camera.start(at: home)
        let panned = ListsMapRegion(centerLatitude: 40.68, centerLongitude: -73.95, latitudeDelta: 0.03, longitudeDelta: 0.07)
        camera.settled(at: panned)
        XCTAssertNil(camera.resultsChanged(model((40.7302, -74.0005))))
        XCTAssertEqual(camera.region, panned)
    }

    func testATappedPinIsBroughtInClearOfItsCallout() throws {
        var camera = StopSearchCamera()
        _ = camera.start(at: home)
        var results = model((40.7302, -74.0005), (40.6782, -73.9442))
        results.tapPin(1)
        let region = try XCTUnwrap(camera.pinTapped(results))
        XCTAssertTrue(holds(results.pins[1], region))
        let fromTop = (region.centerLatitude + region.latitudeDelta / 2 - 40.6782) / region.latitudeDelta
        XCTAssertGreaterThan(fromTop, StopSearchMapModel.calloutInset)
        // Typing on, or putting the pin down, leaves the map there.
        XCTAssertNil(camera.resultsChanged(model((40.7302, -74.0005))))
        results.tapPin(1)
        XCTAssertNil(camera.pinTapped(results))
        XCTAssertEqual(camera.region, region)
    }

    func testATappedPinNeverZoomsOut() throws {
        var camera = StopSearchCamera()
        _ = camera.start(at: home)
        camera.settled(at: ListsMapRegion(centerLatitude: 40.73, centerLongitude: -74, latitudeDelta: 0.005, longitudeDelta: 0.012))
        var results = model((40.7302, -74.0005))
        results.tapPin(0)
        XCTAssertEqual(try XCTUnwrap(camera.pinTapped(results)).latitudeDelta, 0.005)
    }

    func testPinsOutOfViewAreOfferedNotChased() throws {
        var camera = StopSearchCamera()
        _ = camera.start(at: home)
        XCTAssertFalse(camera.missesEveryPin(model()))
        XCTAssertFalse(camera.missesEveryPin(model((40.7302, -74.0005), (40.5083, -74.2355))), "one is in view")
        let far = model((40.5083, -74.2355), (40.5400, -74.1500))
        XCTAssertNil(camera.resultsChanged(far))
        XCTAssertTrue(camera.missesEveryPin(far))
        let shown = try XCTUnwrap(camera.showResults(far))
        for pin in far.pins { XCTAssertTrue(holds(pin, shown)) }
        XCTAssertFalse(camera.missesEveryPin(far))
        XCTAssertNil(camera.showResults(model()))
    }

    /// No stop and no location: the first places found say where to look, once.
    func testWithNowhereToStartTheFirstResultsSetTheMapOnce() throws {
        var camera = StopSearchCamera()
        XCTAssertNil(camera.start(at: nil))
        XCTAssertFalse(camera.showsMap(model(), isSearching: true, accessibilitySize: false, voiceOver: false))
        XCTAssertNil(camera.resultsChanged(suggestionsOnly))
        camera.settled(at: home)
        XCTAssertNil(camera.region, "a map that isn't pointed anywhere yet has nothing to keep")
        let first = model((30.2672, -97.7431))
        let region = try XCTUnwrap(camera.resultsChanged(first))
        XCTAssertTrue(holds(first.pins[0], region))
        XCTAssertNil(camera.resultsChanged(model((40.7302, -74.0005))))
        XCTAssertEqual(camera.region, region)
    }

    func testClearingTheFieldGoesBackToTheStart() throws {
        var camera = StopSearchCamera()
        _ = camera.start(at: home)
        var results = model((40.6782, -73.9442))
        results.tapPin(0)
        XCTAssertNotNil(camera.pinTapped(results))
        XCTAssertEqual(camera.start(at: home), home)
        XCTAssertEqual(camera.region, home)
    }
}
