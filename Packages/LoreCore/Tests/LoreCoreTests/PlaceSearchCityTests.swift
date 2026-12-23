import XCTest
@testable import LoreCore

/// "Search another place" stays in the night's city (`PlaceSearchCity`, `PlaceSearchScope`).
final class PlaceSearchCityTests: XCTestCase {
    private typealias Spot = StopSearchMapModel.Spot

    private func at(_ area: String?, _ lat: Double?, _ lng: Double?, name: String = "Dante") -> Spot {
        Spot(name: name, area: area, latitude: lat, longitude: lng)
    }
    /// A bare suggestion: only an address in words.
    private func suggestion(_ address: String?) -> Spot { Spot(name: "Dante", street: address) }

    private var village: Spot { at("New York, NY", 40.7288, -74.0018) }
    private var austin: Spot { at("Austin, TX", 30.2672, -97.7431) }
    private func city(_ spot: Spot) throws -> PlaceSearchCity { try XCTUnwrap(PlaceSearchCity(spot)) }

    // MARK: New York

    private var boroughs: [Spot] {
        [village, at("Manhattan, NY", 40.8116, -73.9465), at("Brooklyn, NY", 40.7170, -73.9560),
         at("Queens, NY", 40.7498, -73.8628), at("Bronx, NY", 40.8545, -73.8885), at("The Bronx, NY", 40.8168, -73.9187),
         at("Staten Island, NY", 40.6437, -74.0736)]
    }

    func testEveryBoroughIsInNewYorkWhicheverOneTheNightWasIn() throws {
        for home in boroughs {
            let city = try city(home)
            XCTAssertTrue(city.isNewYork, "\(home)")
            XCTAssertEqual(city.name, "New York")
            for place in boroughs { XCTAssertTrue(city.contains(place), "\(place) from \(home)") }
        }
    }

    /// Apple's city line for a place in Queens is its neighborhood.
    func testNeighborhoodCityLinesAreInNewYork() throws {
        let nyc = try city(village)
        for place in [at("Astoria, NY", 40.7644, -73.9235), at("Long Island City, NY", 40.7447, -73.9485),
                      at("Flushing, NY", 40.7596, -73.8301), at("Far Rockaway, NY", 40.6054, -73.7553),
                      at("Bushwick, NY", 40.7050, -73.9220), at("Tottenville, NY", 40.5083, -74.2355),
                      at("Bayside, NY", 40.7638, -73.7698), at("Breezy Point, NY", 40.5566, -73.9276),
                      at("Riverdale, NY", 40.9005, -73.9067), at(nil, 40.7061, -73.9969), at("NY", 40.7829, -73.9654)] {
            XCTAssertTrue(nyc.contains(place), "\(place)")
        }
    }

    func testOverTheLineIsNotNewYork() throws {
        let nyc = try city(village)
        for place in [at("Hoboken, NJ", 40.7440, -74.0290), at("Jersey City, NJ", 40.7178, -74.0431),
                      at("Bayonne, NJ", 40.6687, -74.1143), at("Weehawken, NJ", 40.7695, -74.0204),
                      at("Yonkers, NY", 40.9312, -73.8988), at("Mount Vernon, NY", 40.9126, -73.8371),
                      at("Great Neck, NY", 40.7870, -73.7265), at("Valley Stream, NY", 40.6643, -73.7085),
                      at("Buffalo, NY", 42.8864, -78.8784), austin, at("Los Angeles, CA", 34.0522, -118.2437),
                      at("London, United Kingdom", 51.5074, -0.1278), at(nil, 40.7440, -74.0290)] {
            XCTAssertFalse(nyc.contains(place), "\(place)")
            XCTAssertFalse(try city(place).contains(village), "\(place)")
        }
    }

    /// "Brooklyn" is also in Michigan, and "Manhattan" in Kansas.
    func testABoroughsNameInAnotherStateIsAnotherCity() throws {
        let nyc = try city(village)
        XCTAssertFalse(nyc.contains(at("Brooklyn, MI", 42.1059, -84.2483)))
        XCTAssertFalse(nyc.contains(at("Manhattan, KS", 39.1836, -96.5717)))
        XCTAssertFalse(nyc.contains(at("Manhattan, KS", nil, nil)))
        XCTAssertTrue(nyc.contains(at("Brooklyn, NY", nil, nil)), "no coordinate: the name is enough")
    }

