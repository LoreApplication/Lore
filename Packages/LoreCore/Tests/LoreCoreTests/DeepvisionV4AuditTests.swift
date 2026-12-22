import XCTest
@testable import LoreCore

/// The bugs the Deepvision V4 audit (Dec 22) found, each with the case that showed it, and the edges
/// it checked: ties, repeated listings, empty lists, the ends of the night, the nights the clocks
/// change, and where a home could have got out. Made-up places; nothing is read or sent.
final class DeepvisionV4AuditTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours before noon are the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        date(2026, 12, hour < 12 ? 6 : 5, hour, minute)
    }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ mi: Int = 0, zone: TimeZone? = nil) -> Date {
        storedDayCalendar(timeZone: zone ?? newYork)
            .date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: mi))!
    }

    private let lat = 40.7290, lon = -74.0010
    private func place(_ name: String, _ category: LoreCore.Category = .drinks, _ subtype: String? = nil,
                       north: Double = 0, east: Double = 0) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: lat + north / 111_320,
                    longitude: lon + east / (111_320 * cos(lat * .pi / 180)))
    }
    private var home: ImportPlace { DeepvisionHouseParty.place(latitude: lat, longitude: lon) }
    private func suggested(_ id: String = "s", _ arrived: Date? = nil) -> SuggestedStop {
        SuggestedStop(id: id, arrivedAt: arrived ?? at(22), photoCount: 3, photoIds: ["a", "b", "c"], latitude: lat,
                      longitude: lon, timeZone: newYork, accuracy: 10, departedAt: (arrived ?? at(22)).addingTimeInterval(2400))
    }
    private func matched(_ id: String, _ place: ImportPlace, _ others: [ImportPlace] = [], arrived: Date? = nil,
                         photos: [String] = ["p"], spot: ImportSpot? = nil, confidence: Double? = nil,
                         options: [ImportPlace] = []) -> MatchedStop {
        MatchedStop(id: id, place: place, alternatives: others, arrivedAt: arrived ?? at(22), photoCount: photos.count,
                    eventTitle: nil, timeZone: newYork, photoIds: photos, photoSpot: spot,
                    verdict: confidence.map { DeepvisionVerdict(confidence: $0, decision: .ask, fired: []) },
                    topOptions: options.map { DeepvisionOption(place: $0) })
    }
    private func event(_ title: String, _ location: String, _ from: Date, hours: Double = 2, north: Double = 0,
                       status: CalendarEventStatus = .going) -> ImportEvent {
        ImportEvent(id: title, title: title, startsAt: from, endsAt: from.addingTimeInterval(hours * 3600),
                    location: location, latitude: lat + north / 111_320, longitude: lon, status: status)
    }
    private func photos(_ prefix: String, _ times: [Date], north: Double = 0) -> [ImportPhoto] {
        times.enumerated().map {
            ImportPhoto(id: "\(prefix)\($0)", takenAt: $1, latitude: lat + north / 111_320, longitude: lon, accuracy: 10)
        }
    }
    private func nights(_ photos: [ImportPhoto] = [], _ events: [ImportEvent] = []) -> [SuggestedNight] {
        suggestNights(photos: photos, events: events, excludedDates: [], now: date(2026, 12, 9, 12), timeZone: newYork)
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    // MARK: The top three

    /// Apple Maps answers in any order. The guess, the top three and the list under them don't
    /// depend on it, also when places tie exactly or are listed twice.
    func testTheChoicesDontDependOnTheOrderPlacesCameIn() throws {
        var dice = Dice(state: 22)
        let places = [place("Bar A", north: 12), place("Bar B", north: 12), place("Bar C", north: 12), place("Bar D", north: 12),
                      place("Bar A", north: -12), place("Bar A", east: 14), place("Kitchen", .dinner, north: 12)]
        let first = try XCTUnwrap(matchStop(suggested(), candidates: places))
        XCTAssertEqual(first.topOptions.count, 3)
        for _ in 0..<60 {
            let again = try XCTUnwrap(matchStop(suggested(), candidates: places.shuffled(using: &dice)))
            XCTAssertEqual(again.place, first.place)
            XCTAssertEqual(again.topOptions.map(\.place), first.topOptions.map(\.place))
            XCTAssertEqual(again.alternatives, first.alternatives)
        }
    }

    /// Six listings of one bar used to fill every spot under "Change" and push the real one out.
    func testRepeatedListingsDontCrowdOutTheOtherPlaces() throws {
        let twice = (0..<6).map { place("Copper Still", north: Double($0) + 1) }
        let others = [place("Night Owl", north: 14), place("Little Ghost", north: -15), place("Halyard Room", east: 16)]
        let m = try XCTUnwrap(matchStop(suggested(), candidates: twice + others))
        XCTAssertEqual(m.place.name, "Copper Still")
        XCTAssertEqual(Set(m.alternatives.map(\.name)), Set(others.map(\.name)), "\(m.alternatives.map(\.name))")
        XCTAssertEqual(Set(m.topOptions.map(\.place.name)).count, 3, "three different places")
    }

    /// The bar listed three times on its own pin was taken for a building with three tenants, and
    /// lost to one across the street.
    func testAPlaceListedAgainIsNotABuildingsDirectory() throws {
        let bar = [place("Copper Still", north: 4), place("Copper Still", .dinner, north: 4), place("copper still", north: 4.5)]
        let m = try XCTUnwrap(matchStop(suggested(), candidates: bar + [place("Night Owl", north: -14)]))
        XCTAssertEqual(PlaceChoices.key(m.place.name), PlaceChoices.key("Copper Still"), "\(m.topOptions.map(\.place.name))")
        XCTAssertEqual(m.topOptions.count, 2)
    }

    /// Names with nothing but signs in them all had the same empty key: one hid the others.
    func testPlacesNamedWithSignsAreToldApart() throws {
        let m = try XCTUnwrap(matchStop(suggested(), candidates: [place("!!!", north: 3), place("???", north: -4)]))
        XCTAssertEqual(Set(m.topOptions.map(\.place.name)), ["!!!", "???"])
        XCTAssertEqual(PlaceChoices.key(" !!! "), "!!!")
        XCTAssertEqual(PlaceChoices.key("Le Bain"), NightDraftRules.placeKey("Le Bain"))
    }

    func testEmptyListsAndOddCounts() {
        XCTAssertNil(matchStop(suggested(), candidates: []))
        XCTAssertTrue(PlaceChoices.distinct([ImportPlace](), besides: home).isEmpty)
        let fix = StopFix(latitude: lat, longitude: lon, accuracy: 10)
        let none = Deepvision.rank([ImportPlace](), at: fix, hour: 22, radius: 100, allowsOther: false)
        XCTAssertNil(none.verdict)
        XCTAssertTrue(none.options().isEmpty)
        let two = Deepvision.rank([place("Bar A", north: 3), place("Bar B", north: 9)], at: fix, hour: 22, radius: 100,
                                  allowsOther: false)
        XCTAssertTrue(two.options(0).isEmpty)
        XCTAssertTrue(two.options(-1).isEmpty)
        XCTAssertEqual(two.options(50).count, 2)
    }

    /// The third choice used to be replaced by "House party", which the card has a button for anyway:
    /// the place that ranked third couldn't be picked with one tap.
    func testAHousePartyIsOfferedAfterTheTopThreeNotInsteadOfTheThird() throws {
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("h", [at(20), at(21)]), timeZone: newYork).first)
        let far = [place("Bar A", north: 45), place("Bar B", north: -46), place("Bar C", east: 47), place("Bar D", east: -48)]
        let business = try XCTUnwrap(matchStop(suggested("s", at(20)), candidates: far)).topOptions.count
        let r = DeepvisionNight.resolve(stop, candidates: far.map { DeepvisionVenue($0) })
        XCTAssertEqual(business, 3)
        XCTAssertEqual(r.topOptions.count, 4)
        XCTAssertEqual(r.topOptions.prefix(3).filter { $0.venue.kind == PrivatePlace.subtype }.count, 0)
        XCTAssertEqual(r.topOptions.last?.venue.kind, PrivatePlace.subtype)
    }

    /// 400 blocks of four bars, three kitchens and five other listings within 24 m, the phone up to
    /// 10 m off. Location alone can't tell every such block apart (the misses are bars on one pin
    /// with two other places, taken for a building's directory), so this isn't asked to be all of them.
    func testTheTrueBarIsOnTheCardAcrossManyDenseBlocks() throws {
        var dice = Dice(state: 7)
        var three = 0, onCard = 0
        let rounds = 400
        for noise in [15.0, 25.0] { measure(noise) } // TEMP
        for round in 0..<rounds {
            func off(_ m: Double) -> Double { Double.random(in: -m...m, using: &dice) }
            var places = (0..<4).map { place("Bar \($0)", north: off(17), east: off(17)) }
            places += (0..<3).map { place("Kitchen \($0)", .dinner, north: off(17), east: off(17)) }
            places += (0..<2).map { place("Beans \($0)", .coffee, north: off(17), east: off(17)) }
            places += (0..<3).map { place("Shop \($0)", .other, north: off(17), east: off(17)) }
            let truth = places[round % 4]
            var stop = suggested()
            stop.latitude = truth.latitude + off(7) / 111_320
            stop.longitude = truth.longitude + off(7) / 84_350
            let m = try XCTUnwrap(matchStop(stop, candidates: places))
            three += m.topOptions.contains { $0.place == truth } ? 1 : 0
            onCard += ([m.place] + m.alternatives).contains(truth) ? 1 : 0
        }
        print("RECALL top-3 \(three)/\(rounds), on the card \(onCard)/\(rounds)")
        XCTAssertGreaterThanOrEqual(Double(three) / Double(rounds), 0.95, "top-3 \(three) of \(rounds)")
        XCTAssertGreaterThanOrEqual(Double(onCard) / Double(rounds), 0.99, "on the card \(onCard) of \(rounds)")
    }

    // TEMP-BEGIN
    private func measure(_ noise: Double) {
        var dice = Dice(state: 99); var first = 0, three = 0, card = 0
        for round in 0..<1000 {
            func off(_ m: Double) -> Double { Double.random(in: -m...m, using: &dice) }
            var places = (0..<4).map { place("Bar \($0)", north: off(17), east: off(17)) }
            places += (0..<3).map { place("Kitchen \($0)", .dinner, north: off(17), east: off(17)) }
            let truth = places[round % 4]
            var stop = suggested()
            stop.latitude = truth.latitude + off(noise) / 111_320; stop.longitude = truth.longitude + off(noise) / 84_350
            guard let m = matchStop(stop, candidates: places) else { continue }
            first += m.place == truth ? 1 : 0
            three += m.topOptions.contains { $0.place == truth } ? 1 : 0
            card += ([m.place] + m.alternatives).contains(truth) ? 1 : 0
        }
        print("RECALL noise \(noise): top1 \(first) top3 \(three) card \(card) /1000")
    }
    // TEMP-END
    func testSwitchingPicksManyTimesLosesNoChoiceAndRepeatsNone() {
        var dice = Dice(state: 3)
        let a = place("Bar A"), b = place("Bar B", north: 10), c = place("Bar C", north: 20), found = place("Delta Hall", north: 900)
        var s = matched("1", a, [b, c], confidence: 0.3, options: [a, b, c])
        XCTAssertEqual(s.unsureOptions.count, 3)
        for _ in 0..<200 {
            let pick = [a, b, c, found, home].randomElement(using: &dice)!
            s.choose(pick)
            XCTAssertEqual(s.place, pick)
            XCTAssertTrue(s.unsureOptions.isEmpty, "answered: nothing left to ask")
            let names = ([s.place] + s.alternatives).map(\.name)
            XCTAssertEqual(Set(names).count, names.count, "\(names)")
            XCTAssertTrue(Set(names).isSuperset(of: ["Bar A", "Bar B", "Bar C"]), "\(names)")
        }
    }

    // MARK: Two stops at one place

    func testTwoHomesWithNoLocationNeverMergeAndABarIsNotAHome() {
        let nowhere = DeepvisionHouseParty.place()
        XCTAssertEqual(mergingSamePlace([matched("1", nowhere, arrived: at(18)), matched("2", nowhere, arrived: at(23))]).count, 2)
        let named = place("Dante", .other, PrivatePlace.subtype)
        XCTAssertEqual(mergingSamePlace([matched("1", place("Dante")), matched("2", named, arrived: at(23))]).count, 2)
        XCTAssertEqual(mergingSamePlace([matched("1", home), matched("2", home, arrived: at(23))]).count, 1, "one home, twice")
        XCTAssertTrue(mergingSamePlace([]).isEmpty)
    }

    /// Merged with the surer stop's choices but its own pin, the guess wasn't among its choices.
    func testAMergedStopKeepsTheSurerGuessItsSpotAndEveryChoice() throws {
        let a = place("Copper Still"), a2 = place("Copper Still", north: 12)
        let b = place("Night Owl", north: 20), c = place("Little Ghost", north: 30), d = place("Halyard Room", north: 40)
        let spot = ImportSpot(latitude: lat, longitude: lon)
        let merged = mergingSamePlace([
            matched("event", a, [b, c], arrived: at(21), photos: [], confidence: 0.3, options: [a, b, c]),
            matched("photos", a2, [c, d], arrived: at(22), photos: ["x", "y"], spot: spot, confidence: 0.5, options: [a2, c, d]),
        ])
        let one = try XCTUnwrap(merged.first)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(one.arrivedAt, at(21))
        XCTAssertEqual(one.photoIds, ["x", "y"])
        XCTAssertEqual(one.photoSpot, spot, "an event has no spot; the photos do")
        XCTAssertTrue(one.topOptions.contains { $0.place == one.place }, "the guess is one of its choices")
        XCTAssertEqual(one.alternatives.map(\.name), ["Little Ghost", "Halyard Room", "Night Owl"])
    }

    func testStopsAtTheSameMinuteAlwaysComeInTheSameOrder() {
        let a = matched("a", place("Bar A")), b = matched("b", place("Bar B", north: 400))
        XCTAssertEqual(mergingSamePlace([b, a]).map(\.id), ["a", "b"])
        XCTAssertEqual(mergingSamePlace([a, b]).map(\.id), ["a", "b"])
    }

    // MARK: Calendar events

    /// Since a night starts at 2 PM, a matinee could swallow the bar next door nine hours later: the
    /// bar took the theater's name and a 2 PM arrival.
    func testAMatineeDoesntTakeTheBarNextDoorHoursLater() throws {
        let bar = photos("bar", [at(23), at(23, 20), at(23, 40)])
        let far = try XCTUnwrap(nights(bar, [event("Matinee", "Orpheum Theater, New York, NY", at(14), north: 30)]).first)
        XCTAssertEqual(far.stops.count, 2)
        XCTAssertEqual(far.stops.map(\.arrivedAt), [at(14), at(23)])
        XCTAssertNil(far.stops.last?.placeHint)
        let near = try XCTUnwrap(nights(bar, [event("Late show", "Orpheum Theater, New York, NY", at(21), north: 30)]).first)
        XCTAssertEqual(near.stops.count, 1, "two hours apart is the same visit")
        XCTAssertEqual(near.stops.first?.photoIds.count, 3)
    }

    func testTheEventLimitIsMeasuredFromTheStopsEndsAndNeverReachesTheNextDay() {
        let config = NightImportConfig.standard
        func joined(_ start: Date, nextDay: Bool = false) -> Bool {
            var s = suggested("p", at(22))
            s.isNextDay = nextDay
            var e = SuggestedStop(id: "e", arrivedAt: start, photoCount: 0, placeHint: "Orpheum", timeZone: newYork)
            e.latitude = lat; e.longitude = lon
            return adding(e, to: [s], config: config).count == 1
        }
        XCTAssertTrue(joined(at(16)), "six hours before, exactly")
        XCTAssertFalse(joined(at(15, 59)))
        XCTAssertTrue(joined(at(4, 40)), "six hours after its last photo at 10:40")
        XCTAssertFalse(joined(at(4, 41)))
        XCTAssertFalse(joined(at(22), nextDay: true))
    }

    func testACancelledOrDeclinedPlanIsNoStop() {
        for status in [.going, CalendarEventStatus(isCancelled: true), CalendarEventStatus(isDeclined: true)] {
            let e = event("Dinner", "Dante, New York, NY", at(20), status: status)
            XCTAssertEqual(nights([], [e]).isEmpty, !status.counts, "\(status)")
            XCTAssertEqual(NightDraftRules.nightEvents([e], nightDate: "2026-12-05", calendar: cal).isEmpty, !status.counts,
                           "\(status)")
        }
    }

    /// The morning draft made a stop of "Home" with the home's own map spot.
    func testTheMorningDraftNeverMakesAStopOfAHomeACallOrATrip() {
        let events = [event("Movie night", "Home", at(20)), event("Pizza", "Sam's apartment, New York, NY", at(20)),
                      event("Catch up", "Zoom", at(20)), event("Flight to Austin", "Terminal 4, New York, NY", at(20)),
                      event("Dentist", "Smile Studio, New York, NY", at(18)), event("Dinner", "Dante, New York, NY", at(20))]
        XCTAssertEqual(NightDraftRules.nightEvents(events, nightDate: "2026-12-05", calendar: cal).map(\.title), ["Dinner"])
    }

    // MARK: Photos with no location

    func testPhotosWithNoLocationKeepTheOrderTheyWereTakenIn() throws {
        let found = DeepvisionNight.stops(photos: photos("bar", [at(22), at(22, 30)]), timeZone: newYork)
        var outcomes: [PhotoOutcome] = []
        let stops = DeepvisionNight.addingUnlocatedEveningPhotos(
            [("late", at(22, 50)), ("second", at(21, 50)), ("first", at(21, 40))], to: found, outcomes: &outcomes, timeZone: newYork)
        XCTAssertEqual(stops.map(\.photoIds), [["first", "second", "bar0", "bar1", "late"]])
        XCTAssertEqual(stops.first?.arrival, at(21, 40))
        XCTAssertEqual(outcomes.count, 3)
        XCTAssertTrue(DeepvisionNight.addingUnlocatedEveningPhotos([], to: [], outcomes: &outcomes, timeZone: newYork).isEmpty)
    }

    // MARK: The ends of the night, and the nights the clocks change

    private func inTheNight(_ d: Date) -> Bool {
        var out: [PhotoOutcome] = []
        return !DeepvisionNight.addingUnlocatedEveningPhotos([("p", d)], to: [], outcomes: &out, timeZone: newYork).isEmpty
    }

    func testANightIsTwoInTheAfternoonToSevenInTheMorning() {
        XCTAssertFalse(inTheNight(at(13, 59)))
        XCTAssertTrue(inTheNight(at(14)))
        XCTAssertTrue(inTheNight(at(0)))
        XCTAssertTrue(inTheNight(at(6, 59)))
        XCTAssertFalse(inTheNight(at(7)))
        XCTAssertEqual(visitNightDate(arrivedAt: at(23, 59), calendar: cal), "2026-12-05")
        XCTAssertEqual(visitNightDate(arrivedAt: at(0), calendar: cal), "2026-12-05")
        XCTAssertEqual(visitNightDate(arrivedAt: at(6, 59), calendar: cal), "2026-12-05")
        XCTAssertEqual(visitNightDate(arrivedAt: at(7), calendar: cal), "2026-12-06")
    }

    func testANightAcrossMidnightNewYearsAndTheMonthIsOneNight() throws {
        let taken = photos("p", [date(2026, 12, 31, 23, 50), date(2027, 1, 1, 0, 10), date(2027, 1, 1, 2)])
        let found = suggestNights(photos: taken, events: [], excludedDates: [], now: date(2027, 1, 3, 12), timeZone: newYork)
        XCTAssertEqual(found.map(\.date), ["2026-12-31"])
        XCTAssertEqual(found.first?.stops.first?.photoIds, ["p0", "p1", "p2"])
    }

    /// Mar 8, 2026: 2 AM is 3 AM, so the night is an hour short. Nov 1: 1 AM comes twice.
    func testTheClocksChangingMovesNoPhotoToAnotherNight() throws {
        for (day, next, hours) in [("2026-03-07", (3, 8), 12.0), ("2026-10-31", (11, 1), 14.0), ("2026-12-05", (12, 6), 13.0)] {
            let window = try XCTUnwrap(NightDraftRules.window(nightDate: day, calendar: cal))
            XCTAssertEqual(window.duration, hours * 3600, day)
            var t = window.start
            while t < window.end {
                XCTAssertEqual(visitNightDate(arrivedAt: t, calendar: cal), day, "\(t)")
                XCTAssertTrue(inTheNight(t), "\(t)")
                t.addTimeInterval(15 * 60)
            }
            XCTAssertFalse(inTheNight(window.end), day)
            let morning = date(2026, next.0, next.1, 7)
            XCTAssertEqual(window.end, morning)
            let taken = photos("p", [morning.addingTimeInterval(-7 * 3600), morning.addingTimeInterval(-5.5 * 3600),
                                     morning.addingTimeInterval(-4.5 * 3600)])
            let found = suggestNights(photos: taken, events: [], excludedDates: [], now: morning.addingTimeInterval(86_400),
                                      timeZone: newYork)
            XCTAssertEqual(found.map(\.date), [day])
            XCTAssertEqual(found.flatMap(\.stops).flatMap(\.photoIds), ["p0", "p1", "p2"], "in the order they were taken")
        }
    }

    /// Where the clocks change at midnight itself, that day has no 12 AM.
    func testDaysWithNoMidnightStillHaveANight() throws {
        for (zone, day) in [("America/Santiago", "2026-09-05"), ("America/Santiago", "2026-09-06"),
                            ("America/Havana", "2026-03-07"), ("America/Havana", "2026-03-08")] {
            let calendar = storedDayCalendar(timeZone: try XCTUnwrap(TimeZone(identifier: zone)))
            let window = try XCTUnwrap(NightDraftRules.window(nightDate: day, calendar: calendar), "\(zone) \(day)")
            for t in [window.start, window.start.addingTimeInterval(6 * 3600), window.end.addingTimeInterval(-1)] {
                XCTAssertEqual(visitNightDate(arrivedAt: t, calendar: calendar), day, "\(zone) \(t)")
            }
        }
    }

    func testTheTimeAnAnswerCarriesIsTheClocks() {
        let one = date(2026, 11, 1, 0, 59).addingTimeInterval(60)
        XCTAssertEqual(DeepvisionFeedback.quarterHour(one, calendar: cal), 60)
        XCTAssertEqual(DeepvisionFeedback.quarterHour(one.addingTimeInterval(3600), calendar: cal), 60, "1 AM again")
        XCTAssertEqual(DeepvisionFeedback.quarterHour(date(2026, 3, 8, 1, 59).addingTimeInterval(60), calendar: cal), 180)
        XCTAssertEqual(DeepvisionFeedback.quarterHour(at(23, 59), calendar: cal), 23 * 60 + 45)
    }

    // MARK: What never leaves the phone

    private var spot: ImportSpot { ImportSpot(latitude: lat, longitude: lon) }

    /// Lore took the stop for a home, so where it was is never told, whatever it's changed to.
    func testAStopGuessedAsAHomeHasNothingToTell() {
        XCTAssertNil(DeepvisionFeedbackContext(about: matched("1", home, spot: spot), nightDate: "2026-12-05"))
        let bar = place("Bar A")
        let asked = DeepvisionFeedbackContext(about: matched("1", bar, spot: spot, options: [bar, home]), nightDate: "2026-12-05")
        XCTAssertEqual(asked?.guess, "Bar A")
        XCTAssertEqual(asked?.options, ["Bar A"], "a house party isn't named among the choices")
        XCTAssertNil(asked?.answer(picked: home))
        XCTAssertNotNil(asked?.answer(picked: bar))
        XCTAssertNil(DeepvisionFeedbackContext(about: matched("1", bar), nightDate: "2026-12-05")?.answer(picked: bar),
                     "no photos, no spot to tell")
    }

    /// "Sam's apartment", typed and found nowhere, took the old bar's pin and was sent as a place.
    func testATypedNameNoLookupPlacedIsNotTold() throws {
        let bar = place("Copper Still"), other = place("Night Owl", north: 15)
        let asked = try XCTUnwrap(DeepvisionFeedbackContext(about: matched("1", bar, [other], spot: spot, options: [bar, other]),
                                                            nightDate: "2026-12-05"))
        XCTAssertNil(asked.answer(picked: place("Sam's apartment"), fromSearch: true, others: [bar, other]))
        XCTAssertNil(asked.answer(picked: place("Sam's apartment", north: 15), fromSearch: true, others: [bar, other]))
        XCTAssertEqual(asked.answer(picked: place("Delta Hall", north: 80), fromSearch: true, others: [bar, other])?.choice, .searched)
        XCTAssertEqual(asked.answer(picked: other, others: [bar])?.choice, .option2)
        // Two real places on one pin, both offered.
        let upstairs = place("Halyard Room")
        let shared = try XCTUnwrap(DeepvisionFeedbackContext(about: matched("1", bar, [upstairs], spot: spot, options: [bar, upstairs]),
                                                             nightDate: "2026-12-05"))
        XCTAssertEqual(shared.answer(picked: upstairs, others: [bar])?.choice, .option2)
    }

    func testATypedNameAtSomeonesPlaceGetsNoSpot() {
        let typed = PlaceChoices.spotForTypedName(latitude: lat, longitude: lon, isPrivate: true)
        XCTAssertEqual(typed.latitude, 0)
        XCTAssertEqual(typed.longitude, 0)
        XCTAssertFalse(ImportSpot(latitude: typed.latitude, longitude: typed.longitude).isReal)
        XCTAssertEqual(PlaceChoices.spotForTypedName(latitude: lat, longitude: lon, isPrivate: false).latitude, lat)
        let nowhere = KnownPlace(name: "Sam's", category: .other, latitude: 0, longitude: 0)
        XCTAssertTrue(PlaceHistory.remembering(nowhere, atLatitude: lat, longitude: lon, in: [], now: at(9)).isEmpty,
                      "nothing to guess again")
    }

    func testAHomeOrASpotOffTheMapIsNeverSaved() {
        func saved(_ subtype: String?, _ a: Double?, _ b: Double?) -> Bool {
            let c = PrivatePlace.coordinates(subtype: subtype, latitude: a, longitude: b)
            XCTAssertEqual(c.latitude == nil, c.longitude == nil, "both or neither")
            return c.latitude != nil
        }
        XCTAssertTrue(saved(nil, lat, lon))
        XCTAssertFalse(saved(PrivatePlace.subtype, lat, lon))
        XCTAssertFalse(saved(nil, 0, 0))
        XCTAssertFalse(saved(nil, lat, nil))
        XCTAssertFalse(saved(nil, nil, lon))
        XCTAssertFalse(saved(nil, 91, lon))
        XCTAssertTrue(saved(nil, 0, 32.5), "the equator is on the map")
    }

    private func answer(_ picked: ImportPlace, _ arrived: Date) throws -> DeepvisionFeedback {
        try XCTUnwrap(DeepvisionFeedbackContext(about: matched("1", picked, arrived: arrived, spot: spot),
                                                nightDate: "2026-12-05")?.answer(picked: picked))
    }

    /// A stop answered "Dante" became a house party called "Dante's place"-style: "Dante". Its old
    /// answer was still sent, with the home's spot, because the names matched.
    func testAPartyNamedAfterTheBarDoesntSendTheOldAnswer() throws {
        var queue = DeepvisionFeedbackQueue()
        queue.hold(try answer(place("Dante"), at(22)))
        let saved: [(name: String, subtype: String?)] = [("Dante", PrivatePlace.subtype), ("Night Owl", nil)]
        XCTAssertEqual(PrivatePlace.publicNames(saved), ["Night Owl"])
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: PrivatePlace.publicNames(saved)))
        XCTAssertTrue(queue.held.isEmpty, "and it isn't kept for later")
    }

    /// Two answers for one bar and one such stop left: nothing says which became something else.
    func testWithMoreAnswersThanStopsAtAPlaceNoneGo() throws {
        func sent(_ venues: [String]) throws -> Int {
            var queue = DeepvisionFeedbackQueue()
            queue.hold(try answer(place("Dante"), at(20)))
            queue.hold(try answer(place("Dante"), at(23)))
            queue.hold(try answer(place("Night Owl"), at(21)))
            return queue.release(nightDate: "2026-12-05", venues: venues)?.stops.count ?? 0
        }
        XCTAssertEqual(try sent(["Dante", "Night Owl", "Dante"]), 3)
        XCTAssertEqual(try sent(["Dante", "Night Owl"]), 1)
        XCTAssertEqual(try sent([]), 0)
    }

    /// "The Standard", tapped under the guess "The Standard Grill", was told as a yes to the Grill.
    func testAPlaceWithANameLikeTheGuessIsItsOwnChoice() throws {
        let offered = ["The Standard Grill", "The Standard", "Le Bain"]
        func choice(_ picked: String, _ options: [String]? = nil) -> (DeepvisionFeedback.Choice, Int?) {
            let c = DeepvisionFeedback.choice(picked: picked, guess: offered[0], options: options ?? offered)
            return (c.choice, c.rank)
        }
        XCTAssertTrue(choice("The Standard") == (.option2, 2))
        XCTAssertTrue(choice("The Standard Grill") == (.confirmed, 1))
        XCTAssertTrue(choice("the standard grill") == (.confirmed, 1))
        XCTAssertTrue(choice("The Standard Grill NYC") == (.confirmed, 1), "one like it, when there's no such name")
        XCTAssertTrue(choice("Le Bain") == (.option3, 3))
        XCTAssertTrue(choice("Delta Hall", []) == (.changed, nil))

        func sent(_ venues: [String]) throws -> [String] {
            var queue = DeepvisionFeedbackQueue()
            queue.hold(try answer(place("The Standard Grill"), at(20)))
            queue.hold(try answer(place("The Standard"), at(23)))
            return queue.release(nightDate: "2026-12-05", venues: venues)?.stops.map(\.venue) ?? []
        }
        XCTAssertEqual(try sent(["The Standard Grill", "The Standard"]), ["The Standard Grill", "The Standard"])
        XCTAssertEqual(try sent(["The Standard"]), ["The Standard"], "the Grill was taken off")
    }

    func testAnAnswerIsReplacedForgottenAndNeverSentTwice() throws {
        let stop = matched("1", place("Bar A"), [place("Bar B", north: 9)], spot: spot, options: [place("Bar A"), place("Bar B", north: 9)])
        let asked = try XCTUnwrap(DeepvisionFeedbackContext(about: stop, nightDate: "2026-12-05"))
        var queue = DeepvisionFeedbackQueue()
        queue.hold(try XCTUnwrap(asked.answer(picked: place("Bar A"))))
        queue.hold(try XCTUnwrap(asked.answer(picked: place("Bar B", north: 9))))
        XCTAssertEqual(queue.held.map(\.venue), ["Bar B"], "the last thing said")
        var gone = queue
        gone.forget(asked)
        XCTAssertTrue(gone.held.isEmpty)
        XCTAssertNil(queue.release(nightDate: "2026-12-04", venues: ["Bar B"]))
        XCTAssertEqual(queue.release(nightDate: "2026-12-05", venues: ["Bar B"])?.stops.count, 1)
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: ["Bar B"]))
    }

    /// The bar picked by mistake for a friend's home came back as the guess the next time there.
    func testAHomesOldPickIsForgottenAndOtherPicksStay() {
        let bar = KnownPlace(place("Copper Still")), other = KnownPlace(place("Night Owl"))
        var list = PlaceHistory.remembering(bar, atLatitude: lat, longitude: lon, in: [], now: at(9))
        list = PlaceHistory.remembering(bar, atLatitude: lat + 0.01, longitude: lon, in: list, now: at(9))
        XCTAssertEqual(PlaceHistory.forgetting(other, atLatitude: lat, longitude: lon, in: list), list)
        let left = PlaceHistory.forgetting(bar, atLatitude: lat, longitude: lon, in: list)
        XCTAssertEqual(left.count, 1, "the same bar, picked at the bar itself, stays")
        XCTAssertEqual(left.first?.latitude ?? 0, lat + 0.01, accuracy: 0.0001)
        XCTAssertTrue(PlaceHistory.forgetting(bar, atLatitude: lat, longitude: lon, in: []).isEmpty)
    }

    // MARK: When Google is asked

    /// Two bars that tie are left to the person, and a home is never asked about, however unsure.
    func testGoogleIsAskedOnlyForAPublicTangle() throws {
        func asks(_ places: [ImportPlace]) throws -> Bool {
            let m = try XCTUnwrap(matchStop(suggested(), candidates: places))
            return DeepvisionEnrichmentGate.reason(verdict: m.verdict, options: m.topOptions) != nil
        }
        let four = [place("Bar A", north: 12), place("Bar B", north: -13), place("Bar C", east: 14), place("Bar D", east: -15)]
        XCTAssertTrue(try asks(four))
        XCTAssertFalse(try asks(Array(four.prefix(2))))
        let unsure = DeepvisionVerdict(confidence: 0.1, decision: .ask, fired: [])
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: unsure, options: [DeepvisionOption(place: home, distance: 0, score: 1, confidence: 0.1),
                                                                               DeepvisionOption(place: four[0], distance: 12, score: 1, confidence: 0.1)]))
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: unsure, options: [DeepvisionOption<ImportPlace>]()))
    }
}
