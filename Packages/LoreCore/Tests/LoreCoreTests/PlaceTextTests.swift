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

    // MARK: What any sign says

    func testBoilerplateWordsSayNothingAboutWhichPlace() {
        // The checklist's own list, then what else is on every door, menu and receipt.
        for word in ["bar", "menu", "nyc", "open", "exit", "street", "restroom", "welcome", "kitchen", "drinks",
                     "cocktails", "wine", "beer", "food",
                     "wifi", "cash", "visa", "friday", "www", "the", "21", "5pm", "10:30AM", "", "—"] {
            XCTAssertTrue(PlaceText.isBoilerplate(word), word)
        }
        XCTAssertTrue(PlaceText.isBoilerplate("EXIT!"), "however it's printed")
        XCTAssertTrue(PlaceText.isBoilerplate("Café"))
        for word in ["Dante", "Pisellino", "carota", "Attaboy", "230fifth"] {
            XCTAssertFalse(PlaceText.isBoilerplate(word), word)
        }
    }

    func testAWallOfBoilerplateNamesNoPlace() {
        let wall = ["BAR", "MENU", "NYC", "OPEN", "EXIT", "STREET", "RESTROOM", "WELCOME", "KITCHEN", "DRINKS",
                    "COCKTAILS", "WINE", "BEER", "FOOD", "WIFI PASSWORD", "CASH ONLY ATM", "MON - FRI 5PM"]
        let photo = [PlaceText.Photo(wall)]
        for name in ["Dante", "Wine Bar", "The Kitchen", "Exit Bar", "Beer Street", "Open Kitchen NYC",
                     "Welcome Food & Drinks", "Cocktails", "Bar Pisellino", "Friday Bar"] {
            XCTAssertEqual(PlaceText.strength(of: name, in: photo), 0, name)
        }
        XCTAssertEqual(PlaceText.matches(names: ["Dante", "Wine Bar", "The Kitchen"], in: [wall]), [])
        XCTAssertEqual(PlaceText.tellingWords(in: [wall]), [])
    }

    func testANameMadeOfMenuWordsIsStillReadWhole() {
        XCTAssertEqual(strength("The Rum House", "THE RUM HOUSE"), 1)
        XCTAssertEqual(strength("The Rum House", "RUM", "HOUSE"), 1, "over two lines")
        XCTAssertEqual(strength("The Rum House", "RUM"), 0, "that's a menu")
        XCTAssertEqual(strength("The Rum House", "dark rum 14", "house red 12"), 0)
        XCTAssertEqual(strength("Friday Social", "FRIDAY"), 0, "that's the opening hours")
    }

    func testTellingWordsAreTheOnesThatCouldNameAPlace() {
        let text = [["DANTE", "Cocktails & Wine", "OPEN"], ["Welcome", "Restroom", "est. 1915", "dante"], [],
                    ["Café Pisellino"]]
        XCTAssertEqual(PlaceText.tellingWords(in: text), ["dante", "pisellino"], "each once, in the order read")
        XCTAssertEqual(PlaceText.tellingWords(in: []), [])
        XCTAssertEqual(PlaceText.tellingWords(in: [[], ["", "  "]]), [])
        XCTAssertEqual(PlaceText.tellingWords(in: [["BAR", "OPEN"], ["NYC"]]), [])
        // What a real night's lift had on its wall, read off the mirror and then the right way
        // round: the backwards letters aren't words, and the notice is on every lift.
        let lift = [["ROTAVIA", "ST", "ЗЯН НО ЗГАО ИІ", "223 JиU ZяIAT? 32U"],
                    ["IN CASE OF FIRE", "USE STAIRS UNLESS", "OTHERWISE INSTRUCTED", "12"]]
        XCTAssertEqual(PlaceText.tellingWords(in: lift), ["rotavia", "32u"])
        XCTAssertEqual(PlaceText.tellingWords(in: [["IN CASE OF FIRE", "USE STAIRS UNLESS", "OTHERWISE INSTRUCTED"]]), [])
        XCTAssertEqual(PlaceText.tellingWords(in: [["Mu", "to", "we", "Dante"]]), ["dante"],
                       "no name is matched on two letters")
        // A known limit: a real sign in that alphabet is left out of this list too (it can't be
        // told from a mirror's letters). The list is for a report; matching still reads the sign.
        XCTAssertEqual(PlaceText.tellingWords(in: [["ДАНТЕ"]]), [])
        XCTAssertEqual(strength("Данте", "ДАНТЕ"), 1)
        XCTAssertEqual(PlaceText.tellingWords(in: [["東京酒場", "Dante"]]), ["東京酒場", "dante"], "other alphabets are words")
    }

    func testANameWithANoticeWordInItIsReadWhole() {
        XCTAssertEqual(strength("Fire & Oak", "FIRE & OAK"), 1)
        XCTAssertEqual(strength("Fire & Oak", "IN CASE OF FIRE"), 0)
        XCTAssertEqual(strength("The Elevator Lounge", "ELEVATOR"), 0)
        XCTAssertEqual(strength("The Elevator Lounge", "THE ELEVATOR LOUNGE"), 1)
        XCTAssertEqual(strength("Dante", "IN CASE OF FIRE", "USE STAIRS UNLESS", "OTHERWISE INSTRUCTED"), 0)
    }

    // MARK: Handles, listings and first words

    func testAHandleOrAWebAddressIsTheName() {
        XCTAssertEqual(strength("Dante", "@dantenyc"), 1)
        XCTAssertEqual(strength("Dante", "#thedantebar"), 1)
        XCTAssertEqual(strength("Via Carota", "www.viacarota.com"), 1)
        XCTAssertEqual(strength("Via Carota", "follow @viacarota on instagram"), 1)
        XCTAssertEqual(strength("The Dead Rabbit", "#thedeadrabbitnyc"), 1)
        XCTAssertEqual(strength("Dante", "follow us @dante"), PlaceText.mentioned,
                       "a one-word name among other words is still only a mention")
        // What must not: a longer word that only starts the same.
        XCTAssertEqual(strength("Dante", "dantesque"), 0)
        XCTAssertEqual(strength("Inter", "INTERCOM"), 0)
        XCTAssertEqual(strength("Harmo", "HARMONY"), 0)
        XCTAssertEqual(strength("Cru", "@crunyc"), 0, "too short to trust run together")
    }

    func testALongListingIsReadByWhatItsSignSays() {
        XCTAssertEqual(strength("The Halcyon, a Grand Hotel, New York", "HALCYON"), 1)
        XCTAssertEqual(strength("The Halcyon, a Grand Hotel, New York", "THE HALCYON"), 1)
        XCTAssertEqual(strength("Joe's Pizza - Greenwich Village", "JOE'S PIZZA"), 1)
        XCTAssertEqual(strength("Marlow (Rooftop)", "MARLOW"), 1)
        XCTAssertEqual(PlaceText.head(of: "The Halcyon, a Grand Hotel, New York"), "The Halcyon")
        XCTAssertEqual(PlaceText.head(of: "Joe's Pizza - Greenwich Village"), "Joe's Pizza")
        XCTAssertNil(PlaceText.head(of: "Dante"))
        XCTAssertNil(PlaceText.head(of: ", New York"), "nothing before the comma")
        // The description on its own names nothing.
        XCTAssertEqual(strength("Joe's Pizza - Greenwich Village", "GREENWICH VILLAGE"), 0)
        XCTAssertEqual(strength("The Halcyon, a Grand Hotel, New York", "GRAND HOTEL", "NEW YORK"), 0)
        // And the listing in full still does.
        XCTAssertEqual(strength("Joe's Pizza - Greenwich Village", "joe's pizza greenwich village"), 1)
    }

    func testTheFirstWordOfALongerNameCountsForHalf() {
        XCTAssertEqual(strength("Marlow Supper Club", "MARLOW"), PlaceText.leadWord)
        XCTAssertEqual(PlaceText.leadWord, 0.5)
        XCTAssertLessThan(PlaceText.leadWord, PlaceText.partOfName)
        XCTAssertEqual(strength("Marlow Supper Club", "MARLOW SUPPER"), 1, "the rest only says what it is")
        XCTAssertEqual(strength("Marlow Supper Club", "meet me at marlow"), 0, "not inside a line")
        XCTAssertEqual(strength("Marlow Supper Club", "SUPPER"), 0, "not a later word")
        XCTAssertEqual(strength("Oscar Wilde", "OSCAR"), 0, "a short first word could be anything")
        XCTAssertEqual(strength("Bowery Ballroom", "BOWERY"), 0, "never a street")
    }

    func testMatchesSayWhichPlacesHowAndOnWhichLine() {
        let names = ["Corner Tap", "Marlow Supper Club", "Dante", "Dante", "Via Carota", "Dead Rabbit", "Oscar"]
        let text = [["MARLOW", "EXIT"], ["@dantenyc", "CAROTA"], ["DEAD", "RABBIT"], ["thanks from Oscar"]]
        let found = PlaceText.matches(names: names, in: text)
        XCTAssertEqual(found, [
            PlaceText.Match(name: "Dante", strength: 1, kind: .handle, line: "@dantenyc"),
            PlaceText.Match(name: "Dead Rabbit", strength: 1, kind: .wholeName, line: nil),
            PlaceText.Match(name: "Via Carota", strength: PlaceText.partOfName, kind: .partOfName, line: "CAROTA"),
            PlaceText.Match(name: "Marlow Supper Club", strength: PlaceText.leadWord, kind: .leadWord, line: "MARLOW"),
            PlaceText.Match(name: "Oscar", strength: PlaceText.mentioned, kind: .mentioned, line: "thanks from Oscar"),
        ], "surest first, each place once, equally sure ones in the order given")
        XCTAssertEqual(PlaceText.matches(names: ["Dante"], in: [["DANTE"]]).first?.kind, .wholeName)
    }

    func testNoWordsFindNoMatches() {
        XCTAssertEqual(PlaceText.matches(names: ["Dante", "Via Carota"], in: []), [])
        XCTAssertEqual(PlaceText.matches(names: ["Dante", "Via Carota"], in: [[], ["", "  "]]), [])
        XCTAssertEqual(PlaceText.matches(names: [], in: [["DANTE"]]), [])
        XCTAssertEqual(PlaceText.matches(names: ["", "!!!"], in: [["DANTE"]]), [])
    }

    func testWordsOffAMirrorAreSpotted() {
        // A lift's mirror on a real night read as "ROTAVIA" and letters from another alphabet.
        XCTAssertTrue(PlaceText.looksMirrored(["ROTAVIA", "ЗЯН"]))
        XCTAssertTrue(PlaceText.looksMirrored(["Я", "TS", "И"]), "across lines")
        XCTAssertFalse(PlaceText.looksMirrored(["DANTE", "COCKTAILS"]))
        XCTAssertFalse(PlaceText.looksMirrored(["DANTЯ"]), "one could be a smudge")
        XCTAssertFalse(PlaceText.looksMirrored(["CAFÉ NOISETTE", "東京"]), "other alphabets aren't a mirror")
        XCTAssertFalse(PlaceText.looksMirrored([]))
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

    // MARK: Breaking a tie on a dense block

    /// Six bars inside 30 m of a stop accurate to 20 m: the location can't tell them apart.
    private var dense: [ImportPlace] {
        [place("Corner Tap", east: 6), place("Night Owl", east: -8), place("Marlow Supper Club", east: 12),
         place("Bar Goto", east: -14), place("Dante", east: 18), place("The Rum House", east: -22)]
    }

    func testASignBreaksTheTieOnADenseBlock() throws {
        let plain = try XCTUnwrap(matchStop(stop(), candidates: dense))
        XCTAssertEqual(plain.place.name, "Corner Tap", "the nearest, and not by much")
        XCTAssertEqual(plain.verdict?.isUnsure, true, "six bars this close: worth asking")
        XCTAssertEqual(plain.verdict?.fired.contains(.ocr), false)
        for (sign, name) in [("DANTE", "Dante"), ("the rum house", "The Rum House"), ("@bargotonyc", "Bar Goto"),
                             ("NIGHT OWL", "Night Owl")] {
            let m = try XCTUnwrap(matchStop(stop(), candidates: dense, clues: StopClues(photoText: [["EXIT"], [sign]])))
            XCTAssertEqual(m.place.name, name, sign)
            XCTAssertEqual(m.verdict?.fired.contains(.ocr), true, sign)
            XCTAssertEqual(m.verdict?.conflicts.contains(.ocr), false, sign)
            XCTAssertGreaterThan(try XCTUnwrap(m.verdict?.confidence), try XCTUnwrap(plain.verdict?.confidence), sign)
            XCTAssertTrue(m.alternatives.contains(plain.place), "the nearest is still one tap away")
        }
    }

    func testHalfAMatchBreaksATieButNeverOverrulesTheLocation() throws {
        // Two bars as close as each other: the first word of one's name settles it.
        let pair = [place("Corner Tap", east: 10), place("Marlow Supper Club", east: -10)]
        XCTAssertEqual(matchStop(stop(), candidates: pair)?.place.name, "Corner Tap")
        let tied = try XCTUnwrap(matchStop(stop(), candidates: pair, clues: StopClues(photoText: [["MARLOW"]])))
        XCTAssertEqual(tied.place.name, "Marlow Supper Club")
        // Right at the door of one bar, with the other 45 m off: half a match isn't enough to
        // move the pick, and it isn't a sign that disagrees with it either.
        let apart = [place("Corner Tap", east: 0), place("Marlow Supper Club", east: 45)]
        let kept = try XCTUnwrap(matchStop(stop(accuracy: 10), candidates: apart, clues: StopClues(photoText: [["MARLOW"]])))
        XCTAssertEqual(kept.place.name, "Corner Tap")
        XCTAssertEqual(kept.verdict?.conflicts.contains(.ocr), false, "half a match never disputes the pick")
        // The whole name does move it.
        let named = try XCTUnwrap(matchStop(stop(accuracy: 10), candidates: apart,
                                            clues: StopClues(photoText: [["MARLOW SUPPER CLUB"]])))
        XCTAssertEqual(named.place.name, "Marlow Supper Club")
    }

    func testTheOcrBoostIsTheSignsStrengthTimesTheBoost() {
        let fix = StopFix(latitude: door.lat, longitude: door.lon, accuracy: 20)
        func ocr(_ lines: [String]) -> [String: Double] {
            let ranking = Deepvision.rank(dense, at: fix, hour: 22, signals: DeepvisionSignals(photoText: [lines]),
                                          radius: 50, allowsOther: false)
            return Dictionary(uniqueKeysWithValues: ranking.guesses.map { ($0.place.name, $0.parts[.ocr] ?? 0) })
        }
        XCTAssertEqual(ocr(["DANTE"])["Dante"], PlaceGuess.photoTextBoost)
        XCTAssertEqual(ocr(["MARLOW"])["Marlow Supper Club"], PlaceGuess.photoTextBoost * PlaceText.leadWord)
        XCTAssertEqual(ocr(["thanks from Dante"])["Dante"], PlaceGuess.photoTextBoost * PlaceText.mentioned)
        XCTAssertEqual(ocr(["DANTE"])["Corner Tap"], 0, "nobody else gets it")
        XCTAssertTrue(ocr(["BAR", "MENU", "OPEN"]).values.allSatisfy { $0 == 0 })
        XCTAssertTrue(ocr([]).values.allSatisfy { $0 == 0 })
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
