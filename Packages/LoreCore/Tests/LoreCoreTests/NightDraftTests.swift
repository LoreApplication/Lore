import XCTest
@testable import LoreCore

/// "The night writes itself": the morning draft built on the phone from visits and photos.
/// Fixtures only (made-up coordinates and times), no Core Location, PhotoKit or MapKit.
final class NightDraftTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Saturday night, Dec 12 2026.
    private let night = "2026-12-12"

    private func at(_ d: Int, _ h: Int, _ mi: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: mi))!
    }

    // Made-up places, each well over a kilometer from the others.
    private let leBain = (lat: 40.7410, lon: -74.0080)
    private let pacha = (lat: 40.7630, lon: -73.9970)
    private let home = (lat: 40.7200, lon: -73.9500)
    private let diner = (lat: 40.7300, lon: -73.9800)

    /// About `meters` north of `p`.
    private func north(_ p: (lat: Double, lon: Double), _ meters: Double) -> (lat: Double, lon: Double) {
        (p.lat + meters / 111_320, p.lon)
    }

    private func visit(_ p: (lat: Double, lon: Double), _ from: Date, _ to: Date?) -> DraftVisit {
        DraftVisit(arrival: from, departure: to, latitude: p.lat, longitude: p.lon)
    }

    private func photo(_ id: String, _ time: Date, _ p: (lat: Double, lon: Double)?) -> DraftPhoto {
        DraftPhoto(id: id, takenAt: time, latitude: p?.lat, longitude: p?.lon)
    }

    private func place(_ name: String, _ category: LoreCore.Category, _ p: (lat: Double, lon: Double)) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: name, category: category, latitude: p.lat, longitude: p.lon)
    }

    /// Home all afternoon, Le Bain 10:58 PM–12:55 AM, Pacha 1:08–3:40 AM, home at 4:20 AM and
    /// still there.
    private var saturdayLog: [DraftVisit] {
        [visit(home, at(12, 14), at(12, 21, 30)),
         visit(leBain, at(12, 22, 58), at(13, 0, 55)),
         visit(pacha, at(13, 1, 8), at(13, 3, 40)),
         visit(home, at(13, 4, 20), nil)]
    }

    // MARK: Distance

    func testDistanceIsRoughlyRight() {
        let d = draftDistanceMeters(leBain.lat, leBain.lon, north(leBain, 100).lat, leBain.lon)
        XCTAssertEqual(d, 100, accuracy: 1)
        XCTAssertEqual(draftDistanceMeters(1, 2, 1, 2), 0, accuracy: 0.001)
    }

    // MARK: The night window

    func testTheNightRunsFromSixPMToSevenAM() throws {
        let w = try XCTUnwrap(NightDraftRules.window(nightDate: night, calendar: calendar))
        XCTAssertEqual(w.start, at(12, 18))
        XCTAssertEqual(w.end, at(13, 7))
    }

    func testTheWindowEndsAtSevenOnTheClockAcrossTheClocksGoingBack() throws {
        // Nov 1 2026, 2 AM: New York goes back an hour, so the night is 14 hours long.
        let w = try XCTUnwrap(NightDraftRules.window(nightDate: "2026-10-31", calendar: calendar))
        XCTAssertEqual(calendar.component(.hour, from: w.end), 7)
        XCTAssertEqual(w.duration, 14 * 3600, accuracy: 1)
    }

    func testNoWindowForSomethingThatIsntADate() {
        XCTAssertNil(NightDraftRules.window(nightDate: "Dec 12", calendar: calendar))
        XCTAssertNil(NightDraftRules.photoWindow(nightDate: "Dec 12", calendar: calendar))
    }

    // MARK: Photos from 2 PM (BUG-DEC23-46)

    /// The app read the library for `window`, from 6 PM, so the afternoon's photos never got here.
    func testPhotosAreReadFromTwoPMToSevenAM() throws {
        let w = try XCTUnwrap(NightDraftRules.photoWindow(nightDate: night, calendar: calendar))
        XCTAssertEqual(w.start, at(12, 14))
        XCTAssertEqual(w.end, at(13, 7))
        // The phone's library is read in two parts, so a busy afternoon can't use up the night's.
        XCTAssertEqual(PhotoSuggestRules.reads(w, calendar: calendar),
                       [DateInterval(start: at(12, 14), end: at(12, 18)), DateInterval(start: at(12, 18), end: at(13, 7))])
    }

    func testAPhotoCountsFromTwoPMOnTheDot() {
        let evening = visit(leBain, at(12, 22), at(13, 1))
        func dinerPhotos(_ photos: [DraftPhoto]) -> [String] {
            NightDraftRules.candidateStops(visits: [evening], photos: photos, nightDate: night, now: at(13, 10), calendar: calendar)
                .filter { $0.source == .photos }.flatMap(\.photoIds)
        }
        let afterTwo = [photo("14:00", at(12, 14), diner), photo("14:05", at(12, 14, 5), diner), photo("14:10", at(12, 14, 10), diner)]
        XCTAssertEqual(dinerPhotos([photo("13:59", at(12, 13, 59), diner)] + afterTwo), ["14:00", "14:05", "14:10"])
        XCTAssertEqual(dinerPhotos([photo("13:58", at(12, 13, 58), diner), photo("13:59", at(12, 13, 59), diner)]
                                   + afterTwo.prefix(2)), [], "two from 2 PM on aren't a stop, whatever came before")
    }

    func testAnAfternoonAtHomeIsntAStop() {
        func stops(_ day: Int, _ hour: Int) -> [DraftStop] {
            let photos = (0..<3).map { photo("p\($0)", at(day, hour, $0 * 5), north(home, 30)) }
            return NightDraftRules.candidateStops(visits: saturdayLog, photos: photos, nightDate: night, now: at(13, 10), calendar: calendar)
                .filter { $0.source == .photos }
        }
        XCTAssertEqual(stops(12, 15).count, 0, "3 PM, where you sleep")
        XCTAssertEqual(stops(12, 20).count, 1, "photos from the evening at home count as they did")
    }

    func testALongAfternoonNeverPushesTheNightOffItsDraft() {
        func stop(_ day: Int, _ hour: Int, _ minute: Int = 0) -> DraftStop {
            let from = at(day, hour, minute)
            return DraftStop(source: .photos, arrival: from, departure: from.addingTimeInterval(600),
                             latitude: diner.lat, longitude: diner.lon)
        }
        let afternoon = (0..<9).map { stop(12, 14 + $0 / 3, $0 % 3 * 20) }
        let evening = [stop(12, 20), stop(12, 23), stop(13, 1)]
        let kept = NightDraftRules.lookupStops(afternoon + evening, nightDate: night, calendar: calendar)
        XCTAssertEqual(kept.count, NightDraftRules.maxWithAfternoon)
        XCTAssertEqual(kept.map(\.arrival), (afternoon.suffix(5) + evening).map(\.arrival), "the night, then the latest of the day")
        XCTAssertEqual(NightDraftRules.lookupStops(evening, nightDate: night, calendar: calendar), evening)
    }

    /// The last stops of a long crawl were dropped without a word.
    func testALongCrawlKeepsEveryStop() {
        let crawl = (0..<15).map { i -> DraftStop in
            let from = at(12, 19).addingTimeInterval(Double(i) * 1800)
            return DraftStop(source: .photos, arrival: from, departure: from.addingTimeInterval(i == 14 ? 1500 : 600 + Double(i)),
                             latitude: diner.lat, longitude: diner.lon)
        }
        let kept = NightDraftRules.lookupStops(crawl, nightDate: night, calendar: calendar)
        XCTAssertEqual(kept, crawl)
        let lookups = NightDraftRules.lookups(kept)
        XCTAssertEqual(lookups.count, NightDraftRules.maxLookups)
        XCTAssertTrue(lookups.contains(14), "the longest stay, though it came last")
        XCTAssertFalse(lookups.contains(0))
        XCTAssertEqual(NightDraftRules.lookups(Array(crawl.prefix(3))), [0, 1, 2])
        XCTAssertEqual(NightDraftRules.crowdQuery(for: kept, only: lookups, calendar: calendar).stops.count, lookups.count)
    }

    func testTheDraftIsForLastNightFromSevenAMUntilSevenPM() {
        XCTAssertNil(NightDraftRules.draftNight(now: at(13, 6, 59), calendar: calendar),
                     "before 7 AM the night isn't over")
        XCTAssertEqual(NightDraftRules.draftNight(now: at(13, 7), calendar: calendar), night)
        XCTAssertEqual(NightDraftRules.draftNight(now: at(13, 10, 42), calendar: calendar), night)
        XCTAssertEqual(NightDraftRules.draftNight(now: at(13, 18, 59), calendar: calendar), night)
        XCTAssertNil(NightDraftRules.draftNight(now: at(13, 19), calendar: calendar), "too late in the day")
        XCTAssertNil(NightDraftRules.draftNight(now: at(12, 23), calendar: calendar),
                     "during Saturday night there's no draft of Friday")
    }

    func testThePromptSkipsALoggedNightAndOneAlreadyAsked() {
        let now = at(13, 10)
        XCTAssertEqual(NightDraftRules.promptNight(now: now, calendar: calendar, loggedNightDates: [],
                                                   debriefShownNight: nil), night)
        XCTAssertNil(NightDraftRules.promptNight(now: now, calendar: calendar, loggedNightDates: [night],
                                                 debriefShownNight: nil))
        XCTAssertNil(NightDraftRules.promptNight(now: now, calendar: calendar, loggedNightDates: [],
                                                 debriefShownNight: night))
        // Friday's ask doesn't use up Saturday's.
        XCTAssertEqual(NightDraftRules.promptNight(now: now, calendar: calendar, loggedNightDates: ["2026-12-11"],
                                                   debriefShownNight: "2026-12-11"), night)
    }

    /// Regression: ranking the morning's draft wiped a night half typed for the same date.
    func testThePromptLeavesANightHalfTypedAlone() {
        func prompt(typed: String?) -> String? {
            NightDraftRules.promptNight(now: at(13, 10), calendar: calendar, loggedNightDates: [],
                                        debriefShownNight: nil, typedNight: typed)
        }
        XCTAssertNil(prompt(typed: night))
        XCTAssertEqual(prompt(typed: "2026-12-05"), night, "another night's isn't in the way")
        // The feed still asks, and its card opens the typed one.
        XCTAssertEqual(NightDraftRules.lastNightToLog(now: at(13, 10), calendar: calendar, loggedNightDates: []), night)
    }

    // MARK: The visit log

    func testArrivalThenDepartureIsOneVisit() {
        var log = NightVisitLog.upsert(visit(leBain, at(12, 23), nil), into: [], now: at(12, 23))
        // Core Location's departure report has the same arrival, give or take, and a nearby fix.
        log = NightVisitLog.upsert(visit(north(leBain, 20), at(12, 23).addingTimeInterval(30), at(13, 1)),
                                   into: log, now: at(13, 1))
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log[0].departure, at(13, 1))
        XCTAssertEqual(log[0].latitude, leBain.lat, "the first fix is kept")
    }

    func testALateArrivalReportNeverErasesTheDeparture() {
        var log = [visit(leBain, at(12, 23), at(13, 1))]
        log = NightVisitLog.upsert(visit(leBain, at(12, 23), nil), into: log, now: at(13, 2))
        XCTAssertEqual(log.first?.departure, at(13, 1))
    }

    func testAnotherPlaceOrTimeIsANewVisitInArrivalOrder() {
        var log = NightVisitLog.upsert(visit(pacha, at(13, 1), at(13, 3)), into: [], now: at(13, 3))
        log = NightVisitLog.upsert(visit(leBain, at(12, 23), at(13, 0, 50)), into: log, now: at(13, 3))
        log = NightVisitLog.upsert(visit(leBain, at(13, 0, 52), at(13, 0, 58)), into: log, now: at(13, 3))
        XCTAssertEqual(log.map(\.arrival), [at(12, 23), at(13, 0, 52), at(13, 1)])
    }

    func testOldVisitsArePrunedAndTheLogIsCapped() {
        let old = visit(home, at(1, 20), at(1, 23))
        let log = NightVisitLog.upsert(visit(leBain, at(12, 23), at(13, 1)), into: [old], now: at(16, 9))
        XCTAssertEqual(log.count, 1, "a visit from two weeks before is dropped")

        var many: [DraftVisit] = []
        for i in 0..<(NightVisitLog.maxCount + 5) {
            let start = at(12, 8).addingTimeInterval(Double(i) * 600)
            many = NightVisitLog.upsert(DraftVisit(arrival: start, departure: start.addingTimeInterval(300),
                                                   latitude: home.lat + Double(i) * 0.01, longitude: home.lon),
                                        into: many, now: at(16, 9))
        }
        XCTAssertEqual(many.count, NightVisitLog.maxCount)
        XCTAssertEqual(many.first?.arrival, at(12, 8).addingTimeInterval(5 * 600), "the oldest go first")
    }

    // MARK: Where you slept

    func testAVisitCoveringFiveAMIsWhereYouSlept() {
        let slept = visit(home, at(13, 4, 20), at(13, 11))
        let stillHome = visit(home, at(13, 4, 20), nil)
        let evening = visit(leBain, at(12, 20), at(12, 23))
        let earlyMorning = visit(diner, at(13, 5, 10), at(13, 6))
        let places = NightDraftRules.sleepPlaces(in: [slept, stillHome, evening, earlyMorning],
                                                 now: at(13, 10), calendar: calendar)
        XCTAssertEqual(places, [slept, stillHome])
    }

    /// The phone died at the bar, so it never reported leaving. The bar was home from then on, and
    /// every night there was left out for two weeks.
    func testABarWithNoDepartureIsntHome() {
        let bar = visit(leBain, at(12, 22), nil)
        let slept = visit(home, at(13, 2), at(13, 9))
        let places = NightDraftRules.sleepPlaces(in: [bar, slept], now: at(13, 10), calendar: calendar)
        XCTAssertEqual(places, [slept])
    }

    // MARK: Out very late

    private func lateNight(_ log: [DraftVisit]) -> [DraftStop] {
        NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 15), calendar: calendar)
    }

    /// New Year's: a party until 5:30 AM was taken for home, and left out.
    func testAnAfterPartyPastFiveStaysWhenHomeIsKnown() {
        let log = [visit(home, at(11, 0), at(11, 9)), visit(home, at(11, 23), at(12, 21)),
                   visit(pacha, at(13, 1), at(13, 5, 30)), visit(home, at(13, 6), at(13, 13))]
        XCTAssertEqual(lateNight(log).map(\.arrival), [at(13, 1)])
        XCTAssertEqual(lateNight(log).map(\.maybeHome), [false])
        // The whole night at one party: long enough to have slept there, so it's asked about.
        let long = Array(log.prefix(2)) + [visit(pacha, at(12, 22), at(13, 5, 30)), visit(home, at(13, 6), nil)]
        XCTAssertEqual(lateNight(long).map(\.maybeHome), [true])
    }

    /// Someone new to Lore: no other night to go by. The evening at home before it stays out too.
    func testAnAfterPartyStaysOnAFirstNight() {
        let log = [visit(home, at(12, 14), at(12, 21)), visit(pacha, at(12, 21, 40), at(13, 5, 30)),
                   visit(home, at(13, 6), at(13, 14))]
        XCTAssertEqual(lateNight(log).map(\.arrival), [at(12, 21, 40)])
        XCTAssertEqual(lateNight(log).map(\.maybeHome), [true])
    }

    func testAnEarlyRiserIsStillHome() {
        // In at 7 PM, off to work at 5:45.
        let work = diner
        let log = [visit(work, at(12, 9), at(12, 17)), visit(home, at(12, 19), at(13, 5, 45)),
                   visit(work, at(13, 6, 30), at(13, 14))]
        XCTAssertTrue(lateNight(log).filter { $0.latitude == home.lat }.isEmpty)
        // Home at 1 AM and up at 5:30 for a flight, with other nights at home to go by.
        let flight = [visit(home, at(11, 0), at(11, 9)), visit(home, at(13, 1), at(13, 5, 30)),
                      visit(diner, at(13, 6), at(13, 9))]
        XCTAssertTrue(lateNight(flight).isEmpty)
        // Still there at 7: slept there, whatever the hour.
        XCTAssertTrue(lateNight([visit(pacha, at(13, 1), at(13, 7, 30))]).isEmpty)
        // Nothing after it to say it was a stop.
        XCTAssertTrue(lateNight([visit(pacha, at(13, 1), at(13, 5, 30))]).isEmpty)
    }

    func testALateStopThatCouldBeHomeIsAskedAbout() {
        var late = stop(visit(pacha, at(13, 1), at(13, 5, 30)))
        let match = DraftVenueMatch(place: place("Pacha", .club, pacha), distance: 5, isStrong: true, alternatives: [])
        XCTAssertTrue(NightDraftRules.isSure(late, match: match))
        late.maybeHome = true
        XCTAssertFalse(NightDraftRules.isSure(late, match: match))
        XCTAssertFalse(NightDraftRules.assess([late], matches: [nil]).offers, "never a draft of a night at home")
    }

    // MARK: The night's visits

    func testTheNightsVisitsLeaveOutHome() {
        let stops = NightDraftRules.nightVisits(saturdayLog, nightDate: night, now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.map(\.arrival), [at(12, 22, 58), at(13, 1, 8)],
                       "the evening at home (near where you slept) and the visit you slept at are left out")
        XCTAssertEqual(stops.map(\.source), [.visit, .visit])
    }

    func testAVisitStillGoingAtTheEndOfTheNightIsLeftOut() {
        let log = [visit(leBain, at(12, 23), at(13, 1)), visit(diner, at(13, 5, 30), at(13, 9))]
        let stops = NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.count, 1)
    }

    func testBlipsAreLeftOutAndAfternoonVisitsExtendingIntoEveningAreIncluded() {
        let log = [visit(diner, at(12, 15), at(12, 18, 30)),          // 3 PM–6:30 PM: extends past 6 PM
                   visit(leBain, at(12, 17, 30), at(12, 19)),         // 5:30 PM–7 PM: extends past 6 PM
                   visit(pacha, at(12, 21), at(12, 21, 3))]           // a three-minute blip
        let stops = NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.map(\.arrival), [at(12, 15), at(12, 17, 30)],
                       "afternoon visits that extend past 6 PM are included from their actual start")
    }

    func testAfternoonPlusEveningDraftStartsAtTwoPM() {
        // A visit starting at 2 PM that runs into the evening should be included from 2 PM.
        let log = [visit(diner, at(12, 14), at(12, 20))]
        let stops = NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.map(\.arrival), [at(12, 14)],
                       "afternoon-into-evening: draft window starts at 2 PM")
    }

    func testAfternoonOnlyVisitExcluded() {
        // A visit ending before 6 PM produces no draft (the person wasn't out that evening).
        let log = [visit(diner, at(12, 14), at(12, 17, 30))]
        let stops = NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 10), calendar: calendar)
        XCTAssertTrue(stops.isEmpty, "afternoon-only (departure before 6 PM): no morning draft")
    }

    func testAfternoonOnlyPhotosNoDraft() {
        // Three photos at 3 PM form a cluster but nothing reaches 6 PM: candidateStops returns empty.
        let photos = [photo("a", at(12, 15), diner), photo("b", at(12, 15, 5), diner),
                      photo("c", at(12, 15, 10), diner)]
        let stops = NightDraftRules.candidateStops(visits: [], photos: photos, nightDate: night,
                                                   now: at(13, 10), calendar: calendar)
        XCTAssertTrue(stops.isEmpty, "afternoon-only photos: no morning draft")
    }

    func testVisitsFromAnotherNightAreLeftOut() {
        let log = [visit(leBain, at(11, 23), at(12, 1)), visit(pacha, at(13, 22), at(13, 23))]
        XCTAssertTrue(NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 10), calendar: calendar).isEmpty)
    }

    func testASplitStayIsMergedIntoOneStop() {
        let log = [visit(leBain, at(12, 23), at(13, 0)),
                   visit(north(leBain, 40), at(13, 0, 10), at(13, 1)),
                   visit(pacha, at(13, 1, 20), at(13, 3))]
        let stops = NightDraftRules.nightVisits(log, nightDate: night, now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.count, 2)
        XCTAssertEqual(stops[0].arrival, at(12, 23))
        XCTAssertEqual(stops[0].departure, at(13, 1))
        XCTAssertEqual(stops[0].latitude, leBain.lat, accuracy: 0.000001,
                       "the longer stay's place is kept (60 min against 50)")
    }

    func testVisitsTooFarApartOrTooLongBetweenStayTwoStops() {
        let farApart = [visit(leBain, at(12, 23), at(13, 0)), visit(north(leBain, 300), at(13, 0, 5), at(13, 1))]
        XCTAssertEqual(NightDraftRules.merge(farApart.map(stop)).count, 2)
        let longGap = [visit(leBain, at(12, 21), at(12, 22)), visit(leBain, at(12, 23), at(13, 0))]
        XCTAssertEqual(NightDraftRules.merge(longGap.map(stop)).count, 2, "back an hour later is a second stop")
    }

    private func stop(_ v: DraftVisit) -> DraftStop {
        DraftStop(source: .visit, arrival: v.arrival, departure: v.departure!, latitude: v.latitude, longitude: v.longitude)
    }

    // MARK: Photos

    func testEachPhotoGoesToTheStopItWasTakenAt() {
        let photos = [photo("a", at(12, 23, 30), leBain),
                      photo("b", at(13, 0, 40), north(leBain, 80)),
                      photo("c", at(13, 2), pacha),
                      photo("d", at(13, 1, 0), pacha)]              // walking in, a few minutes early
        let stops = NightDraftRules.candidateStops(visits: saturdayLog, photos: photos, nightDate: night,
                                                   now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.map(\.photoIds), [["a", "b"], ["d", "c"]])
    }

    func testPhotosOutsideTheNightAreLeftOut() {
        let photos = [photo("lunch", at(12, 13), leBain), photo("brunch", at(13, 11), pacha)]
        let stops = NightDraftRules.candidateStops(visits: saturdayLog, photos: photos, nightDate: night,
                                                   now: at(13, 12), calendar: calendar)
        XCTAssertEqual(stops.flatMap(\.photoIds), [])
    }

    func testLocatedPhotosWithNoVisitMakeTheirOwnStop() {
        // Location was off for the diner, but three photos there say you went.
        let photos = [photo("d1", at(13, 4, 0), diner), photo("d2", at(13, 4, 5), north(diner, 30)),
                      photo("d3", at(13, 4, 12), diner),
                      photo("x1", at(12, 20), pacha), photo("x2", at(12, 20, 5), pacha)]   // only two
        let stops = NightDraftRules.candidateStops(visits: [], photos: photos, nightDate: night,
                                                   now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.count, 1)
        XCTAssertEqual(stops[0].source, .photos)
        XCTAssertEqual(stops[0].photoIds, ["d1", "d2", "d3"])
        XCTAssertEqual(stops[0].arrival, at(13, 4, 0))
        XCTAssertEqual(stops[0].departure, at(13, 4, 12))
    }

    func testPhotosAtOnePlaceHoursApartAreTwoClusters() {
        let photos = [photo("1", at(12, 19), diner), photo("2", at(12, 19, 5), diner), photo("3", at(12, 19, 9), diner),
                      photo("4", at(12, 23), diner), photo("5", at(12, 23, 5), diner), photo("6", at(12, 23, 9), diner)]
        XCTAssertEqual(NightDraftRules.photoClusters(photos).map(\.photoIds), [["1", "2", "3"], ["4", "5", "6"]])
    }

    func testAPhotoWithNoLocationGoesByTime() {
        let photos = [photo("during", at(12, 23, 30), nil),
                      photo("soonAfter", at(13, 3, 55), nil),     // 15 min after Pacha: still Pacha
                      photo("lateAfter", at(13, 4, 20), nil),     // 40 min after: nearest in time
                      photo("alone", at(12, 19), nil)]            // hours from any stop
        let stops = NightDraftRules.candidateStops(visits: saturdayLog, photos: photos, nightDate: night,
                                                   now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.map(\.photoIds), [["during"], ["soonAfter", "lateAfter"]])
    }

    func testPhotosOnlyWorkWithoutAnyVisits() {
        let photos = (0..<4).map { photo("p\($0)", at(12, 22, $0 * 10), leBain) }
        let stops = NightDraftRules.candidateStops(visits: [], photos: photos, nightDate: night,
                                                   now: at(13, 10), calendar: calendar)
        XCTAssertEqual(stops.count, 1)
        XCTAssertTrue(NightDraftRules.hasDraftMaterial(stops))
    }

    func testDraftMaterialNeedsALongVisitOrAPhotoStop() {
        XCTAssertFalse(NightDraftRules.hasDraftMaterial([]))
        let short = DraftStop(source: .visit, arrival: at(12, 23), departure: at(12, 23, 15), latitude: 0, longitude: 0)
        XCTAssertFalse(NightDraftRules.hasDraftMaterial([short]), "one 15-minute stop isn't a night out")
        let long = DraftStop(source: .visit, arrival: at(12, 23), departure: at(12, 23, 25), latitude: 0, longitude: 0)
        XCTAssertTrue(NightDraftRules.hasDraftMaterial([short, long]))
    }

    // MARK: Places

    func testTheBarBeatsACloserUnknownPlace() throws {
        let s = stop(visit(leBain, at(12, 23), at(13, 1)))
        let candidates = [place("Corner Bank", .other, north(leBain, 10)),
                          place("Le Bain", .drinks, north(leBain, 35)),
                          place("Laundromat", .other, north(leBain, 5))]
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: s, candidates: candidates))
        XCTAssertEqual(match.place.name, "Le Bain")
        XCTAssertTrue(match.isStrong)
        XCTAssertEqual(match.distance, 35, accuracy: 1)
        // A laundromat is a service, not somewhere a night goes (`PlaceKind.office`): it's
        // neither the pick nor one of the choices. It used to be the first alternative.
        XCTAssertEqual(match.alternatives.map(\.name), ["Corner Bank"])
    }

    func testAFarPlaceIsAWeakMatchAndATooFarOneIsNone() {
        let s = stop(visit(leBain, at(12, 23), at(13, 1)))
        XCTAssertEqual(NightDraftRules.pickVenue(for: s, candidates: [place("Bar", .drinks, north(leBain, 120))])?.isStrong,
                       false)
        XCTAssertNil(NightDraftRules.pickVenue(for: s, candidates: [place("Bar", .drinks, north(leBain, 400))]))
        XCTAssertNil(NightDraftRules.pickVenue(for: s, candidates: []))
        XCTAssertNil(NightDraftRules.pickVenue(for: s, candidates: [place("  ", .drinks, leBain)]), "no name, no match")
    }

    func testAlternativesSkipRepeatsAndStopAtFive() throws {
        let s = stop(visit(leBain, at(12, 23), at(13, 1)))
        var candidates = [place("Le Bain", .drinks, leBain), place("le bain", .drinks, north(leBain, 5))]
        candidates += (1...8).map { place("Bar \($0)", .drinks, north(leBain, Double($0) * 10)) }
        let match = try XCTUnwrap(NightDraftRules.pickVenue(for: s, candidates: candidates))
        XCTAssertEqual(match.alternatives.map(\.name), ["Bar 1", "Bar 2", "Bar 3", "Bar 4", "Bar 5"])
    }

    // MARK: Confidence

    func testSureStopsNeedTimeThereAndAStrongMatch() {
        let strong = DraftVenueMatch(place: place("Le Bain", .drinks, leBain), distance: 20, isStrong: true, alternatives: [])
        let weak = DraftVenueMatch(place: place("Le Bain", .drinks, leBain), distance: 140, isStrong: false, alternatives: [])
        let long = stop(visit(leBain, at(12, 23), at(13, 1)))
        let short = stop(visit(leBain, at(12, 23), at(12, 23, 18)))
        XCTAssertTrue(NightDraftRules.isSure(long, match: strong))
        XCTAssertFalse(NightDraftRules.isSure(short, match: strong), "18 minutes: Were you here?")
        XCTAssertFalse(NightDraftRules.isSure(long, match: weak), "a weak match: Were you here?")
        XCTAssertFalse(NightDraftRules.isSure(long, match: nil))
        let photos = DraftStop(source: .photos, arrival: at(13, 4), departure: at(13, 4, 10), latitude: diner.lat,
                               longitude: diner.lon, photoIds: ["1", "2", "3"])
        XCTAssertTrue(NightDraftRules.isSure(photos, match: strong), "three photos at a place, ten minutes apart")
    }

    func testTheDraftIsOfferedOnlyWithASureStop() {
        let strong = DraftVenueMatch(place: place("Le Bain", .drinks, leBain), distance: 20, isStrong: true, alternatives: [])
        let short = stop(visit(leBain, at(12, 23), at(12, 23, 18)))
        let long = stop(visit(pacha, at(13, 1), at(13, 3)))
        let onlyShort = NightDraftRules.assess([short], matches: [strong])
        XCTAssertFalse(onlyShort.offers)
        XCTAssertEqual(onlyShort.stops.map(\.isSure), [false])
        let both = NightDraftRules.assess([short, long], matches: [strong])
        XCTAssertFalse(both.offers, "a missing match is no match")
        let matched = NightDraftRules.assess([short, long], matches: [strong, strong])
        XCTAssertTrue(matched.offers)
        XCTAssertEqual(matched.stops.map(\.isSure), [false, true])
    }

    // MARK: The whole morning

    /// The example from the brief, counting only the photos that carry over (6 + 6 of 6 + 8):
    /// "Le Bain 11 PM → Pacha 1:10 AM · 12 photos".
    func testSaturdayDraftsItself() throws {
        var photos: [DraftPhoto] = (0..<6).map { photo("bain\($0)", at(12, 23, 10 + $0 * 5), north(leBain, 15)) }
        photos += (0..<8).map { photo("pacha\($0)", at(13, 1, 30).addingTimeInterval(Double($0) * 600), pacha) }
        photos.append(photo("homeSelfie", at(13, 9), home))           // the morning after: not the night
        let stops = NightDraftRules.candidateStops(visits: saturdayLog, photos: photos, nightDate: night,
                                                   now: at(13, 10, 42), calendar: calendar)
        XCTAssertTrue(NightDraftRules.hasDraftMaterial(stops))
        let matches = [NightDraftRules.pickVenue(for: stops[0], candidates: [place("Le Bain", .club, north(leBain, 25)),
                                                                             place("The Standard", .other, leBain)]),
                       NightDraftRules.pickVenue(for: stops[1], candidates: [place("Pacha", .club, north(pacha, 30))])]
        let assessment = NightDraftRules.assess(stops, matches: matches)
        XCTAssertTrue(assessment.offers)
        XCTAssertEqual(assessment.stops.map { $0.match?.place.name }, ["Le Bain", "Pacha"])
        XCTAssertEqual(assessment.stops[0].match?.alternatives.map(\.name), ["The Standard"])

        let named = assessment.stops.map { (name: $0.match!.place.name, arrival: $0.stop.arrival) }
        let count = assessment.stops.reduce(0) { $0 + NightDraftRules.carriedPhotoCount($1.stop.photoIds.count) }
        XCTAssertEqual(NightDraftText.summary(stops: named, photoCount: count, calendar: calendar),
                       "Le Bain 11 PM → Pacha 1:10 AM · 12 photos")
        XCTAssertEqual(NightDraftText.title(named.map(\.name)), "Le Bain, then Pacha")
        XCTAssertEqual(stops.map { NightDraftRules.timelineMinutes($0.arrival, calendar: calendar) },
                       [23 * 60, 1 * 60 + 10])
        XCTAssertEqual(NightDraftRules.pickPhotos(stops[1].photoIds).count, 6, "a stop takes at most 6 photos")
    }

    func testNoPermissionsMeansNoDraft() {
        // No location (no visits) and no photos: nothing to draft, so the plain prompt asks instead.
        let stops = NightDraftRules.candidateStops(visits: [], photos: [], nightDate: night, now: at(13, 10),
                                                   calendar: calendar)
        XCTAssertFalse(NightDraftRules.hasDraftMaterial(stops))
        XCTAssertFalse(NightDraftRules.assess(stops, matches: []).offers)
    }

    // MARK: Into the log flow and words

    func testTimelineMinutesRoundToFive() {
        XCTAssertEqual(NightDraftRules.timelineMinutes(at(12, 22, 58), calendar: calendar), 23 * 60)
        XCTAssertEqual(NightDraftRules.timelineMinutes(at(13, 1, 7), calendar: calendar), 65)
        XCTAssertEqual(NightDraftRules.timelineMinutes(at(13, 1, 8), calendar: calendar), 70)
        XCTAssertEqual(NightDraftRules.timelineMinutes(at(12, 23, 58), calendar: calendar), 0, "wraps to midnight")
        // The night's last minutes don't round into the next day, where they'd sort first.
        XCTAssertEqual(NightDraftRules.timelineMinutes(at(13, 6, 58), calendar: calendar), 6 * 60 + 55)
        XCTAssertEqual(NightDraftRules.timelineMinutes(at(13, 7, 1), calendar: calendar), 7 * 60)
    }

    func testPhotosAreSpreadAcrossTheStay() {
        let ids = (0..<11).map(String.init)
        XCTAssertEqual(NightDraftRules.pickPhotos(ids), ["0", "2", "4", "6", "8", "10"])
        XCTAssertEqual(NightDraftRules.pickPhotos(["a", "b"]), ["a", "b"])
        XCTAssertEqual(NightDraftRules.pickPhotos(ids, max: 1), ["0"])
        XCTAssertEqual(NightDraftRules.pickPhotos(ids, max: 0), [])
    }

    func testTimes() {
        XCTAssertEqual(NightDraftText.time(at(12, 23), calendar: calendar), "11 PM")
        XCTAssertEqual(NightDraftText.time(at(13, 1, 10), calendar: calendar), "1:10 AM")
        XCTAssertEqual(NightDraftText.time(at(13, 0, 5), calendar: calendar), "12:05 AM")
        XCTAssertEqual(NightDraftText.time(at(12, 12), calendar: calendar), "12 PM")
        XCTAssertEqual(NightDraftText.time(at(12, 22, 58), calendar: calendar), "11 PM", "rounded like the timeline")
    }

    /// #335 audit, 117 and 119: at large text the card broke "11 / PM" and "6 / photos".
    func testUnbrokenKeepsTimesCountsAndDotsTogether() {
        XCTAssertEqual(NightDraftText.unbroken("Le Bain 11 PM → Pacha 1:10 AM · 14 photos"),
                       "Le Bain 11\u{00A0}PM\u{00A0}→ Pacha 1:10\u{00A0}AM\u{00A0}· 14\u{00A0}photos")
        XCTAssertEqual(NightDraftText.unbroken("Club · 1 h 55 min · 1 photo"),
                       "Club\u{00A0}· 1\u{00A0}h 55\u{00A0}min\u{00A0}· 1\u{00A0}photo")
        XCTAssertEqual(NightDraftText.unbroken("from your photos"), "from your photos")
    }

    func testSummaryLines() {
        let four = [("A", at(12, 20)), ("B", at(12, 21)), ("C", at(12, 22)), ("D", at(12, 23))]
            .map { (name: $0.0, arrival: $0.1) }
        XCTAssertEqual(NightDraftText.summary(stops: four, photoCount: 1, calendar: calendar),
                       "A 8 PM → B 9 PM → C 10 PM +1 more · 1 photo")
        XCTAssertEqual(NightDraftText.summary(stops: Array(four.prefix(1)), photoCount: 0, calendar: calendar), "A 8 PM")
        XCTAssertEqual(NightDraftText.summary(stops: [], photoCount: 3, calendar: calendar), "3 photos")
    }

    func testTitles() {
        XCTAssertEqual(NightDraftText.title([]), "")
        XCTAssertEqual(NightDraftText.title(["Le Bain"]), "Le Bain")
        XCTAssertEqual(NightDraftText.title(["Le Bain", "Pacha", "Gray's Papaya"]), "Le Bain, Pacha, then Gray's Papaya")
        XCTAssertEqual(NightDraftText.title(["A", "B", "C", "D"]), "A, then B and 2 more")
    }

    func testSourceLine() {
        XCTAssertEqual(NightDraftText.source(fromVisits: true, fromPhotos: true), "from your phone's visits and photos")
        XCTAssertEqual(NightDraftText.source(fromVisits: true, fromPhotos: false), "from your phone's visits")
        XCTAssertEqual(NightDraftText.source(fromVisits: false, fromPhotos: true), "from your photos")
    }

    func testDurations() {
        XCTAssertEqual(NightDraftText.duration(18 * 60), "18 min")
        XCTAssertEqual(NightDraftText.duration(3600), "1 h")
        XCTAssertEqual(NightDraftText.duration(115 * 60), "1 h 55 min")
        XCTAssertEqual(NightDraftText.duration(20), "")
        XCTAssertEqual(NightDraftText.photoCount(0), "")
        XCTAssertEqual(NightDraftText.photoCount(1), "1 photo")
    }
}

