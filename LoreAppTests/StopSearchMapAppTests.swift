import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Stop search's map (New night out): one debounced map search per query gives the results their
/// map spots and addresses, and the Rank bar steps aside while the keyboard is up. Offline: the
/// completer and the map search are fakes.
@MainActor
final class StopSearchMapAppTests: XCTestCase {

    private final class FakeCompleter: PlaceCompleting {
        var queryFragment: String = ""
    }

    /// Records every query it is asked for and answers with `places`.
    private final class RecordingFinder: PlaceSpotFinding {
        var queries: [String] = []
        var scopes: [PlaceSearchScope] = []
        var places: [PlaceResult]
        init(places: [PlaceResult]) { self.places = places }
        func spots(for query: String, in scope: PlaceSearchScope, limit: Int) async -> [PlaceResult] {
            queries.append(query)
            scopes.append(scope)
            return Array(places.prefix(limit))
        }
    }

    private func dante(_ street: String, lat: Double) -> PlaceResult {
        PlaceResult(name: "Dante", category: .drinks, tag: "Bar", area: "New York, NY", price: nil,
                    completion: nil, latitude: lat, longitude: -74.0, lat: lat, lng: -74.0, resolved: true,
                    street: street, neighborhood: "Greenwich Village")
    }

    private func suggestion(_ name: String) -> PlaceResult {
        PlaceResult(name: name, category: .other, tag: nil, area: nil, price: nil, completion: nil)
    }

    /// Waits (briefly) for the searcher's tasks to run.
    private func settle(until done: () -> Bool) async {
        for _ in 0..<100 where !done() {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testMapSearchResultsReplaceSuggestions() async {
        let finder = RecordingFinder(places: [dante("79 MacDougal St", lat: 40.73), dante("551 Hudson St", lat: 40.736)])
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: finder, spotDebounce: 0)
        searcher.update(query: "Dante")
        searcher.showSuggestions([suggestion("Dante"), suggestion("Dante NYC")])
        XCTAssertEqual(searcher.results.map(\.name), ["Dante", "Dante NYC"], "suggestions first")
        await settle { searcher.results.first?.street != nil }
        XCTAssertEqual(searcher.results.compactMap(\.street), ["79 MacDougal St", "551 Hudson St"])
        XCTAssertFalse(searcher.isSearching)
        XCTAssertEqual(finder.queries, ["Dante"])
        // A late completer answer for the same text doesn't push the map's places out.
        searcher.showSuggestions([suggestion("Dante")])
        XCTAssertEqual(searcher.results.count, 2)
        XCTAssertNotNil(searcher.results.first?.latitude)
    }

    func testEmptyMapSearchFallsBackToSuggestions() {
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: RecordingFinder(places: []))
        searcher.update(query: "Dante")
        searcher.showSpots([dante("79 MacDougal St", lat: 40.73)])
        searcher.showSuggestions([suggestion("Dante")])
        XCTAssertEqual(searcher.results.first?.street, "79 MacDougal St")
        searcher.update(query: "Dantes")
        searcher.showSuggestions([suggestion("Dantes")])
        XCTAssertEqual(searcher.results.first?.street, "79 MacDougal St", "the last places stay while the next search runs")
        searcher.showSpots([])
        XCTAssertEqual(searcher.results.map(\.name), ["Dantes"], "nothing found: the suggestions show")
    }

