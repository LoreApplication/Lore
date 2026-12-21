import XCTest
@testable import LoreCore

/// Photos into stops when it's hard: two bars side by side, photos from the walk or the cab, one
/// photo with a wrong location, and coming back hours later. Plus what the morning draft keeps
/// from screenshots and from a visit's accuracy. Made-up spots around one corner.
final class PhotoClusteringTests: XCTestCase {
    private typealias Spot = (lat: Double, lon: Double)
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var calendar: Calendar { storedDayCalendar(timeZone: newYork) }
    private let door: Spot = (40.7331, -74.0040)

    private func east(_ meters: Double, north: Double = 0) -> Spot {
        (door.lat + north / 111_320, door.lon + meters / (111_320 * cos(door.lat * .pi / 180)))
    }
    /// Minutes after 9 PM on Dec 5.
    private func at(_ minutes: Double) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 21))!.addingTimeInterval(minutes * 60)
    }
    private func photo(_ id: String, _ minutes: Double, _ p: Spot, accuracy: Double? = 10) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: at(minutes), latitude: p.lat, longitude: p.lon, accuracy: accuracy)
    }
    /// The photo ids of each stop.
    private func stops(_ photos: [ImportPhoto]) -> [[String]] { photoStops(photos).map(\.photoIds) }

    // MARK: Side by side

    func testTwoBarsBackToBackAreTwoStops() throws {
        let photos = [photo("a1", 0, east(0)), photo("a2", 20, east(6)), photo("a3", 45, east(-4)),
                      photo("b1", 55, east(70)), photo("b2", 80, east(76)), photo("b3", 100, east(68))]
        let found = photoStops(photos)
        XCTAssertEqual(found.map(\.photoIds), [["a1", "a2", "a3"], ["b1", "b2", "b3"]])
        XCTAssertEqual(found.map(\.arrivedAt), [at(0), at(55)])
        // Each stop's middle is at its own door, so each gets its own bar.
        let bars = [ImportPlace(name: "Corner Tap", category: .drinks, latitude: east(0).lat, longitude: east(0).lon),
                    ImportPlace(name: "Dante", category: .drinks, latitude: east(70).lat, longitude: east(70).lon)]
        XCTAssertEqual(found.compactMap { matchStop($0, candidates: bars)?.place.name }, ["Corner Tap", "Dante"])
        XCTAssertEqual(photoStops(photos.reversed()), found, "in any order")
    }

    func testThreeBarsInARow() {
        let photos = (0..<9).map { i in photo("\(i)", Double(i) * 15, east(Double(i / 3) * 55)) }
        XCTAssertEqual(stops(photos), [["0", "1", "2"], ["3", "4", "5"], ["6", "7", "8"]])
    }

    func testOneBigRoomStaysOneStop() {
        // Photos all over the room, back and forth.
        let spread = [0.0, 60, 10, 55, 5, 50].enumerated().map { i, m in photo("\(i)", Double(i) * 10, east(m)) }
        XCTAssertEqual(stops(spread).count, 1)
        // A little to the side, and no time to have left.
        let near = [photo("a1", 0, east(0)), photo("a2", 10, east(0)), photo("b1", 20, east(30)), photo("b2", 30, east(30))]
        XCTAssertEqual(stops(near).count, 1, "30 m is the other end of the bar")
        let quick = [photo("a1", 0, east(0)), photo("a2", 1, east(0)), photo("b1", 2, east(60)), photo("b2", 3, east(60))]
        XCTAssertEqual(stops(quick).count, 1, "a minute apart")
    }

    func testVagueLocationsAreNotReadAsNextDoor() {
        func move(_ accuracy: Double?) -> Int {
            stops([photo("a1", 0, east(0), accuracy: accuracy), photo("a2", 20, east(0), accuracy: accuracy),
                   photo("b1", 40, east(80), accuracy: accuracy), photo("b2", 60, east(80), accuracy: accuracy)]).count
        }
        XCTAssertEqual(move(10), 2)
        XCTAssertEqual(move(65), 1, "80 m is nothing for a 65 m fix")
        XCTAssertEqual(move(nil), 1, "the photos don't say")
        XCTAssertEqual(move(-1), 1)
    }

    func testOnePhotoNextDoorStaysWithTheStop() {
        XCTAssertEqual(stops([photo("a1", 0, east(0)), photo("a2", 20, east(0)), photo("b", 40, east(80))]),
                       [["a1", "a2", "b"]], "one photo isn't a stop, and isn't lost")
    }

    func testGoingBackToTheFirstOfTwoNeighborsAddsToIt() {
        let photos = [photo("a1", 0, east(0)), photo("a2", 15, east(0)), photo("b1", 30, east(80)),
                      photo("b2", 45, east(80)), photo("a3", 60, east(0)), photo("a4", 75, east(0))]
        XCTAssertEqual(stops(photos), [["a1", "a2", "a3", "a4"], ["b1", "b2"]])
    }

    // MARK: Hours later

    func testALongGapAtOneSpotIsAnotherVisit() {
        let photos = [photo("a1", -180, east(0)), photo("a2", -170, east(0)),
                      photo("b1", 60, east(5)), photo("b2", 70, east(5))]
        XCTAssertEqual(stops(photos), [["a1", "a2"], ["b1", "b2"]], "dinner at 6, back at 10")
        let sooner = [photo("a1", 0, east(0)), photo("a2", 10, east(0)), photo("b1", 130, east(5)), photo("b2", 140, east(5))]
        XCTAssertEqual(stops(sooner).count, 1, "two hours without a photo is still one visit")
    }

    func testTwoVisitsToOnePlaceAreShownOnce() {
        let bar = ImportPlace(name: "Corner Tap", category: .drinks, latitude: door.lat, longitude: door.lon)
        let found = photoStops([photo("a1", -180, east(0)), photo("a2", -170, east(0)),
                                photo("b1", 60, east(5)), photo("b2", 70, east(5))])
        let merged = mergingSamePlace(found.compactMap { matchStop($0, candidates: [bar]) })
        XCTAssertEqual(merged.map(\.photoIds), [["a1", "a2", "b1", "b2"]])
    }

    func testALonePhotoHoursLaterStaysWithItsStop() {
        XCTAssertEqual(stops([photo("a1", -180, east(0)), photo("a2", -170, east(0)), photo("late", 90, east(0))]),
                       [["a1", "a2", "late"]])
        // Two lone photos at one spot used to be no stop (a stop needed two photos in one visit).
        // One photo is a stop now, and two at one spot are one place, shown once.
        XCTAssertEqual(stops([photo("early", -180, east(0)), photo("late", 90, east(0))]), [["early", "late"]],
                       "one spot, hours apart: one place")
    }

    // MARK: On the way

    /// Five minutes' walk between two bars, with a photo every minute.
    private var walk: [ImportPhoto] {
        [photo("a1", 0, east(0)), photo("a2", 10, east(0))]
            + (1...4).map { photo("w\($0)", 10 + Double($0), east(Double($0) * 85)) }
            + [photo("b1", 15, east(425)), photo("b2", 30, east(425))]
    }

    func testPhotosFromTheWalkAreNoStop() throws {
        let found = photoStops(walk)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found.map(\.arrivedAt), [at(0), at(15)])
        // They don't pull a stop's middle into the street.
        XCTAssertEqual(try XCTUnwrap(found[0].longitude), east(0).lon, accuracy: 0.00001)
        XCTAssertEqual(try XCTUnwrap(found[1].longitude), east(425).lon, accuracy: 0.00001)
        // One taken just outside a bar stays with it. The ones halfway belong to neither.
        XCTAssertEqual(found.map(\.photoIds), [["a1", "a2", "w1"], ["w4", "b1", "b2"]])
    }

    func testPhotosFromACabAreNoStop() {
        let photos = [photo("a1", 0, east(0)), photo("a2", 10, east(0)),
                      photo("cab1", 14, east(1500)), photo("cab2", 14.2, east(1560)),
                      photo("b1", 18, east(3000)), photo("b2", 40, east(3000))]
        XCTAssertEqual(stops(photos), [["a1", "a2"], ["b1", "b2"]])
    }

    private func unsettled(_ photos: [ImportPhoto]) -> Set<Int> {
        PhotoMotion.unsettled(photos.map { ($0.takenAt, $0.fix) })
    }

    func testWhatCountsAsMoving() {
        XCTAssertEqual(unsettled(walk), [2, 3, 4, 5])
        XCTAssertEqual(unsettled([]), [])
        XCTAssertEqual(unsettled([photo("a", 0, east(0)), photo("b", 1, east(90))]), [], "nothing to tell from two")
        let hop = [photo("a", 0, east(0)), photo("b", 30, east(300)), photo("c", 60, east(600))]
        XCTAssertEqual(unsettled(hop), [], "half an hour between photos: a drink at each")
        let room = [photo("a", 0, east(0)), photo("b", 1, east(15)), photo("c", 2, east(30))]
        XCTAssertEqual(unsettled(room), [], "across a room")
        let arriving = [photo("a", 0, east(0)), photo("b", 2, east(200)), photo("c", 3, east(202)), photo("d", 4, east(200))]
        XCTAssertEqual(unsettled(arriving), [], "the first photo at the next bar was taken there")
        let vague = walk.map { ImportPhoto(id: $0.id, takenAt: $0.takenAt, latitude: $0.latitude,
                                           longitude: $0.longitude, accuracy: 65) }
        XCTAssertEqual(unsettled(vague), [], "85 m could be two vague fixes of one spot")
        let sameSecond = [photo("a", 0, east(0)), photo("b", 1, east(500)), photo("c", 1, east(500)), photo("d", 2, east(1000))]
        XCTAssertEqual(unsettled(sameSecond), [1, 2], "two at once are one moment")
    }

    func testOnePhotoWithAWrongLocationIsLeftOut() {
        let photos = [photo("a1", 0, east(0)), photo("a2", 10, east(0)), photo("off", 14, east(900)),
                      photo("a3", 20, east(0)), photo("a4", 30, east(0))]
        XCTAssertEqual(unsettled(photos), [2])
        XCTAssertEqual(stops(photos), [["a1", "a2", "a3", "a4"]])
        // Two there is somewhere you went.
        let went = [photo("a1", 0, east(0)), photo("x1", 12, east(900)), photo("x2", 18, east(900)), photo("a2", 28, east(0))]
        XCTAssertEqual(unsettled(went), [])
        // And so may be one, with an hour on each side.
        XCTAssertEqual(unsettled([photo("a1", 0, east(0)), photo("x", 60, east(900)), photo("a2", 120, east(0))]), [])
    }

    // MARK: Events

    func testAnEventBetweenTwoNeighborsNamesTheOneAtItsTime() {
        let photos = [photo("a1", -60, east(0)), photo("a2", -40, east(0)), photo("b1", 5, east(80)), photo("b2", 30, east(80))]
        let event = ImportEvent(id: "e", title: "Drinks", startsAt: at(0), endsAt: at(120), location: "Dante, New York, NY",
                                latitude: east(60).lat, longitude: east(60).lon)
        let nights = suggestNights(photos: photos, events: [event], excludedDates: [], now: at(60 * 24 * 3), timeZone: newYork)
        XCTAssertEqual(nights.first?.stops.map(\.placeHint), [nil, "Dante"])
        XCTAssertEqual(nights.first?.stops.map(\.photoIds), [["a1", "a2"], ["b1", "b2"]])
    }

    // MARK: The morning draft

    private func draftPhoto(_ id: String, _ minutes: Double, _ p: Spot?, screenshot: Bool = false) -> DraftPhoto {
        DraftPhoto(id: id, takenAt: at(minutes), latitude: p?.lat, longitude: p?.lon, accuracy: p == nil ? nil : 10,
                   isScreenshot: screenshot)
    }
    private func draft(visits: [DraftVisit] = [], _ photos: [DraftPhoto]) -> [DraftStop] {
        NightDraftRules.candidateStops(visits: visits, photos: photos, nightDate: "2026-12-05", now: at(13 * 60),
                                       calendar: calendar)
    }
    private func visit(_ from: Double, _ to: Double?, _ p: Spot, accuracy: Double? = nil) -> DraftVisit {
        DraftVisit(arrival: at(from), departure: to.map(at), latitude: p.lat, longitude: p.lon, accuracy: accuracy)
    }

    func testScreenshotsStayOutOfTheDraft() {
        let stops = draft(visits: [visit(0, 90, door)],
                          [draftPhoto("p", 10, door), draftPhoto("shot", 20, door, screenshot: true),
                           draftPhoto("shot2", 30, nil, screenshot: true)])
        XCTAssertEqual(stops.map(\.photoIds), [["p"]])
        XCTAssertEqual(draft((0..<4).map { draftPhoto("s\($0)", Double($0) * 5, door, screenshot: true) }), [],
                       "screenshots alone make no stop")
    }

    func testPhotosFromTheWalkMakeNoDraftStop() {
        let walking = (0..<8).map { draftPhoto("w\($0)", Double($0) * 0.6, east(Double($0) * 45)) }
        XCTAssertEqual(draft(walking), [])
        // At a visit, they're that stop's.
        let arriving = draft(visits: [visit(5, 90, east(360))], walking)
        XCTAssertEqual(arriving.map(\.photoIds), [["w4", "w5", "w6", "w7"]])
    }

    // MARK: A visit's accuracy

    func testAVisitKeepsARealAccuracyOnly() {
        XCTAssertEqual(visit(0, 60, door, accuracy: 24).accuracy, 24)
        for bad in [-1, 0, .nan, .infinity] as [Double] {
            XCTAssertNil(visit(0, 60, door, accuracy: bad).accuracy, "\(bad)")
        }
        XCTAssertNil(visit(0, 60, door).accuracy)
    }

    func testAccuracyIsSavedAndOldLogsStillLoad() throws {
        let log = [visit(0, 60, door, accuracy: 24), visit(70, nil, east(500), accuracy: .infinity)]
        let data = try JSONEncoder().encode(log)
        XCTAssertEqual(try JSONDecoder().decode([DraftVisit].self, from: data), log)
        let old = #"[{"arrival":0,"departure":600,"latitude":40.7,"longitude":-74}]"#
        let loaded = try JSONDecoder().decode([DraftVisit].self, from: Data(old.utf8))
        XCTAssertEqual(loaded.count, 1)
        XCTAssertNil(loaded[0].accuracy)
    }

    func testTheLogKeepsTheBetterLocationOfAVisit() {
        func logged(_ first: Double?, _ second: Double?) -> DraftVisit {
            let arrived = NightVisitLog.upsert(visit(0, nil, door, accuracy: first), into: [], now: at(0))
            return NightVisitLog.upsert(visit(0.5, 90, east(40), accuracy: second), into: arrived, now: at(90))[0]
        }
        XCTAssertEqual(logged(80, 20).accuracy, 20)
        XCTAssertEqual(logged(80, 20).longitude, east(40).lon)
        XCTAssertEqual(logged(20, 80).accuracy, 20)
        XCTAssertEqual(logged(20, 80).longitude, door.lon)
        XCTAssertEqual(logged(20, 80).departure, at(90), "the departure is kept either way")
        XCTAssertEqual(logged(nil, 80).accuracy, 80)
        XCTAssertEqual(logged(nil, nil).longitude, door.lon, "neither says: the first")
        XCTAssertEqual(logged(20, -1).accuracy, 20)
    }

    func testAStopCarriesItsVisitsAccuracy() {
        XCTAssertEqual(draft(visits: [visit(0, 60, door, accuracy: 24)], []).map(\.accuracy), [24])
        XCTAssertEqual(draft(visits: [visit(0, 60, door)], []).map(\.accuracy), [nil])
        // Core Location split one stay in two: the longer part's location, and how good it is.
        let split = draft(visits: [visit(0, 20, door, accuracy: 15), visit(25, 100, east(30), accuracy: 60)], [])
        XCTAssertEqual(split.map(\.accuracy), [60])
        XCTAssertEqual(split.map(\.longitude), [east(30).lon])
    }

    func testAVisitsAccuracyDecidesHowMuchDistanceCounts() {
        // At 9 PM a bar 45 m away against a cafe at the door's spot.
        let cafe = DraftPlaceCandidate(name: "Espresso Bar", category: .dinner, latitude: door.lat, longitude: door.lon)
        let bar = DraftPlaceCandidate(name: "Corner Tap", category: .drinks, latitude: east(45).lat, longitude: east(45).lon)
        func guess(_ accuracy: Double?) -> DraftVenueMatch? {
            NightDraftRules.pickVenue(for: draft(visits: [visit(0, 60, door, accuracy: accuracy)], [])[0],
                                      candidates: [cafe, bar], calendar: calendar)
        }
        XCTAssertEqual(guess(10)?.place, cafe, "a sharp fix: 45 m is next door")
        XCTAssertEqual(guess(100)?.place, bar, "a vague one: either could be it, and it's bar time")
        XCTAssertEqual(guess(100)?.isStrong, true)
        XCTAssertEqual(guess(1500)?.isStrong, false, "vaguer than anything nearby: asked about")
        XCTAssertEqual(guess(-1), guess(nil), "unknown: as before")
    }
}