/// The card counts only the photos that carry over into New night out (audit, Dec 13: it said
/// "14 photos" for 6 + 8 while the log took 6 + 6, and nothing said 2 stayed behind).
final class NightDraftPhotoCapTests: XCTestCase {
    func testCarriedPhotosAreCappedPerStop() {
        XCTAssertEqual(NightDraftRules.carriedPhotoCount(0), 0)
        XCTAssertEqual(NightDraftRules.carriedPhotoCount(6), 6)
        XCTAssertEqual(NightDraftRules.carriedPhotoCount(8), 6)
        XCTAssertEqual(NightDraftRules.carriedPhotoCount(-1), 0)
        XCTAssertEqual(NightDraftRules.carriedPhotoCount(8), NightDraftRules.pickPhotos((0..<8).map(String.init)).count,
                       "the count matches what pickPhotos hands the log flow")
    }

    func testPhotosLeftInTheLibrary() {
        XCTAssertEqual(NightDraftRules.photosLeftInLibrary(6), 0)
        XCTAssertEqual(NightDraftRules.photosLeftInLibrary(8), 2)
        XCTAssertEqual(NightDraftText.moreInLibrary(2), "+2 more in your library")
        XCTAssertEqual(NightDraftText.moreInLibrary(0), "")
    }
}
