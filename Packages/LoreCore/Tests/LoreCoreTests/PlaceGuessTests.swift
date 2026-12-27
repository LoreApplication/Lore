import XCTest
@testable import LoreCore

/// Guessing a stop's place from photos in a dense city (PlaceGuess.swift): the photos' middle
/// weighted by accuracy, the hour, your logged places, and corrections remembered for next time.
/// Made-up photos at made-up spots on a West Village block, where several bars sit within 60 m.
final class PlaceGuessTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }

    /// New York time, December 2026.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: The block

    private typealias Spot = (lat: Double, lon: Double)
    /// The door of the bar the night was at.
    private let door: Spot = (40.7331, -74.0040)

    private func moved(_ p: Spot, north: Double = 0, east: Double = 0) -> Spot {
        (p.lat + north / 111_320, p.lon + east / (111_320 * cos(p.lat * .pi / 180)))
    }

    private func place(_ name: String, _ category: LoreCore.Category, _ p: Spot) -> ImportPlace {
        ImportPlace(name: name, category: category, area: "New York, NY", latitude: p.lat, longitude: p.lon)
    }

    /// Four bars and a cafe inside 60 m of the door.
    private var pisellino: ImportPlace { place("Bar Pisellino", .drinks, door) }
    private var dante: ImportPlace { place("Dante", .drinks, moved(door, east: 25)) }
    private var corner: ImportPlace { place("Corner Tap", .drinks, moved(door, east: 50)) }
    private var cellar: ImportPlace { place("The Cellar", .drinks, moved(door, north: 55)) }
    private var espresso: ImportPlace { place("Espresso Bar", .coffee, moved(door, north: -12)) }
    private var block: [ImportPlace] { [pisellino, dante, corner, cellar, espresso] }

    private func photo(_ id: String, _ time: Date, _ p: Spot, accuracy: Double?) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: time, latitude: p.lat, longitude: p.lon, accuracy: accuracy)
    }

    /// One stop from these photos.
    private func stop(_ photos: [ImportPhoto], file: StaticString = #filePath, line: UInt = #line) throws -> SuggestedStop {
        let stops = photoStops(photos)
        XCTAssertEqual(stops.count, 1, "one stop", file: file, line: line)
        return try XCTUnwrap(stops.first, file: file, line: line)
    }

    /// `n` photos around `p`, five minutes apart from `start`.
    private func photos(_ n: Int, _ start: Date, _ p: Spot, accuracy: Double?, prefix: String = "p") -> [ImportPhoto] {
        (0..<n).map { photo("\(prefix)\($0)", start.addingTimeInterval(Double($0) * 300), p, accuracy: accuracy) }
    }

    // MARK: Where the stop was

    func testTheMiddleCountsGoodFixesAndDropsAVagueOne() throws {
        let fixes = [LocationFix(latitude: door.lat, longitude: door.lon, accuracy: 8),
                     LocationFix(latitude: moved(door, north: 4).lat, longitude: door.lon, accuracy: 8),
                     LocationFix(latitude: moved(door, north: -4).lat, longitude: door.lon, accuracy: 8),
                     LocationFix(latitude: door.lat, longitude: moved(door, east: 70).lon, accuracy: 150)]
        let c = try XCTUnwrap(PlaceGuess.center(fixes))
        XCTAssertLessThan(distanceMeters(c.latitude, c.longitude, door.lat, door.lon), 2,
                          "a plain average lands 17 m east, at Dante's door")
        XCTAssertEqual(c.accuracy, 8)
        XCTAssertNil(PlaceGuess.center([LocationFix(latitude: door.lat, longitude: door.lon, accuracy: 500)]),
                     "too vague to place")
        XCTAssertNil(PlaceGuess.center([LocationFix(latitude: 0, longitude: 0, accuracy: 5)]), "0,0 is no location")
    }

    func testTheMiddleIsAMedianSoOneStrayFixCannotDragIt() throws {
        // Four photos at the door, and one that landed 80 m north and still says it's good to 10 m
        // (a reflection off the building opposite). A weighted average would sit 16 m north, in
        // the bar next door; the median stays at the door.
        let fixes = (0..<4).map { _ in LocationFix(latitude: door.lat, longitude: door.lon, accuracy: 10) }
            + [LocationFix(latitude: moved(door, north: 80).lat, longitude: door.lon, accuracy: 10)]
        let c = try XCTUnwrap(PlaceGuess.center(fixes))
        XCTAssertLessThan(distanceMeters(c.latitude, c.longitude, door.lat, door.lon), 0.5)
        XCTAssertEqual(c.accuracy, 10)
        // The same through a stop's photos, wherever in the night the stray one was taken.
        for strayAt in 0...4 {
            var taken = photos(4, at(5, 22), door, accuracy: 10)
            taken.insert(photo("stray", at(5, 22, 2), moved(door, north: 80), accuracy: 10), at: strayAt)
            let s = try stop(taken.enumerated().map { i, p in
                photo(p.id, at(5, 22, i * 3), (p.latitude, p.longitude), accuracy: p.accuracy)
            })
            XCTAssertEqual(s.photoCount, 5)
            XCTAssertLessThan(distanceMeters(s.latitude!, s.longitude!, door.lat, door.lon), 0.5, "stray at \(strayAt)")
        }
    }

    func testTheSharpFixesDecideTheMiddle() throws {
        // One photo good to 5 m at the door, two good to 14 m that landed 30 m north. Each sharp
        // fix weighs 1 / accuracy²: 0.04 against 0.01 for the two together. A plain median would
        // side with the two.
        let north = moved(door, north: 30)
        let fixes = [LocationFix(latitude: north.lat, longitude: north.lon, accuracy: 14),
                     LocationFix(latitude: door.lat, longitude: door.lon, accuracy: 5),
                     LocationFix(latitude: north.lat, longitude: north.lon, accuracy: 14)]
        let c = try XCTUnwrap(PlaceGuess.center(fixes))
        XCTAssertLessThan(distanceMeters(c.latitude, c.longitude, door.lat, door.lon), 0.5)
        XCTAssertEqual(c.accuracy, 14, "how vague the stop is: the median of the fixes used")
        // Three equally good fixes in a row: the middle one, on each axis.
        let row = [-10.0, 0, 40].map { LocationFix(latitude: door.lat, longitude: moved(door, east: $0).lon, accuracy: 10) }
        XCTAssertEqual(try XCTUnwrap(PlaceGuess.center(row)).longitude, door.lon, accuracy: 1e-9)
        // Two: halfway between them.
        let pair = [0.0, 20].map { LocationFix(latitude: door.lat, longitude: moved(door, east: $0).lon, accuracy: 10) }
        XCTAssertEqual(try XCTUnwrap(PlaceGuess.center(pair)).longitude, moved(door, east: 10).lon, accuracy: 1e-9)
    }

    func testTheWeightedMedian() {
        XCTAssertEqual(PlaceGuess.weightedMedian([7], weights: [2]), 7)
        XCTAssertEqual(PlaceGuess.weightedMedian([3, 1, 2], weights: [1, 1, 1]), 2, "in any order")
        XCTAssertEqual(PlaceGuess.weightedMedian([1, 2], weights: [1, 1]), 1.5, "an even split: halfway")
        XCTAssertEqual(PlaceGuess.weightedMedian([1, 2, 3, 4], weights: [1, 1, 1, 1]), 2.5)
        XCTAssertEqual(PlaceGuess.weightedMedian([1, 2, 3], weights: [1, 1, 10]), 3, "most of the weight")
        XCTAssertEqual(PlaceGuess.weightedMedian([10, 0], weights: [3, 1]), 10)
        XCTAssertEqual(PlaceGuess.weightedMedian([0, 100, 1, 2], weights: [1, 0.01, 1, 1]), 1,
                       "a light outlier moves nothing")
        XCTAssertEqual(PlaceGuess.weightedMedian([5, 5, 5], weights: [1, 2, 3]), 5)
    }

    func testPhotosThatDoNotSayHowGoodTheyAreCountAsAPhoneIndoors() throws {
        let c = try XCTUnwrap(PlaceGuess.center([LocationFix(latitude: door.lat, longitude: door.lon)]))
        XCTAssertEqual(c.accuracy, PlaceGuess.unknownAccuracy)
        let s = try stop(photos(2, at(5, 22), door, accuracy: nil))
        XCTAssertNil(s.accuracy, "the stop doesn't make one up")
    }

    func testANoisyFixStillPicksTheRightBarAmongFourWithin60m() throws {
        // Three sharp photos at Bar Pisellino's door, and one 150 m-vague fix that landed 70 m east.
        let taken = photos(3, at(5, 22, 30), door, accuracy: 8)
            + [photo("noisy", at(5, 22, 50), moved(door, east: 70), accuracy: 150)]
        let s = try stop(taken)
        XCTAssertEqual(s.photoCount, 4, "the vague photo is still one of the stop's")
        XCTAssertEqual(s.accuracy, 8)
        let m = try XCTUnwrap(matchStop(s, candidates: block))
        XCTAssertEqual(m.place, pisellino)
        XCTAssertEqual(m.alternatives.first, dante, "the next door down is the first other choice")
    }

    func testAVagueFixFromInsideTheRoomStaysWithTheStop() throws {
        // 140 m out, but with 180 m accuracy: that's still the same room, not a stop of its own.
        let taken = photos(2, at(5, 22), door, accuracy: 10)
            + [photo("far", at(5, 22, 20), moved(door, north: 140), accuracy: 180)]
            + photos(1, at(5, 22, 30), door, accuracy: 10, prefix: "q")
        let s = try stop(taken)
        XCTAssertEqual(s.photoCount, 4)
        XCTAssertLessThan(distanceMeters(s.latitude!, s.longitude!, door.lat, door.lon), 2)
    }

    func testAVagueStopLooksFurtherOut() {
        // Changed on purpose (the Deepvision checklist): the lookup used to be 120 m for every
        // sharp fix and twice the spread for a vague one. It now scales from the stop's accuracy:
        // 1.5 times it with a 50 m floor (`photoStopReach`), and Apple is asked 30 m further so a
        // block-sized landmark's pin is still found (`photoStopRadius`). A sharp fix on a dense
        // block now weighs the block, not the neighbourhood.
        XCTAssertEqual(photoStopReach(accuracy: 10), 50, "the floor")
        XCTAssertEqual(photoStopReach(accuracy: 33), 50, "1.5 x 33 is still under the floor")
        XCTAssertEqual(photoStopReach(accuracy: 40), 60)
        XCTAssertEqual(photoStopReach(accuracy: nil), 75, "no accuracy counts as a phone indoors")
        XCTAssertEqual(photoStopReach(accuracy: 80), 120)
        XCTAssertEqual(photoStopReach(accuracy: 190), 200, "never past the vaguest fix used")
        XCTAssertEqual(photoStopRadius(accuracy: 10), 80)
        XCTAssertEqual(photoStopRadius(accuracy: nil), 105)
        XCTAssertEqual(photoStopRadius(accuracy: 80), 150)
        XCTAssertEqual(photoStopRadius(accuracy: 190), 200, "never past the vaguest fix used")
    }

    func testTheLookupScalesFromHowVagueTheStopIs() {
        // 1.5 times the accuracy, a 50 m floor, and a ceiling.
        XCTAssertEqual(PlaceGuess.lookupFactor, 1.5)
        XCTAssertEqual(PlaceGuess.lookupFloor, 50)
        XCTAssertEqual(PlaceGuess.reach(accuracy: 5, cap: 200), 50, "a dense block: the floor")
        XCTAssertEqual(PlaceGuess.reach(accuracy: 30, cap: 200), 50)
        XCTAssertEqual(PlaceGuess.reach(accuracy: 34, cap: 200), 51)
        XCTAssertEqual(PlaceGuess.reach(accuracy: 65, cap: 200), 97.5, "a noisy indoor fix reaches further")
        XCTAssertEqual(PlaceGuess.reach(accuracy: 100, cap: 200), 150)
        XCTAssertEqual(PlaceGuess.reach(accuracy: 180, cap: 200), 200, "the ceiling")
        XCTAssertEqual(PlaceGuess.reach(accuracy: 100, cap: 250), 150)
        XCTAssertEqual(PlaceGuess.reach(accuracy: 400, cap: 250), 250)
        for unknown in [nil, -1, 0, Double.nan, Double.infinity] as [Double?] {
            XCTAssertEqual(PlaceGuess.reach(accuracy: unknown, cap: 200), 1.5 * PlaceGuess.unknownAccuracy,
                           "a phone indoors")
        }
        XCTAssertEqual(PlaceGuess.reach(accuracy: 10, cap: 30), 50, "never under the floor")
        XCTAssertEqual(PlaceGuess.reach(accuracy: 10, floor: 80, cap: 200), 80)
        // What Apple is asked: 30 m further, for a block-sized place's pin, under the same ceiling.
        XCTAssertEqual(PlaceKind.widestExtraReachMeters, 30)
        XCTAssertEqual(PlaceGuess.radius(accuracy: 5, cap: 200), 80)
        XCTAssertEqual(PlaceGuess.radius(accuracy: 65, cap: 200), 127.5)
        XCTAssertEqual(PlaceGuess.radius(accuracy: 100, cap: 200), 180)
        XCTAssertEqual(PlaceGuess.radius(accuracy: 120, cap: 200), 200)
        XCTAssertEqual(PlaceGuess.radius(accuracy: 400, cap: 250), 250)
        XCTAssertEqual(PlaceGuess.radius(accuracy: 10, cap: 30), 80)
        // The reach never shrinks as the fix gets vaguer, and the ask is never short of the reach.
        var last = 0.0
        for accuracy in stride(from: 1.0, through: 300, by: 7) {
            let reach = PlaceGuess.reach(accuracy: accuracy, cap: 200)
            XCTAssertGreaterThanOrEqual(reach, last)
            XCTAssertGreaterThanOrEqual(PlaceGuess.radius(accuracy: accuracy, cap: 200), reach)
            last = reach
        }
    }

    func testAPhotosAccuracyReachesTheLookup() throws {
        // What the phone said about each photo (`PHAsset.location.horizontalAccuracy`) is what the
        // stop says about itself, and what decides how far around it to look.
        let sharp = try stop(photos(3, at(5, 22), door, accuracy: 6))
        XCTAssertEqual(sharp.accuracy, 6)
        XCTAssertEqual(photoStopReach(accuracy: sharp.accuracy), 50)
        XCTAssertEqual(photoStopRadius(accuracy: sharp.accuracy), 80)
        let indoors = try stop(photos(3, at(5, 22), door, accuracy: 65))
        XCTAssertEqual(indoors.accuracy, 65)
        XCTAssertEqual(photoStopReach(accuracy: indoors.accuracy), 97.5)
        XCTAssertEqual(photoStopRadius(accuracy: indoors.accuracy), 127.5)
        // The morning draft's stop, the same way.
        let taken = (0..<3).map {
            DraftPhoto(id: "p\($0)", takenAt: at(12, 22, $0 * 5), latitude: door.lat, longitude: door.lon, accuracy: 65)
        }
        let draft = try XCTUnwrap(NightDraftRules.candidateStops(visits: [], photos: taken, nightDate: "2026-12-12",
                                                                 now: at(13, 10), calendar: cal).first)
        XCTAssertEqual(draft.accuracy, 65)
        XCTAssertEqual(NightDraftRules.lookupRadius(for: draft), 127.5)
        // And the harness's stop, with the time each photo was taken.
        let night = try XCTUnwrap(DeepvisionNight.stops(photos: photos(3, at(5, 22), door, accuracy: 65),
                                                        timeZone: newYork).first)
        XCTAssertEqual(night.accuracy, 65)
        XCTAssertEqual(night.arrival, at(5, 22))
        XCTAssertEqual(night.departure, at(5, 22, 10))
        XCTAssertEqual(DeepvisionNight.lookupRadius(for: night), 127.5)
    }

    func testASharpFixOnlyWeighsItsOwnBlock() throws {
        // Good to 8 m: Dante 25 m off and Corner Tap at 50 m are in, The Cellar at 55 m isn't.
        let sharp = try stop(photos(3, at(5, 22), door, accuracy: 8))
        let near = try XCTUnwrap(matchStop(sharp, candidates: block))
        XCTAssertEqual(near.place, pisellino)
        XCTAssertFalse(near.alternatives.contains(cellar), "55 m is past the 50 m a sharp fix looks")
        XCTAssertNil(matchStop(sharp, candidates: [cellar]))
        // Good to 60 m: it could be any of them.
        let vague = try stop(photos(3, at(5, 22), door, accuracy: 60))
        XCTAssertNotNil(matchStop(vague, candidates: [cellar]))
    }

    func testABlockSizedPlaceIsStillFoundPastTheReach() throws {
        // A cathedral fills its block and its pin is in the middle: 30 m more than a bar gets.
        let sharp = try stop(photos(3, at(5, 15), door, accuracy: 8))
        func away(_ meters: Double, _ name: String, _ category: LoreCore.Category, _ subtype: String?) -> ImportPlace {
            let p = moved(door, north: meters)
            return ImportPlace(name: name, category: category, subtype: subtype, latitude: p.lat, longitude: p.lon)
        }
        XCTAssertNil(matchStop(sharp, candidates: [away(70, "Corner Tap", .drinks, nil)]), "a bar 70 m off isn't here")
        XCTAssertEqual(matchStop(sharp, candidates: [away(70, "Old Cathedral", .activity, PlaceKind.worshipSubtype)])?.place.name,
                       "Old Cathedral")
        XCTAssertEqual(matchStop(sharp, candidates: [away(70, "The Tower", .activity, PlaceKind.landmarkSubtype)])?.place.name,
                       "The Tower")
        XCTAssertNil(matchStop(sharp, candidates: [away(85, "Old Cathedral", .activity, PlaceKind.worshipSubtype)]),
                     "past what Apple is asked for")
        XCTAssertNil(matchStop(sharp, candidates: [away(70, "The Marlow", .other, PlaceKind.hotelSubtype)]),
                     "a hotel keeps the usual size")
        XCTAssertEqual(PlaceKind.worship.extraReachMeters, 30)
        XCTAssertEqual(PlaceKind.landmark.extraReachMeters, 30)
        XCTAssertEqual(PlaceKind.usual.extraReachMeters, 0)
        XCTAssertEqual(PlaceKind.hotel.extraReachMeters, 0)
        let kinds: [PlaceKind] = [.usual, .hotel, .landmark, .worship, .quickBite, .business, .office]
        XCTAssertEqual(kinds.map(\.extraReachMeters).max(), PlaceKind.widestExtraReachMeters)
    }

    // MARK: The hour

    func testAn11PMPhotoNearACafeAndABarIsTheBar() throws {
        // Indoors: 35 m accuracy. The cafe is nearer the photos than the bar.
        let taken = photos(3, at(5, 23), moved(door, north: -10), accuracy: 35)
        let m = try XCTUnwrap(matchStop(try stop(taken), candidates: [espresso, dante]))
        XCTAssertEqual(m.place, dante)
        XCTAssertEqual(m.alternatives, [espresso], "the cafe is still one tap away")
    }

    func testDinnerEarlyAndTheBarLate() throws {
        let trattoria = place("Via Carota", .dinner, moved(door, north: 20))
        let bar = place("Employees Only", .drinks, moved(door, north: -30))
        let early = try stop(photos(2, at(5, 19, 15), door, accuracy: 35))
        let late = try stop(photos(2, at(5, 23, 15), door, accuracy: 35))
        XCTAssertEqual(matchStop(early, candidates: [bar, trattoria])?.place, trattoria, "7 PM: dinner")
        XCTAssertEqual(matchStop(late, candidates: [bar, trattoria])?.place, bar, "11 PM: the bar")
        XCTAssertGreaterThan(PlaceGuess.timeFit(.club, hour: 1), PlaceGuess.timeFit(.club, hour: 19))
        XCTAssertLessThan(PlaceGuess.timeFit(.coffee, hour: 1), PlaceGuess.timeFit(.drinks, hour: 1))
    }

    // MARK: Your places

    func testAPlaceYouLoggedBefore90mAwayBeatsANearerUnknownOne() throws {
        let regular = KnownPlace(name: "Employees Only", category: .drinks, area: "New York, NY",
                                 latitude: moved(door, east: 90).lat, longitude: moved(door, east: 90).lon, count: 3)
        let history = PlaceHistory(logged: [regular])
        let stranger = place("Corner Tap", .drinks, moved(door, east: 20))
        // A phone indoors: 65 m accuracy. Apple Maps didn't even return the regular spot.
        let indoors = try stop(photos(3, at(5, 22), door, accuracy: 65))
        let m = try XCTUnwrap(matchStop(indoors, candidates: [stranger], history: history))
        XCTAssertEqual(m.place.name, "Employees Only")
        XCTAssertEqual(m.alternatives, [stranger])
        XCTAssertEqual(matchStop(indoors, candidates: [stranger])?.place, stranger, "without the history, the nearer one")

        // A sharp fix right at another door isn't overruled by habit.
        let sharp = try stop(photos(3, at(5, 22), moved(door, east: 20), accuracy: 8))
        XCTAssertEqual(matchStop(sharp, candidates: [stranger], history: history)?.place, stranger)
    }

    func testAppleMapsCopyOfALoggedPlaceIsBoostedNotDoubled() throws {
        let logged = KnownPlace(name: "dante", category: .drinks, latitude: dante.latitude, longitude: dante.longitude)
        let indoors = try stop(photos(3, at(5, 22), door, accuracy: 60))
        let m = try XCTUnwrap(matchStop(indoors, candidates: [pisellino, dante], history: PlaceHistory(logged: [logged])))
        XCTAssertEqual(m.place, dante, "Apple's own copy, with its area")
        XCTAssertEqual(m.alternatives, [pisellino])
    }

    func testLoggedPlacesComeFromYourNightsWithASpot() {
        var db = AppDatabase()
        func venue(_ id: String, _ name: String, _ p: Spot?, subtype: String? = nil) -> Venue {
            Venue(id: id, name: name, category: .drinks, eveningId: "e", subtype: subtype, latitude: p?.lat, longitude: p?.lon)
        }
        for v in [venue("1", "Dante", (dante.latitude, dante.longitude)),
                  venue("2", "Dante", moved((dante.latitude, dante.longitude), north: 10)),
                  venue("3", "Bar Pisellino", door),
                  venue("4", "Typed by hand", nil),
                  venue("5", "House party", door, subtype: PrivatePlace.subtype)] {
            db.items[v.id] = v
        }
        let places = PlaceHistory.loggedPlaces(db)
        XCTAssertEqual(places.map(\.name).sorted(), ["Bar Pisellino", "Dante"])
        XCTAssertEqual(places.first { $0.name == "Dante" }?.count, 2)
    }

    // MARK: Learning from a fix

    func testACorrectionWinsNextTimeNearThere() throws {
        // Saturday: photos at Bar Pisellino's door, but it was Dante, 25 m along.
        let saturday = try stop(photos(3, at(5, 22), door, accuracy: 30))
        var card = try XCTUnwrap(matchStop(saturday, candidates: block))
        XCTAssertEqual(card.place, pisellino)
        card.choose(dante)
        let spot = try XCTUnwrap(card.photoSpot)
        let learned = PlaceHistory.remembering(KnownPlace(card.place, area: card.place.area),
                                               atLatitude: spot.latitude, longitude: spot.longitude,
                                               in: [], now: at(6, 11))
        XCTAssertEqual(learned.count, 1)

        // The next Saturday, photos 15 m off from last time: Dante first.
        let next = try stop(photos(3, at(12, 22), moved(door, north: 15), accuracy: 30))
        let history = PlaceHistory(corrections: learned)
        XCTAssertEqual(matchStop(next, candidates: block, history: history)?.place, dante)
        XCTAssertEqual(matchStop(next, candidates: [pisellino], history: history)?.place.name, "Dante",
                       "even when Apple Maps leaves it out")
        // Across town, it doesn't apply.
        let elsewhere = try stop(photos(3, at(12, 22), moved(door, north: 400), accuracy: 30))
        XCTAssertNotEqual(matchStop(elsewhere, candidates: block, history: history)?.place, dante)
    }

    func testOnlyTheNewestPickPerSpotIsKeptAndSomeonesPlaceNever() {
        let a = KnownPlace(name: "Dante", category: .drinks, latitude: dante.latitude, longitude: dante.longitude)
        let b = KnownPlace(name: "Bar Pisellino", category: .drinks, latitude: door.lat, longitude: door.lon)
        let party = KnownPlace(name: "House party", category: .other, subtype: PrivatePlace.subtype,
                               latitude: door.lat, longitude: door.lon)
        var list = PlaceHistory.remembering(a, atLatitude: door.lat, longitude: door.lon, in: [], now: at(5, 23))
        list = PlaceHistory.remembering(b, atLatitude: moved(door, north: 5).lat, longitude: door.lon, in: list, now: at(6, 23))
        XCTAssertEqual(list.map(\.place.name), ["Bar Pisellino"], "the newer pick at the same spot wins")
        XCTAssertEqual(PlaceHistory.remembering(party, atLatitude: door.lat, longitude: door.lon, in: list, now: at(7, 1)),
                       list, "a friend's home is never remembered")
        // Kept rounded: about 11 m, not the photos' exact spot.
        XCTAssertEqual(list[0].latitude, (moved(door, north: 5).lat * 10_000).rounded() / 10_000)
    }

    func testTheMorningDraftLearnsToo() throws {
        let stop = DraftStop(source: .visit, arrival: at(12, 22), departure: at(12, 23, 30),
                             latitude: door.lat, longitude: door.lon)
        let near = DraftPlaceCandidate(name: "Bar Pisellino", category: .drinks, latitude: door.lat, longitude: door.lon)
        let right = DraftPlaceCandidate(name: "Employees Only", category: .drinks,
                                        latitude: moved(door, east: 110).lat, longitude: moved(door, east: 110).lon)
        let before = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: [near, right], calendar: cal))
        XCTAssertEqual(before.place, near)
        let learned = PlaceHistory.remembering(KnownPlace(right), atLatitude: door.lat, longitude: door.lon,
                                               in: [], now: at(13, 10))
        let after = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: [near, right], calendar: cal,
                                                            history: PlaceHistory(corrections: learned)))
        XCTAssertEqual(after.place, right)
        XCTAssertTrue(after.isStrong, "picked here before: no need to ask again")
        XCTAssertEqual(after.alternatives, [near])
    }

    func testTheMorningDraftWeighsTheHour() throws {
        let stop = DraftStop(source: .photos, arrival: at(12, 23, 40), departure: at(13, 0, 10),
                             latitude: door.lat, longitude: door.lon, photoIds: ["1", "2", "3"], accuracy: 40)
        let cafe = DraftPlaceCandidate(name: "Espresso Bar", category: .coffee, latitude: door.lat, longitude: door.lon)
        let bar = DraftPlaceCandidate(name: "Dante", category: .drinks, latitude: dante.latitude, longitude: dante.longitude)
        XCTAssertEqual(NightDraftRules.pickVenue(for: stop, candidates: [cafe, bar], calendar: cal)?.place, bar)
        // Changed on purpose (the Deepvision checklist): 1.5 x the stop's 40 m accuracy, plus the
        // 30 m a landmark's pin can sit further in. It was 150 m: 120 m, or twice the spread.
        XCTAssertEqual(NightDraftRules.lookupRadius(for: stop), 90)
    }

    func testTheMorningDraftsPhotoStopUsesTheGoodFixes() throws {
        let sharp = (0..<3).map {
            DraftPhoto(id: "s\($0)", takenAt: at(12, 22, $0 * 5), latitude: door.lat, longitude: door.lon, accuracy: 8)
        }
        let vague = DraftPhoto(id: "v", takenAt: at(12, 22, 20), latitude: moved(door, east: 80).lat,
                               longitude: moved(door, east: 80).lon, accuracy: 120)
        let lost = DraftPhoto(id: "x", takenAt: at(12, 22, 25), latitude: moved(door, east: 900).lat,
                              longitude: moved(door, east: 900).lon, accuracy: 1_500)
        let stops = NightDraftRules.candidateStops(visits: [], photos: sharp + [vague, lost], nightDate: "2026-12-12",
                                                   now: at(13, 10), calendar: cal)
        XCTAssertEqual(stops.count, 1)
        let s = try XCTUnwrap(stops.first)
        XCTAssertEqual(s.photoIds, ["s0", "s1", "s2", "v", "x"], "a 1.5 km-vague photo goes by its time")
        XCTAssertLessThan(draftDistanceMeters(s.latitude, s.longitude, door.lat, door.lon), 2)
        XCTAssertEqual(s.accuracy, 8)
    }

    /// A night looked up ahead is guessed again only when something near its stops has changed.
    func testOnlyHistoryNearAStopMattersToIt() {
        let stop = SuggestedStop(id: "s", arrivedAt: Date(timeIntervalSince1970: 0), photoCount: 3,
                                 latitude: 40.7288, longitude: -74.0018, timeZone: .gmt)
        let here = KnownPlace(name: "Here", category: .drinks, latitude: 40.7300, longitude: -74.0018)
        let far = KnownPlace(name: "Far", category: .drinks, latitude: 40.7400, longitude: -74.0018)
        func pick(_ place: KnownPlace) -> PlaceCorrection {
            PlaceCorrection(latitude: place.latitude, longitude: place.longitude, place: place,
                            pickedAt: Date(timeIntervalSince1970: 0))
        }
        let all = PlaceHistory(logged: [far, here], corrections: [pick(far), pick(here)])
        XCTAssertEqual(all.near([stop]), PlaceHistory(logged: [here], corrections: [pick(here)]))
        XCTAssertEqual(all.near([]), .empty)
        XCTAssertGreaterThan(PlaceHistory.reachMeters, max(PlaceGuess.correctionMeters, photoStopReach(accuracy: 10_000)))
    }
}
