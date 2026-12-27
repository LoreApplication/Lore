import XCTest
@testable import LoreCore

/// The app's two callers into Deepvision: "Add past nights" (`Deepvision.signals(for:)` into
/// `matchStop`) and the morning draft (`NightDraftRules.signals` into `pickVenue`). These are the
/// calls NightImportModel and AutoDraftModel make, with made-up values in place of the phone's.
final class DeepvisionWiringTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 12, 2026. Hours past midnight are the 13th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 13 : 12, hour: hour, minute: minute))!
    }

    /// Two bars 33 m apart. The phone was at the first.
    private let nearest = ImportPlace(name: "Corner Tap", category: .drinks, latitude: 40.7288, longitude: -74.0018)
    private let nextDoor = ImportPlace(name: "Dante", category: .drinks, latitude: 40.7291, longitude: -74.0018)

    private func candidate(_ p: ImportPlace) -> DraftPlaceCandidate {
        DraftPlaceCandidate(name: p.name, category: p.category, latitude: p.latitude, longitude: p.longitude)
    }

    // MARK: Flags

    /// Both send or read something new, so each was a decision: Ben turned them on on Dec 19.
    func testTheCrowdAndMotionHintsAreTurnedOn() {
        XCTAssertTrue(LaunchFlags.deepvisionCrowd)
        XCTAssertTrue(LaunchFlags.deepvisionMotion)
    }

    // MARK: The morning draft

    private func draftStop(photoIds: [String] = ["p"]) throws -> DraftStop {
        let visit = DraftVisit(arrival: at(22), departure: at(0, 30), latitude: nearest.latitude, longitude: nearest.longitude)
        let photos = photoIds.map { DraftPhoto(id: $0, takenAt: at(23), latitude: nil, longitude: nil) }
        let stops = NightDraftRules.candidateStops(visits: [visit], photos: photos, nightDate: "2026-12-12",
                                                   now: at(10), calendar: cal)
        return try XCTUnwrap(stops.first)
    }

    private func pick(_ stop: DraftStop, _ clues: DeepvisionSignals) -> DraftVenueMatch? {
        NightDraftRules.pickVenue(for: stop, candidates: [nearest, nextDoor].map(candidate), calendar: cal, clues: clues)
    }

    func testWithNoHintsTheDraftPicksTheNearestPlace() throws {
        let stop = try draftStop()
        let clues = NightDraftRules.signals(for: stop, calendar: cal)
        XCTAssertEqual(clues.plans, [])
        XCTAssertNil(clues.visit)
        XCTAssertNil(clues.crowd)
        XCTAssertEqual(pick(stop, clues)?.place.name, "Corner Tap")
    }

    /// The event has no location, only a title: it could never be a stop of its own, but it's a
    /// plan, and the phone was next door at the time.
    func testABookingNamedOnlyInItsTitleNamesTheDraftStop() throws {
        let stop = try draftStop()
        let booking = ImportEvent(id: "e", title: "Resy: Dante", startsAt: at(22), endsAt: at(23, 30), isAllDay: false,
                                  location: "")
        XCTAssertEqual(NightDraftRules.nightEvents([booking], nightDate: "2026-12-12", calendar: cal), [],
                       "no place in its location: not a stop by itself")
        let clues = NightDraftRules.signals(for: stop, events: [booking], calendar: cal)
        XCTAssertEqual(clues.plans.first?.names.first, "Dante")
        let match = try XCTUnwrap(pick(stop, clues))
        XCTAssertEqual(match.place.name, "Dante")
        XCTAssertEqual(match.verdict?.fired.contains(.calendar), true)
        XCTAssertEqual(match.verdict?.decision, .locked, "a plan, and the phone was there")
        XCTAssertTrue(match.isStrong)
    }

    func testAPlanAtAnotherTimeSaysNothingAboutTheStop() throws {
        let stop = try draftStop()
        let lunch = ImportEvent(id: "e", title: "Resy: Dante", startsAt: at(18), endsAt: at(19), isAllDay: false, location: "")
        let clues = NightDraftRules.signals(for: stop, events: [lunch], calendar: cal)
        XCTAssertEqual(clues.plans, [])
        XCTAssertEqual(pick(stop, clues)?.place.name, "Corner Tap")
    }

    func testFriendsWhoLoggedThePlaceNextDoorNameTheDraftStop() throws {
        let stop = try draftStop()
        let friend = ColocatedFriend(userId: "u1", username: "mia", displayName: "Mia", atVenue: true)
        let crowd = DeepvisionCrowd(friends: [friend],
                                    consensus: VenueConsensus(name: "Dante", people: 2, confident: true, weight: 4))
        let clues = NightDraftRules.signals(for: stop, crowd: crowd, calendar: cal)
        let match = try XCTUnwrap(pick(stop, clues))
        XCTAssertEqual(match.place.name, "Dante")
        XCTAssertEqual(match.verdict?.fired.contains(.colocation), true)
        XCTAssertEqual(match.friendTags.map(\.friend.username), ["mia"])
    }

    func testMotionReadsADraftVisitAsAStop() throws {
        let stop = try draftStop()
        let still = [MotionSample(startsAt: at(21, 55), kind: .stationary), MotionSample(startsAt: at(0, 31), kind: .walking)]
        let clues = NightDraftRules.signals(for: stop, motion: still, calendar: cal)
        XCTAssertEqual(clues.visit?.verdict, .stopped)
        XCTAssertEqual(pick(stop, clues)?.verdict?.fired.contains(.motion), true)
        // Without motion there's no reading at all, rather than a guess at one.
        XCTAssertNil(NightDraftRules.signals(for: stop, motion: [], calendar: cal).visit)
    }

    /// What AutoDraftModel does before it looks for stops: a visit the phone rode through goes,
    /// and with nothing to go by the log is untouched.
    func testAVisitThePhoneRodeThroughIsNotDrafted() {
        let ride = DraftVisit(arrival: at(21), departure: at(21, 20), latitude: nearest.latitude, longitude: nearest.longitude)
        let stay = DraftVisit(arrival: at(22), departure: at(0, 30), latitude: nextDoor.latitude, longitude: nextDoor.longitude)
        let motion = [MotionSample(startsAt: at(20, 58), kind: .automotive), MotionSample(startsAt: at(21, 21), kind: .walking),
                      MotionSample(startsAt: at(21, 58), kind: .stationary), MotionSample(startsAt: at(0, 31), kind: .walking)]
        XCTAssertEqual(VisitMotionFilter.leavingOutPassing([ride, stay], samples: motion), [stay])
        XCTAssertEqual(VisitMotionFilter.leavingOutPassing([ride, stay], samples: []), [ride, stay])
    }

    /// The same night end to end, as the draft builds it: with motion one stop, without it two.
    func testARideThroughMakesNoDraftStop() {
        let far = (latitude: 40.7350, longitude: -74.0000)
        let ride = DraftVisit(arrival: at(21), departure: at(21, 20), latitude: far.latitude, longitude: far.longitude)
        let stay = DraftVisit(arrival: at(22), departure: at(0, 30), latitude: nextDoor.latitude, longitude: nextDoor.longitude)
        let motion = [MotionSample(startsAt: at(20, 58), kind: .automotive), MotionSample(startsAt: at(21, 21), kind: .walking),
                      MotionSample(startsAt: at(21, 58), kind: .stationary), MotionSample(startsAt: at(0, 31), kind: .walking)]
        func stops(_ samples: [MotionSample]) -> [DraftStop] {
            NightDraftRules.candidateStops(visits: VisitMotionFilter.leavingOutPassing([ride, stay], samples: samples),
                                           photos: [], nightDate: "2026-12-12", now: at(10), calendar: cal)
        }
        XCTAssertEqual(stops([]).count, 2)
        let kept = stops(motion)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(kept.first?.arrival, at(22))
        let match = kept.first.flatMap { pick($0, NightDraftRules.signals(for: $0, motion: motion, calendar: cal)) }
        XCTAssertEqual(match?.place.name, "Dante")
        let assessed = NightDraftRules.assess(kept, matches: [match])
        XCTAssertTrue(assessed.offers)
        XCTAssertEqual(assessed.stops.map(\.isSure), [false], "Dante or the bar next door: the person picks")
        XCTAssertEqual(match?.isTied, true)
    }

    func testTheDraftAsksAboutEachStopUnderItsPlaceInTheList() throws {
        let stop = try draftStop()
        let query = NightDraftRules.crowdQuery(for: [stop, stop], calendar: cal)
        XCTAssertEqual(query.stops.map(\.key), ["0", "1"])
        XCTAssertEqual(query.stops[0].nightDate, "2026-12-12")
        XCTAssertEqual(query.stops[0].fromMinutes, 22 * 60)
        XCTAssertEqual(query.stops[0].toMinutes, 30)
        XCTAssertEqual(query.stops[0].latitude, 40.7288)
        XCTAssertTrue(NightDraftRules.crowdQuery(for: [], calendar: cal).stops.isEmpty)
    }

    // MARK: Add past nights

    private func pastStop() throws -> SuggestedStop {
        let photos = (0..<3).map { ImportPhoto(id: "p\($0)", takenAt: at(21, $0 * 15), latitude: nearest.latitude,
                                               longitude: nearest.longitude, accuracy: 10) }
        let nights = suggestNights(photos: photos, events: [], excludedDates: [], now: at(10).addingTimeInterval(7 * 86_400),
                                   timeZone: newYork)
        return try XCTUnwrap(nights.first?.stops.first)
    }

    func testWithNoHintsAPastNightPicksTheNearestPlace() throws {
        let stop = try pastStop()
        let clues = Deepvision.signals(for: stop)
        XCTAssertEqual(clues.plans, [])
        XCTAssertEqual(matchStop(stop, candidates: [nearest, nextDoor], clues: clues)?.place.name, "Corner Tap")
    }

    func testABookingNamedOnlyInItsTitleNamesAPastStop() throws {
        let stop = try pastStop()
        let booking = ImportEvent(id: "e", title: "Dinner at Dante", startsAt: at(21), endsAt: at(23), isAllDay: false,
                                  location: "", notes: "Reservation for 2")
        let clues = Deepvision.signals(for: stop, events: [booking])
        XCTAssertEqual(clues.plans.first?.names.first, "Dante")
        let match = try XCTUnwrap(matchStop(stop, candidates: [nearest, nextDoor], clues: clues))
        XCTAssertEqual(match.place.name, "Dante")
        XCTAssertEqual(match.verdict?.decision, .locked)
        XCTAssertEqual(match.alternatives, [nearest])
    }

    func testTheCrowdAndASignTogetherNameAPastStop() throws {
        let stop = try pastStop()
        let crowd = DeepvisionCrowd(venues: [CrowdVenue(name: "Dante", category: "Drinks", latitude: 40.729, longitude: -74.002,
                                                        strength: 3, friends: 2)])
        let clues = Deepvision.signals(for: stop, photoText: [["DANTE", "est. 1915"]], crowd: crowd)
        let match = try XCTUnwrap(matchStop(stop, candidates: [nearest, nextDoor], clues: clues))
        XCTAssertEqual(match.place.name, "Dante")
        XCTAssertEqual(match.verdict?.fired.contains(.ocr), true)
        XCTAssertEqual(match.verdict?.fired.contains(.crowd), true)
    }

    func testAPastNightAsksOnlyAboutStopsWithASpot() throws {
        let stop = try pastStop()
        var named = stop
        named.latitude = nil
        named.longitude = nil
        let query = Deepvision.crowdQuery(for: [stop, named])
        XCTAssertEqual(query.stops.map(\.key), [stop.id])
        XCTAssertEqual(query.stops[0].nightDate, "2026-12-12")
        XCTAssertEqual(query.stops[0].fromMinutes, 21 * 60)
        // A stop with only a name still gets its other hints.
        let clues = Deepvision.signals(for: named, photoText: [["DANTE"]])
        XCTAssertEqual(clues.photoText, [["DANTE"]])
        XCTAssertEqual(clues.plans, [])
    }

    // MARK: Core Motion's flags

    func testCoreMotionsFlagsBecomeOneKind() {
        func kind(stationary: Bool = false, walking: Bool = false, running: Bool = false, cycling: Bool = false,
                  automotive: Bool = false) -> MotionSample.Kind {
            MotionSample(startsAt: at(22), stationary: stationary, walking: walking, running: running, cycling: cycling,
                         automotive: automotive, confidence: 2).kind
        }
        XCTAssertEqual(kind(stationary: true), .stationary)
        XCTAssertEqual(kind(walking: true), .walking)
        XCTAssertEqual(kind(running: true), .running)
        XCTAssertEqual(kind(cycling: true), .cycling)
        XCTAssertEqual(kind(automotive: true), .automotive)
        XCTAssertEqual(kind(), .unknown)
        XCTAssertEqual(kind(stationary: true, automotive: true), .automotive, "a car at a red light is still a ride")
        XCTAssertEqual(kind(stationary: true, walking: true), .walking)
    }

    func testCoreMotionsConfidenceIsKept() {
        func confidence(_ raw: Int) -> MotionSample.Confidence {
            MotionSample(startsAt: at(22), stationary: true, walking: false, running: false, cycling: false,
                         automotive: false, confidence: raw).confidence
        }
        XCTAssertEqual(confidence(0), .low)
        XCTAssertEqual(confidence(1), .medium)
        XCTAssertEqual(confidence(2), .high)
        XCTAssertEqual(confidence(9), .low, "a value Core Motion never sends is no better than a guess")
    }
}