    // MARK: Suggestions, which only have an address

    func testSuggestionsAreReadByTheirAddress() throws {
        let nyc = try city(village)
        for address in ["79 MacDougal St, New York, NY 10012, United States", "Brooklyn, NY, United States",
                        "30-01 Steinway St, Astoria, NY  11103, United States", "New York, NY", "Bronx, New York",
                        "1 Bay St, Staten Island, NY"] {
            XCTAssertTrue(nyc.contains(suggestion(address)), address)
        }
        for address in ["9500 Wilshire Blvd, Beverly Hills, CA 90212, United States", "100 Main St, Brooklyn, MI, United States",
                        "1300 New York Ave NW, Washington, DC 20005, United States", "Hoboken, NJ", "New York Ave", "", nil] {
            XCTAssertFalse(nyc.contains(suggestion(address)), address ?? "nil")
        }
    }

    func testSuggestionsElsewhere() throws {
        XCTAssertTrue(try city(austin).contains(suggestion("900 E 11th St, Austin, TX 78702, United States")))
        XCTAssertFalse(try city(austin).contains(suggestion("5 Main St, Austin, MN 55912, United States")))
        let paris = try city(at("Paris, France", 48.8566, 2.3522))
        XCTAssertTrue(paris.contains(suggestion("10 Rue de Rivoli, 75004 Paris, France")))
        XCTAssertFalse(paris.contains(suggestion("4 Rue Mercière, 69002 Lyon, France")))
        let london = try city(at("London, United Kingdom", 51.5074, -0.1278))
        XCTAssertTrue(london.contains(suggestion("8 Dean Street, London, W1D 3RX, England")))
    }

    // MARK: Other cities

    func testAnotherCityKeepsToItsOwnName() throws {
        let austinCity = try city(austin)
        XCTAssertFalse(austinCity.isNewYork)
        XCTAssertTrue(austinCity.contains(at("Austin, TX", 30.40, -97.72)))
        XCTAssertFalse(austinCity.contains(at("Round Rock, TX", 30.5083, -97.6789)))
        XCTAssertFalse(austinCity.contains(at("Austin, MN", 43.6666, -92.9746)))
        XCTAssertFalse(austinCity.contains(village))
        XCTAssertTrue(try city(at("São Paulo, Brazil", -23.55, -46.63)).contains(at("Sao Paulo, Brazil", -23.56, -46.66)))
        // One country, two towns with one name.
        XCTAssertFalse(try city(at("Newport, United Kingdom", 51.5842, -2.9977))
            .contains(at("Newport, United Kingdom", 50.7010, -1.2883)))
    }

    /// Apple's line there is a suburb or a ward, so the next one over is still the same city.
    func testSuburbNamedCitiesGoByDistance() throws {
        let shibuya = try city(at("Shibuya, Japan", 35.6595, 139.7005))
        XCTAssertTrue(shibuya.contains(at("Shinjuku, Japan", 35.6938, 139.7034)))
        XCTAssertFalse(shibuya.contains(at("Osaka, Japan", 34.6937, 135.5023)))
        let surryHills = try city(at("Surry Hills, NSW", -33.8861, 151.2111))
        XCTAssertTrue(surryHills.contains(at("Newtown, NSW", -33.8981, 151.1748)))
        XCTAssertFalse(surryHills.contains(at("Melbourne, VIC", -37.8136, 144.9631)))
    }

    func testAStopWithNoCityLineGoesByDistance() throws {
        let nameless = try city(at(nil, 30.2672, -97.7431))
        XCTAssertNil(nameless.name)
        XCTAssertTrue(nameless.contains(at("Austin, TX", 30.25, -97.75)))
        XCTAssertFalse(nameless.contains(at("San Antonio, TX", 29.4241, -98.4936)))
        XCTAssertFalse(nameless.contains(suggestion("900 E 11th St, Austin, TX")), "nothing to check it against")
    }

    // MARK: The night's city

    func testTheStopBeingReplacedSaysWhere() {
        let night = [village, village, austin]
        XCTAssertEqual(PlaceSearchCity.ofNight(night, replacing: austin)?.name, "Austin")
        XCTAssertEqual(PlaceSearchCity.ofNight(night)?.name, "New York")
        // Someone's place has no spot (0,0) and no city line: the rest of the night says.
        XCTAssertEqual(PlaceSearchCity.ofNight(night, replacing: at(nil, 0, 0))?.name, "New York")
    }

