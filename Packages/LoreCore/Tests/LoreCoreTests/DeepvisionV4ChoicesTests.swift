import XCTest
@testable import LoreCore

/// The morning draft's tied bars, nights spent at homes, and the choices a stop keeps once it's
/// someone's place. Made-up places on a made-up block.
final class DeepvisionV4ChoicesTests: XCTestCase {
    private let cal = storedDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }
    private let lat = 40.7290, lon = -74.0010

    private func bar(_ name: String, north: Double) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: name, category: .drinks, latitude: lat + north / 111_320, longitude: lon)
    }
    private func visit(_ minutes: Int = 90) -> DraftStop {
        DraftStop(source: .visit, arrival: at(22), departure: at(22).addingTimeInterval(Double(minutes) * 60),
                  latitude: lat, longitude: lon, accuracy: 12)
    }
    private var photoStop: DraftStop {
        DraftStop(source: .photos, arrival: at(22), departure: at(22, 40), latitude: lat, longitude: lon,
                  photoIds: ["1", "2", "3"], accuracy: 12)
    }
    private var tied: [DraftPlaceCandidate] { [bar("Copper Still", north: 12), bar("Night Owl", north: -13)] }

    // MARK: Tied bars

    func testTiedBarsShowTheChoicesInsteadOfOneBeingPicked() throws {
        for stop in [visit(), photoStop] {
            let match = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: tied, calendar: cal))
            XCTAssertTrue(match.isTied)
            XCTAssertFalse(match.isStrong)
            XCTAssertEqual(Set(match.unsureOptions.map(\.place.name)), ["Copper Still", "Night Owl"])
            let assessed = NightDraftRules.assess([stop], matches: [match])
            XCTAssertTrue(assessed.offers, "a tie alone still drafts: the picker is the point")
            XCTAssertEqual(assessed.stops.map(\.isSure), [false])
            XCTAssertEqual(assessed.stops.map(\.isSomeonesPlace), [false])
        }
    }

    func testThreeTiedBarsOfferAllThree() throws {
        let match = try XCTUnwrap(NightDraftRules.pickVenue(
            for: visit(), candidates: tied + [bar("Halyard Room", north: 14)], calendar: cal))
        XCTAssertEqual(match.unsureOptions.count, 3)
    }

    func testAClearWinnerIsStillPicked() throws {
        for candidates in [[bar("Copper Still", north: 3)], [bar("Copper Still", north: 3), bar("Night Owl", north: 70)]] {
            let match = try XCTUnwrap(NightDraftRules.pickVenue(for: visit(), candidates: candidates, calendar: cal))
            XCTAssertEqual(match.place.name, "Copper Still")
            XCTAssertFalse(match.isTied)
            XCTAssertTrue(match.isStrong)
            XCTAssertEqual(match.unsureOptions, [])
            XCTAssertTrue(NightDraftRules.isSure(visit(), match: match))
        }
    }

    func testABarYouPickedHereBeforeSettlesATie() throws {
        let history = PlaceHistory(logged: [], corrections: [PlaceCorrection(
            latitude: lat, longitude: lon,
            place: KnownPlace(name: "Night Owl", category: .drinks, latitude: tied[1].latitude, longitude: tied[1].longitude),
            pickedAt: at(12))])
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: visit(), candidates: tied, calendar: cal,
                                                            history: history))
        XCTAssertEqual(match.place.name, "Night Owl")
        XCTAssertFalse(match.isTied)
        XCTAssertTrue(match.isStrong)
    }

    /// A tie at a stop too short to count doesn't make a draft on its own.
    func testAShortTiedVisitAloneIsNotOffered() throws {
        let stop = visit(10)
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: tied, calendar: cal))
        XCTAssertFalse(NightDraftRules.assess([stop], matches: [match]).offers)
    }

    // MARK: Nights at someone's place

    func testANightOnlyAtHomesIsOfferedAsSomeonesPlaceAndAsked() {
        for stop in [visit(), photoStop] {
            let assessed = NightDraftRules.assess([stop], matches: [nil])
            XCTAssertTrue(assessed.offers)
            XCTAssertEqual(assessed.stops.map(\.isSomeonesPlace), [true])
            XCTAssertEqual(assessed.stops.map(\.isSure), [false])
        }
    }

    func testEveryStopOfSuchANightIsSomeonesPlace() {
        let assessed = NightDraftRules.assess([visit(), visit(10)], matches: [nil, nil])
        XCTAssertEqual(assessed.stops.map(\.isSomeonesPlace), [true, true], "no short stop takes a street's name")
    }

    func testAShortStopARideOrAPlanIsNotANightAtSomeonesPlace() {
        XCTAssertFalse(NightDraftRules.assess([visit(10)], matches: [nil]).offers)
        XCTAssertFalse(NightDraftRules.assess([photoStop], matches: [nil], transit: [.doubtful]).offers)
        var planned = visit()
        planned.eventName = "Dante"
        XCTAssertFalse(NightDraftRules.assess([planned], matches: [nil]).offers)
        XCTAssertFalse(NightDraftRules.assess([], matches: []).offers)
    }

    func testANightWithABarIsAsBefore() throws {
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: visit(), candidates: [bar("Copper Still", north: 3)],
                                                            calendar: cal))
        let assessed = NightDraftRules.assess([visit(), visit()], matches: [match, nil])
        XCTAssertEqual(assessed.stops.map(\.isSomeonesPlace), [false, false])
    }

    // MARK: Switching back

    private let home = DraftPlaceCandidate(name: "Sam's place", category: .other, latitude: 0, longitude: 0,
                                           subtype: PrivatePlace.subtype)

    func testSomeonesPlaceKeepsTheChoicesThatWereOffered() {
        let options = (tied + [bar("Halyard Room", north: 30)]).map { DeepvisionOption(place: $0) }
        let kept = PlaceChoices.keptForSomeonesPlace(options: options, current: tied[0],
                                                     alternatives: [tied[1], home])
        XCTAssertEqual(kept.options, options)
        XCTAssertEqual(kept.alternatives, tied, "the place it was first, and never someone's place")
    }

    func testWithNoChoicesOfferedTheOldPlaceAndTheNextBestAre() {
        let others = (1...4).map { bar("Bar \($0)", north: Double($0) * 20) }
        let kept = PlaceChoices.keptForSomeonesPlace(options: [], current: tied[0], alternatives: others)
        XCTAssertEqual(kept.options.map(\.place.name), ["Copper Still", "Bar 1", "Bar 2"])
        XCTAssertEqual(kept.alternatives.count, 5)
    }

    func testAStreetWithNoPlaceLeavesNothingToGoBackTo() {
        let kept = PlaceChoices.keptForSomeonesPlace(options: [], current: nil as DraftPlaceCandidate?, alternatives: [])
        XCTAssertEqual(kept.options, [])
        XCTAssertEqual(kept.alternatives, [])
    }
}
