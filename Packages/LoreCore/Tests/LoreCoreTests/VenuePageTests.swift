import XCTest
@testable import LoreCore

/// Venue pages: reading a row, which place it belongs to, and what shows.
final class VenuePageTests: XCTestCase {
    private let juniper = VenueInfo(id: "v1", name: "Juniper Room", latitude: 40.7340, longitude: -74.0030,
                                    applePlaceId: "I1", booking: "https://juniper.example/book")

    private func row(_ name: String, _ lat: Double? = 40.7330, _ lng: Double? = -74.0034, area: String? = "New York, NY") -> PopularSpotRow {
        PopularSpotRow(name: name, area: area, category: "Drinks", latitude: lat, longitude: lng)
    }

    func testAVenueIsItsNameNearItsSpot() {
        func found(_ place: PlaceRef) -> String? { VenuePage.venue(for: place, in: [juniper])?.id }
        XCTAssertEqual(found(PlaceRef(name: "juniper  room", latitude: 40.7345, longitude: -74.0031)), "v1")
        XCTAssertEqual(found(PlaceRef(name: "Renamed since", placeId: "I1")), "v1", "the same Apple Maps place")
        XCTAssertNil(found(PlaceRef(name: "Juniper Room")), "a name alone could be another bar")
        XCTAssertNil(found(PlaceRef(name: "Juniper Room", latitude: 40.7200, longitude: -73.9900)), "another branch")
        XCTAssertNil(found(PlaceRef(name: "Dante", latitude: 40.7340, longitude: -74.0030)), "next door")
        XCTAssertNil(found(PlaceRef(name: "Juniper Room", latitude: 40.7340, longitude: -74.0030, isPrivate: true)), "someone's home")
    }

    func testTheNearerOfTwoWithOneName() {
        let other = VenueInfo(id: "v2", name: "Juniper Room", latitude: 40.7349, longitude: -74.0030)
        let place = PlaceRef(name: "Juniper Room", latitude: 40.7348, longitude: -74.0030)
        XCTAssertEqual(VenuePage.venue(for: place, in: [juniper, other])?.id, "v2")
    }

    func testARowFromTheServerKeepsOnlyWhatIsSafe() throws {
        let json = """
        [{"id":"v1","name":"Juniper Room","latitude":40.734,"longitude":-74.003,"apple_place_id":null,"logo_path":null,
          "photo_paths":["v1/1.jpg","v1/2.jpg"],"hours":["  Every day, 5 PM to 2 AM ",""],
          "website_url":"javascript:alert(1)","booking_url":"http://plain.example","instagram":"a/../b"}]
        """
        let venue = try XCTUnwrap(ExploreServerData.rows(VenueInfo.self, from: Data(json.utf8)).first)
        XCTAssertEqual(venue.photoPaths, ["v1/1.jpg", "v1/2.jpg"])
        XCTAssertEqual(venue.hours, ["Every day, 5 PM to 2 AM"])
        XCTAssertEqual(VenuePage.links(venue), [], "only https links, and a real Instagram name")
        XCTAssertEqual(ExploreServerData.rows(VenueInfo.self, from: Data(#"[{"id":"v2"}]"#.utf8)), [], "half a row is skipped")
    }

    func testLinksInOrder() {
        let all = VenueInfo(id: "v", name: "J", latitude: 1, longitude: 1, website: "https://a.example",
                            booking: "https://b.example", instagram: "juniper.room")
        XCTAssertEqual(VenuePage.links(all).map(\.title), ["Book a table", "Website", "Instagram"])
        XCTAssertEqual(VenuePage.links(all).last?.url.absoluteString, "https://www.instagram.com/juniper.room/")
        XCTAssertEqual(VenuePage.links(juniper).map(\.title), ["Book a table"])
    }

    func testGoesWithIsThreeOtherPlacesEachOnce() {
        let rows = [row("Juniper Room", 40.7340, -74.0030), row("Bar Pisellino"), row("bar pisellino"), row("No spot", nil, nil),
                    row("Smalls", 40.7346, -74.0027), row("Dante", 40.7289, -74.0016), row("Employees Only", 40.7334, -74.0061)]
        let pairs = VenuePage.goesWith(rows, venue: juniper)
        XCTAssertEqual(pairs.map(\.name), ["Bar Pisellino", "Smalls", "Dante"])
        XCTAssertEqual(pairs.first?.area, "West Village", "the neighborhood, not the city the server has")
        XCTAssertTrue(VenuePage.goesWith([], venue: juniper).isEmpty)
    }

    // MARK: City pulse

    private var westVillage: ExploreNeighbourhood { ExploreNeighbourhoods.newYork[0] }

    func testLovedThisWeekNamesTheNeighborhoodAndOnlyItsPlaces() {
        let rows = [row("Cobble spot", 40.6860, -73.9960), row("Bar Pisellino"), row("Bar Pisellino"), row("No spot", nil, nil),
                    row("Smalls", 40.7346, -74.0027), row("Employees Only", 40.7334, -74.0061), row("Fourth", 40.7350, -74.0040)]
        let pulse = CityPulse.make(rows, in: westVillage)
        XCTAssertEqual(pulse?.title, "Loved this week in the West Village")
        XCTAssertEqual(pulse?.places.map(\.name), ["Bar Pisellino", "Smalls", "Employees Only"])
    }

    func testNoRowWithoutEnoughBehindIt() {
        XCTAssertNil(CityPulse.make([], in: westVillage))
        XCTAssertNil(CityPulse.make([row("Cobble spot", 40.6860, -73.9960)], in: westVillage), "loved, but somewhere else")
        XCTAssertNil(CityPulse.neighborhood(near: ExploreCoordinate(latitude: 41.5, longitude: -72)), "nowhere with a name")
        XCTAssertEqual(CityPulse.neighborhood(near: ExploreCoordinate(latitude: 40.7340, longitude: -74.0040))?.name, "West Village")
    }

    /// The copy never says how many, who, or that anything is on now.
    func testNoCountsAndNothingLive() {
        let pulse = CityPulse.make([row("Smalls", 40.7346, -74.0027)], in: westVillage)
        for line in [pulse?.title ?? "", VenuePage.goesWithTitle, VenuePage.sourceLine(juniper)] {
            XCTAssertNil(line.range(of: "[0-9]|tonight|right now|people|most", options: [.regularExpression, .caseInsensitive]), line)
        }
    }

    /// Following the area keeps the row: it is already only that neighborhood's.
    func testTheAreaKeepsThePulse() {
        let pulse = CityPulse.make([row("Smalls", 40.7346, -74.0027)], in: westVillage)
        XCTAssertEqual(ExploreHome.manhattan.reach.layers(ExploreServerModules(loved: pulse)).loved, pulse)
        let far = ExploreReach(center: ExploreCoordinate(latitude: 41.5, longitude: -72), boroughs: [],
                               spots: [ExploreCoordinate(latitude: 41.5, longitude: -72)])
        XCTAssertNil(far.layers(ExploreServerModules(loved: pulse)).loved, "somewhere else now")
    }
}