    func testMostOfTheNightWinsAcrossBoroughs() {
        let night = [austin, at("Brooklyn, NY", 40.7170, -73.9560), at("Astoria, NY", 40.7644, -73.9235)]
        XCTAssertEqual(PlaceSearchCity.ofNight(night)?.name, "New York")
        XCTAssertEqual(PlaceSearchCity.ofNight([austin, village])?.name, "Austin", "a tie goes to the earlier stop")
    }

    func testANightThatSaysNothingHasNoCity() {
        XCTAssertNil(PlaceSearchCity.ofNight([]))
        XCTAssertNil(PlaceSearchCity.ofNight([at(nil, nil, nil), at("", 0, 0), at(nil, .nan, 200)]))
    }

    // MARK: What shows

    private func filtered(_ places: [Spot], _ scope: PlaceSearchScope) -> [Spot] { scope.filter(places) { $0 } }

    func testANightsSearchNeverShowsAnotherCity() throws {
        let scope = PlaceSearchScope(night: try city(village), userLatitude: 30.2672, userLongitude: -97.7431)
        XCTAssertTrue(scope.isStrict)
        let brooklyn = at("Brooklyn, NY", 40.7170, -73.9560)
        XCTAssertEqual(filtered([austin, brooklyn, village], scope), [brooklyn, village], "in the order they came")
        XCTAssertEqual(filtered([austin], scope), [], "even when there's nothing else, and wherever the phone is")
        XCTAssertEqual(scope.nothingFoundLine, "Nothing by that name in New York. Tap + to add it anyway.")
    }

    /// No stop yet: the phone's spot is only a guess, so a trip's first stop can still be found.
    func testAroundYouWinsButDoesntHideATrip() {
        let scope = PlaceSearchScope(night: nil, userLatitude: 40.7288, userLongitude: -74.0018)
        XCTAssertFalse(scope.isStrict)
        XCTAssertEqual(scope.city?.name, "New York")
        XCTAssertEqual(filtered([austin, village], scope), [village])
        XCTAssertEqual(filtered([austin], scope), [austin])
    }

    func testAPickedSuggestionIsntSwappedForOneNearby() throws {
        let around = PlaceSearchScope(night: nil, userLatitude: 40.7288, userLongitude: -74.0018)
        XCTAssertEqual(filtered([austin, village], around.forPicked), [austin, village], "the one tapped stays first")
        let night = PlaceSearchScope(night: try city(village))
        XCTAssertEqual(night.forPicked, night, "a night's search still ends up in its city")
    }

    func testWithNothingToGoByEverythingShows() {
        for scope in [PlaceSearchScope(night: nil), PlaceSearchScope(night: nil, userLatitude: 0, userLongitude: 0)] {
            XCTAssertEqual(scope, .anywhere)
            XCTAssertNil(scope.city)
            XCTAssertEqual(filtered([austin, village], scope), [austin, village])
        }
    }

    // MARK: Regions

    func testNewYorkIsSearchedWholeAndTheMapSitsOnTheStop() throws {
        let brooklyn = try city(at("Brooklyn, NY", 40.6782, -73.9442))
        let search = try XCTUnwrap(brooklyn.searchRegion)
        for place in boroughs {
            XCTAssertLessThanOrEqual(abs(try XCTUnwrap(place.latitude) - search.centerLatitude), search.latitudeDelta / 2)
            XCTAssertLessThanOrEqual(abs(try XCTUnwrap(place.longitude) - search.centerLongitude), search.longitudeDelta / 2)
        }
        XCTAssertEqual(brooklyn.mapRegion?.centerLatitude, 40.6782)
        XCTAssertNotNil(try city(at("New York, NY", nil, nil)).mapRegion, "New York has a middle to fall back on")
        XCTAssertNil(try city(at("Austin, TX", nil, nil)).mapRegion)
        XCTAssertNil(try city(at("Austin, TX", nil, nil)).searchRegion)
        XCTAssertEqual(try XCTUnwrap(try city(austin).searchRegion).centerLatitude, 30.2672)
    }
}
