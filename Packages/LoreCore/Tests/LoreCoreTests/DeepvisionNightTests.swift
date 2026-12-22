import XCTest
@testable import LoreCore

/// A whole made-up night through Deepvision (DeepvisionNight.swift), the way the test harness
/// runs a folder of photos: dinner, a cab, a bar on a dense block, a late bar. Every stop's nearest
/// place is the wrong one, so the location alone gets none of them and the hints get all three.
final class DeepvisionNightTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours past midnight are the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }

    private typealias Spot = (lat: Double, lon: Double)
    private func move(_ s: Spot, north: Double, east: Double) -> Spot {
        (s.lat + north / 111_320, s.lon + east / (111_320 * cos(s.lat * .pi / 180)))
    }
    private let dinner: Spot = (40.7330, -74.0040)
    private let cab: Spot = (40.7312, -74.0026)
    private let block: Spot = (40.7290, -74.0010)
    private let late: Spot = (40.7255, -73.9985)

    private func venue(_ name: String, _ category: String, at s: Spot, north: Double, east: Double, _ address: String) -> DeepvisionVenue {
        let p = move(s, north: north, east: east)
        return DeepvisionVenue(name: name, category: category, latitude: p.lat, longitude: p.lon, address: address,
                               area: "New York, NY")
    }
    private var venues: [DeepvisionVenue] {
        [venue("Corner Bistro", "Dinner", at: dinner, north: 0, east: 5, "331 W 4th St"),
         venue("Via Carota", "Dinner", at: dinner, north: 30, east: 0, "51 Grove St"),
         venue("Corner Tap", "Drinks", at: block, north: 0, east: 6, "1 Example St"),
         venue("Bar Goto", "Drinks", at: block, north: -20, east: 0, "245 Eldridge St"),
         venue("Attaboy Annex", "Drinks", at: block, north: 0, east: -28, "2 Example St"),
         venue("Dante", "Drinks", at: block, north: 33, east: 0, "79-81 MacDougal St"),
         venue("Night Owl", "Drinks", at: late, north: 0, east: 8, "3 Example St"),
         venue("Attaboy", "Drinks", at: late, north: 25, east: 0, "134 Eldridge St")]
    }

    private func photos(_ prefix: String, at s: Spot, _ times: [Date], accuracy: Double, altitude: Double? = nil) -> [ImportPhoto] {
        times.enumerated().map { i, t in
            ImportPhoto(id: "\(prefix)\(i)", takenAt: t, latitude: s.lat, longitude: s.lon, accuracy: accuracy,
                        altitude: altitude.map { PhotoAltitude(meters: $0, accuracy: 3) })
        }
    }
    private var taken: [ImportPhoto] {
        photos("d", at: dinner, [at(19, 35), at(19, 50), at(20, 30)], accuracy: 20)
            + photos("c", at: cab, [at(21, 10), at(21, 12)], accuracy: 15)
            + photos("b", at: block, [at(21, 40), at(22, 10), at(22, 45)], accuracy: 35)
            + photos("l", at: late, [at(23, 40), at(0, 10), at(0, 50)], accuracy: 30)
    }
    private var riding: [MotionSample] {
        [MotionSample(startsAt: at(19), kind: .stationary), MotionSample(startsAt: at(21, 2), kind: .automotive),
         MotionSample(startsAt: at(21, 25), kind: .walking), MotionSample(startsAt: at(21, 35), kind: .stationary)]
    }
    private var events: [ImportEvent] {
        [ImportEvent(id: "ot", title: "Dinner for 4", startsAt: at(19, 30), endsAt: at(21),
                     location: "Via Carota, 51 Grove St, New York, NY", latitude: dinner.lat, longitude: dinner.lon,
                     notes: "Booked on OpenTable")]
    }
    private var crowdAreas: [DeepvisionFixtures.CrowdArea] {
        [DeepvisionFixtures.CrowdArea(
            latitude: late.lat, longitude: late.lon, radius: 150,
            crowd: DeepvisionCrowd(
                venues: [CrowdVenue(name: "Attaboy", category: "Drinks", latitude: 40.726, longitude: -73.998, strength: 3, friends: 2)],
                friends: [ColocatedFriend(userId: "u1", username: "mia"), ColocatedFriend(userId: "u2", username: "kai")],
                consensus: VenueConsensus(name: "Attaboy", people: 2, confident: true, weight: 4)))]
    }
    private let truth = [DeepvisionTruth(venue: "Via Carota"), DeepvisionTruth(venue: "Dante"), DeepvisionTruth(venue: "Attaboy")]

    private func run(hints: Bool) -> [DeepvisionNight.Resolved] {
        let stops = DeepvisionNight.stops(photos: taken, events: hints ? events : [], motion: riding, timeZone: newYork)
        let altitudes = taken.compactMap(LocatedAltitude.init)
        return DeepvisionNight.merging(stops.map { stop in
            let nearby = DeepvisionFixtures.candidates(for: stop, in: venues, radius: DeepvisionNight.lookupRadius(for: stop))
            guard hints else { return DeepvisionNight.resolve(stop, candidates: nearby) }
            return DeepvisionNight.resolve(
                stop, candidates: nearby, events: events, altitudes: altitudes,
                photoText: stop.photoIds.contains("b1") ? [["DANTE", "Negroni Sbagliato 16"]] : [],
                crowd: DeepvisionFixtures.crowd(for: stop, in: crowdAreas),
                companions: stop.photoIds.contains("l0") ? 2 : 0)
        })
    }

    // MARK: Stops

    func testPhotosBecomeStopsAndARideMakesNone() {
        let withMotion = DeepvisionNight.stops(photos: taken, motion: riding, timeZone: newYork)
        XCTAssertEqual(withMotion.map(\.photoIds), [["d0", "d1", "d2"], ["b0", "b1", "b2"], ["l0", "l1", "l2"]])
        XCTAssertEqual(withMotion.map(\.arrival), [at(19, 35), at(21, 40), at(23, 40)])
        XCTAssertEqual(withMotion.map(\.departure), [at(20, 30), at(22, 45), at(0, 50)])
        XCTAssertEqual(withMotion.map(\.timeZone), [newYork, newYork, newYork])
        XCTAssertEqual(withMotion.first?.accuracy, 20)

        let noMotion = DeepvisionNight.stops(photos: taken, timeZone: newYork)
        XCTAssertEqual(noMotion.count, 4, "without Core Motion, two photos from the cab at a light look like a stop")
        XCTAssertEqual(DeepvisionNight.stops(photos: [], timeZone: newYork), [])
    }

    func testAnEventJoinsItsPhotoStopOrStandsAlone() {
        let stops = DeepvisionNight.stops(photos: taken, events: events, motion: riding, timeZone: newYork)
        XCTAssertEqual(stops.count, 3, "the dinner event is the dinner photos' stop, not a fourth")
        XCTAssertEqual(stops[0].placeHint, "Via Carota")
        XCTAssertEqual(stops[0].eventTitle, "Dinner for 4")
        XCTAssertEqual(stops[0].arrival, at(19, 30), "the event says when the night got there")
        XCTAssertEqual(stops[0].departure, at(21), "and when it ended, later than the last photo")

        let show = ImportEvent(id: "show", title: "Late set", startsAt: at(1, 30), endsAt: at(3),
                               location: "Blue Note, 131 W 3rd St, New York, NY")
        let more = DeepvisionNight.stops(photos: taken, events: events + [show], motion: riding, timeZone: newYork)
        XCTAssertEqual(more.count, 4)
        XCTAssertEqual(more.last?.placeHint, "Blue Note")
        XCTAssertEqual(more.last?.photoIds, [])
        XCTAssertNil(more.last?.latitude)

        var declined = events[0]
        declined.status = CalendarEventStatus(isDeclined: true)
        XCTAssertNil(DeepvisionNight.stops(photos: taken, events: [declined], motion: riding, timeZone: newYork)[0].placeHint)
    }

    func testAVisitGivesTheStopItsRealTimesAndARideThroughDropsIt() {
        let stayed = DraftVisit(arrival: at(21, 32), departure: at(23, 5), latitude: block.lat, longitude: block.lon, accuracy: 30)
        let stops = DeepvisionNight.stops(photos: taken, visits: [stayed], motion: riding, timeZone: newYork)
        XCTAssertEqual(stops[1].arrival, at(21, 32))
        XCTAssertEqual(stops[1].departure, at(23, 5))
        XCTAssertEqual(stops[1].visit?.verdict, .stopped)
        XCTAssertEqual(stops[1].visit?.dwellMinutes, 93)
        XCTAssertNil(stops[0].visit, "no visit at dinner")

        // Core Location called the late bar a visit, but the phone was in a car the whole time.
        let passing = DraftVisit(arrival: at(23, 35), departure: at(23, 50), latitude: late.lat, longitude: late.lon)
        let driving = riding + [MotionSample(startsAt: at(23, 30), kind: .automotive)]
        let fewer = DeepvisionNight.stops(photos: taken, visits: [passing], motion: driving, timeZone: newYork)
        XCTAssertEqual(fewer.map { $0.photoIds.first }, ["d0", "b0"], "a ride never makes a stop")
    }

    // MARK: Places

    func testTheLocationAloneGetsTheNightWrong() {
        let report = DeepvisionReport(run(hints: false), photoCount: taken.count, truth: truth)
        XCTAssertEqual(report.stops.map(\.venue), ["Corner Bistro", "Corner Tap", "Night Owl"], "the nearest each time")
        XCTAssertEqual(report.accuracy?.correct, 0)
        XCTAssertEqual(report.accuracy?.top1, 0)
        // Deepvision v2 changed this on purpose: the stay's length and hour are now a hint of their
        // own ("sequence"). It backs a restaurant for the 55 minutes at dinner time and a bar for
        // the 70 minutes around midnight; the 9:40 PM stop's stay says nothing about a bar. The
        // picks are the same wrong ones as before: the stay can't tell two restaurants apart.
        XCTAssertEqual(report.stops.map(\.signals), [["gps", "hour", "sequence"], ["gps", "hour"], ["gps", "hour", "sequence"]])
        XCTAssertTrue(report.stops.allSatisfy { $0.decision != "locked" })
    }

    func testCalendarPhotosAndTheCrowdTogetherGetItRight() throws {
        let resolved = run(hints: true)
        let report = DeepvisionReport(resolved, photoCount: taken.count, truth: truth)
        XCTAssertEqual(report.stops.map(\.venue), ["Via Carota", "Dante", "Attaboy"])
        XCTAssertEqual(report.accuracy, DeepvisionReport.Accuracy(correct: 3, total: 3, top1: 1, correctInTop3: 3, top3: 1, notFound: []))
        XCTAssertEqual(report.stops.map(\.correct), [true, true, true])

        // Dinner: the calendar names it and the photos were there: locked.
        XCTAssertEqual(report.stops[0].decision, "locked")
        // (v2, on purpose: "sequence" joins it, an evening stay of 90 minutes at a restaurant.)
        XCTAssertEqual(report.stops[0].signals, ["gps", "hour", "calendar", "sequence"])
        XCTAssertEqual(report.stops[0].address, "51 Grove St")
        XCTAssertEqual(report.stops[0].timeRange, "7:30 PM – 9:00 PM")
        // The dense block: a sign in the photos.
        XCTAssertEqual(report.stops[1].signals, ["gps", "hour", "ocr"])
        XCTAssertTrue(report.stops[1].textFound)
        XCTAssertEqual(report.stops[1].alternatives.first, "Corner Tap")
        // The late bar: the crowd, and friends who were there.
        // (v2, on purpose: "sequence" joins it, 70 minutes at a bar around midnight, the last stop.)
        XCTAssertEqual(report.stops[2].signals, ["gps", "hour", "crowd", "colocation", "sequence"])
        XCTAssertEqual(report.stops[2].decision, "confident")
        XCTAssertEqual(report.stops[2].friendTags, ["@mia (likely)", "@kai (likely)"])
        XCTAssertEqual(report.stops[2].companions, 2)
        XCTAssertEqual(report.stops[2].timeRange, "11:40 PM – 12:50 AM")

        let plain = DeepvisionReport(run(hints: false), photoCount: taken.count, truth: truth)
        for (fused, gps) in zip(report.stops, plain.stops) {
            XCTAssertGreaterThan(fused.confidence, gps.confidence, "stop \(fused.number)")
        }
        XCTAssertEqual(resolved[1].venue?.address, "79-81 MacDougal St")
        XCTAssertEqual(resolved[1].signals.photoText.first?.first, "DANTE")
    }

    func testAStopWithNothingNearbyIsStillListed() {
        let stops = DeepvisionNight.stops(photos: taken, motion: riding, timeZone: newYork)
        let nowhere = DeepvisionNight.resolve(stops[0], candidates: [])
        // No business near the photos: someone's place, asked about.
        XCTAssertEqual(nowhere.venue?.name, DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertEqual(nowhere.verdict.confidence, DeepvisionHouseParty.locatedConfidence)
        XCTAssertEqual(nowhere.verdict.decision, .ask)
        let report = DeepvisionReport([nowhere], photoCount: 3, truth: [DeepvisionTruth(venue: "Via Carota")])
        XCTAssertEqual(report.stops[0].correct, false)
        XCTAssertTrue(report.text().contains("1. \(DeepvisionConfig.defaultHousePartyLabel)"), report.text())

        // The morning after, a walk home isn't a party: still listed, with no place.
        let morning = [ImportPhoto(id: "walk", takenAt: at(11), latitude: 40.7000, longitude: -73.9000, accuracy: 10)]
        let walk = DeepvisionNight.stops(photos: taken + morning, motion: riding, timeZone: newYork).filter(\.isNextDay)
        guard walk.count == 1 else { return XCTFail("\(walk)") }
        let unknown = DeepvisionNight.resolve(walk[0], candidates: [])
        XCTAssertNil(unknown.venue)
        XCTAssertEqual(unknown.verdict.confidence, 0)
        XCTAssertTrue(DeepvisionReport([unknown], photoCount: 1).text().contains("1. Unknown place"))
    }

    func testTwoStopsAtOnePlaceBecomeOne() {
        // Back at the dinner spot hours later: another visit, the same restaurant.
        let back = photos("r", at: dinner, [at(1, 20), at(1, 30), at(1, 40)], accuracy: 20)
        let stops = DeepvisionNight.stops(photos: taken + back, events: events, motion: riding, timeZone: newYork)
        XCTAssertEqual(stops.count, 4)
        let resolved = stops.map { stop -> DeepvisionNight.Resolved in
            let nearby = DeepvisionFixtures.candidates(for: stop, in: venues, radius: DeepvisionNight.lookupRadius(for: stop))
            return DeepvisionNight.resolve(stop, candidates: nearby, events: events,
                                           photoText: stop.photoIds.contains("r0") ? [["VIA CAROTA"]] : [])
        }
        XCTAssertEqual(resolved.map { $0.venue?.name }.first, "Via Carota")
        XCTAssertEqual(resolved.map { $0.venue?.name }.last, "Via Carota")
        let merged = DeepvisionNight.merging(resolved)
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged[0].stop.photoIds, ["d0", "d1", "d2", "r0", "r1", "r2"])
        XCTAssertEqual(merged[0].stop.departure, at(1, 40))
        XCTAssertEqual(merged[0].verdict.decision, .locked, "the surer of the two verdicts")
    }

    // MARK: Which photos to read

    func testSharpnessIsHighForEdgesAndLowForBlur() {
        let flat = [UInt8](repeating: 128, count: 64 * 64)
        XCTAssertEqual(PhotoSharpness.score(gray: flat, width: 64, height: 64), 0)
        var stripes = flat, soft = flat
        for y in 0..<64 {
            for x in 0..<64 {
                stripes[y * 64 + x] = (x / 4) % 2 == 0 ? 20 : 235      // letters: hard edges
                soft[y * 64 + x] = UInt8(20 + 215 * x / 63)            // a smooth gradient: no edges
            }
        }
        let sharp = PhotoSharpness.score(gray: stripes, width: 64, height: 64)
        let blurry = PhotoSharpness.score(gray: soft, width: 64, height: 64)
        XCTAssertGreaterThan(sharp, 1000)
        XCTAssertLessThan(blurry, sharp / 100)
        XCTAssertEqual(PhotoSharpness.score(gray: [1, 2, 3], width: 2, height: 2), 0, "too small to say")
        XCTAssertEqual(PhotoSharpness.score(gray: [], width: 64, height: 64), 0, "a short buffer is no picture")
    }

    func testOnlyTheSharpestOneOrTwoPhotosAreRead() {
        XCTAssertEqual(PhotoSharpness.maxTextPhotos, 2)
        let ids = (0..<9).map { "p\($0)" }
        XCTAssertEqual(PhotoSharpness.toMeasure(ids), ["p0", "p3", "p5", "p8"], "the first, the last and two between")
        XCTAssertEqual(PhotoSharpness.toMeasure(["a"]), ["a"])
        func pick(_ scores: [Double?], count: Int = 2) -> [String] {
            PhotoSharpness.sharpest(scores.enumerated().map { (id: "p\($0.offset)", sharpness: $0.element) }, count: count)
        }
        XCTAssertEqual(pick([10, 900, 40, 500]), ["p1", "p3"], "the two sharpest, in the order taken")
        XCTAssertEqual(pick([10, 900, 40, 500], count: 1), ["p1"])
        XCTAssertEqual(pick([10, 900]), ["p0", "p1"], "two or fewer: all of them")
        XCTAssertEqual(pick([nil, nil, nil, nil]), ["p0", "p3"], "nothing measured: the way in and the way out")
        XCTAssertEqual(pick([nil, 5, nil, nil]), ["p0", "p1"], "a measured photo before an unmeasured one")
        XCTAssertEqual(pick([7, 7, 7]), ["p0", "p1"], "a tie goes to the earlier")
        XCTAssertEqual(pick([]), [])
    }
}
