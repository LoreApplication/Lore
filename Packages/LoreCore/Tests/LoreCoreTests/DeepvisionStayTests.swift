import XCTest
@testable import LoreCore

/// Deepvision's stay hints (DeepvisionStay.swift): what a stop's length and its place in the night
/// say about the kind of place it was, whether a place of that kind is even open then, and the
/// hook a provider of real opening hours and popularity plugs into. Every place is made up.
final class DeepvisionStayTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours before noon are Sunday the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }
    private func stay(_ from: Date, _ to: Date? = nil, _ measure: StopStay.Measure? = nil, index: Int = 0, count: Int = 1,
                      nextDay: Bool = false, earlier: [StopStay.Earlier] = []) -> StopStay {
        StopStay(arrival: from, departure: to, timeZone: newYork, measure: measure, index: index, count: count,
                 isNextDay: nextDay, earlier: earlier)
    }
    private func prior(_ stay: StopStay, _ category: LoreCore.Category, _ kind: PlaceKind = .usual) -> Double {
        DeepvisionSequence.prior(stay, category: category, kind: kind)
    }

    // MARK: A stay

    func testAStayKnowsHowLongAndHowItKnows() {
        let photos = stay(at(19), at(20, 30))
        XCTAssertEqual(photos.measure, .photos, "two ends and nothing said: at least as long as the photos span")
        XCTAssertEqual(photos.dwell, 90 * 60)
        XCTAssertEqual(photos.hour, 19)
        XCTAssertEqual(stay(at(1, 10)).hour, 1, "on the stop's own clock")

        let moment = stay(at(19))
        XCTAssertEqual(moment.measure, .moment)
        XCTAssertEqual(moment.departure, at(19))
        XCTAssertEqual(moment.dwell, 0)
        XCTAssertEqual(stay(at(19), at(20), .moment).dwell, 0, "a moment's length isn't known, whatever its ends")
        XCTAssertEqual(stay(at(19), at(18)).departure, at(19), "never leaves before it arrives")

        XCTAssertEqual(stay(at(19), index: 2, count: 1).count, 3, "at least as many stops as its own place")
        XCTAssertTrue(stay(at(19)).isFirst && stay(at(19)).isLast)
        XCTAssertTrue(stay(at(19), index: 2, count: 3).isLast)
        XCTAssertFalse(stay(at(19), index: 1, count: 3).isFirst || stay(at(19), index: 1, count: 3).isLast)
    }

    func testThroughTheSmallHoursIsOvernight() {
        XCTAssertTrue(stay(at(23, 30), at(8), .visit).isOvernight)
        XCTAssertTrue(stay(at(2), at(6), .photos).isOvernight, "until two hours past 4 AM")
        XCTAssertFalse(stay(at(1), at(5), .visit).isOvernight, "a club that closes at 5 isn't where anyone slept")
        XCTAssertFalse(stay(at(20), at(1), .visit).isOvernight, "five hours, home before the small hours")
        XCTAssertFalse(stay(at(3), at(6, 30), .visit).isOvernight, "under four hours")
        XCTAssertFalse(stay(at(23, 30), at(8), .moment).isOvernight)
        XCTAssertTrue(stay(at(4), at(9), .visit).isOvernight, "arriving at 4 AM sharp counts from then")
    }

    func testAStayIsWorkedOutFromAStopsTimes() {
        let stopped = VisitReading(verdict: .stopped, dwellMinutes: 90, confidence: .high)
        let passed = VisitReading(verdict: .walkedPast, dwellMinutes: 4, confidence: .high)
        XCTAssertEqual(Deepvision.stay(arrival: at(21), departure: at(22, 30), timeZone: newYork, visit: stopped).measure, .visit)
        XCTAssertEqual(Deepvision.stay(arrival: at(21), departure: at(22, 30), timeZone: newYork, photoCount: 5, visit: passed).measure,
                       .photos, "a visit the phone walked through isn't a stay")
        XCTAssertEqual(Deepvision.stay(arrival: at(21), departure: at(22, 30), timeZone: newYork, photoCount: 2).measure, .photos)
        XCTAssertEqual(Deepvision.stay(arrival: at(21), departure: at(22, 30), timeZone: newYork, photoCount: 1).measure, .moment,
                       "one photo is a moment")
        XCTAssertEqual(Deepvision.stay(arrival: at(21), timeZone: newYork, photoCount: 4).measure, .moment, "no end known")
        XCTAssertEqual(Deepvision.stay(arrival: at(21), departure: at(21), timeZone: newYork, visit: stopped).measure, .moment)
        let placed = Deepvision.stay(arrival: at(21), departure: at(22), timeZone: newYork, photoCount: 3, index: 1, count: 3,
                                     isNextDay: true, earlier: [StopStay.Earlier(category: .dinner)])
        XCTAssertEqual(placed, StopStay(arrival: at(21), departure: at(22), timeZone: newYork, measure: .photos, index: 1,
                                        count: 3, isNextDay: true, earlier: [StopStay.Earlier(category: .dinner, kind: .usual)]))
    }

    // MARK: Sequence and dwell

    func testALongStayInTheEveningIsDinner() {
        let long = stay(at(19), at(20, 30))
        XCTAssertEqual(prior(long, .dinner), 0.5, accuracy: 0.000_001)
        XCTAssertEqual(prior(stay(at(19), at(20)), .dinner), 0.25 + 0.25 / 3, accuracy: 0.000_001, "an hour: on the way to sure")
        XCTAssertEqual(prior(stay(at(21), at(22, 30)), .dinner), 0.5, accuracy: 0.000_001, "a 9 PM table is still dinner")
        XCTAssertEqual(prior(long, .drinks), 0, "it says nothing against a bar")
        XCTAssertEqual(prior(long, .club), -0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(long, .coffee), -0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(long, .dinner, .quickBite), -0.3, accuracy: 0.000_001, "nobody spends 90 minutes at a counter")
        XCTAssertEqual(prior(long, .dinner, .hotel), 0, "a hotel is weighed as a hotel")

        // Photos can stop long before the person leaves: 44 minutes of them says nothing.
        XCTAssertEqual(prior(stay(at(19), at(19, 44)), .dinner), 0)
        XCTAssertEqual(prior(stay(at(19)), .dinner), 0, "a moment's length isn't known")
    }

    func testOnlyAVisitKnowsAStayWasShort() {
        let quick = stay(at(19), at(19, 10), .visit)
        XCTAssertEqual(prior(quick, .dinner), -0.3, accuracy: 0.000_001, "ten minutes wasn't a sit-down meal")
        XCTAssertEqual(prior(quick, .dinner, .quickBite), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(quick, .drinks), 0.1, accuracy: 0.000_001)
        XCTAssertEqual(prior(stay(at(19), at(19, 10), .photos), .dinner), 0, "ten minutes of photos could be a long dinner")

        // After midnight a short stop is a bite on the way home, not the club.
        let lateBite = stay(at(1), at(1, 10), .visit)
        XCTAssertEqual(prior(lateBite, .dinner, .quickBite), 0.3, accuracy: 0.000_001)
        XCTAssertEqual(prior(lateBite, .dinner), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(lateBite, .club), -0.3, accuracy: 0.000_001)
    }

    func testALongStayLateIsABarAndAfterMidnightAClub() {
        let late = stay(at(22), at(23, 15), .visit)
        XCTAssertEqual(prior(late, .drinks), 0.4, accuracy: 0.000_001)
        XCTAssertEqual(prior(late, .club), 0.15, accuracy: 0.000_001)
        XCTAssertEqual(prior(late, .dinner), -0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(late, .coffee), -0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(stay(at(22), at(22, 30)), .drinks), 0.2, accuracy: 0.000_001, "half an hour: a little")
        XCTAssertEqual(prior(stay(at(22), at(22, 20)), .drinks), 0)

        let small = stay(at(0, 30), at(2))
        XCTAssertEqual(prior(small, .club), 0.5, accuracy: 0.000_001)
        XCTAssertEqual(prior(small, .drinks), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(small, .dinner), -0.3, accuracy: 0.000_001)
        XCTAssertGreaterThan(prior(small, .club), prior(late, .club), "the later, the more a club")
        XCTAssertGreaterThan(prior(late, .drinks), prior(small, .drinks))

        // Outside the night's hours the length says nothing.
        let noon = StopStay(arrival: cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 12))!,
                            departure: cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 14))!, timeZone: newYork)
        for category in LoreCore.Category.allCases { XCTAssertEqual(prior(noon, category), 0, "\(category)") }
    }

    func testTheOrderOfTheNight() {
        // It starts with dinner and ends at a bar or a club.
        XCTAssertEqual(prior(stay(at(19), index: 0, count: 3), .dinner), 0.15, accuracy: 0.000_001)
        XCTAssertEqual(prior(stay(at(19), index: 1, count: 3), .dinner), 0, "not the first stop")
        XCTAssertEqual(prior(stay(at(19)), .dinner), 0, "a night of one stop has no order")
        XCTAssertEqual(prior(stay(at(21), index: 0, count: 3), .dinner), 0, "9 PM isn't where a night starts with dinner")
        XCTAssertEqual(prior(stay(at(1), index: 2, count: 3), .club), 0.15, accuracy: 0.000_001)
        XCTAssertEqual(prior(stay(at(1), index: 2, count: 3), .drinks), 0.1, accuracy: 0.000_001)
        XCTAssertEqual(prior(stay(at(1), index: 1, count: 3), .club), 0)
        // The length and the order add up.
        XCTAssertEqual(prior(stay(at(19), at(20, 30), index: 0, count: 3), .dinner), 0.65, accuracy: 0.000_001)

        // Two sit-down dinners in one night is rare.
        let afterDinner = stay(at(22), index: 1, count: 2, earlier: [StopStay.Earlier(category: .dinner)])
        XCTAssertEqual(prior(afterDinner, .dinner), -0.4, accuracy: 0.000_001)
        XCTAssertEqual(prior(afterDinner, .drinks), 0)
        XCTAssertEqual(prior(afterDinner, .dinner, .quickBite), 0, "a slice after dinner is fine")
        let afterSlice = stay(at(22), index: 1, count: 2, earlier: [StopStay.Earlier(category: .dinner, kind: .quickBite)])
        XCTAssertEqual(prior(afterSlice, .dinner), 0, "a counter earlier wasn't dinner")
        let afterDrinks = stay(at(22), index: 1, count: 2, earlier: [StopStay.Earlier(category: .drinks)])
        XCTAssertEqual(prior(afterDrinks, .dinner), 0)
    }

    func testOvernightAndTheMorningAfterFavorTheHotel() {
        let slept = stay(at(23, 30), at(8), .visit)
        XCTAssertEqual(prior(slept, .other, .hotel), 1.0, accuracy: 0.000_001, "where the phone spent the small hours")
        XCTAssertEqual(prior(slept, .drinks), -0.4, accuracy: 0.000_001)
        XCTAssertEqual(prior(slept, .club), -0.4, accuracy: 0.000_001)

        let morning = stay(at(9, 30), nextDay: true)
        XCTAssertEqual(prior(morning, .other, .hotel), 0.6, accuracy: 0.000_001)
        XCTAssertEqual(prior(morning, .coffee), 0.4, accuracy: 0.000_001)
        XCTAssertEqual(prior(morning, .dinner), 0.2, accuracy: 0.000_001, "brunch")
        XCTAssertEqual(prior(morning, .other, .landmark), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(morning, .other, .worship), 0.2, accuracy: 0.000_001)
        XCTAssertEqual(prior(morning, .activity), 0.1, accuracy: 0.000_001)
        XCTAssertEqual(prior(morning, .other), 0)
        XCTAssertEqual(prior(morning, .drinks), -0.4, accuracy: 0.000_001, "not last night's bar")
        XCTAssertEqual(prior(morning, .club), -0.6, accuracy: 0.000_001)
    }

    func testTheStayIsSmallAndNeverWeighsAnOffice() {
        let stays = [stay(at(19), at(20, 30), index: 0, count: 3), stay(at(19), at(19, 10), .visit),
                     stay(at(22), at(23, 30), .visit, earlier: [StopStay.Earlier(category: .dinner)]),
                     stay(at(0, 30), at(2, 30), index: 2, count: 3), stay(at(1), at(1, 5), .visit, index: 2, count: 3),
                     stay(at(23, 30), at(8), .visit), stay(at(9), nextDay: true), stay(at(20))]
        let kinds: [PlaceKind] = [.usual, .hotel, .landmark, .worship, .quickBite, .business, .office]
        for s in stays {
            for category in LoreCore.Category.allCases {
                for kind in kinds {
                    let value = prior(s, category, kind)
                    XCTAssertTrue(abs(value) <= DeepvisionSequence.cap, "\(category) \(kind): \(value)")
                    if kind == .office { XCTAssertEqual(value, 0, "an office is weighed by what it is") }
                }
            }
        }
        XCTAssertLessThan(DeepvisionSequence.cap, PlaceGuess.photoTextBoost, "smaller than a sign")
        XCTAssertLessThan(DeepvisionSequence.cap, CalendarVenueMatch.plannedBoost, "and than a plan")
    }

    // MARK: Stops know when they ended

    private let hotelSpot = (lat: 40.7410, lon: -74.0080)
    private let barSpot = (lat: 40.7290, lon: -74.0010)
    private func photo(_ id: String, _ time: Date, _ spot: (lat: Double, lon: Double)) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: time, latitude: spot.lat, longitude: spot.lon, accuracy: 15)
    }

    func testAPhotoStopSaysWhenItsLastPhotoWas() throws {
        let stops = photoStops([photo("a", at(21), barSpot), photo("b", at(21, 30), barSpot), photo("c", at(22, 10), barSpot)])
        let stop = try XCTUnwrap(stops.first)
        XCTAssertEqual(stop.arrivedAt, at(21))
        XCTAssertEqual(stop.departedAt, at(22, 10))
        let signals = Deepvision.signals(for: stop, position: (1, 3), earlier: [StopStay.Earlier(category: .dinner)])
        let found = try XCTUnwrap(signals.stay)
        XCTAssertEqual(found.measure, .photos)
        XCTAssertEqual(found.dwell, 70 * 60)
        XCTAssertEqual(found.index, 1)
        XCTAssertEqual(found.count, 3)
        XCTAssertEqual(found.earlier, [StopStay.Earlier(category: .dinner)])
        XCTAssertFalse(found.isNextDay)

        let one = try XCTUnwrap(photoStops([photo("a", at(21), barSpot)]).first)
        XCTAssertEqual(one.departedAt, at(21))
        XCTAssertEqual(Deepvision.signals(for: one).stay?.measure, .moment, "one photo is a moment")
        // An event with only a name still knows when it was.
        let event = SuggestedStop(id: "e", arrivedAt: at(20), photoCount: 0, placeHint: "Restaurant A", timeZone: newYork)
        XCTAssertNil(event.departedAt)
        XCTAssertEqual(Deepvision.signals(for: event).stay, StopStay(arrival: at(20), timeZone: newYork, measure: .moment))
    }

    func testWakingUpWhereTheNightEndedIsOneLongStay() throws {
        let night = [photo("a", at(23), hotelSpot), photo("b", at(23, 20), hotelSpot)]
        let morning = [photo("c", at(9), hotelSpot), photo("d", at(10, 30), barSpot)]
        let found = nightPhotoStops(night: night, morningAfter: morning)
        XCTAssertEqual(found.stops.count, 2)
        let slept = try XCTUnwrap(found.stops.first { $0.photoIds.contains("a") })
        XCTAssertEqual(slept.photoIds, ["a", "b", "c"])
        XCTAssertEqual(slept.departedAt, at(9), "still there the morning after: the stay runs on")
        XCTAssertFalse(slept.isNextDay)
        let stayed = try XCTUnwrap(Deepvision.signals(for: slept, position: (0, 2)).stay)
        XCTAssertTrue(stayed.isOvernight)
        XCTAssertEqual(prior(stayed, .other, .hotel), 1.0, accuracy: 0.000_001)

        let brunch = try XCTUnwrap(found.stops.first { $0.photoIds == ["d"] })
        XCTAssertTrue(brunch.isNextDay)
        let after = try XCTUnwrap(Deepvision.signals(for: brunch, position: (1, 2)).stay)
        XCTAssertTrue(after.isNextDay)
        XCTAssertGreaterThan(prior(after, .coffee), 0)
        XCTAssertLessThan(prior(after, .club), 0)
    }

    func testADraftStopsStayGoesByWhereItCameFrom() {
        func signals(_ source: DraftStop.Source, to: Date) -> DeepvisionSignals {
            NightDraftRules.signals(for: DraftStop(source: source, arrival: at(21), departure: to, latitude: barSpot.lat,
                                                   longitude: barSpot.lon, photoIds: ["p1", "p2", "p3"]),
                                    position: (1, 2), earlier: [StopStay.Earlier(category: .dinner)], calendar: cal)
        }
        XCTAssertEqual(signals(.visit, to: at(22, 30)).stay?.measure, .visit, "a visit's two ends are real")
        XCTAssertEqual(signals(.photos, to: at(22, 30)).stay?.measure, .photos)
        XCTAssertEqual(signals(.calendar, to: at(22, 30)).stay?.measure, .moment, "a plan is a moment")
        XCTAssertEqual(signals(.photos, to: at(21)).stay?.measure, .moment)
        let stay = signals(.visit, to: at(22, 30)).stay
        XCTAssertEqual(stay?.index, 1)
        XCTAssertEqual(stay?.count, 2)
        XCTAssertEqual(stay?.earlier, [StopStay.Earlier(category: .dinner)])
        XCTAssertEqual(stay?.timeZone, newYork)
    }

    // MARK: In the one scorer

    private func place(_ name: String, _ category: LoreCore.Category, north: Double, subtype: String? = nil) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: barSpot.lat + north / 111_320,
                    longitude: barSpot.lon)
    }
    private func rank(_ places: [ImportPlace], _ signals: DeepvisionSignals, hour: Int?) -> DeepvisionRanking<ImportPlace> {
        Deepvision.rank(places, at: StopFix(latitude: barSpot.lat, longitude: barSpot.lon, accuracy: 35), hour: hour,
                        signals: signals, radius: 120, allowsOther: false)
    }

    func testTheStaySettlesATieAndNeverOutvotesASign() throws {
        // A restaurant and a bar the same 15 m either side, at 8 PM: an even enough call.
        let restaurant = place("Restaurant A", .dinner, north: 15), bar = place("Corner Bar", .drinks, north: -15)
        let moment = rank([restaurant, bar], DeepvisionSignals(stay: stay(at(20))), hour: 20)
        XCTAssertNil(moment.guesses.first?.parts[.sequence], "a moment on its own says nothing")

        let dinner = rank([restaurant, bar], DeepvisionSignals(stay: stay(at(20), at(21, 30), index: 0, count: 2)), hour: 20)
        let top = try XCTUnwrap(dinner.guesses.first)
        XCTAssertEqual(top.place, restaurant)
        XCTAssertEqual(top.parts[.sequence] ?? 0, 0.65, accuracy: 0.000_001)
        XCTAssertEqual(top.score, top.parts.values.reduce(0, +), accuracy: 0.000_001)
        XCTAssertTrue(try XCTUnwrap(dinner.verdict).fired.contains(.sequence))
        XCTAssertEqual(dinner.verdict?.agreeing, 0, "it names a kind of place, never the place")
        XCTAssertGreaterThan(top.probability, try XCTUnwrap(moment.guesses.first { $0.place == restaurant }).probability)

        // Past midnight, two hours in, a restaurant and a bar again: the hour, the stay and the
        // restaurant's usual hours all say the bar. A sign in the photo names the restaurant, and
        // it still wins. (A made-up name with a word of its own: a sign has to say something.)
        let kitchen = place("Vellmoor Kitchen", .dinner, north: 15)
        let small = stay(at(0, 30), at(2, 30), index: 1, count: 2)
        let unsigned = rank([kitchen, bar], DeepvisionSignals(stay: small), hour: 0)
        XCTAssertEqual(unsigned.guesses.first?.place, bar)
        XCTAssertLessThan(try XCTUnwrap(unsigned.guesses.last?.parts[.sequence]), 0)
        XCTAssertLessThan(try XCTUnwrap(unsigned.guesses.last?.parts[.hours]), 0, "shut from 1 AM, as restaurants mostly are")
        let signed = rank([kitchen, bar], DeepvisionSignals(photoText: [["VELLMOOR KITCHEN"]], stay: small), hour: 0)
        XCTAssertEqual(signed.guesses.first?.place, kitchen)
        XCTAssertEqual(signed.guesses.first?.parts[.ocr], PlaceGuess.photoTextBoost)
        // The sign says it was open: a guess at a restaurant's usual hours doesn't count against
        // the very place the photo names, so the sign wins by a clear margin, not a sliver.
        XCTAssertNil(signed.guesses.first?.parts[.hours], "usual hours are a guess; the sign was there")
        XCTAssertLessThan(try XCTUnwrap(signed.guesses.first?.parts[.sequence]), 0, "the stay still leans to the bar")
        let margin = try XCTUnwrap(signed.guesses.first).score - (try XCTUnwrap(signed.guesses.last)).score
        XCTAssertGreaterThan(margin, 0.5, "about one accuracy of distance to spare")

        // A plan there does the same. Hours a provider listed are a fact, and still count.
        let booked = PlannedVenue(names: [kitchen.name], address: nil, source: .other, startsAt: at(0, 30),
                                  endsAt: at(2, 30), spot: nil)
        let planned = rank([kitchen, bar], DeepvisionSignals(plans: [booked], stay: small), hour: 0)
        XCTAssertEqual(planned.guesses.first { $0.place == kitchen }?.parts[.calendar], CalendarVenueMatch.plannedBoost)
        XCTAssertNil(planned.guesses.first { $0.place == kitchen }?.parts[.hours])
        let listed = PlaceEnrichment(name: kitchen.name, latitude: kitchen.latitude, longitude: kitchen.longitude,
                                     hours: PlaceHours.daily(from: 17, to: 23, source: .listed))
        let shut = rank([kitchen, bar], DeepvisionSignals(photoText: [["VELLMOOR KITCHEN"]], stay: small,
                                                          enrichments: [listed]), hour: 0)
        XCTAssertEqual(try XCTUnwrap(shut.guesses.first { $0.place == kitchen }?.parts[.hours]),
                       Deepvision.listedClosed, accuracy: 0.000_001, "listed as shut the whole stay")

        // With no stay given, neither hint is weighed at all.
        let bare = rank([restaurant, bar], .none, hour: 20)
        XCTAssertTrue(bare.guesses.allSatisfy { $0.parts[.sequence] == nil && $0.parts[.hours] == nil })
    }

    // MARK: Open hours

    func testHoursAcrossMidnight() {
        let bar = PlaceHours.daily(from: 11, to: 28)
        XCTAssertEqual(bar.source, .typical)
        XCTAssertTrue(bar.isOpen(at: at(13), calendar: cal))
        XCTAssertTrue(bar.isOpen(at: at(23, 59), calendar: cal))
        XCTAssertTrue(bar.isOpen(at: at(1), calendar: cal), "yesterday's opening, still running")
        XCTAssertTrue(bar.isOpen(at: at(3, 59), calendar: cal))
        XCTAssertFalse(bar.isOpen(at: at(4), calendar: cal), "closed on the stroke")
        XCTAssertFalse(bar.isOpen(at: at(10, 59), calendar: cal))
        XCTAssertTrue(bar.isOpen(at: at(11), calendar: cal))
        XCTAssertFalse(PlaceHours([]).isOpen(at: at(21), calendar: cal), "no spans: never known open")
        XCTAssertEqual(PlaceHours.Span(opens: 600, closes: 300).closes, 600, "never closes before it opens")
        XCTAssertEqual(PlaceHours([PlaceHours.Span(opens: 0, closes: 60)]).source, .listed, "given hours are listed ones")
    }

    func testHoursByTheDayOfTheWeek() {
        // Saturdays only, 6 PM to 2 AM. Dec 5, 2026 is a Saturday.
        XCTAssertEqual(cal.component(.weekday, from: at(19)), 7)
        let saturdays = PlaceHours([PlaceHours.Span(weekday: 7, opens: 18 * 60, closes: 26 * 60)])
        XCTAssertTrue(saturdays.isOpen(at: at(19), calendar: cal))
        XCTAssertTrue(saturdays.isOpen(at: at(1, 30), calendar: cal), "Sunday 1:30 AM is still Saturday night")
        XCTAssertFalse(saturdays.isOpen(at: at(2), calendar: cal))
        XCTAssertFalse(saturdays.isOpen(at: at(19).addingTimeInterval(24 * 3600), calendar: cal), "Sunday evening")
        XCTAssertFalse(saturdays.isOpen(at: at(19).addingTimeInterval(-24 * 3600), calendar: cal), "Friday evening")
        // Sunday night runs into Monday: the week wraps.
        let sundays = PlaceHours([PlaceHours.Span(weekday: 1, opens: 20 * 60, closes: 25 * 60)])
        XCTAssertTrue(sundays.isOpen(at: at(0, 30).addingTimeInterval(24 * 3600), calendar: cal), "Monday 12:30 AM")
        XCTAssertFalse(sundays.isOpen(at: at(0, 30), calendar: cal), "Sunday 12:30 AM is Saturday night")
    }

    func testTheShareOfAStayAPlaceWasOpenFor() {
        let club = PlaceHours.daily(from: 21, to: 29)
        XCTAssertEqual(club.openShare(from: at(20), to: at(20), calendar: cal), 0, "a moment is one look")
        XCTAssertEqual(club.openShare(from: at(22), to: at(22), calendar: cal), 1)
        // 8 PM to 10 PM, looked at every quarter hour: open from 9.
        XCTAssertEqual(club.openShare(from: at(20), to: at(22), calendar: cal), 5.0 / 9.0, accuracy: 0.000_001)
        XCTAssertEqual(club.openShare(from: at(22), to: at(1), calendar: cal), 1)
        XCTAssertEqual(club.openShare(from: at(22), to: at(21), calendar: cal), 1, "an end before the start is the start")
        XCTAssertEqual(PlaceHours([]).openShare(from: at(20), to: at(22), calendar: cal), 0)
    }

    func testTheHoursAKindOfPlaceUsuallyKeeps() throws {
        func hours(_ category: LoreCore.Category, _ kind: PlaceKind = .usual) -> PlaceHours? {
            DeepvisionPlaceEnricher.typicalHours(category: category, kind: kind)
        }
        XCTAssertEqual(hours(.dinner), .daily(from: 7, to: 25))
        XCTAssertEqual(hours(.coffee), .daily(from: 6, to: 21))
        XCTAssertEqual(hours(.drinks), .daily(from: 11, to: 28))
        XCTAssertEqual(hours(.club), .daily(from: 21, to: 29))
        XCTAssertEqual(hours(.activity), .daily(from: 9, to: 25))
        XCTAssertNil(hours(.other))
        XCTAssertEqual(hours(.other, .worship), .daily(from: 7, to: 21))
        XCTAssertEqual(hours(.other, .office), .daily(from: 8, to: 19))
        for kind in [PlaceKind.hotel, .landmark, .quickBite, .business] {
            XCTAssertNil(hours(.dinner, kind), "\(kind): no telling")
        }
        // A guess at when it's surely closed, so every one is marked a guess.
        for category in LoreCore.Category.allCases {
            if let found = hours(category) { XCTAssertEqual(found.source, .typical, "\(category)") }
        }
        // A coffee shop isn't open at 1 AM, and a club isn't at 6 PM.
        XCTAssertFalse(try XCTUnwrap(hours(.coffee)).isOpen(at: at(1), calendar: cal))
        XCTAssertFalse(try XCTUnwrap(hours(.club)).isOpen(at: at(18), calendar: cal))
        XCTAssertTrue(try XCTUnwrap(hours(.club)).isOpen(at: at(2), calendar: cal))
    }

    func testWhatHoursAndPopularityAddToAScore() {
        func enrichment(_ hours: PlaceHours?, popularity: [Int: Double] = [:]) -> PlaceEnrichment {
            PlaceEnrichment(name: "Corner Bar", latitude: barSpot.lat, longitude: barSpot.lon, hours: hours, popularity: popularity)
        }
        let late = stay(at(22), at(23), .visit)
        XCTAssertEqual(Deepvision.hoursPrior(nil, stay: late), 0)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(nil), stay: late), 0, "nothing known: nothing said")
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(PlaceHours([])), stay: late), 0)

        // Usual hours are a guess: being closed costs a little, being open adds nothing.
        let coffee = PlaceHours.daily(from: 6, to: 21)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(coffee), stay: stay(at(1))), Deepvision.typicallyClosed)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(coffee), stay: stay(at(15, 0))), 0)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(coffee), stay: stay(at(20), at(22), .visit)),
                       Deepvision.typicallyClosed * 5.0 / 9.0, accuracy: 0.000_001, "closed for the last hour of it")

        // Listed hours are a fact: closed costs a lot, open counts a little.
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(.daily(from: 11, to: 20, source: .listed)), stay: late), Deepvision.listedClosed)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(.daily(from: 17, to: 26, source: .listed)), stay: late), Deepvision.listedOpen)
        let closesHalfTen = PlaceHours([PlaceHours.Span(opens: 11 * 60, closes: 22 * 60 + 30)])
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(closesHalfTen), stay: late), Deepvision.listedClosed * 0.6, accuracy: 0.000_001)
        XCTAssertLessThan(Deepvision.listedClosed, Deepvision.typicallyClosed)
        XCTAssertLessThan(abs(Deepvision.listedClosed), CalendarVenueMatch.plannedBoost, "a plan still beats a listing")

        // How busy it is at the hour the stop began.
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(nil, popularity: [22: 0.8]), stay: late), 0.4, accuracy: 0.000_001)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(nil, popularity: [22: 7]), stay: late), Deepvision.popularityBoost)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(nil, popularity: [22: -1]), stay: late), 0)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(nil, popularity: [22: .nan]), stay: late), 0)
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(nil, popularity: [21: 0.9]), stay: late), 0, "another hour")
        XCTAssertEqual(Deepvision.hoursPrior(enrichment(.daily(from: 17, to: 26, source: .listed), popularity: [22: 1]), stay: late),
                       Deepvision.listedOpen + Deepvision.popularityBoost, accuracy: 0.000_001)
    }

    func testAPlaceClosedAtThatHourLosesALittle() throws {
        // A coffee shop on the doorstep and a bar 30 m off, at 1 AM.
        let coffee = place("Coffee Shop C", .coffee, north: 0), bar = place("Corner Bar", .drinks, north: 30)
        let ranking = rank([coffee, bar], DeepvisionSignals(stay: stay(at(1))), hour: 1)
        let shut = try XCTUnwrap(ranking.guesses.first { $0.place == coffee })
        XCTAssertEqual(shut.parts[.hours], Deepvision.typicallyClosed)
        XCTAssertNil(try XCTUnwrap(ranking.guesses.first { $0.place == bar }).parts[.hours], "open: nothing to say")
        XCTAssertEqual(ranking.verdict?.fired.contains(.hours), false, "a guess at the hours never backs a place")
        // A hotel never closes.
        let hotel = place("Hotel B", .other, north: 10, subtype: PlaceKind.hotelSubtype)
        XCTAssertNil(rank([hotel], DeepvisionSignals(stay: stay(at(4, 30))), hour: 4).guesses.first?.parts[.hours])
    }

    // MARK: The enrichment hook

    /// A stand-in for a provider with real listings (Google Places, Foursquare): it answers from
    /// what it was given, and remembers what it was asked.
    private final class ListedProvider: PlaceEnrichmentProvider, @unchecked Sendable {
        let known: [PlaceEnrichment]
        private(set) var asked: [(places: [PlaceEnrichmentRequest], stay: DateInterval)] = []
        init(_ known: [PlaceEnrichment]) { self.known = known }
        func enrichments(for places: [PlaceEnrichmentRequest], during stay: DateInterval) async -> [PlaceEnrichment] {
            asked.append((places, stay))
            return known.filter { k in places.contains { k.isAbout(name: $0.name, latitude: $0.latitude, longitude: $0.longitude) } }
        }
    }

    func testTheDefaultProviderIsOnThePhone() async {
        let bar = PlaceEnrichmentRequest(place("Corner Bar", .drinks, north: 0))
        let hotel = PlaceEnrichmentRequest(place("Hotel B", .other, north: 20, subtype: PlaceKind.hotelSubtype))
        let office = PlaceEnrichmentRequest(name: "Example Consulting", category: .other, latitude: barSpot.lat, longitude: barSpot.lon)
        XCTAssertEqual(bar.kind, .usual)
        XCTAssertEqual(hotel.kind, .hotel)
        XCTAssertEqual(office.kind, .office)

        let found = DeepvisionPlaceEnricher.onDevice([bar, hotel, office])
        XCTAssertEqual(found.map(\.name), ["Corner Bar", "Example Consulting"], "nothing known about a hotel's hours")
        XCTAssertEqual(found.first?.hours, .daily(from: 11, to: 28))
        XCTAssertEqual(found.first?.latitude, bar.latitude)
        XCTAssertEqual(found.first?.popularity, [:], "no popularity without a provider")
        XCTAssertEqual(found.last?.hours, .daily(from: 8, to: 19))

        let provider: PlaceEnrichmentProvider = DeepvisionPlaceEnricher()
        let asked = await provider.enrichments(for: [bar, hotel, office], during: DateInterval(start: at(22), end: at(23)))
        XCTAssertEqual(asked, found, "the same answer, no network to wait on")
        let none = await provider.enrichments(for: [], during: DateInterval(start: at(22), end: at(23)))
        XCTAssertEqual(none, [])
    }

    func testAnEnrichmentIsAboutThePlaceOfItsNameNearby() {
        let known = PlaceEnrichment(name: "Corner Bar", latitude: barSpot.lat, longitude: barSpot.lon)
        XCTAssertTrue(known.isAbout(name: "corner bar", latitude: barSpot.lat + 50.0 / 111_320, longitude: barSpot.lon))
        XCTAssertFalse(known.isAbout(name: "Corner Bar", latitude: barSpot.lat + 200.0 / 111_320, longitude: barSpot.lon),
                       "another branch")
        XCTAssertFalse(known.isAbout(name: "Second Bar", latitude: barSpot.lat, longitude: barSpot.lon))
    }

    func testAProvidersListedHoursReachTheScorer() async throws {
        let near = place("Corner Bar", .drinks, north: 10), far = place("Second Bar", .drinks, north: -25)
        let late = stay(at(22), at(23), .visit)
        XCTAssertEqual(rank([near, far], DeepvisionSignals(stay: late), hour: 22).guesses.first?.place, near, "the nearer of two bars")

        // The listings say the nearer one shut at 8, and the other is open and busy at 10.
        let provider = ListedProvider([
            PlaceEnrichment(name: "Corner Bar", latitude: near.latitude, longitude: near.longitude,
                            hours: .daily(from: 11, to: 20, source: .listed)),
            PlaceEnrichment(name: "Second Bar", latitude: far.latitude, longitude: far.longitude,
                            hours: .daily(from: 17, to: 26, source: .listed), popularity: [22: 0.8]),
            PlaceEnrichment(name: "Somewhere Else", latitude: 0, longitude: 0, popularity: [22: 1]),
        ])
        let requests = [near, far].map { PlaceEnrichmentRequest($0) }
        let found = await provider.enrichments(for: requests, during: DateInterval(start: late.arrival, end: late.departure))
        XCTAssertEqual(found.map(\.name), ["Corner Bar", "Second Bar"])
        XCTAssertEqual(provider.asked.first?.places, requests)

        let ranking = rank([near, far], DeepvisionSignals(stay: late, enrichments: found), hour: 22)
        let top = try XCTUnwrap(ranking.guesses.first)
        XCTAssertEqual(top.place, far)
        XCTAssertEqual(top.parts[.hours] ?? 0, Deepvision.listedOpen + 0.4, accuracy: 0.000_001)
        XCTAssertEqual(ranking.guesses.last?.parts[.hours], Deepvision.listedClosed)
        XCTAssertTrue(try XCTUnwrap(ranking.verdict).fired.contains(.hours))
        XCTAssertEqual(ranking.verdict?.agreeing, 0, "open and busy isn't the same as named")

        // An enrichment about some other place changes nothing: the kind's usual hours stand in.
        let other = [PlaceEnrichment(name: "Somewhere Else", latitude: near.latitude, longitude: near.longitude,
                                     hours: .daily(from: 1, to: 2, source: .listed))]
        let unchanged = rank([near, far], DeepvisionSignals(stay: late, enrichments: other), hour: 22)
        XCTAssertEqual(unchanged.guesses.map(\.score), rank([near, far], DeepvisionSignals(stay: late), hour: 22).guesses.map(\.score))
        // And with no stay, hours aren't weighed even when given.
        XCTAssertTrue(rank([near, far], DeepvisionSignals(enrichments: found), hour: 22).guesses.allSatisfy { $0.parts[.hours] == nil })
    }

    func testAnEnrichedNightThroughTheHarnessPath() async throws {
        // Three photos over an hour between two bars, as the harness resolves a stop.
        let photos = [photo("a", at(22), barSpot), photo("b", at(22, 30), barSpot), photo("c", at(23), barSpot)]
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos, timeZone: newYork).first)
        let near = place("Corner Bar", .drinks, north: 10), far = place("Second Bar", .drinks, north: -25)
        let venues = [DeepvisionVenue(near), DeepvisionVenue(far)]

        let ask = DeepvisionNight.enrichmentRequest(for: stop, candidates: venues)
        XCTAssertEqual(ask.places.map(\.name), ["Corner Bar", "Second Bar"])
        XCTAssertEqual(ask.places.map(\.category), [.drinks, .drinks])
        XCTAssertEqual(ask.stay, DateInterval(start: at(22), end: at(23)))

        let plain = DeepvisionNight.resolve(stop, candidates: venues,
                                            enrichments: await DeepvisionPlaceEnricher().enrichments(for: ask.places, during: ask.stay))
        XCTAssertEqual(plain.venue?.name, "Corner Bar")
        XCTAssertEqual(plain.signals.stay?.measure, .photos)
        XCTAssertEqual(plain.signals.stay?.dwell, 3600)

        let provider = ListedProvider([
            PlaceEnrichment(name: "Corner Bar", latitude: near.latitude, longitude: near.longitude,
                            hours: .daily(from: 11, to: 20, source: .listed)),
            PlaceEnrichment(name: "Second Bar", latitude: far.latitude, longitude: far.longitude,
                            hours: .daily(from: 17, to: 26, source: .listed)),
        ])
        let listed = DeepvisionNight.resolve(stop, candidates: venues,
                                             enrichments: await provider.enrichments(for: ask.places, during: ask.stay))
        XCTAssertEqual(listed.venue?.name, "Second Bar", "the one that was open")
        XCTAssertEqual(listed.signals.enrichments.count, 2)
        XCTAssertTrue(listed.verdict.fired.contains(.hours))
        let report = DeepvisionReport([listed], photoCount: 3)
        XCTAssertTrue(report.stops[0].signals.contains("hours"))
        XCTAssertEqual(report.stops[0].dwellMinutes, 60)
        XCTAssertEqual(report.stops[0].dwellFrom, "photos")
        XCTAssertTrue(report.text().contains("Open hours: yes"), report.text())
        XCTAssertTrue(report.text().contains("Stay: at least 60 min (photos)"), report.text())

        // What the stops so far turned out to be, for the next one's order of the night.
        XCTAssertEqual(DeepvisionNight.earlier([plain, listed]),
                       [StopStay.Earlier(category: .drinks), StopStay.Earlier(category: .drinks)])
        let nowhere = DeepvisionNight.resolve(stop, candidates: [])
        XCTAssertEqual(DeepvisionNight.earlier([nowhere]), [], "a stop with no place says nothing about the night")
        let hotel = DeepvisionNight.resolve(stop, candidates: [DeepvisionVenue(place("Hotel B", .other, north: 5,
                                                                                    subtype: PlaceKind.hotelSubtype))])
        XCTAssertEqual(DeepvisionNight.earlier([hotel]), [StopStay.Earlier(category: .other, kind: .hotel)])
    }

    // MARK: What an earlier stop turned out to be

    func testAnEarlierStopIsItsPlacesCategoryAndKind() {
        let dinner = ImportPlace(name: "Restaurant A", category: .dinner, latitude: 40.73, longitude: -74.0)
        XCTAssertEqual(StopStay.Earlier(dinner), StopStay.Earlier(category: .dinner, kind: .usual))
        let hotel = DraftPlaceCandidate(name: "Hotel B", category: .other, latitude: 40.73, longitude: -74.0,
                                        subtype: PlaceKind.hotelSubtype)
        XCTAssertEqual(StopStay.Earlier(hotel), StopStay.Earlier(category: .other, kind: .hotel))
    }
}
