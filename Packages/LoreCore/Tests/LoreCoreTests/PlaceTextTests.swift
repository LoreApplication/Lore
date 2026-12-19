import XCTest
@testable import LoreCore

/// Place names in the text read from a stop's photos (PlaceText.swift), and what they do to a
/// guess. Made-up text: no Vision and no photos.
final class PlaceTextTests: XCTestCase {
    /// How sure one photo with these lines is about `name`.
    private func strength(_ name: String, _ lines: String...) -> Double {
        PlaceText.strength(of: name, in: [PlaceText.Photo(lines)])
    }

    // MARK: Names

    func testTheNameOnASignIsAMatch() {
        XCTAssertEqual(strength("Dante", "DANTE"), 1)
        XCTAssertEqual(strength("Dante", "Dante NYC"), 1)
        XCTAssertEqual(strength("Bar Pisellino", "BAR", "PISELLINO"), 1, "over two lines")
        XCTAssertEqual(strength("Bar Pisellino", "Pisellino"), 1)
        XCTAssertEqual(strength("The Dead Rabbit", "welcome to the dead rabbit grocery & grog"), 1)
        XCTAssertEqual(strength("230 Fifth", "230 FIFTH", "ROOFTOP"), 1)
        XCTAssertEqual(strength("Old Town Bar", "OLD TOWN", "BAR & RESTAURANT"), 1)
    }

    func testCaseAccentsAndPunctuationDoNotMatter() {
        XCTAssertEqual(strength("Café Noisette", "CAFE NOISETTE"), 1)
        XCTAssertEqual(strength("Cafe Noisette", "café noisétte"), 1)
        XCTAssertEqual(strength("Joe's Pizza", "JOES PIZZA"), 1)
        XCTAssertEqual(strength("Joes Pizza", "Joe’s Pizza!"), 1)
        XCTAssertEqual(strength("Please Don't Tell", "~ please don't tell ~"), 1)
        XCTAssertEqual(strength("Death & Co", "DEATH", "& CO."), 1)
    }

    func testANamePrintedWithoutItsSpacesOrSpacedOut() {
        XCTAssertEqual(strength("Via Carota", "VIACAROTA"), 1)
        XCTAssertEqual(strength("Dante", "D A N T E"), 1)
        XCTAssertEqual(strength("Bar Pisellino", "barpisellino"), 1)
    }

    func testPartOfALongNameCountsForLess() {
        XCTAssertEqual(strength("Via Carota", "CAROTA"), PlaceText.partOfName, "the rest is out of the picture")
        XCTAssertEqual(strength("Amor y Amargo Vermuteria", "AMARGO VERMUTERIA"), PlaceText.partOfName)
        XCTAssertEqual(strength("Via Carota", "VIA"), 0, "too little of it")
        XCTAssertEqual(strength("Via Carota", "shaved carota salad 14"), 0, "a dish, not a sign")
    }

    func testAOneWordNameInsideALongerLineCountsForHalf() {
        XCTAssertEqual(strength("Dante", "Thanks for visiting Dante"), PlaceText.mentioned)
        XCTAssertEqual(strength("Dante", "our bartender read Dante aloud to a room full of very patient people"), 0,
                       "a paragraph says nothing about where this is")
    }

    func testAMisreadLetterInALongWordIsForgiven() {
        XCTAssertEqual(strength("Bar Pisellino", "PISELLIMO"), 1)
        XCTAssertEqual(strength("Westlight", "WESTLICHT"), 1)
        XCTAssertEqual(strength("Corner Tap", "CORNEP TAP"), 1)
        XCTAssertEqual(strength("Dante", "DANCE"), 0, "short words must match exactly")
        XCTAssertEqual(strength("Terminal 5", "TERMINAL 4"), 0, "the number must match exactly")
        XCTAssertFalse(PlaceText.sameWord("rabbit", "habbit"), "never the first letter")
        XCTAssertFalse(PlaceText.sameWord("pisellino", "pisellin0"), "a digit isn't a letter")
    }

    // MARK: What must not match

    func testGenericWordsAreNoMatch() {
        XCTAssertEqual(strength("The Bar", "THE BAR"), 0)
        XCTAssertEqual(strength("New York Wine Bar", "NEW YORK", "WINE", "BAR"), 0)
        XCTAssertEqual(strength("Dante", "BAR", "OPEN", "NYC", "MENU"), 0)
        XCTAssertEqual(strength("Dead Rabbit Bar", "BAR"), 0)
        XCTAssertEqual(strength("The Cellar", "wine bar", "the", "New York"), 0)
        XCTAssertEqual(strength("Employees Only", "EMPLOYEES ONLY"), 0, "that's on a door in every bar")
    }

    func testAShortTellingWordNeedsTheRestOfTheName() {
        XCTAssertEqual(strength("House of Yes", "YES"), 0)
        XCTAssertEqual(strength("House of Yes", "HOUSE OF YES"), 1)
        XCTAssertEqual(strength("Joe's Pizza", "Joe's"), 0)
        XCTAssertEqual(strength("Fish Bar", "grilled fish 28"), 0)
        XCTAssertEqual(strength("Cru", "CRU"), 0, "three letters could be anything")
    }