    func testTypingFastSearchesOnlyTheLastText() async {
        let finder = RecordingFinder(places: [dante("79 MacDougal St", lat: 40.73)])
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: finder, spotDebounce: 100_000_000)
        searcher.update(query: "Da")
        searcher.update(query: "Dan")
        searcher.update(query: "Dante")
        await settle { !searcher.results.isEmpty }
        XCTAssertEqual(finder.queries, ["Dante"], "one search per pause in typing")
    }

    func testClearingTheFieldDropsALateAnswer() async {
        let finder = RecordingFinder(places: [dante("79 MacDougal St", lat: 40.73)])
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: finder, spotDebounce: 50_000_000)
        searcher.update(query: "Dante")
        searcher.update(query: "")
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(searcher.results.isEmpty)
        XCTAssertTrue(finder.queries.isEmpty, "the cleared field's search never ran")
        searcher.showSpots([dante("79 MacDougal St", lat: 40.73)])
        XCTAssertTrue(searcher.results.isEmpty, "an answer after clearing doesn't reopen the list")
    }

    func testOtherSearchesDontRunTheMapSearch() {
        // Want to try and Edit night keep the completer only.
        let searcher = VenueSearcher(completer: FakeCompleter())
        searcher.update(query: "Dante")
        searcher.showSuggestions([suggestion("Dante")])
        XCTAssertEqual(searcher.results.map(\.name), ["Dante"])
        XCTAssertNil(searcher.results.first?.latitude)
    }

    func testAPickedMapPlaceNeedsNoSecondLookup() async {
        let searcher = VenueSearcher(completer: FakeCompleter())
        let place = dante("79 MacDougal St", lat: 40.73)
        let full = await searcher.resolve(place)
        XCTAssertEqual(full.latitude, place.latitude)
        XCTAssertTrue(full.resolved)
        var stop = StopDraft(tmpId: "t1", name: "Dante", category: .drinks, highlight: false, pending: true,
                             timeMinutes: 19 * 60)
        stop.apply(full, chosen: .drinks, typed: false)
        XCTAssertFalse(stop.pending)
        XCTAssertEqual(stop.latitude, 40.73)
        XCTAssertEqual(stop.area, "New York, NY")
    }

    func testMapSpotCarriesTheAddress() {
        let spot = dante("79 MacDougal St", lat: 40.73).mapSpot
        XCTAssertEqual(spot.street, "79 MacDougal St")
        XCTAssertEqual(spot.neighborhood, "Greenwich Village")
        XCTAssertEqual(spot.area, "New York, NY")
        XCTAssertTrue(spot.isPinned)
        XCTAssertFalse(suggestion("Dante").mapSpot.isPinned)
    }

    func testScreenshotFixtureIsThreeDantes() {
        let model = StopSearchMapModel(spots: StopSearchMapShot.dantes.map(\.mapSpot), selected: 1)
        XCTAssertEqual(model.numbers, [1, 2, 3])
        XCTAssertEqual(Set(StopSearchMapShot.dantes.map(\.name)), ["Dante"])
        XCTAssertEqual(model.selectedSpot?.street, "551 Hudson St")
    }

    // MARK: Kept to the night's city

    private let newYorkNight = PlaceSearchCity(area: "New York, NY", latitude: 40.7288, longitude: -74.0018)!

    private func place(_ name: String, _ area: String, _ lat: Double, _ lng: Double) -> PlaceResult {
        PlaceResult(name: name, category: .drinks, tag: "Bar", area: area, price: nil, completion: nil,
                    latitude: lat, longitude: lng, lat: lat, lng: lng, resolved: true)
    }

    /// "Search another place" listed places in other cities.
    func testResultsOutsideTheNightsCityNeverShow() async {
        let finder = RecordingFinder(places: [place("Dante", "Los Angeles, CA", 34.07, -118.40),
                                              dante("79 MacDougal St", lat: 40.73),
                                              place("Dante", "Brooklyn, NY", 40.7170, -73.9560),
                                              place("Dante", "Hoboken, NJ", 40.7440, -74.0290)])
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: finder, spotDebounce: 0)
        searcher.look(in: .night(newYorkNight))
        searcher.update(query: "Dante")
        var away = suggestion("Dante"), here = suggestion("Dante NYC")
        away.street = "9500 Wilshire Blvd, Beverly Hills, CA 90212, United States"
        here.street = "79 MacDougal St, New York, NY 10012, United States"
        searcher.showSuggestions([away, here])
        XCTAssertEqual(searcher.results.map(\.name), ["Dante NYC"], "suggestions are kept to the city too")
        await settle { searcher.results.count == 2 }
        XCTAssertEqual(searcher.results.map(\.area), ["New York, NY", "Brooklyn, NY"])
        XCTAssertEqual(finder.scopes, [.night(newYorkNight)], "and the map search is asked about the city")
    }

    func testNothingInTheCitySaysSoOnceBothSearchesAnswered() {
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: RecordingFinder(places: []))
        searcher.look(in: .night(newYorkNight))
        searcher.update(query: "Franklin")
        searcher.showSuggestions([])
        XCTAssertFalse(searcher.foundNothing, "the map search is still out")
        searcher.showSpots([place("Franklin", "Austin, TX", 30.2701, -97.7313)])
        XCTAssertTrue(searcher.results.isEmpty)
        XCTAssertTrue(searcher.foundNothing)
        XCTAssertFalse(searcher.hasError, "search worked")
        searcher.update(query: "Franklins")
        XCTAssertFalse(searcher.foundNothing)
    }

    func testWithNoCityEveryPlaceShows() {
        let searcher = VenueSearcher(completer: FakeCompleter(), spotFinder: RecordingFinder(places: []))
        searcher.update(query: "Franklin")
        searcher.showSpots([place("Franklin", "Austin, TX", 30.2701, -97.7313), dante("79 MacDougal St", lat: 40.73)])
        XCTAssertEqual(searcher.results.count, 2)
    }

    // MARK: The Rank bar and the keyboard

    private typealias Screen = ScreenWithActions<EmptyView, EmptyView>

    func testBarHidesOnlyWhileTheKeyboardIsUp() {
        XCTAssertTrue(Screen.showsPinnedActions(keyboardHeight: 0, hidesWithKeyboard: true),
                      "keyboard down: the bar is always there")
        XCTAssertFalse(Screen.showsPinnedActions(keyboardHeight: 336, hidesWithKeyboard: true))
        XCTAssertTrue(Screen.showsPinnedActions(keyboardHeight: 336, hidesWithKeyboard: false),
                      "other screens keep their bar")
        XCTAssertTrue(Screen.showsPinnedActions(keyboardHeight: 55, hidesWithKeyboard: true),
                      "a hardware keyboard's shortcuts bar isn't a keyboard")
    }

    func testKeyboardHeightFromItsFrame() {
        XCTAssertEqual(Screen.keyboardHeight(endFrame: CGRect(x: 0, y: 516, width: 393, height: 336), screenHeight: 852), 336)
        // Hiding: the end frame is below the screen.
        XCTAssertEqual(Screen.keyboardHeight(endFrame: CGRect(x: 0, y: 852, width: 393, height: 336), screenHeight: 852), 0)
        XCTAssertEqual(Screen.keyboardHeight(endFrame: .zero, screenHeight: 852), 0)
    }
}
