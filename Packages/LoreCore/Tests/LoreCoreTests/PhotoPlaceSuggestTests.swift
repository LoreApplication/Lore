import XCTest
@testable import LoreCore

/// Log a night's places from the day's photos (`PhotoSuggestRules`, `PhotoSuggestText`): which
/// photos are that day's, which are one place, what's offered and what it says.
final class PhotoPlaceSuggestTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let date = "2026-12-19"

    private typealias Spot = (lat: Double, lon: Double)
    private let pisellino: Spot = (40.7330, -74.0033)
    private let smalls: Spot = (40.7344, -74.0027)
    private let far: Spot = (40.7630, -73.9970)

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func north(_ s: Spot, _ meters: Double) -> Spot { (s.lat + meters / 111_320, s.lon) }

    private func photo(_ id: String, _ taken: Date, _ s: Spot?, accuracy: Double? = 10, screenshot: Bool = false,
                       video: Bool = false, speed: Double? = nil) -> DraftPhoto {
        DraftPhoto(id: id, takenAt: taken, latitude: s?.lat, longitude: s?.lon, accuracy: accuracy,
                   isScreenshot: screenshot, isVideo: video, speed: speed)
    }

    private var window: DateInterval { PhotoSuggestRules.window(date: date, calendar: calendar)! }

    private func clusters(_ photos: [DraftPhoto], homes: [DraftVisit] = []) -> [PhotoPlaceCluster] {
        PhotoSuggestRules.clusters(photos, window: window, homes: homes, calendar: calendar)
    }

    private func place(_ name: String, _ s: Spot) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: name, category: .drinks, latitude: s.lat, longitude: s.lon)
    }

    private func suggestion(_ name: String, _ s: Spot, _ ids: [String], _ from: Date, _ to: Date? = nil,
                            sure: Bool = true) -> PhotoPlaceSuggestion {
        PhotoPlaceSuggestion(cluster: PhotoPlaceCluster(photoIds: ids, at: from, first: from, last: to ?? from,
                                                        latitude: s.lat, longitude: s.lon, accuracy: 10),
                             match: DraftVenueMatch(place: place(name, s), distance: 10, isStrong: sure, alternatives: []))
    }

    private func stop(_ name: String, _ minutes: Int, _ s: Spot? = nil) -> PhotoSuggestStop {
        PhotoSuggestStop(name: name, minutes: minutes, latitude: s?.lat, longitude: s?.lon)
    }

    // MARK: The day

    func testTheDayRunsFrom7AMTo7AM() {
        XCTAssertEqual(window.start, at(19, 7))
        XCTAssertEqual(window.end, at(20, 7))
        XCTAssertNil(PhotoSuggestRules.window(date: "", calendar: calendar))
        XCTAssertNil(PhotoSuggestRules.window(date: "2026-02-30", calendar: calendar))
    }

    /// It ends when the morning draft's night does, and holds all of it.
    func testTheDayHoldsTheDraftsNight() throws {
        let night = try XCTUnwrap(NightDraftRules.window(nightDate: date, calendar: calendar))
        XCTAssertLessThan(window.start, night.start)
        XCTAssertEqual(window.end, night.end)
    }

    func testPhotosAtTheEdgesOfTheDay() {
        let photos = [photo("before", at(19, 6, 59), pisellino), photo("first", at(19, 7), pisellino),
                      photo("1:30am", at(20, 1, 30), smalls), photo("last", at(20, 6, 59), smalls),
                      photo("after", at(20, 7), smalls)]
        XCTAssertEqual(PhotoSuggestRules.photosOfDay(photos, window: window).map(\.id), ["first", "1:30am", "last"])
    }

    /// Every moment is on exactly one date: 1:30 AM on the 20th is the 19th's, and never both.
    func testEachPhotoIsOnOneDate() throws {
        let next = try XCTUnwrap(PhotoSuggestRules.window(date: "2026-12-20", calendar: calendar))
        for p in [photo("a", at(20, 1, 30), smalls), photo("b", at(20, 7), smalls), photo("c", at(20, 23), smalls)] {
            let on = [window, next].filter { !PhotoSuggestRules.photosOfDay([p], window: $0).isEmpty }
            XCTAssertEqual(on.count, 1, p.id)
            XCTAssertEqual(on.first == window, visitNightDate(arrivedAt: p.takenAt, calendar: calendar) == date, p.id)
        }
    }

    func testTheDayTheClocksChange() throws {
        let spring = try XCTUnwrap(PhotoSuggestRules.window(date: "2026-03-07", calendar: calendar))
        XCTAssertEqual(spring.duration, 23 * 3600)
        let fall = try XCTUnwrap(PhotoSuggestRules.window(date: "2026-10-31", calendar: calendar))
        XCTAssertEqual(fall.duration, 25 * 3600)
        XCTAssertEqual(fall.end, at(1, 7, month: 11))
    }

    func testScreenshotsAndClipsAreLeftOut() {
        let photos = [photo("shot", at(19, 21), pisellino, screenshot: true), photo("clip", at(19, 21), pisellino, video: true)]
        XCTAssertEqual(PhotoSuggestRules.photosOfDay(photos, window: window), [])
        XCTAssertEqual(clusters(photos), [])
    }

    // MARK: One place, one group

    func testNearbyPhotosAreOnePlace() throws {
        let found = clusters([photo("a", at(19, 21, 10), pisellino), photo("b", at(19, 21, 20), north(pisellino, 20)),
                              photo("c", at(19, 21, 40), north(pisellino, 35))])
        XCTAssertEqual(found.count, 1)
        let c = try XCTUnwrap(found.first)
        XCTAssertEqual(c.photoIds, ["a", "b", "c"])
        XCTAssertEqual(c.id, "a")
        XCTAssertEqual(c.at, at(19, 21, 10))
        XCTAssertEqual(c.last, at(19, 21, 40))
        XCTAssertLessThan(draftDistanceMeters(c.latitude, c.longitude, pisellino.lat, pisellino.lon), 36)
    }

    /// Two bars on one block are two places, in the order you went, whatever order the photos come in.
    func testTwoBarsOnOneBlockStayApart() {
        let next = north(pisellino, 90)
        let found = clusters([photo("late", at(20, 1, 20), next), photo("early", at(19, 21), pisellino),
                              photo("late2", at(20, 1, 25), next)])
        XCTAssertEqual(found.map(\.photoIds), [["early"], ["late", "late2"]])
    }

    /// Back at the same bar later that night: still one suggestion.
    func testAPlaceYouWentBackToIsOneGroup() {
        let found = clusters([photo("a", at(19, 20), pisellino), photo("b", at(19, 22), far),
                              photo("c", at(20, 1), pisellino)])
        XCTAssertEqual(found.map(\.photoIds), [["a", "c"], ["b"]])
    }

    /// The same spot at lunch and at night gets the night's time.
    func testTheEveningGivesTheTime() throws {
        let c = try XCTUnwrap(clusters([photo("lunch", at(19, 13), pisellino), photo("night", at(19, 21), pisellino)]).first)
        XCTAssertEqual(c.at, at(19, 21))
        XCTAssertEqual(c.first, at(19, 13))
        XCTAssertEqual(clusters([photo("lunch", at(19, 13), pisellino)]).first?.at, at(19, 13))
    }

    /// A fix from inside the room lands further off, and says so.
    func testAVagueFixReachesFurther() {
        let sharp = clusters([photo("a", at(19, 21), pisellino), photo("b", at(19, 21, 5), north(pisellino, 85), accuracy: 10)])
        XCTAssertEqual(sharp.count, 2)
        let vague = clusters([photo("a", at(19, 21), pisellino), photo("b", at(19, 21, 5), north(pisellino, 85), accuracy: 95)])
        XCTAssertEqual(vague.count, 1)
    }

    func testPhotosWithNoUsableLocationMakeNoPlace() {
        XCTAssertEqual(clusters([]), [])
        XCTAssertEqual(clusters([photo("none", at(19, 21), nil), photo("zero", at(19, 21), (0, 0)),
                                 photo("miles", at(19, 21), pisellino, accuracy: 3_000)]), [])
        // They don't get in the way of the ones that have one.
        XCTAssertEqual(clusters([photo("none", at(19, 21), nil), photo("here", at(19, 21), pisellino)]).map(\.photoIds), [["here"]])
    }

    func testPhotosOnTheWayMakeNoPlace() {
        XCTAssertEqual(clusters([photo("cab", at(19, 21), pisellino, speed: 9)]), [])
        // Two and a half blocks apart, a minute each side: walking past, not stopping.
        let walk = clusters([photo("a", at(19, 21), pisellino), photo("mid", at(19, 21, 2), north(pisellino, 200)),
                             photo("b", at(19, 21, 4), north(pisellino, 400))])
        XCTAssertEqual(walk.map(\.photoIds), [["a"], ["b"]])
    }

    /// Where you sleep is never offered as a stop.
    func testHomeIsNeverOffered() {
        let home = DraftVisit(arrival: at(19, 2), departure: at(19, 11), latitude: far.lat, longitude: far.lon)
        let found = clusters([photo("dog", at(19, 12), north(far, 40)), photo("bar", at(19, 21), pisellino)], homes: [home])
        XCTAssertEqual(found.map(\.photoIds), [["bar"]])
    }

    // MARK: Which are looked up

    /// A long day keeps the evening's places, then the ones with more photos, in the order you went.
    func testALongDayKeepsTheEvening() {
        var photos: [DraftPhoto] = []
        for h in 8..<15 { photos.append(photo("day\(h)", at(19, h), north(far, Double(h) * 300))) }
        photos.append(photo("day14b", at(19, 14, 1), north(far, 14 * 300)))
        for h in 19..<23 { photos.append(photo("eve\(h)", at(19, h), north(pisellino, Double(h) * 300))) }
        let all = clusters(photos)
        XCTAssertEqual(all.count, 11)
        let short = PhotoSuggestRules.shortlist(all, window: window, calendar: calendar)
        XCTAssertEqual(short.map(\.id), ["day8", "day14", "eve19", "eve20", "eve21", "eve22"])
        XCTAssertEqual(PhotoSuggestRules.shortlist(Array(all.prefix(2)), window: window, calendar: calendar), Array(all.prefix(2)))
        XCTAssertEqual(PhotoSuggestRules.shortlist(all, window: window, calendar: calendar, limit: 0), [])
    }

    /// The library is read in two goes, so a full daytime can't use up the evening's share.
    func testTheEveningIsReadOnItsOwn() throws {
        XCTAssertEqual(PhotoSuggestRules.reads(window, calendar: calendar),
                       [DateInterval(start: at(19, 7), end: at(19, 18)), DateInterval(start: at(19, 18), end: at(20, 7))])
        // A photo on the hour is in one of them, not both.
        let six = [photo("six", at(19, 18), smalls)]
        let read = PhotoSuggestRules.reads(window, calendar: calendar).flatMap { PhotoSuggestRules.photosOfDay(six, window: $0) }
        XCTAssertEqual(read.map(\.id), ["six"])
        // The day the clocks change, they still meet and cover it.
        let change = try XCTUnwrap(PhotoSuggestRules.window(date: "2026-03-07", calendar: calendar))
        let parts = PhotoSuggestRules.reads(change, calendar: calendar)
        XCTAssertEqual(parts.map(\.duration).reduce(0, +), change.duration)
    }

    // MARK: What's offered

    func testTwoGroupsAtOnePlaceAreOneSuggestion() {
        var list = PhotoSuggestRules.adding(suggestion("The Standard", smalls, ["b"], at(19, 23)), to: [])
        list = PhotoSuggestRules.adding(suggestion("Standard", north(smalls, 80), ["a"], at(19, 21), at(19, 22)), to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].photoIds, ["a", "b"])
        XCTAssertEqual(list[0].at, at(19, 21))
        XCTAssertEqual(list[0].last, at(19, 23))
        // Another branch of the same name, across town, is its own place.
        list = PhotoSuggestRules.adding(suggestion("The Standard", far, ["c"], at(19, 20)), to: list)
        XCTAssertEqual(list.map(\.photoIds), [["c"], ["a", "b"]])
    }

    /// One place found from two groups of photos, lunch at one end and the night at the other: the
    /// stop is the night's, as when one group holds both (`testTheEveningGivesTheTime`).
    func testTwoGroupsAtOnePlaceKeepTheEveningsTime() {
        let lunch = suggestion("The Standard", smalls, ["l"], at(19, 13))
        let night = suggestion("Standard", north(smalls, 80), ["n"], at(19, 22))
        for (first, second) in [(lunch, night), (night, lunch)] {
            let one = PhotoSuggestRules.adding(first, to: [], window: window, calendar: calendar)
            let both = PhotoSuggestRules.adding(second, to: one, window: window, calendar: calendar)
            XCTAssertEqual(both.map(\.at), [at(19, 22)])
            XCTAssertEqual(both.first?.photoIds, ["l", "n"])
            XCTAssertEqual(both.first?.first, at(19, 13))
        }
    }

    func testSuggestionsAreInTimeOrderPastMidnight() {
        var list: [PhotoPlaceSuggestion] = []
        for s in [suggestion("Smalls", smalls, ["s"], at(20, 1, 20)), suggestion("Via Carota", pisellino, ["v"], at(19, 19)),
                  suggestion("Pacha", far, ["p"], at(19, 23))] {
            list = PhotoSuggestRules.adding(s, to: list)
        }
        XCTAssertEqual(list.map(\.place.name), ["Via Carota", "Pacha", "Smalls"])
    }

    func testAPlaceOnTheNightIsNotOffered() {
        let list = [suggestion("Smalls", smalls, ["s"], at(20, 1, 20)), suggestion("Pacha", far, ["p"], at(19, 23))]
        func left(_ stops: [PhotoSuggestStop]) -> [String] {
            PhotoSuggestRules.remaining(list, stops: stops, calendar: calendar).map(\.place.name)
        }
        XCTAssertEqual(left([]), ["Smalls", "Pacha"])
        XCTAssertEqual(left([stop("smalls", 80, smalls)]), ["Pacha"])
        // Typed by hand, with no spot: the name is enough.
        XCTAssertEqual(left([stop("Smalls", 20 * 60)]), ["Pacha"])
        // The guess was changed to the place next door: those photos have their stop.
        XCTAssertEqual(left([stop("Mezzrow", 80, north(smalls, 30))]), ["Pacha"])
        // Next door, but hours earlier: a different stop.
        XCTAssertEqual(left([stop("Mezzrow", 20 * 60, north(smalls, 30))]), ["Smalls", "Pacha"])
        XCTAssertEqual(left([stop("Smalls", 80, far)]), ["Smalls", "Pacha"], "a namesake across town")
    }

    /// "Smalls?" changed to a place too far from its photos to cover them (the search, or a far
    /// alternative): the screen passes the guess itself too, so it isn't offered right back.
    func testAGuessChangedToAFarPlaceStaysAway() {
        let list = [suggestion("Smalls", smalls, ["s"], at(20, 1, 20), sure: false)]
        let changed = stop("Mezzrow", 80, north(smalls, 180))
        XCTAssertEqual(PhotoSuggestRules.remaining(list, stops: [changed], calendar: calendar).count, 1)
        XCTAssertEqual(PhotoSuggestRules.remaining(list, stops: [changed, stop("Smalls", 80, smalls)], calendar: calendar), [])
    }

    /// Hopping next door inside the hour: adding the first bar doesn't take the second one away.
    func testTheBarNextDoorStaysOffered() {
        let next = north(pisellino, 90)
        let list = [suggestion("Bar Pisellino", pisellino, ["a"], at(19, 21)), suggestion("Via Carota", next, ["b"], at(19, 21, 30))]
        XCTAssertEqual(PhotoSuggestRules.remaining(list, stops: [stop("Bar Pisellino", 21 * 60, pisellino)],
                                                   calendar: calendar).map(\.place.name), ["Via Carota"])
    }

    func testAStopAlreadyThereIsNotLookedUpAgain() {
        let all = clusters([photo("a", at(19, 21), pisellino), photo("b", at(20, 1), far)])
        XCTAssertEqual(PhotoSuggestRules.uncovered(all, stops: [stop("Bar", 21 * 60, north(pisellino, 25))], calendar: calendar)
            .map(\.id), ["b"])
        XCTAssertEqual(PhotoSuggestRules.uncovered(all, stops: [], calendar: calendar), all)
    }

    /// Changing the date changes the photos: nothing carries over.
    func testAnotherDateHasItsOwnPlaces() throws {
        let photos = [photo("sat", at(19, 21), pisellino), photo("sun", at(20, 21), far)]
        XCTAssertEqual(clusters(photos).map(\.id), ["sat"])
        let sunday = try XCTUnwrap(PhotoSuggestRules.window(date: "2026-12-20", calendar: calendar))
        XCTAssertEqual(PhotoSuggestRules.clusters(photos, window: sunday, calendar: calendar).map(\.id), ["sun"])
        let empty = try XCTUnwrap(PhotoSuggestRules.window(date: "2026-12-12", calendar: calendar))
        XCTAssertEqual(PhotoSuggestRules.clusters(photos, window: empty, calendar: calendar), [])
    }

    /// The cluster goes through the draft's own place guess.
    func testAClusterIsGuessedAsAStop() throws {
        let c = try XCTUnwrap(clusters([photo("a", at(19, 21), pisellino)]).first)
        XCTAssertEqual(c.stop.source, .photos)
        XCTAssertEqual(c.stop.arrival, at(19, 21))
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: c.stop, candidates: [place("Bar Pisellino", north(pisellino, 10)),
                                                                                     place("Pacha", far)], calendar: calendar))
        let s = PhotoPlaceSuggestion(cluster: c, match: match)
        XCTAssertEqual(s.place.name, "Bar Pisellino")
        XCTAssertEqual(s.isSure, match.isStrong)
        XCTAssertEqual(s.photoIds, ["a"])
    }

    // MARK: Words

    func testWhyThereIsNothing() {
        XCTAssertEqual(PhotoSuggestEmpty.reason(photosOfDay: []), .noPhotos)
        XCTAssertEqual(PhotoSuggestEmpty.reason(photosOfDay: [photo("a", at(19, 21), nil)]), .noLocations)
        XCTAssertEqual(PhotoSuggestEmpty.reason(photosOfDay: [photo("a", at(19, 21), nil), photo("b", at(19, 21), far)]), .noPlaces)
        XCTAssertEqual(PhotoSuggestText.empty(.noPhotos, date: date, limited: false), "No photos from Sat, Dec 19.")
        XCTAssertEqual(PhotoSuggestText.empty(.noPhotos, date: date, limited: true),
                       "None of the photos you've shared with Lore are from Sat, Dec 19.")
        XCTAssertEqual(PhotoSuggestText.empty(.noLocations, date: date, limited: true),
                       "The photos from Sat, Dec 19 don't say where they were taken.")
        XCTAssertTrue(PhotoSuggestText.empty(.noPlaces, date: date, limited: false).contains("Sat, Dec 19"))
    }

    func testLabelsNameTheDay() {
        XCTAssertEqual(PhotoSuggestText.day(date), "sat, dec 19")
        XCTAssertEqual(PhotoSuggestText.title(date: date, hasStops: false), "from your photos · sat, dec 19")
        XCTAssertEqual(PhotoSuggestText.title(date: "2026-12-05", hasStops: true), "also from your photos · sat, dec 5")
        XCTAssertTrue(PhotoSuggestText.askBody(date: date).contains("Sat, Dec 19"))
        XCTAssertTrue(PhotoSuggestText.offBody(date: date).contains("Sat, Dec 19"))
        XCTAssertEqual(PhotoSuggestText.reading(date: date), "Reading photos from Sat, Dec 19")
    }

    func testARowsWords() {
        let one = suggestion("Smalls", smalls, ["a"], at(20, 1, 21), sure: false)
        XCTAssertEqual(PhotoSuggestText.meta(one, calendar: calendar), "1:20 am · 1 photo")
        XCTAssertEqual(PhotoSuggestText.spoken(one, calendar: calendar), "Add best guess Smalls, 1:20 AM, 1 photo")
        let three = suggestion("Bar Pisellino", pisellino, ["a", "b", "c"], at(19, 21, 10))
        XCTAssertEqual(PhotoSuggestText.meta(three, calendar: calendar), "9:10 pm · 3 photos")
        XCTAssertEqual(PhotoSuggestText.spoken(three, calendar: calendar), "Add Bar Pisellino, 9:10 PM, 3 photos")
    }

    /// The headline is about the date on the pill, not always last night.
    func testTheHeadlineFollowsTheDate() {
        func line(_ day: String, _ now: Date) -> String { PhotoSuggestText.headline(date: day, now: now, calendar: calendar) }
        XCTAssertEqual(line(date, at(20, 11)), "Where did last night take you?")
        XCTAssertEqual(line(date, at(19, 21)), "Where did tonight take you?")
        XCTAssertEqual(line(date, at(20, 1, 30)), "Where did tonight take you?", "past midnight it's still tonight")
        XCTAssertEqual(line("2026-12-05", at(20, 11)), "Where did the night take you?")
        XCTAssertEqual(line("", at(20, 11)), "Where did the night take you?")
    }
}
