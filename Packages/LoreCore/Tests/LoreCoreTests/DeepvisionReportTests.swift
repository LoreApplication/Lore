import XCTest
@testable import LoreCore

/// The Deepvision test harness's input and output (DeepvisionReport.swift): the optional JSON
/// fixtures, the ground truth and its grading, and the report as text and JSON.
final class DeepvisionReportTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }
    private func json(_ text: String) -> Data { Data(text.utf8) }

    // MARK: Times

    func testFixtureTimesWithAnOffsetOrLocal() throws {
        XCTAssertEqual(try DeepvisionFixtures.date("2026-12-05T21:30:00-05:00", timeZone: .gmt), at(21, 30))
        XCTAssertEqual(try DeepvisionFixtures.date("2026-12-06T02:30:00Z", timeZone: newYork), at(21, 30))
        XCTAssertEqual(try DeepvisionFixtures.date("2026-12-06T02:30:00.250Z", timeZone: newYork), at(21, 30).addingTimeInterval(0.25))
        XCTAssertEqual(try DeepvisionFixtures.date("2026-12-05T21:30:00", timeZone: newYork), at(21, 30), "no offset: local")
        XCTAssertEqual(try DeepvisionFixtures.date(" 2026-12-05 21:30 ", timeZone: newYork), at(21, 30))
        XCTAssertThrowsError(try DeepvisionFixtures.date("half nine", timeZone: newYork)) { error in
            XCTAssertEqual(error as? DeepvisionFixtures.FixtureError, .badDate("half nine"))
            XCTAssertTrue("\(error)".contains("half nine"))
        }
    }

    // MARK: Fixtures

    func testCalendarFixture() throws {
        let events = try DeepvisionFixtures.events(json("""
        [{"title": "Dinner for 4", "start": "2026-12-05 19:30", "end": "2026-12-05 21:00",
          "location": "Via Carota, 51 Grove St, New York, NY", "notes": "Booked on OpenTable",
          "latitude": 40.733, "longitude": -74.004},
         {"start": "2026-12-05T22:00:00-05:00", "declined": true}]
        """), timeZone: newYork)
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0], ImportEvent(id: "fixture-0", title: "Dinner for 4", startsAt: at(19, 30), endsAt: at(21),
                                              location: "Via Carota, 51 Grove St, New York, NY", latitude: 40.733,
                                              longitude: -74.004, notes: "Booked on OpenTable"))
        XCTAssertEqual(events[1].endsAt, at(0), "no end: two hours")
        XCTAssertEqual(events[1].title, "")
        XCTAssertFalse(events[1].status.counts)
        XCTAssertEqual(CalendarVenueMatch.plan(events[0], calendar: cal)?.source, .openTable)
        XCTAssertEqual(try DeepvisionFixtures.events(json("[]"), timeZone: newYork), [])
    }

    func testABadFixtureSaysWhatIsWrong() {
        XCTAssertThrowsError(try DeepvisionFixtures.events(json(#"[{"title": "No time"}]"#), timeZone: newYork)) { error in
            XCTAssertEqual("\(error)", #"calendar.json isn't in the expected shape: "start" is missing at [0]"#)
        }
        XCTAssertThrowsError(try DeepvisionFixtures.venues(json("not json"))) { error in
            XCTAssertEqual("\(error)", "venues.json isn't in the expected shape: not JSON")
        }
        XCTAssertThrowsError(try DeepvisionFixtures.venues(json(#"[{"name": "Dante", "latitude": "north", "longitude": 1}]"#))) { error in
            XCTAssertEqual("\(error)", "venues.json isn't in the expected shape: wrong kind of value at [0].latitude")
        }
        XCTAssertThrowsError(try DeepvisionFixtures.events(json(#"[{"start": "soon"}]"#), timeZone: newYork)) { error in
            XCTAssertEqual(error as? DeepvisionFixtures.FixtureError, .badDate("soon"))
        }
        XCTAssertThrowsError(try DeepvisionTruth.parse(json(#"{"venues": 3}"#), timeZone: newYork))
    }

    private func stop(_ id: String, latitude: Double?, longitude: Double?, hint: String? = nil,
                      from: Date? = nil, to: Date? = nil) -> DeepvisionNight.Stop {
        let arrival = from ?? at(21, 30)
        let suggested = SuggestedStop(id: id, arrivedAt: arrival, photoCount: 0, placeHint: hint, latitude: latitude,
                                      longitude: longitude, timeZone: newYork)
        return DeepvisionNight.Stop(id: id, arrival: arrival, departure: to ?? at(22, 45), latitude: latitude,
                                    longitude: longitude, accuracy: nil, photoIds: [], eventTitle: nil, placeHint: hint,
                                    city: nil, timeZone: newYork, visit: nil, suggested: suggested)
    }

    func testVenuesFixtureStandsInForAppleMaps() throws {
        let venues = try DeepvisionFixtures.venues(json("""
        [{"name": "Dante", "category": "Drinks", "latitude": 40.7293, "longitude": -74.0010, "address": "79-81 MacDougal St, New York"},
         {"name": "Corner Tap", "latitude": 40.7290, "longitude": -74.0009},
         {"name": "Blue Note", "category": "Activity", "latitude": 40.7310, "longitude": -74.0006}]
        """))
        XCTAssertEqual(venues[0].address, "79-81 MacDougal St, New York")
        XCTAssertEqual(venues[0].place.category, .drinks)
        XCTAssertEqual(venues[1].place.category, .other, "no category: Other")
        let nearby = DeepvisionFixtures.candidates(for: stop("s", latitude: 40.7290, longitude: -74.0010), in: venues, radius: 120)
        XCTAssertEqual(nearby.map(\.name), ["Dante", "Corner Tap"], "what a lookup around the stop would return")
        let named = DeepvisionFixtures.candidates(for: stop("e", latitude: nil, longitude: nil, hint: "Blue Note"),
                                                  in: venues, radius: 120)
        XCTAssertEqual(named.map(\.name), ["Blue Note"], "and what a search for the event's place would")
        XCTAssertEqual(DeepvisionFixtures.candidates(for: stop("x", latitude: nil, longitude: nil), in: venues, radius: 120), [])
    }

    func testCrowdFixtureAnswersTheStopsItCovers() throws {
        let areas = try DeepvisionFixtures.crowd(json("""
        [{"latitude": 40.7290, "longitude": -74.0010,
          "crowd": [{"name": "Dante", "category": "Drinks", "latitude": 40.729, "longitude": -74.001, "strength": 3, "friends": 1}],
          "friends": [{"user_id": "u1", "username": "mia", "display_name": "Mia", "at_venue": true}],
          "venue": {"name": "Dante", "people": 2, "confident": true, "weight": 4}},
         {"latitude": 40.7255, "longitude": -73.9985, "radius": 40}]
        """))
        XCTAssertEqual(areas.map(\.radius), [150, 40])
        let here = try XCTUnwrap(DeepvisionFixtures.crowd(for: stop("s", latitude: 40.7291, longitude: -74.0011), in: areas))
        XCTAssertEqual(here.venues.map(\.name), ["Dante"])
        XCTAssertEqual(here.friends.map(\.username), ["mia"])
        XCTAssertEqual(here.consensus, VenueConsensus(name: "Dante", people: 2, confident: true, weight: 4))
        XCTAssertEqual(DeepvisionFixtures.crowd(for: stop("l", latitude: 40.7255, longitude: -73.9985), in: areas), DeepvisionCrowd.none,
                       "an area with nothing in it: the server had nothing to say")
        XCTAssertNil(DeepvisionFixtures.crowd(for: stop("far", latitude: 40.75, longitude: -73.98), in: areas))
        XCTAssertNil(DeepvisionFixtures.crowd(for: stop("event", latitude: nil, longitude: nil), in: areas))
    }

    func testVisitsAndMotionFixtures() throws {
        let visits = try DeepvisionFixtures.visits(json("""
        [{"arrival": "2026-12-05 21:32", "departure": "2026-12-05 23:05", "latitude": 40.729, "longitude": -74.001, "accuracy": 30},
         {"arrival": "2026-12-05 23:40", "latitude": 40.7255, "longitude": -73.9985}]
        """), timeZone: newYork)
        XCTAssertEqual(visits, [DraftVisit(arrival: at(21, 32), departure: at(23, 5), latitude: 40.729, longitude: -74.001, accuracy: 30),
                                DraftVisit(arrival: at(23, 40), departure: nil, latitude: 40.7255, longitude: -73.9985)])
        let motion = try DeepvisionFixtures.motion(json("""
        [{"at": "2026-12-05 21:02", "kind": "automotive"}, {"at": "2026-12-05 21:25", "kind": "Walking", "confidence": "medium"},
         {"at": "2026-12-05 21:35", "kind": "stationary", "confidence": "low"}, {"at": "2026-12-05 23:10", "kind": "hovering"}]
        """), timeZone: newYork)
        XCTAssertEqual(motion, [MotionSample(startsAt: at(21, 2), kind: .automotive, confidence: .high),
                                MotionSample(startsAt: at(21, 25), kind: .walking, confidence: .medium),
                                MotionSample(startsAt: at(21, 35), kind: .stationary, confidence: .low),
                                MotionSample(startsAt: at(23, 10), kind: .unknown, confidence: .high)])
    }

    // MARK: Ground truth

    func testGroundTruthAsNamesOrWithTimes() throws {
        XCTAssertEqual(try DeepvisionTruth.parse(json(#"["Via Carota", "Dante"]"#), timeZone: newYork),
                       [DeepvisionTruth(venue: "Via Carota"), DeepvisionTruth(venue: "Dante")])
        XCTAssertEqual(try DeepvisionTruth.parse(json(#"{"stops": [{"venue": "Dante", "time": "2026-12-05 22:00"}, "Attaboy"]}"#),
                                                 timeZone: newYork),
                       [DeepvisionTruth(venue: "Dante", time: at(22)), DeepvisionTruth(venue: "Attaboy")])
        XCTAssertEqual(try DeepvisionTruth.parse(json("[]"), timeZone: newYork), [])
    }

    func testTruthsLineUpByOrderOrByTime() {
        let stops = [(arrival: at(19, 30), departure: at(21)), (arrival: at(21, 40), departure: at(22, 45)),
                     (arrival: at(23, 40), departure: at(0, 50))]
        let names = ["A", "B", "C", "D"].map { DeepvisionTruth(venue: $0) }
        XCTAssertEqual(DeepvisionTruth.assign(names, to: stops), [0, 1, 2, nil], "in order; a fourth has no stop")
        let timed = [DeepvisionTruth(venue: "late", time: at(0, 15)), DeepvisionTruth(venue: "dinner", time: at(20)),
                     DeepvisionTruth(venue: "after", time: at(21, 20)), DeepvisionTruth(venue: "dawn", time: at(5))]
        XCTAssertEqual(DeepvisionTruth.assign(timed, to: stops), [2, 0, 1, nil],
                       "by time, in any order; 20 minutes before a stop is that stop; 5 AM is nobody's")
        let twice = [DeepvisionTruth(venue: "x", time: at(22)), DeepvisionTruth(venue: "y", time: at(22, 5))]
        XCTAssertEqual(DeepvisionTruth.assign(twice, to: [stops[1]]), [0, nil], "a stop answers one truth")
        XCTAssertEqual(DeepvisionTruth.assign([], to: stops), [])
    }

    // MARK: The report

    private func resolved(_ name: String?, from: Date, to: Date, verdict: DeepvisionVerdict,
                          signals: DeepvisionSignals = .none, alternatives: [String] = [],
                          tags: [Deepvision.TagSuggestion] = [], photos: Int = 3) -> DeepvisionNight.Resolved {
        var s = stop(name ?? "none", latitude: 40.729, longitude: -74.001, from: from, to: to)
        s.photoIds = (0..<photos).map { "p\($0)" }
        return DeepvisionNight.Resolved(
            stop: s,
            venue: name.map { DeepvisionVenue(name: $0, category: "Drinks", latitude: 40.729, longitude: -74.001,
                                              address: "79-81 MacDougal St, New York") },
            alternatives: alternatives.map { DeepvisionVenue(name: $0, latitude: 40.729, longitude: -74.001) },
            verdict: verdict, signals: signals, friendTags: tags)
    }

    private var night: [DeepvisionNight.Resolved] {
        [resolved("Dante", from: at(21, 30), to: at(22, 45),
                  verdict: DeepvisionVerdict(confidence: 0.9712, decision: .locked, fired: [.ocr, .gps, .calendar], agreeing: 2),
                  signals: DeepvisionSignals(photoText: [["DANTE"]]), alternatives: ["Corner Tap", "Bar Goto"],
                  tags: [Deepvision.TagSuggestion(friend: ColocatedFriend(userId: "u1", username: "mia")),
                         Deepvision.TagSuggestion(friend: ColocatedFriend(userId: "u2", username: "kai"))]),
         resolved("Night Owl", from: at(23, 40), to: at(0, 50),
                  verdict: DeepvisionVerdict(confidence: 0.41, decision: .ask, fired: [.gps], conflicts: [.colocation]),
                  signals: DeepvisionSignals(photoText: [["EXIT"]]), photos: 1),
         resolved(nil, from: at(1, 30), to: at(1, 30), verdict: DeepvisionVerdict(confidence: 0, decision: .ask, fired: []), photos: 0)]
    }

    func testTheReportAsText() {
        // Deepvision v2 changed this on purpose: every stop's "Signals" line now also names the
        // three new hints (Scene, Sequence/Dwell, Open hours), fired or not. Nothing else moved.
        // Changed on purpose again (the OCR checklist): a stop whose photos had words now shows
        // them ("Words read") and which of them could tell a place apart ("Telling words").
        // Changed on purpose in V6: Deepvision isn't told about faces, so there is no "Faces" line
        // and a friend to tag isn't "(likely)" for being in the photos.
        let report = DeepvisionReport(
            night, photoCount: 14, truth: [DeepvisionTruth(venue: "dante nyc"), DeepvisionTruth(venue: "Attaboy"),
                                           DeepvisionTruth(venue: "Katz's"), DeepvisionTruth(venue: "Home")],
            latency: DeepvisionReport.Latency(metadataSeconds: 0.031, visionSeconds: 0.412, lookupSeconds: 0.2,
                                              fusionSeconds: 0.004, totalSeconds: 0.647),
            notes: ["No calendar fixture (calendar.json): that hint is absent."])
        XCTAssertEqual(report.text(), """
        Deepvision: 3 stops from 14 photos in 0.65 s

        1. Dante (Drinks)
           79-81 MacDougal St, New York
           9:30 PM – 10:45 PM · confidence 97% (locked) · 3 photos
           Signals: GPS: yes · OCR text: yes · Calendar match: yes · Crowd/Friends: no · Co-location: no · Motion/Visit: no · Altitude: no · Scene: no · Sequence/Dwell: no · Open hours: no
           Words read: "DANTE"
           Telling words: dante
           Could also be: Corner Tap, Bar Goto
           Friends to offer as tags: @mia, @kai
           Ground truth: dante nyc: RIGHT

        2. Night Owl (Drinks)
           79-81 MacDougal St, New York
           11:40 PM – 12:50 AM · confidence 41% (ask) · 1 photo
           Signals: GPS: yes · OCR text: text found, no match · Calendar match: no · Crowd/Friends: no · Co-location: disagrees · Motion/Visit: no · Altitude: no · Scene: no · Sequence/Dwell: no · Open hours: no
           Words read: "EXIT"
           Telling words: none (only what any sign says)
           Ground truth: Attaboy: WRONG

        3. Unknown place
           1:30 AM · confidence 0% (ask) · 0 photos
           Signals: GPS: no · OCR text: no · Calendar match: no · Crowd/Friends: no · Co-location: no · Motion/Visit: no · Altitude: no · Scene: no · Sequence/Dwell: no · Open hours: no
           Ground truth: Katz's: WRONG

        Accuracy: top-1 25% (1 of 4 right), top-3 25% (1 of 4)
        No stop found for: Home
        Latency: total 0.65 s (photo metadata 0.03 s, Vision 0.41 s, place lookup 0.20 s, Deepvision 0.00 s)

        Notes:
        - No calendar fixture (calendar.json): that hint is absent.

        """)
    }

    func testTheReportWithNoTruthAndNoStops() {
        let none = DeepvisionReport([], photoCount: 1)
        XCTAssertNil(none.accuracy)
        XCTAssertEqual(none.text(), """
        Deepvision: 0 stops from 1 photo in 0.00 s

        No stops found.

        Accuracy: no ground truth given
        Latency: total 0.00 s (photo metadata 0.00 s, Vision 0.00 s, place lookup 0.00 s, Deepvision 0.00 s)

        """)
        XCTAssertNil(DeepvisionReport(night, photoCount: 14, truth: []).accuracy, "an empty truth is no truth")
        XCTAssertNil(DeepvisionReport(night, photoCount: 14).stops[0].correct)
    }

    func testTheReportAsJSON() throws {
        let report = DeepvisionReport(night, photoCount: 14, truth: [DeepvisionTruth(venue: "Dante")],
                                      latency: DeepvisionReport.Latency(totalSeconds: 0.647))
        let data = try report.json()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // "media" (what became of every file) and "videoCount" came with video clips.
        XCTAssertEqual(object.keys.sorted(), ["accuracy", "latency", "media", "notes", "photoCount", "stops", "videoCount"])
        let first = try XCTUnwrap((object["stops"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["venue"] as? String, "Dante")
        XCTAssertEqual((first["topOptions"] as? [Any])?.count, 0, "every stop has the field, even with none to list")
        XCTAssertEqual(first["address"] as? String, "79-81 MacDougal St, New York")
        XCTAssertEqual(first["confidence"] as? Double, 0.971)
        XCTAssertEqual(first["decision"] as? String, "locked")
        XCTAssertEqual(first["signals"] as? [String], ["gps", "ocr", "calendar"], "in Deepvision's own order")
        XCTAssertEqual(first["startsAt"] as? String, "2026-12-06T02:30:00Z")
        XCTAssertEqual(first["timeRange"] as? String, "9:30 PM – 10:45 PM")
        XCTAssertEqual(first["correct"] as? Bool, true)
        XCTAssertEqual((object["accuracy"] as? [String: Any])?["top1"] as? Double, 1)
        XCTAssertEqual((object["latency"] as? [String: Any])?["totalSeconds"] as? Double, 0.647)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(DeepvisionReport.self, from: data), report, "it reads back as it was written")
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("79-81 MacDougal St"), "slashes and dashes as typed")
    }

    func testEverySignalAReportNamesHasALabel() {
        // Deepvision v2 added three hints a report names for every stop, on purpose: what the
        // photos look like, the stay's length and order, and opening hours.
        XCTAssertEqual(DeepvisionReport.shownSignals.map(\.label),
                       ["GPS", "OCR text", "Calendar match", "Crowd/Friends", "Co-location", "Motion/Visit", "Altitude",
                        "Scene", "Sequence/Dwell", "Open hours"])
        XCTAssertEqual(Set(DeepvisionSignal.allCases.map(\.label)).count, DeepvisionSignal.allCases.count)
    }
}
