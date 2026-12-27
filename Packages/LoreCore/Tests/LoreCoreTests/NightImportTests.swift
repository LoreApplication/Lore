import XCTest
@testable import LoreCore

/// Clustering and matching for onboarding imports. Made-up photos and events at real places. Trips
/// and time zones are in NightImportTripTests; how far back to look is in NightLookbackTests.
final class NightImportTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }

    // Two spots about 1.6 km apart, and one 60 m from the first.
    private let dante = (lat: 40.7288, lon: -74.0018)
    private let nearDante = (lat: 40.72934, lon: -74.0018)
    /// About 44 m from the first: next door, inside the 50 m a sharp fix looks around itself.
    private let nextToDante = (lat: 40.7292, lon: -74.0018)
    private let westlight = (lat: 40.7222, lon: -73.9569)

    /// New York time.
    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }
    private var now: Date { at(12, 13, 12) }

    private func photo(_ id: String, _ date: Date, _ spot: (lat: Double, lon: Double),
                       accuracy: Double? = 10) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: date, latitude: spot.lat, longitude: spot.lon, accuracy: accuracy)
    }
    private func photos(_ n: Int, from start: Date, _ spot: (lat: Double, lon: Double), prefix: String) -> [ImportPhoto] {
        (0..<n).map { photo("\(prefix)\($0)", start.addingTimeInterval(Double($0) * 300), spot) }
    }
    /// Three photos over 40 minutes: from 9 PM on, a night at one place.
    private func barNight(_ start: Date, _ spot: (lat: Double, lon: Double), prefix: String) -> [ImportPhoto] {
        (0..<3).map { photo("\(prefix)\($0)", start.addingTimeInterval(Double($0) * 1200), spot) }
    }
    private func event(_ start: Date, hours: Double = 2, location: String,
                       spot: (lat: Double, lon: Double)? = nil, allDay: Bool = false) -> ImportEvent {
        event("Drinks", start, hours: hours, location: location, spot: spot, allDay: allDay)
    }
    private func event(_ title: String, _ start: Date, hours: Double = 2, location: String,
                       spot: (lat: Double, lon: Double)? = nil, allDay: Bool = false) -> ImportEvent {
        ImportEvent(id: title, title: title, startsAt: start, endsAt: start.addingTimeInterval(hours * 3600),
                    isAllDay: allDay, location: location, latitude: spot?.lat, longitude: spot?.lon)
    }
    private func suggest(_ p: [ImportPhoto] = [], _ e: [ImportEvent] = [],
                         excluding: Set<String> = []) -> [SuggestedNight] {
        suggestNights(photos: p, events: e, excludedDates: excluding, now: now, timeZone: newYork)
    }
    private func place(_ name: String, _ category: LoreCore.Category = .drinks,
                       _ spot: (lat: Double, lon: Double)) -> ImportPlace {
        ImportPlace(name: name, category: category, latitude: spot.lat, longitude: spot.lon)
    }

    // MARK: Photos into nights

    func testPhotosAtTwoPlacesBecomeOneNightWithTwoStopsInOrder() {
        let night = suggest(photos(3, from: at(12, 5, 22), westlight, prefix: "w")
                            + photos(2, from: at(12, 5, 19, 30), dante, prefix: "d"))
        XCTAssertEqual(night.map(\.date), ["2026-12-05"])
        XCTAssertEqual(night.first?.stops.map(\.photoCount), [2, 3])
        XCTAssertEqual(night.first?.stops.first?.arrivedAt, at(12, 5, 19, 30))
    }

    func testAfterMidnightBelongsToTheNightBefore() {
        let found = suggest(photos(2, from: at(12, 5, 23), dante, prefix: "a")
                            + photos(2, from: at(12, 6, 1, 30), westlight, prefix: "b"))
        XCTAssertEqual(found.map(\.date), ["2026-12-05"])
        XCTAssertEqual(found.first?.stops.count, 2)
    }

    /// The phone being in another time zone now must not move a New York night.
    func testHoursAreTheHoursWhereThePhotoWasTaken() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        // 02:30 UTC on the 6th is 9:30 PM on the 5th in New York.
        let t = utc.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 2, minute: 30))!
        let found = suggestNights(photos: barNight(t, dante, prefix: "a"), events: [], excludedDates: [],
                                  now: now, timeZone: TimeZone(identifier: "Asia/Tokyo")!)
        XCTAssertEqual(found.map(\.date), ["2026-12-05"])
    }

    func testDaytimePhotosAreLeftOut() {
        XCTAssertTrue(suggest(photos(3, from: at(12, 5, 13), dante, prefix: "a")).isEmpty)
        XCTAssertTrue(suggest(photos(3, from: at(12, 5, 8), dante, prefix: "a")).isEmpty)
    }

    func testOnePhotoIsNotAStop() {
        XCTAssertTrue(suggest([photo("a", at(12, 5, 21), dante)]).isEmpty)
    }

    /// 0,0 is what a missing location looks like.
    func testPhotosWithNoRealLocationAreLeftOut() {
        XCTAssertTrue(suggest(photos(3, from: at(12, 5, 21), (lat: 0, lon: 0), prefix: "zero")).isEmpty)
    }

    func testVagueLocationsAreLeftOut() {
        let vague = (0..<3).map { photo("v\($0)", at(12, 5, 21, $0 * 20), dante, accuracy: 900) }
        XCTAssertTrue(suggest(vague).isEmpty)
        let unknown = (0..<3).map { photo("u\($0)", at(12, 5, 21, $0 * 20), dante, accuracy: nil) }
        XCTAssertEqual(suggest(unknown).count, 1)
    }

    func testTonightAndOverTwoYearsAgoAreLeftOut() {
        XCTAssertTrue(suggest(photos(2, from: at(12, 13, 11), dante, prefix: "t")).isEmpty)
        let lateTonight = suggestNights(photos: barNight(at(12, 13, 21), dante, prefix: "t"), events: [],
                                        excludedDates: [], now: at(12, 13, 23), timeZone: newYork)
        XCTAssertTrue(lateTonight.isEmpty, "tonight isn't over")
        XCTAssertTrue(suggest(barNight(at(12, 12, 21, year: 2024), dante, prefix: "o")).isEmpty)
        XCTAssertEqual(suggest(barNight(at(12, 14, 21, year: 2024), dante, prefix: "o")).count, 1)
    }

    func testLoggedAndSkippedNightsAreLeftOut() {
        let p = barNight(at(12, 5, 21), dante, prefix: "a") + barNight(at(12, 8, 21), dante, prefix: "b")
        XCTAssertEqual(suggest(p, excluding: ["2026-12-05"]).map(\.date), ["2026-12-08"])
    }

    func testNightsAreNewestFirst() {
        let p = [8, 5, 9].flatMap { barNight(at(12, $0, 21), dante, prefix: "n\($0)-") }
        XCTAssertEqual(suggest(p).map(\.date), ["2026-12-09", "2026-12-08", "2026-12-05"])
    }

    // MARK: Clustering

    func testPhotosCloseTogetherAreOneStop() {
        let stops = photoStops([photo("a", at(12, 5, 20), dante), photo("b", at(12, 5, 20, 10), nearDante)])
        XCTAssertEqual(stops.map(\.photoCount), [2])
        XCTAssertEqual(stops[0].latitude!, (dante.lat + nearDante.lat) / 2, accuracy: 0.00001)
    }

    /// This used to drop the one photo at Westlight: a stop needed two photos. One photo an hour
    /// from the photos on either side is a place you went, so it's a stop of its own now. The one
    /// from the cab is still left out (PhotoClusteringTests, DeepvisionRealNightTests).
    func testComingBackToAPlaceKeepsOneStopThereAndTheOnePhotoStopBetween() {
        let stops = photoStops([photo("a", at(12, 5, 20), dante), photo("b", at(12, 5, 21), westlight),
                                photo("c", at(12, 5, 22), dante)])
        XCTAssertEqual(stops.map(\.id), ["photo-a", "photo-b"])
        XCTAssertEqual(stops.map(\.photoCount), [2, 1])
        XCTAssertEqual(stops.first?.arrivedAt, at(12, 5, 20))
    }

    func testPhotoOrderDoesNotMatter() {
        let p = photos(3, from: at(12, 5, 19), dante, prefix: "d") + photos(3, from: at(12, 5, 22), westlight, prefix: "w")
        XCTAssertEqual(photoStops(p), photoStops(p.reversed()))
    }

    func testStopsAreCappedToTheOnesWithTheMostPhotos() {
        var p: [ImportPhoto] = []
        for i in 0..<8 {
            // Every 45 minutes from 5 PM, half a kilometer apart: 2 photos, then 3, up to 9.
            let start = at(12, 5, 17).addingTimeInterval(Double(i) * 2700)
            let spot = (lat: 40.70 + Double(i) * 0.005, lon: -73.98)
            p += photos(i + 2, from: start, spot, prefix: "s\(i)-")
        }
        let stops = suggest(p).first?.stops ?? []
        XCTAssertEqual(stops.map(\.photoCount), [4, 5, 6, 7, 8, 9])
    }

    // MARK: Home

    func testHomeIsLeftOutButAPlaceVisitedOnceStays() {
        let home = (1...6).flatMap { photos(3, from: at(12, $0, 18), dante, prefix: "h\($0)-") }
        let found = suggest(home + barNight(at(12, 6, 21), westlight, prefix: "w"))
        XCTAssertEqual(found.map(\.date), ["2026-12-06"])
        XCTAssertEqual(found.first?.stops.map(\.photoCount), [3])
    }

    func testAPlaceOnAFewNightsIsNotHome() {
        let p = (1...4).flatMap { barNight(at(12, $0, 21), dante, prefix: "n\($0)-") }
        XCTAssertEqual(suggest(p).count, 4)
    }

    /// Five nights at a regular bar out of 30 is under a fifth of them.
    func testARegularBarInABusyLibraryIsNotHome() {
        var byNight: [String: [ImportPhoto]] = [:]
        for n in 0..<30 {
            let spot = n < 5 ? dante : (lat: 40.60 + Double(n) * 0.005, lon: -73.98)
            byNight["night-\(n)"] = [photo("p\(n)", at(12, 1, 21), spot)]
        }
        XCTAssertTrue(likelyHomes(byNight).isEmpty)
    }

    // MARK: Calendar

    func testAnEveningEventAtAPlaceIsANight() {
        let found = suggest([], [event("Sarah's birthday", at(12, 5, 19), location: "Dante, 79-81 MacDougal St, New York")])
        XCTAssertEqual(found.map(\.date), ["2026-12-05"])
        XCTAssertEqual(found.first?.stops.first?.placeHint, "Dante")
        XCTAssertEqual(found.first?.stops.first?.eventTitle, "Sarah's birthday")
    }

    func testEventsThatAreNotANightOutAreLeftOut() {
        let evening = at(12, 5, 19)
        let out: [(String, ImportEvent)] = [
            ("daytime", event(at(12, 5, 12), location: "Dante")),
            ("early morning", event(at(12, 5, 6), location: "Dante")),
            ("all day", event(evening, location: "Dante", allDay: true)),
            ("too long", event(evening, hours: 20, location: "Dante")),
            ("no place", event(evening, location: "  ")),
            ("a call", event(evening, location: "https://zoom.us/j/123")),
            ("a phone number", event(evening, location: "+1 212 555 0100")),
            ("an address", event(evening, location: "79-81 MacDougal St, New York, NY")),
            ("home", event(evening, location: "Home")),
            ("an apartment", event(evening, location: "Sam's apartment")),
            ("a flight", event("Flight to Austin", evening, location: "Gate 12")),
            ("a therapist", event("Therapy", evening, location: "Union Square Wellness")),
            ("a hospital", event("Visit", evening, location: "Lenox Hill Hospital")),
            ("a hotel stay", event("Check in: The Hoxton", evening, location: "The Hoxton")),
            ("an address abroad", event(evening, location: "Via Roma 12, Florence")),
            ("still to come", event(at(12, 20, 19), location: "Dante")),
        ]
        for (why, e) in out { XCTAssertTrue(suggest([], [e]).isEmpty, why) }
    }

    func testPlaceNamesInLocationFields() {
        XCTAssertEqual(placeName(inLocation: "Dante\n79-81 MacDougal St\nNew York, NY 10012"), "Dante")
        XCTAssertEqual(placeName(inLocation: "230 Fifth"), "230 Fifth", "a rooftop bar, not an address")
        XCTAssertEqual(placeName(inLocation: "Terminal 5, 610 W 56th St"), "Terminal 5", "a music venue")
        XCTAssertEqual(placeName(inLocation: "Rainbow Room"), "Rainbow Room")
        XCTAssertNil(placeName(inLocation: "230 Fifth Ave"))
        XCTAssertNil(placeName(inLocation: "Microsoft Teams Meeting"))
        XCTAssertNil(placeName(inLocation: "Conference room B"))
        XCTAssertNil(placeName(inLocation: "TBD"))
    }

    func testAnEventAndPhotosAtTheSameSpotAreOneStop() {
        let found = suggest(photos(4, from: at(12, 5, 20), dante, prefix: "d"),
                            [event("Dinner", at(12, 5, 19, 30), location: "Dante", spot: nearDante)])
        let stop = found.first?.stops.first
        XCTAssertEqual(found.first?.stops.count, 1)
        XCTAssertEqual(stop?.photoCount, 4)
        XCTAssertEqual(stop?.placeHint, "Dante")
        XCTAssertEqual(stop?.arrivedAt, at(12, 5, 19, 30))
    }

    func testAnEventElsewhereIsItsOwnStop() {
        let found = suggest(photos(4, from: at(12, 5, 22), westlight, prefix: "w"),
                            [event("Dinner", at(12, 5, 19), location: "Dante", spot: dante)])
        XCTAssertEqual(found.first?.stops.map(\.photoCount), [0, 4])
    }

    // MARK: Matching to places

    private func photoStop(_ spot: (lat: Double, lon: Double)) -> SuggestedStop {
        photoStops(photos(2, from: at(12, 5, 21), spot, prefix: "p"))[0]
    }
    private func eventStop(_ location: String, spot: (lat: Double, lon: Double)? = nil) -> SuggestedStop {
        suggest([], [event(at(12, 5, 19), location: location, spot: spot)])[0].stops[0]
    }

    func testAPhotoStopTakesTheClosestPlace() {
        // Changed on purpose (the Deepvision checklist): the place next door is now 44 m away, not
        // 60 m. A stop accurate to 10 m looks 50 m around itself (1.5 x its accuracy, 50 m floor),
        // where it used to look 120 m whatever the fix said.
        let here = place("Dante", .drinks, dante)
        let next = place("Caffe Reggio", .dinner, nextToDante)
        let far = place("Westlight", .drinks, westlight)
        let m = matchStop(photoStop(dante), candidates: [far, next, here])
        XCTAssertEqual(m?.place, here)
        XCTAssertEqual(m?.alternatives, [next], "a place across the river is never offered")
    }

    func testASharpFixWeighsTheBlockAndAVagueOneLooksFurther() {
        let here = place("Dante", .drinks, dante)
        let down = place("Caffe Reggio", .dinner, nearDante)   // 60 m
        let sharp = photoStops([photo("a", at(12, 5, 21), dante, accuracy: 10),
                                photo("b", at(12, 5, 21, 5), dante, accuracy: 10)])[0]
        XCTAssertEqual(matchStop(sharp, candidates: [here, down])?.alternatives, [],
                       "60 m is down the block from a fix good to 10 m")
        let vague = photoStops([photo("a", at(12, 5, 21), dante, accuracy: 60),
                                photo("b", at(12, 5, 21, 5), dante, accuracy: 60)])[0]
        XCTAssertEqual(vague.accuracy, 60)
        XCTAssertEqual(matchStop(vague, candidates: [here, down])?.alternatives, [down],
                       "a fix good to 60 m could be either")
    }

    func testABarBeatsACafeThatIsALittleCloser() {
        let cafe = place("Coffee", .coffee, dante)
        let bar = place("Bar", .drinks, (lat: dante.lat + 0.0003, lon: dante.lon))   // about 33 m
        XCTAssertEqual(matchStop(photoStop(dante), candidates: [cafe, bar])?.place, bar)
        XCTAssertEqual(matchStop(photoStop(dante), candidates: [cafe])?.place, cafe)
    }

    func testAShopIsNeverGuessedFromPhotos() {
        XCTAssertNil(matchStop(photoStop(dante), candidates: [place("Bank", .other, dante)]))
        XCTAssertNil(matchStop(photoStop(dante), candidates: []))
    }

    func testAlternativesAreCapped() {
        let many = (0..<9).map { place("Bar \($0)", .drinks, (lat: dante.lat + Double($0) * 0.0001, lon: dante.lon)) }
        XCTAssertEqual(matchStop(photoStop(dante), candidates: many)?.alternatives.map(\.name),
                       ["Bar 1", "Bar 2", "Bar 3", "Bar 4"])
    }

    func testAnEventIsMatchedByName() {
        let right = place("Dante NYC", .drinks, dante)
        let wrong = place("Westlight", .drinks, westlight)
        XCTAssertEqual(matchStop(eventStop("Dante"), candidates: [wrong, right])?.place, right)
        XCTAssertNil(matchStop(eventStop("Dante"), candidates: [wrong]), "no match is dropped, not guessed")
    }

    func testAnEventWithCoordinatesTakesTheBranchClosestToThem() {
        let otherBranch = place("Dante", .drinks, westlight)
        let here = place("Dante", .drinks, nearDante)
        XCTAssertEqual(matchStop(eventStop("Dante", spot: dante), candidates: [otherBranch, here])?.place, here)
        XCTAssertNil(matchStop(eventStop("Dante", spot: dante), candidates: [otherBranch]))
    }

    func testPhotosAtAnEventFallBackToWhatIsNearby() {
        let night = suggest(photos(2, from: at(12, 5, 20), dante, prefix: "d"),
                            [event(at(12, 5, 19), location: "Somewhere Closed", spot: dante)])[0]
        // Changed on purpose (the Deepvision checklist): 44 m away, not 60 m. See
        // `testAPhotoStopTakesTheClosestPlace`.
        let nearby = place("Caffe Reggio", .dinner, nextToDante)
        XCTAssertEqual(matchStop(night.stops[0], candidates: [nearby])?.place, nearby)
    }

    func testPlaceNamesMatch() {
        XCTAssertTrue(placeNamesMatch("Joe's Pizza", "Joe’s Pizza of NYC"))
        XCTAssertTrue(placeNamesMatch("Café Select", "cafe select"))
        XCTAssertTrue(placeNamesMatch("The Dead Rabbit", "Dead Rabbit"))
        XCTAssertTrue(placeNamesMatch("Dante 79-81 MacDougal St", "Dante"))
        XCTAssertFalse(placeNamesMatch("Bar Pisellino", "Bar Pitti"))
        XCTAssertFalse(placeNamesMatch("New York", "The New York"), "only filler words say nothing")
        XCTAssertFalse(placeNamesMatch("New York Bar", "Dive Bar"), "a bar in Tokyo, not every bar")
        XCTAssertTrue(placeNamesMatch("New York Bar", "New York Bar Tokyo"))
        XCTAssertFalse(placeNamesMatch("", "Dante"))
    }

    // MARK: Changing and merging stops

    private func matched(_ id: String, _ p: ImportPlace, _ date: Date, photos: Int = 0, title: String? = nil,
                         ids: [String] = []) -> MatchedStop {
        MatchedStop(id: id, place: p, alternatives: [], arrivedAt: date, photoCount: photos, eventTitle: title,
                    photoIds: ids)
    }

    func testChangingAPlaceCanBeChangedBack() {
        let a = place("A", .drinks, dante), b = place("B", .dinner, dante), c = place("C", .dinner, dante)
        var s = matched("1", a, at(12, 5, 21))
        s.alternatives = [b, c]
        s.change(to: c)
        XCTAssertEqual(s.place, c)
        XCTAssertEqual(s.alternatives, [b, a])
        s.change(to: a)
        XCTAssertEqual(s.place, a)
        s.change(to: place("Never offered", .drinks, dante))
        XCTAssertEqual(s.place, a)
    }

    func testTheNightIsNamedAfterItsFirstEvent() {
        let p = place("Dante", .drinks, dante)
        let photosOnly = matched("1", p, at(12, 5, 19), photos: 3)
        XCTAssertNil(suggestedNightName([photosOnly]))
        XCTAssertNil(suggestedNightName([photosOnly, matched("2", p, at(12, 5, 20), title: "  ")]))
        XCTAssertEqual(suggestedNightName([photosOnly, matched("2", p, at(12, 5, 20), title: " Rooftop\nbirthday "),
                                           matched("3", p, at(12, 5, 22), title: "Jazz")]), "Rooftop birthday")
    }

    func testTheSamePlaceTwiceIsOneStop() {
        let p = place("Dante", .drinks, dante)
        let merged = mergingSamePlace([matched("photos", p, at(12, 5, 20), photos: 4),
                                       matched("event", p, at(12, 5, 19), title: "Dinner"),
                                       matched("later", place("Westlight", .drinks, westlight), at(12, 5, 23), photos: 2)])
        XCTAssertEqual(merged.map(\.id), ["event", "later"])
        XCTAssertEqual(merged.map(\.photoCount), [4, 2])
        XCTAssertEqual(merged.first?.eventTitle, "Dinner")
    }

    func testTwoBranchesOfOneNameStaySeparate() {
        let merged = mergingSamePlace([matched("1", place("Joe's", .dinner, dante), at(12, 5, 19)),
                                       matched("2", place("Joe's", .dinner, westlight), at(12, 5, 23))])
        XCTAssertEqual(merged.count, 2)
    }

    func testStopTimesRoundDownToAQuarterHour() {
        let p = place("Dante", .drinks, dante)
        XCTAssertEqual(matched("1", p, at(12, 5, 21, 44)).timeMinutes(), 21 * 60 + 30)
        XCTAssertEqual(matched("1", p, at(12, 5, 23, 59)).timeMinutes(), 23 * 60 + 45)
        // 7:00 AM would sort to the start of the night.
        XCTAssertEqual(matched("1", p, at(12, 6, 6, 58)).timeMinutes(), 6 * 60 + 45)
    }

    // MARK: Photos on the card

    func testPhotoIdsFollowTheirStopInTheOrderTaken() {
        // Out of order in, back at Dante after one photo at Westlight (a stop of its own now that
        // one photo is enough: it used to be left out).
        let stops = photoStops([photo("c", at(12, 5, 22), dante), photo("b", at(12, 5, 21), westlight),
                                photo("a", at(12, 5, 20), dante), photo("d", at(12, 5, 22, 5), nearDante)])
        XCTAssertEqual(stops.map(\.photoIds), [["a", "c", "d"], ["b"]])
        XCTAssertEqual(stops.map(\.photoCount), [3, 1])
    }

    func testPhotoIdsSurviveAnEventAtTheSameSpotAndMatching() throws {
        let night = try XCTUnwrap(suggest(photos(3, from: at(12, 5, 20), dante, prefix: "d"),
                                          [event("Dinner", at(12, 5, 19, 30), location: "Dante", spot: nearDante)]).first)
        XCTAssertEqual(night.stops.map(\.photoIds), [["d0", "d1", "d2"]])
        let m = try XCTUnwrap(matchStop(night.stops[0], candidates: [place("Dante", .drinks, dante)]))
        XCTAssertEqual(m.photoIds, ["d0", "d1", "d2"])
        XCTAssertEqual(m.photoCount, 3)
        // An event on its own has no photos.
        XCTAssertEqual(eventStop("Dante").photoIds, [])
    }

    func testMergedStopsKeepBothSetsOfPhotos() {
        let p = place("Dante", .drinks, dante)
        let merged = mergingSamePlace([matched("late", p, at(12, 5, 21), photos: 2, ids: ["c", "d"]),
                                       matched("early", p, at(12, 5, 20), photos: 2, ids: ["a", "b"])])
        XCTAssertEqual(merged.map(\.photoIds), [["a", "b", "c", "d"]])
    }

    func testChoosingASearchedPlaceKeepsTheGuessToGoBackTo() {
        let a = place("Bar Pisellino", .drinks, dante), b = place("Via Carota", .dinner, dante)
        let searched = place("Employees Only", .drinks, nearDante)
        var s = matched("1", a, at(12, 5, 21))
        s.alternatives = [b]
        s.choose(b)
        XCTAssertEqual(s.place, b, "an alternative swaps, as change(to:) does")
        XCTAssertEqual(s.alternatives, [a])
        s.choose(searched)
        XCTAssertEqual(s.place, searched)
        XCTAssertEqual(s.alternatives, [b, a], "the place it replaced comes first")
        s.choose(searched)
        XCTAssertEqual(s.alternatives, [b, a], "choosing the same place again changes nothing")
        s.choose(a)
        XCTAssertEqual(s.place, a)
        XCTAssertEqual(s.alternatives, [b, searched])
    }

    func testMapPinsAreNumberedLikeTheList() {
        let lost = ImportPlace(name: "Nowhere", category: .drinks, latitude: 0, longitude: 0)
        let stops = [matched("1", place("Dante", .drinks, dante), at(12, 5, 19), photos: 2, ids: ["a", "b"]),
                     matched("2", lost, at(12, 5, 20)),
                     matched("3", place("Westlight", .drinks, westlight), at(12, 5, 22))]
        let pins = importMapPins(stops)
        XCTAssertEqual(pins.map(\.stopId), ["1", "3"], "a stop with no location isn't on the map")
        XCTAssertEqual(pins.map(\.number), [1, 3], "but keeps its number from the list")
        XCTAssertEqual(pins.map(\.photoId), ["a", nil], "no photo: the pin shows the category")
    }

    func testNoPhotosAndNoLocationsMeansNoMap() {
        let lost = ImportPlace(name: "Nowhere", category: .drinks, latitude: 0, longitude: 0)
        XCTAssertEqual(importMapPins([matched("1", lost, at(12, 5, 20))]), [])
        XCTAssertEqual(importMapPins([]), [])
    }

    func testThePagerStartsAtTheTappedStop() {
        let p = place("Dante", .drinks, dante)
        let stops = [matched("1", p, at(12, 5, 19), ids: ["a", "b"]), matched("2", p, at(12, 5, 20)),
                     matched("3", p, at(12, 5, 22), ids: ["e", "f"])]
        XCTAssertEqual(importPagerPhotoIds(stops, startingAt: "3"), ["e", "f", "a", "b"])
        XCTAssertEqual(importPagerPhotoIds(stops, startingAt: "1"), ["a", "b", "e", "f"])
        XCTAssertEqual(importPagerPhotoIds(stops, startingAt: "gone"), ["a", "b", "e", "f"])
    }

    func testDistance() {
        XCTAssertEqual(distanceMeters(40.0, -74.0, 41.0, -74.0), 111_195, accuracy: 10)
        XCTAssertEqual(distanceMeters(40.7, -74.0, 40.7, -74.0), 0)
    }
}
