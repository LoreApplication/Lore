import XCTest
@testable import LoreCore

/// The closer read of a stop's photos (`DeepvisionCloserRead`, PlaceText.swift): which stops get
/// one, what it adds, and what a stop looks like in a report before and after. Made-up words and
/// made-up places: no Vision and no photos.
final class DeepvisionCloserReadTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }
    private let spot = (lat: 40.7290, lon: -74.0010)

    private func stop(photos count: Int = 3, accuracy: Double? = 20) throws -> DeepvisionNight.Stop {
        let photos = (0..<count).map { i in
            ImportPhoto(id: "p\(i)", takenAt: at(22, i * 15), latitude: spot.lat, longitude: spot.lon, accuracy: accuracy)
        }
        return try XCTUnwrap(DeepvisionNight.stops(photos: photos, timeZone: newYork).first)
    }
    private func venue(_ name: String, east: Double, category: String = "Drinks", kind: String? = nil) -> DeepvisionVenue {
        DeepvisionVenue(name: name, category: category, latitude: spot.lat,
                        longitude: spot.lon + east / (111_320 * cos(spot.lat * .pi / 180)), kind: kind)
    }
    /// A dense block: the location can't tell these apart.
    private var block: [DeepvisionVenue] {
        [venue("Corner Tap", east: 6), venue("Night Owl", east: -8), venue("Marlow Supper Club", east: 12),
         venue("Bar Goto", east: -14), venue("Dante", east: 18)]
    }

    private func verdict(_ decision: DeepvisionVerdict.Decision, fired: [DeepvisionSignal] = [.gps],
                         conflicts: [DeepvisionSignal] = [], transitDoubt: Bool = false) -> DeepvisionVerdict {
        DeepvisionVerdict(confidence: 0.4, decision: decision, fired: fired, conflicts: conflicts,
                          transitDoubt: transitDoubt)
    }

    // MARK: Which stops get one

    func testOnlyAnUnsureStopWithPhotosAndNoSignIsReadCloser() {
        XCTAssertTrue(DeepvisionCloserRead.isWorthIt(verdict: verdict(.ask), photoCount: 3))
        XCTAssertTrue(DeepvisionCloserRead.isWorthIt(verdict: verdict(.likely), photoCount: 1))
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: verdict(.confident), photoCount: 3), "nothing to settle")
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: verdict(.locked), photoCount: 3))
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: verdict(.ask, fired: [.gps, .ocr]), photoCount: 3),
                       "a sign was already read")
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: verdict(.ask, conflicts: [.ocr]), photoCount: 3),
                       "a sign already names another place")
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: verdict(.ask, transitDoubt: true), photoCount: 3),
                       "a sign out of a cab window isn't a stop")
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: verdict(.ask), photoCount: 0), "nothing to read")
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: nil, photoCount: 3), "nothing nearby to choose between")
    }

    func testItStaysSmall() {
        XCTAssertEqual(DeepvisionCloserRead.maxPhotos, PhotoSharpness.maxTextPhotos)
        XCTAssertLessThanOrEqual(DeepvisionCloserRead.maxPhotos, 2, "a closer read is about four times the work")
    }

    // MARK: What it adds

    func testOnlyNewLinesAreAdded() {
        let first = [["EXIT"], ["ROTAVIA"]]
        XCTAssertEqual(DeepvisionCloserRead.adding([["EXIT", "DANTE"], [], ["  ", ""], ["ROTAVIA", "EST. 1915"]], to: first),
                       [["EXIT"], ["ROTAVIA"], ["DANTE"], ["EST. 1915"]])
        XCTAssertEqual(DeepvisionCloserRead.adding([], to: first), first, "nothing read: nothing changes")
        XCTAssertEqual(DeepvisionCloserRead.adding([["EXIT"], ["ROTAVIA"]], to: first), first, "the same again")
        XCTAssertEqual(DeepvisionCloserRead.adding([[], [""]], to: []), [])
        XCTAssertEqual(DeepvisionCloserRead.adding([["DANTE"], ["DANTE"]], to: []), [["DANTE"]], "each line once")
    }

    // MARK: A stop, before and after

    func testACloserReadSettlesAnUnsureStop() throws {
        let stop = try stop()
        let first = DeepvisionNight.resolve(stop, candidates: block, photoText: [["EXIT"]])
        XCTAssertEqual(first.venue?.name, "Corner Tap")
        XCTAssertTrue(first.isUnsure)
        XCTAssertEqual(first.textMatches, [])
        XCTAssertTrue(DeepvisionNight.isWorthACloserRead(first))

        // The closer read finds the small letters on the awning.
        let fuller = DeepvisionCloserRead.adding([["EXIT", "DANTE"]], to: first.signals.photoText)
        var second = DeepvisionNight.resolve(stop, candidates: block, photoText: fuller)
        second.readCloser = true
        XCTAssertEqual(second.venue?.name, "Dante")
        XCTAssertTrue(second.verdict.fired.contains(.ocr))
        XCTAssertGreaterThan(second.verdict.confidence, first.verdict.confidence)
        XCTAssertEqual(second.textMatches, [PlaceText.Match(name: "Dante", strength: 1, kind: .wholeName, line: "DANTE")])
        XCTAssertFalse(DeepvisionNight.isWorthACloserRead(second), "once is enough")
    }

    func testAStopWithNothingNearbyOrNoPhotosIsNotReadCloser() throws {
        let empty = DeepvisionNight.resolve(try stop(), candidates: [])
        XCTAssertEqual(empty.venue?.kind, PrivatePlace.subtype, "no business near it: someone's place")
        XCTAssertFalse(DeepvisionNight.isWorthACloserRead(empty), "words only ever choose between candidates")
        var noPhotos = DeepvisionNight.resolve(try stop(), candidates: block)
        XCTAssertTrue(DeepvisionNight.isWorthACloserRead(noPhotos))
        noPhotos.stop.photoIds = []
        XCTAssertFalse(DeepvisionNight.isWorthACloserRead(noPhotos))
    }

    func testACloserReadThatFindsNothingChangesNothing() throws {
        let stop = try stop()
        let first = DeepvisionNight.resolve(stop, candidates: block, photoText: [["EXIT"]])
        let fuller = DeepvisionCloserRead.adding([[], ["EXIT"]], to: first.signals.photoText)
        XCTAssertEqual(fuller, first.signals.photoText)
        let second = DeepvisionNight.resolve(stop, candidates: block, photoText: fuller)
        XCTAssertEqual(second.venue, first.venue)
        XCTAssertEqual(second.alternatives, first.alternatives)
        XCTAssertEqual(second.verdict, first.verdict)
    }

    // MARK: The app's two flows, step by step

    /// The two bars the app's own tests use (PhotoTextReaderTests): 11 m apart.
    private let nearest = ImportPlace(name: "Corner Tap", category: .drinks, latitude: 40.7288, longitude: -74.0018)
    private let nextDoor = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7289, longitude: -74.0018)

    /// "Add past nights" (`NightImportModel.match`): the first guess, the closer read when it's
    /// worth one, the guess again.
    func testAddPastNightsReadsCloserBeforeItAsksAnyone() async throws {
        let taken = (0..<3).map { ImportPhoto(id: "p\($0)", takenAt: at(21, $0 * 5), latitude: nearest.latitude,
                                              longitude: nearest.longitude, accuracy: 10) }
        let stop = try XCTUnwrap(photoStops(taken).first)
        let candidates = [nearest, nextDoor]
        let stay = DateInterval(start: stop.arrivedAt, end: max(stop.arrivedAt, stop.departedAt ?? stop.arrivedAt))
        let enrichments = await DeepvisionPlaceEnricher().enrichments(for: candidates.map { PlaceEnrichmentRequest($0) },
                                                                      during: stay)
        var clues = Deepvision.signals(for: stop, photoText: [], enrichments: enrichments)
        let first = try XCTUnwrap(matchStop(stop, candidates: candidates, clues: clues))
        XCTAssertEqual(first.place, nearest)
        XCTAssertTrue(DeepvisionCloserRead.isWorthIt(verdict: first.verdict, photoCount: stop.photoIds.count),
                      "two bars 11 m apart and no sign: worth a closer read")
        // The closer read finds the name.
        clues.photoText = DeepvisionCloserRead.adding([["DANTE"]], to: clues.photoText)
        let second = try XCTUnwrap(matchStop(stop, candidates: candidates, clues: clues))
        XCTAssertEqual(second.place, nextDoor)
        XCTAssertEqual(second.alternatives, [nearest])
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: second.verdict, photoCount: stop.photoIds.count))
        // And with a sign in the first read, there is no closer read at all.
        let signed = try XCTUnwrap(matchStop(stop, candidates: candidates,
                                             clues: Deepvision.signals(for: stop, photoText: [["DANTE"]],
                                                                       enrichments: enrichments)))
        XCTAssertEqual(signed.place, nextDoor)
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: signed.verdict, photoCount: stop.photoIds.count))
    }

    /// The morning draft (`AutoDraftModel`): the same three steps on a visit with one photo.
    func testTheMorningDraftReadsCloserToo() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        func on(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
        }
        let stops = NightDraftRules.candidateStops(
            visits: [DraftVisit(arrival: on(12, 22), departure: on(13, 0, 30), latitude: nearest.latitude,
                                longitude: nearest.longitude)],
            photos: [DraftPhoto(id: "p", takenAt: on(12, 23), latitude: nil, longitude: nil)],
            nightDate: "2026-12-12", now: on(13, 10), calendar: calendar)
        let stop = try XCTUnwrap(stops.first)
        XCTAssertEqual(stop.mediaIds, ["p"])
        let places = [nearest, nextDoor].map { DraftPlaceCandidate(known: KnownPlace($0)) }
        let stay = DateInterval(start: stop.arrival, end: max(stop.arrival, stop.departure))
        let enrichments = await DeepvisionPlaceEnricher().enrichments(for: places.map { PlaceEnrichmentRequest($0) },
                                                                      during: stay)
        var clues = NightDraftRules.signals(for: stop, photoText: [], enrichments: enrichments, calendar: calendar)
        let first = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: places, calendar: calendar, clues: clues))
        XCTAssertEqual(first.place.name, "Corner Tap")
        XCTAssertTrue(DeepvisionCloserRead.isWorthIt(verdict: first.verdict, photoCount: stop.mediaIds.count))
        clues.photoText = DeepvisionCloserRead.adding([["Dante NYC"]], to: clues.photoText)
        let second = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: places, calendar: calendar, clues: clues))
        XCTAssertEqual(second.place.name, "Dante")
        XCTAssertFalse(DeepvisionCloserRead.isWorthIt(verdict: second.verdict, photoCount: stop.mediaIds.count))
    }

    // MARK: In a report

    func testTheReportShowsWhatWasReadAndWhatItNamed() throws {
        let stop = try stop()
        var read = DeepvisionNight.resolve(stop, candidates: block, photoText: [["EXIT", "MARLOW"], ["@dantenyc"]])
        read.readCloser = true
        let report = DeepvisionReport([read], photoCount: 3)
        let line = report.stops[0]
        XCTAssertEqual(line.venue, "Dante")
        XCTAssertEqual(line.accuracyMeters, 20)
        XCTAssertEqual(line.lookupRadiusMeters, 80, "1.5 x 20 m is under the 50 m floor, and 30 m more is asked for landmarks")
        XCTAssertEqual(line.candidateCount, 5)
        XCTAssertEqual(line.textRead, ["EXIT", "MARLOW", "@dantenyc"])
        XCTAssertEqual(line.textWords, ["marlow", "dantenyc"])
        XCTAssertEqual(line.closerRead, true)
        XCTAssertEqual(line.textMatches, [
            DeepvisionReport.TextMatchLine(name: "Dante", strength: 1, kind: "handle", line: "@dantenyc", isPick: true),
            DeepvisionReport.TextMatchLine(name: "Marlow Supper Club", strength: 0.5, kind: "leadWord", line: "MARLOW",
                                           isPick: false),
        ])
        let text = report.text()
        XCTAssertTrue(text.contains("   Location: accurate to 20 m · looked 80 m around: 5 places"), text)
        XCTAssertTrue(text.contains("   Words read (with a closer read): \"EXIT\", \"MARLOW\", \"@dantenyc\""), text)
        XCTAssertTrue(text.contains("   Telling words: marlow, dantenyc"), text)
        XCTAssertTrue(text.contains("   Sign match: Dante (handle or web address, 100%, \"@dantenyc\")\n"), text)
        XCTAssertTrue(text.contains("   Sign match: Marlow Supper Club (first word of the name, 50%, \"MARLOW\"): not the pick"), text)
        XCTAssertTrue(text.contains("OCR text: yes"), text)

        // The same through JSON, the way the harness saves it.
        let data = try JSONEncoder().encode(report)
        let back = try JSONDecoder().decode(DeepvisionReport.self, from: data)
        XCTAssertEqual(back.stops[0].textMatches, line.textMatches)
        XCTAssertEqual(back.stops[0].textRead, line.textRead)
        XCTAssertEqual(back.stops[0].lookupRadiusMeters, 80)
    }

    func testTheReportSaysWhenNothingCouldBeRead() throws {
        let stop = try stop()
        var blank = DeepvisionNight.resolve(stop, candidates: block)
        XCTAssertNil(DeepvisionReport([blank], photoCount: 3).stops[0].textRead)
        XCTAssertFalse(DeepvisionReport([blank], photoCount: 3).text().contains("Words read"), "no read: no line")
        blank.readCloser = true
        let report = DeepvisionReport([blank], photoCount: 3)
        XCTAssertNil(report.stops[0].textRead)
        XCTAssertNil(report.stops[0].textMatches)
        XCTAssertEqual(report.stops[0].closerRead, true)
        let text = report.text()
        XCTAssertTrue(text.contains("   Words read: none, even with a closer read"), text)
        XCTAssertFalse(text.contains("Sign match"), text)
        XCTAssertTrue(text.contains("OCR text: no"), text)

        // Only what any sign says: shown, and nothing is made of it.
        var ordinary = DeepvisionNight.resolve(stop, candidates: block, photoText: [["EXIT", "BAR"], ["OPEN"]])
        ordinary.readCloser = true
        let plain = DeepvisionReport([ordinary], photoCount: 3).text()
        XCTAssertTrue(plain.contains("   Words read (with a closer read): \"EXIT\", \"BAR\", \"OPEN\""), plain)
        XCTAssertTrue(plain.contains("   Telling words: none (only what any sign says)"), plain)
        XCTAssertEqual(ordinary.venue, blank.venue, "boilerplate moves nothing")
        XCTAssertEqual(ordinary.verdict.confidence, blank.verdict.confidence)
    }

    func testALongReadIsCutShortInTheReport() throws {
        let lines = (1...50).map { "Line \($0) Zebra\($0)" }
        let read = DeepvisionNight.resolve(try stop(), candidates: block, photoText: [lines])
        let report = DeepvisionReport([read], photoCount: 3)
        XCTAssertEqual(report.stops[0].textRead?.count, DeepvisionReport.maxTextLines)
        XCTAssertTrue(report.text().contains(", and \(DeepvisionReport.maxTextLines - DeepvisionReport.shownTextLines) more"))
    }

    // MARK: Merged stops

    func testMergedStopsKeepTheirSignMatches() throws {
        let early = DeepvisionNight.resolve(try stop(), candidates: block, photoText: [["DANTE"]])
        let latePhotos = (0..<2).map { i in
            ImportPhoto(id: "q\(i)", takenAt: at(23, 30 + i * 10), latitude: spot.lat, longitude: spot.lon, accuracy: 20)
        }
        let lateStop = try XCTUnwrap(DeepvisionNight.stops(photos: latePhotos, timeZone: newYork).first)
        var late = DeepvisionNight.resolve(lateStop, candidates: block, photoText: [["@dantenyc"]])
        late.readCloser = true
        XCTAssertEqual(early.venue?.name, "Dante")
        XCTAssertEqual(late.venue?.name, "Dante")
        let merged = DeepvisionNight.merging([early, late])
        XCTAssertEqual(merged.count, 1)
        XCTAssertTrue(merged[0].readCloser)
        XCTAssertEqual(merged[0].textMatches.map(\.name), ["Dante"])
    }
}
