import XCTest
@testable import LoreCore

/// Dec 24, Noah: "I don't think it automatically adds the photos when you're adding a night from the
/// original import." The night's photos that made no stop (no location, a vague or wrong one, too few
/// to make a night) were dropped before the card. Made-up photos and places only.
final class LooseNightPhotosTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private typealias Spot = (lat: Double, lon: Double)
    private let dante: Spot = (40.7288, -74.0018)
    private let smalls: Spot = (40.7344, -74.0028)
    private let westlight: Spot = (40.7222, -73.9569)
    private let home: Spot = (40.6782, -73.9442)

    /// `spot` nil: no location, as the app passes one on (0,0).
    private func photo(_ id: String, _ date: Date, _ spot: Spot? = nil, accuracy: Double? = 10) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: date, latitude: spot?.lat ?? 0, longitude: spot?.lon ?? 0,
                    accuracy: spot == nil ? nil : accuracy)
    }
    private func dinner(_ day: Int = 5, hours: Double = 2, spot: Spot? = nil) -> ImportEvent {
        ImportEvent(id: "dinner", title: "WV Holiday Bar Crawl", startsAt: at(day, 20),
                    endsAt: at(day, 20).addingTimeInterval(hours * 3600), location: "Dante, New York, NY",
                    latitude: spot?.lat, longitude: spot?.lon)
    }
    private func suggest(_ photos: [ImportPhoto], _ events: [ImportEvent] = []) -> [SuggestedNight] {
        suggestNights(photos: photos, events: events, excludedDates: [], now: at(13, 12), timeZone: newYork)
    }
    private func place(_ name: String, _ spot: Spot, subtype: String? = nil) -> ImportPlace {
        ImportPlace(name: name, category: .drinks, subtype: subtype, area: "New York, NY", latitude: spot.lat, longitude: spot.lon)
    }
    /// The night's stops matched to places and filled, as the app does it.
    private func filled(_ night: SuggestedNight, _ places: [ImportPlace], photos: [ImportPhoto]) -> [MatchedStop] {
        let stops = night.stops.compactMap { stop in
            matchStop(stop, candidates: places) ?? DeepvisionHouseParty.match(for: stop)
        }
        return LooseNightPhotos.adding(night.loosePhotos, to: mergingSamePlace(stops),
                                       takenAt: Dictionary(photos.map { ($0.id, $0.takenAt) }, uniquingKeysWith: { a, _ in a }))
    }
    private func stop(_ id: String, _ place: ImportPlace, _ from: Date, _ to: Date, ids: [String] = []) -> MatchedStop {
        var s = MatchedStop(id: id, place: place, alternatives: [], arrivedAt: from, photoCount: ids.count,
                            eventTitle: nil, timeZone: newYork, photoIds: ids)
        s.endsAt = to
        return s
    }
    private func add(_ photos: [LoosePhoto], to stops: [MatchedStop]) -> [[String]] {
        LooseNightPhotos.adding(photos, to: stops, takenAt: [:]).map(\.photoIds)
    }

    // MARK: Each cause

    /// A night from the calendar came up with none of its photos when they had no location.
    func testACalendarNightGetsThePhotosTakenDuringIt() throws {
        let taken = [photo("before", at(5, 15)), photo("a", at(5, 20, 10)), photo("b", at(5, 21, 30)),
                     photo("lunch", at(5, 13)), photo("late", at(6, 2))]
        let night = try XCTUnwrap(suggest(taken, [dinner()]).first)
        let stops = filled(night, [place("Dante", dante)], photos: taken)
        XCTAssertEqual(stops.map(\.place.name), ["Dante"])
        XCTAssertEqual(stops.map(\.photoIds), [["a", "b"]], "only from the plan's own hours")
        XCTAssertEqual(stops.map(\.photoCount), [2])
    }

    /// An hour in the calendar is often just the default length.
    func testAnHourInTheCalendarStillTakesThePhotosFromTheSecond() throws {
        let taken = [photo("a", at(5, 21, 50))]
        let night = try XCTUnwrap(suggest(taken, [dinner(hours: 1)]).first)
        XCTAssertEqual(filled(night, [place("Dante", dante)], photos: taken).map(\.photoIds), [["a"]])
    }

    /// One photo isn't a night by itself, and it was dropped even when the calendar made the night.
    func testTheOnePhotoOfACalendarNightIsKept() throws {
        let taken = [photo("a", at(5, 20, 30), dante)]
        XCTAssertTrue(suggest(taken).isEmpty, "still no night by itself")
        let night = try XCTUnwrap(suggest(taken, [dinner(spot: dante)]).first)
        XCTAssertEqual(night.stops.map(\.photoIds), [["a"]])
    }

    /// Among photos that say where they were: one that doesn't, one too vague, one placed blocks away.
    func testPhotosWithNoLocationOrAWrongOneGoToTheStopAtTheirTime() throws {
        let taken = [photo("d1", at(5, 20), dante), photo("none", at(5, 20, 10)), photo("d2", at(5, 20, 20), dante),
                     photo("astray", at(5, 20, 25), westlight), photo("d3", at(5, 20, 30), dante),
                     photo("s1", at(5, 23), smalls), photo("vague", at(5, 23, 5), smalls, accuracy: 900),
                     photo("s2", at(5, 23, 20), smalls), photo("after", at(5, 23, 50))]
        let night = try XCTUnwrap(suggest(taken).first)
        let stops = filled(night, [place("Dante", dante), place("Smalls", smalls)], photos: taken)
        XCTAssertEqual(stops.map(\.photoIds), [["d1", "none", "d2", "astray", "d3"], ["s1", "vague", "s2", "after"]],
                       "in the order they were taken")
        XCTAssertEqual(stops.map(\.photoCount), [5, 4])
    }

    func testAPhotoHoursFromAnyStopIsLeftOut() {
        let bar = stop("1", place("Dante", dante), at(5, 20), at(5, 21), ids: ["a"])
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 21, 46))], to: [bar]), [["a"]])
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 21, 45))], to: [bar]), [["a", "x"]])
        // One that says it was somewhere else needs to be closer in time.
        let elsewhere = ImportSpot(latitude: westlight.lat, longitude: westlight.lon)
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 21, 20), spot: elsewhere)], to: [bar]), [["a"]])
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 21, 10), spot: elsewhere)], to: [bar]), [["a", "x"]])
    }

    func testNoPhotoIsAddedTwiceOrToTheMorningAfter() {
        var brunch = stop("2", place("Reggio", smalls), at(6, 6, 50), at(6, 11))
        brunch.isNextDay = true
        let bar = stop("1", place("Dante", dante), at(5, 20), at(5, 21), ids: ["a"])
        XCTAssertEqual(add([LoosePhoto(id: "a", takenAt: at(5, 20)), LoosePhoto(id: "b", takenAt: at(6, 6, 55))],
                           to: [bar, brunch]), [["a"], []])
    }

    // MARK: Home stays home

    func testAPhotoFromSomeonesPlaceNeverGoesToTheBarAfterIt() {
        let party = DeepvisionHouseParty.place(latitude: home.lat, longitude: home.lon)
        let stops = [stop("1", party, at(5, 19), at(5, 20), ids: ["h"]),
                     stop("2", place("Dante", dante), at(5, 20, 40), at(5, 22), ids: ["d"])]
        // Between the two, nearer the bar: it could be from either.
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 20, 30))], to: stops), [["h"], ["d"]])
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 20, 10))], to: stops), [["h", "x"], ["d"]])
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 21))], to: stops), [["h"], ["d", "x"]])
        // Taken there, whatever its time.
        let there = ImportSpot(latitude: home.lat, longitude: home.lon)
        XCTAssertEqual(add([LoosePhoto(id: "x", takenAt: at(5, 21), spot: there)], to: stops), [["h"], ["d"]])
    }

    /// The phone was at home around then, by its other photos.
    func testAPhotoWithNoLocationTakenAroundHomeIsLeftOut() throws {
        var taken = (1...6).flatMap { d in (0..<2).map { photo("home\(d)-\($0)", at(d, 19, $0 * 5), home) } }
        taken += [photo("getting ready", at(5, 19, 20)), photo("out", at(5, 21))]
        let night = try XCTUnwrap(suggest(taken, [dinner()]).first)
        XCTAssertEqual(night.loosePhotos.map(\.id), ["out"])
        XCTAssertEqual(filled(night, [place("Dante", dante)], photos: taken).map(\.photoIds), [["out"]])
    }

    func testAPictureSavedFromAChatIsntOneOfTheNights() {
        XCTAssertTrue(LooseNightPhotos.looksSaved(pixelWidth: 1600, pixelHeight: 1200))
        XCTAssertTrue(LooseNightPhotos.looksSaved(pixelWidth: 1080, pixelHeight: 1920))
        XCTAssertFalse(LooseNightPhotos.looksSaved(pixelWidth: 4032, pixelHeight: 3024))
        XCTAssertFalse(LooseNightPhotos.looksSaved(pixelWidth: 3088, pixelHeight: 2316), "the front camera")
        XCTAssertFalse(LooseNightPhotos.looksSaved(pixelWidth: 0, pixelHeight: 0), "the phone didn't say")
    }

    // MARK: The morning draft

    private func draftPhoto(_ id: String, _ date: Date, _ spot: Spot? = nil, screenshot: Bool = false) -> DraftPhoto {
        DraftPhoto(id: id, takenAt: date, latitude: spot?.lat, longitude: spot?.lon, isScreenshot: screenshot)
    }

    func testAMorningDraftFromAPlanGetsItsPhotosToo() {
        let calendar = storedDayCalendar(timeZone: newYork)
        let photos = [draftPhoto("a", at(5, 20, 30)), draftPhoto("shot", at(5, 20, 40), screenshot: true),
                      draftPhoto("late", at(6, 3))]
        let stops = NightDraftRules.addingEvents([dinner(spot: dante)], to: [])
        let out = NightDraftRules.addingUnlocatedPhotos(photos, toPlansIn: stops, nightDate: "2026-12-05", calendar: calendar)
        XCTAssertEqual(out.map(\.photoIds), [["a"]])
        XCTAssertEqual(out.map(\.source), [.calendar], "still only a plan")
    }

    func testAMorningPhotoWithAWrongLocationStaysWithTheVisitItWasTakenDuring() {
        let calendar = storedDayCalendar(timeZone: newYork)
        let visit = DraftVisit(arrival: at(5, 20), departure: at(5, 23), latitude: dante.lat, longitude: dante.lon)
        let photos = [draftPhoto("1", at(5, 21), dante), draftPhoto("astray", at(5, 21, 10), westlight),
                      draftPhoto("2", at(5, 21, 20), dante)]
        let stops = NightDraftRules.candidateStops(visits: [visit], photos: photos, nightDate: "2026-12-05",
                                                   now: at(6, 10), calendar: calendar)
        XCTAssertEqual(stops.map(\.photoIds), [["1", "astray", "2"]])
    }
}
