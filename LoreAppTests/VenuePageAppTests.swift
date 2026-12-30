import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Venue pages and "Loved this week" on the app side: hidden until the server has them, whose photos a
/// venue's page shows, and what is sent. Offline.
@MainActor
final class VenuePageAppTests: XCTestCase {
    private struct Offline: Error {}

    private var session: TestSession!
    private let place = PlaceRef(name: "Juniper Room", latitude: 40.7352, longitude: -74.0021)
    private let juniper = VenueInfo(id: "v1", name: "Juniper Room", latitude: 40.7352, longitude: -74.0021,
                                    photoPaths: ["v1/1.jpg", "v1/2.jpg"], hours: ["Every day, 5 PM to 2 AM"],
                                    booking: "https://example.com/book")

    override func setUp() async throws { session = .signedIn("55555555-5555-4555-8555-555555555556") }

    override func tearDown() async throws {
        StubNetwork.stop()
        session.end()
    }

    private func store(_ venues: [VenueInfo]) -> VenueStore {
        let store = VenueStore()
        store.fetch = { venues }
        store.fetchPairs = { _ in [PopularSpotRow(name: "Smalls", latitude: 40.7343, longitude: -74.0027)] }
        store.sign = { paths in Dictionary(uniqueKeysWithValues: paths.map { ($0, "file:///no-such-photo/\($0)") }) }
        return store
    }

    // MARK: The server

    func testNoVenuesWhileTheTableIsMissing() async throws {
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/venues" ? (404, #"{"code":"PGRST205","message":"Could not find the table"}"#) : (204, "")
        }
        let venues = try await SupabaseAPI.shared.fetchVenues()
        XCTAssertEqual(venues, [])
    }

    func testAskingForVenuesDoesntSayWhichPlace() async throws {
        StubNetwork.start { _ in
            (200, #"[{"id":"v1","name":"Juniper Room","latitude":40.7352,"longitude":-74.0021,"photo_paths":["v1/1.jpg"],"hours":[]}]"#)
        }
        let venues = try await SupabaseAPI.shared.fetchVenues()
        XCTAssertEqual(venues.map(\.name), ["Juniper Room"])
        XCTAssertEqual(StubNetwork.requests.filter { $0.path == "/rest/v1/venues" }.count, 1)
    }

    /// Without `city_pulse`, the other layers land as before. It's asked with a neighborhood's middle.
    func testNoLovedRowWhileTheFunctionIsMissing() async {
        StubNetwork.start { rq in
            rq.url?.path == "/rest/v1/rpc/city_pulse" ? (404, #"{"code":"PGRST202","message":"Could not find the function"}"#)
                : rq.url?.path == "/rest/v1/rpc/popular_spots"
                ? (200, #"[{"name":"Smalls","area":null,"category":"Drinks","latitude":40.734,"longitude":-74.003}]"#) : (200, "[]")
        }
        let modules = await SupabaseAPI.shared.fetchExploreModules(center: ExploreCoordinate(latitude: 40.7361, longitude: -74.0052))
        XCTAssertNil(modules.loved)
        XCTAssertEqual(modules.hotPlaces.map(\.name), ["Smalls"])
        let sent = StubNetwork.requests.first { $0.path == "/rest/v1/rpc/city_pulse" }?.json as? [String: Any]
        let middle = ExploreServerRequest.coordinate(ExploreNeighbourhoods.newYork[0].center)
        XCTAssertEqual(sent?["p_lat"] as? Double, middle.lat)
        XCTAssertEqual(sent?["p_lng"] as? Double, middle.lng)
    }

    // MARK: The store

    func testAFailedReadKeepsTheVenuesAndSigningOutDropsThem() async {
        let store = store([juniper])
        await store.refresh()
        XCTAssertEqual(store.venue(for: place)?.id, "v1")
        await store.loadPairs(of: juniper)
        XCTAssertEqual(store.pairs["v1"]?.map(\.name), ["Smalls"])
        store.fetch = { throw Offline() }
        await store.refresh()
        XCTAssertEqual(store.venues.count, 1)
        store.clear()
        XCTAssertNil(store.venue(for: place))
        XCTAssertTrue(store.pairs.isEmpty)
        await store.refresh()
        XCTAssertTrue(store.venues.isEmpty)
    }

    // MARK: The page

    /// A friend's night there, with two photos of theirs.
    private func nights() -> PlaceNightsStore {
        let store = PlaceNightsStore()
        let night = PlaceNight(id: "n1", owner: PlaceNight.Owner(id: "sam", name: "Sam"), title: "One round", date: "2026-12-05",
                               stops: [PlaceStop(stopId: nil, order: 0, name: "Juniper Room", latitude: 40.7352, longitude: -74.0021)])
        store.fetchFriends = { [night] }
        store.fetchPhotos = { _ in (1...3).map { PlacePhotoRow(nightId: "n1", stopId: nil, url: "sam-\($0)") } }
        store.fetchStops = { _ in [] }
        store.sign = { stored in Dictionary(uniqueKeysWithValues: stored.map { ($0, "file:///no-such-photo/\($0)") }) }
        store.me = { "me" }
        return store
    }

    private func labels(_ venues: VenueStore) async throws -> [String] {
        // Read first, as the page's own task does: the elements are read before it could answer.
        let placeNights = nights()
        await placeNights.refresh()
        let wantToTry = WantToTryModel()
        wantToTry.fetch = { [] }
        let lists = UserListsModel()
        lists.live = false
        let page = PlaceSheet(place: place, model: AppModel(), isPresented: .constant(true), wantToTry: wantToTry,
                              lists: lists, placeNights: placeNights, venues: venues)
        var found: [String] = []
        try ScreenElements.read(page) { found = ScreenElements.labels($0) }
        return found
    }

    func testAVenuesPageHasItsDetailsAndYourFriendsNightStays() async throws {
        let store = store([juniper])
        await store.refresh()
        let found = try await labels(store)
        XCTAssertTrue(found.contains("Book a table"), "\(found)")
        XCTAssertTrue(found.contains("Every day, 5 PM to 2 AM"), "\(found)")
        XCTAssertTrue(found.contains(VenuePage.sourceLine(juniper)), "\(found)")
        XCTAssertTrue(found.contains { $0.contains("One round") && $0.contains("Sam") }, "\(found)")
    }

    func testAVenuesPageNeverShowsAGuestsPhoto() {
        let sams = ["sam-1", "sam-2", "sam-3"]
        let files = ["v1/1.jpg": "one", "v1/2.jpg": "two"]
        XCTAssertEqual(PlacePageView.topPhotos(juniper, files: files, guests: sams), ["one", "two"])
        XCTAssertEqual(PlacePageView.topPhotos(juniper, files: [:], guests: sams), [], "none of its own loaded: the map")
        XCTAssertEqual(PlacePageView.topPhotos(juniper, files: nil, guests: sams), [], "still loading")
        XCTAssertEqual(PlacePageView.topPhotos(nil, files: nil, guests: sams), sams, "any other place")
    }

    func testAnyOtherPlaceIsAsItWas() async throws {
        let store = store([])
        await store.refresh()
        let found = try await labels(store)
        XCTAssertTrue(found.contains(PlacePage.mapsTitle), "\(found)")
        for title in [VenuePage.hoursTitle, VenuePage.goesWithTitle, "Book a table"] {
            XCTAssertFalse(found.contains(title), "\(title): \(found)")
        }
    }
}