    func testAStreetSignIsNotThePlaceNamedAfterTheStreet() {
        XCTAssertEqual(strength("Prince St Pizza", "PRINCE ST"), 0)
        XCTAssertEqual(strength("Prince St Pizza", "PRINCE ST", "PIZZA"), 1)
        XCTAssertEqual(strength("Bowery Ballroom", "BOWERY"), 0)
    }

    func testTheWordsMustBeTogetherAndInOrder() {
        XCTAssertEqual(strength("Dead Rabbit", "braised rabbit", "dead sea salt"), 0)
        XCTAssertEqual(strength("Old Friend", "old fashioned", "friend of the house"), 0)
    }

    func testNoTextAndNoNameAreNoMatch() {
        XCTAssertEqual(PlaceText.strength(of: "Dante", in: []), 0)
        XCTAssertEqual(strength("Dante"), 0)
        XCTAssertEqual(strength("Dante", "", "  ", "—"), 0)
        XCTAssertEqual(strength("", "DANTE"), 0)
        XCTAssertEqual(strength("!!!", "!!!"), 0)
    }

    func testTheBestPhotoCounts() {
        let photos = [["cheers"], ["thanks from Dante"], ["DANTE"]].map(PlaceText.Photo.init)
        XCTAssertEqual(PlaceText.strength(of: "Dante", in: photos), 1)
    }

    // MARK: In a guess

    private typealias Spot = (lat: Double, lon: Double)
    private let door: Spot = (40.7331, -74.0040)
    private func place(_ name: String, east: Double, _ category: LoreCore.Category = .drinks) -> ImportPlace {
        ImportPlace(name: name, category: category, latitude: door.lat,
                    longitude: door.lon + east / (111_320 * cos(door.lat * .pi / 180)))
    }
    private func stop(hour: Int = 22, accuracy: Double = 20) -> SuggestedStop {
        let zone = TimeZone(identifier: "America/New_York")!
        let time = storedDayCalendar(timeZone: zone)
            .date(from: DateComponents(year: 2026, month: 12, day: 5, hour: hour))!
        return SuggestedStop(id: "s", arrivedAt: time, photoCount: 3, latitude: door.lat, longitude: door.lon,
                             timeZone: zone, accuracy: accuracy)
    }

    func testASignPicksTheBarNextDoorOverTheNearest() {
        let near = place("Corner Tap", east: 5), next = place("Dante", east: 40)
        XCTAssertEqual(matchStop(stop(), candidates: [near, next])?.place, near)
        let m = matchStop(stop(), candidates: [near, next], clues: StopClues(photoText: [["DANTE"]]))
        XCTAssertEqual(m?.place, next)
        XCTAssertEqual(m?.alternatives, [near], "the nearest is still one tap away")
    }

    func testNoTextChangesNothing() {
        let block = [place("Corner Tap", east: 5), place("Dante", east: 40), place("Espresso Bar", east: 12, .coffee)]
        let plain = matchStop(stop(), candidates: block)
        XCTAssertEqual(matchStop(stop(), candidates: block, clues: .none), plain)
        XCTAssertEqual(matchStop(stop(), candidates: block, clues: StopClues(photoText: [[], ["", "cheers"]])), plain)
        XCTAssertEqual(matchStop(stop(), candidates: block, clues: StopClues(photoText: [["BAR"], ["NYC", "OPEN"]])), plain)
    }

    func testTextNeverAddsAPlaceOrReachesPastTheRadius() {
        let near = place("Corner Tap", east: 5), far = place("Dante", east: 400)
        let clues = StopClues(photoText: [["DANTE"]])
        XCTAssertEqual(matchStop(stop(), candidates: [near, far], clues: clues)?.place, near)
        XCTAssertNil(matchStop(stop(), candidates: [far], clues: clues))
        XCTAssertNil(matchStop(stop(), candidates: [], clues: clues))
        XCTAssertNil(matchStop(stop(), candidates: [place("Dante", east: 5, .other)], clues: clues),
                     "a shop is still never guessed from photos")
    }

    func testAPlaceYouPickedHereBeatsASignInThePhoto() {
        let here = place("Corner Tap", east: 5), sign = place("Dante", east: 25)
        let picked = PlaceHistory.remembering(KnownPlace(here), atLatitude: door.lat, longitude: door.lon,
                                              in: [], now: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(matchStop(stop(), candidates: [sign, here], history: PlaceHistory(corrections: picked),
                                 clues: StopClues(photoText: [["DANTE"]]))?.place, here)
    }

    func testTheMorningDraftReadsSignsToo() {
        let start = stop().arrivedAt
        let visit = DraftStop(source: .visit, arrival: start, departure: start.addingTimeInterval(5400),
                              latitude: door.lat, longitude: door.lon)
        let near = DraftPlaceCandidate(known: KnownPlace(place("Corner Tap", east: 5)))
        let next = DraftPlaceCandidate(known: KnownPlace(place("Dante", east: 40)))
        XCTAssertEqual(NightDraftRules.pickVenue(for: visit, candidates: [near, next])?.place, near)
        XCTAssertEqual(NightDraftRules.pickVenue(for: visit, candidates: [near, next],
                                                 clues: StopClues(photoText: [["DANTE"]]))?.place, next)
    }
}
