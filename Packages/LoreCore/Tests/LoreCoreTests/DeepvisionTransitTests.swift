import XCTest
@testable import LoreCore

/// On the way, or somewhere? (`DeepvisionTransit`, `PhotoMotion.isDrifting`.) One photo is enough
/// for a stop, so the selfie from the back of a cab has to be told from the one at the bar: by
/// what the picture shows, how fast its own fix says the phone was going, and where it falls in
/// the night. A stop is only dropped on strong evidence; on weaker evidence it's kept and asked
/// about. Every place is made up.
final class DeepvisionTransitTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours before noon are Sunday the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }

    // MARK: Reading the evidence

    func testWhatIsNeverARide() {
        // Everything says "ride" except the one thing that rules it out.
        func evidence(photoCount: Int = 1, span: TimeInterval = 0, vehicle: Double? = 0.9, stayed: Bool = false,
                      planned: Bool = false) -> TransitEvidence {
            TransitEvidence(photoCount: photoCount, span: span, vehicle: vehicle, speed: 2, stayed: stayed, planned: planned,
                            betweenPlaces: true, venueScene: 0)
        }
        XCTAssertEqual(DeepvisionTransit.read(evidence()), .transit)
        XCTAssertEqual(DeepvisionTransit.read(evidence(stayed: true)), .venue, "the phone's own visit says it stopped")
        XCTAssertEqual(DeepvisionTransit.read(evidence(planned: true)), .venue, "a plan names a place there")
        XCTAssertEqual(DeepvisionTransit.read(evidence(photoCount: 3)), .venue, "more than a moment's photos")
        XCTAssertEqual(DeepvisionTransit.read(evidence(photoCount: 2)), .transit, "two from the same ride")
        XCTAssertEqual(DeepvisionTransit.read(evidence(photoCount: 0)), .venue, "an event with no photos")
        XCTAssertEqual(DeepvisionTransit.read(evidence(photoCount: 2, span: DeepvisionTransit.maxSpan + 1)), .venue,
                       "photos minutes apart at one spot: the phone stayed")
        XCTAssertEqual(DeepvisionTransit.read(evidence(photoCount: 2, span: DeepvisionTransit.maxSpan)), .transit)
        XCTAssertEqual(DeepvisionTransit.read(evidence(vehicle: nil)), .venue, "nobody looked at the picture: no telling")
    }

    func testAClearVehicleIsARideAndAFaintOneNeedsMore() {
        func read(vehicle: Double, between: Bool = false, speed: Double? = nil, venueScene: Double = 0) -> DeepvisionTransit.Reading {
            DeepvisionTransit.read(TransitEvidence(photoCount: 1, vehicle: vehicle, speed: speed, betweenPlaces: between,
                                                   venueScene: venueScene))
        }
        // Plainly the inside of a vehicle: a ride, whatever else.
        XCTAssertEqual(read(vehicle: DeepvisionTransit.clearVehicle, venueScene: 0.9), .transit)
        XCTAssertEqual(read(vehicle: 0.95), .transit)
        // Nothing of a vehicle: a place.
        XCTAssertEqual(read(vehicle: 0, between: true, speed: 2), .venue)
        XCTAssertEqual(read(vehicle: 0.09, between: true, speed: 2), .venue, "under \(DeepvisionTransit.faintVehicle)")

        // A seat and a dashboard behind a face. Three other things can agree: between two places,
        // the fix drifting, and nothing in the picture that looks like somewhere to be.
        let faint = 0.2
        XCTAssertEqual(read(vehicle: faint, venueScene: 0.6), .venue, "none agree: a booth, not a back seat")
        XCTAssertEqual(read(vehicle: faint), .doubtful, "one: nothing in it looks like a place")
        XCTAssertEqual(read(vehicle: faint, between: true, venueScene: 0.6), .doubtful, "one: between two places")
        XCTAssertEqual(read(vehicle: faint, speed: 1.5, venueScene: 0.6), .doubtful, "one: the fix was drifting")
        XCTAssertEqual(read(vehicle: faint, speed: 0.9, venueScene: 0.6), .venue, "under \(DeepvisionTransit.driftSpeed) m/s is standing about")
        XCTAssertEqual(read(vehicle: faint, between: true), .transit, "two")
        XCTAssertEqual(read(vehicle: faint, speed: 1.5), .transit, "two")
        XCTAssertEqual(read(vehicle: faint, between: true, speed: 1.5, venueScene: 0.6), .transit, "two")
        XCTAssertEqual(read(vehicle: faint, between: true, speed: 1.5), .transit, "all three")
        XCTAssertEqual(read(vehicle: faint, venueScene: DeepvisionScene.seenFrom), .venue, "a glass in the picture counts")

        XCTAssertLessThan(DeepvisionTransit.faintVehicle, DeepvisionTransit.clearVehicle)
        XCTAssertLessThan(DeepvisionTransit.driftSpeed, PhotoMotion.rideFixSpeed, "slower than what's plainly a ride")
    }

    // MARK: A night's stops

    private typealias Spot = (lat: Double, lon: Double)
    private let dinner: Spot = (40.7330, -74.0040)
    private let road: Spot = (40.7290, -74.0010)
    private let bar: Spot = (40.7250, -73.9980)
    private func photo(_ id: String, _ time: Date, _ spot: Spot, speed: Double? = nil) -> ImportPhoto {
        ImportPhoto(id: id, takenAt: time, latitude: spot.lat, longitude: spot.lon, accuracy: 15, speed: speed)
    }
    /// Dinner, one photo an hour later somewhere between, then a bar.
    private func night(cabSpeed: Double? = nil) -> [ImportPhoto] {
        [photo("d0", at(19, 30), dinner), photo("d1", at(20), dinner), photo("d2", at(20, 30), dinner),
         photo("cab", at(21, 15), road, speed: cabSpeed),
         photo("b0", at(22), bar), photo("b1", at(22, 30), bar), photo("b2", at(23), bar)]
    }
    private func ride(_ vehicle: Double, _ others: [SceneCategory: Double] = [:], id: String = "cab") -> PhotoScene {
        PhotoScene(photoId: id, scores: others.merging([.vehicle: vehicle]) { $1 })
    }

    func testTheEvidenceForAStopComesFromItsPhotosAndTheNight() throws {
        let stops = photoStops(night(cabSpeed: 1.4))
        XCTAssertEqual(stops.map(\.photoIds), [["d0", "d1", "d2"], ["cab"], ["b0", "b1", "b2"]], "one photo is a stop")
        let lone = stops[1]
        let seen = DeepvisionTransit.evidence(for: lone, among: stops, scenes: ["cab": ride(0.3, [.bar: 0.4])],
                                              speeds: ["cab": 1.4, "d0": 9])
        XCTAssertEqual(seen, TransitEvidence(photoCount: 1, span: 0, vehicle: 0.3, speed: 1.4, stayed: false, planned: false,
                                             betweenPlaces: true, venueScene: 0.4))
        // Not looked at: nothing to go on.
        XCTAssertNil(DeepvisionTransit.evidence(for: lone, among: stops, scenes: [:]).vehicle)
        // The first and last stops aren't between two places.
        XCTAssertFalse(DeepvisionTransit.evidence(for: stops[0], among: stops, scenes: [:]).betweenPlaces)
        XCTAssertFalse(DeepvisionTransit.evidence(for: stops[2], among: stops, scenes: [:]).betweenPlaces)
        // Dinner: three photos over an hour, whatever one of them shows.
        let table = DeepvisionTransit.evidence(for: stops[0], among: stops, scenes: ["d0": ride(0.9, id: "d0")])
        XCTAssertEqual(table.photoCount, 3)
        XCTAssertEqual(table.span, 3600)
        XCTAssertNil(table.vehicle, "every photo has to be looked at, and look like a ride")
        let all = ["d0": ride(0.9, id: "d0"), "d1": PhotoScene(photoId: "d1", scores: [.dining: 0.8]), "d2": ride(0.7, id: "d2")]
        let pooled = DeepvisionTransit.evidence(for: stops[0], among: stops, scenes: all)
        XCTAssertEqual(pooled.vehicle, 0, "one photo of the plates: not a ride")
        XCTAssertGreaterThan(pooled.venueScene, 0.5)
        // A stop a plan names, and one the phone's visit says it stayed at.
        var booked = lone
        booked.placeHint = "Restaurant A"
        XCTAssertTrue(DeepvisionTransit.evidence(for: booked, among: stops, scenes: [:]).planned)
        XCTAssertTrue(DeepvisionTransit.evidence(for: lone, among: stops, scenes: [:], stayed: true).stayed)
    }

    func testEachStopOfANightIsReadAsAPlaceOrARide() {
        let stops = photoStops(night())
        let cabId = stops[1].id
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: [:]), Dictionary(uniqueKeysWithValues: stops.map { ($0.id, .venue) }),
                       "nothing looked at: every stop is a place")
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: ["cab": ride(0.9)])[cabId], .transit)
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: ["cab": ride(0.2)])[cabId], .transit,
                       "faint, but between two places with nothing in it that looks like one")
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: ["cab": ride(0.2, [.bar: 0.6])])[cabId], .doubtful)
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: ["cab": ride(0.2, [.bar: 0.6])], speeds: ["cab": 1.5])[cabId], .transit)
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: ["cab": ride(0.9)], stayed: [cabId])[cabId], .venue)
        XCTAssertEqual(DeepvisionTransit.readings(stops, scenes: ["cab": PhotoScene(photoId: "cab", scores: [.bar: 0.8])])[cabId], .venue)
    }

    func testALonePhotoFromInsideAVehicleIsLeftOutOfTheNight() throws {
        let plan = DeepvisionNight.plan(photos: night(), timeZone: newYork)
        XCTAssertEqual(plan.stops.count, 3)
        var outcomes = plan.outcomes
        let kept = DeepvisionNight.leavingOutTransit(plan.stops, scenes: ["cab": ride(0.9)], photos: night(), outcomes: &outcomes)
        XCTAssertEqual(kept.stops.map(\.photoIds), [["d0", "d1", "d2"], ["b0", "b1", "b2"]])
        XCTAssertEqual(kept.readings, [plan.stops[0].id: .venue, plan.stops[2].id: .venue], "only the stops that are left")
        let cab = try XCTUnwrap(outcomes.first { $0.photoId == "cab" })
        XCTAssertEqual(cab.fate, .dropped)
        XCTAssertEqual(cab.reason, .inTransit)
        XCTAssertEqual(cab.reason?.label, "in transit")
        XCTAssertNil(cab.stopId)
        XCTAssertEqual(cab.note, "a lone photo that looks like the inside of a vehicle")
        XCTAssertEqual(outcomes.filter { $0.photoId != "cab" }, plan.outcomes.filter { $0.photoId != "cab" }, "nothing else moved")
        XCTAssertEqual(outcomes.count, 7, "every photo is still accounted for")

        // Nothing looked at (the scene hint off): the night is as it was.
        var untouched = plan.outcomes
        let same = DeepvisionNight.leavingOutTransit(plan.stops, scenes: [:], outcomes: &untouched)
        XCTAssertEqual(same.stops, plan.stops)
        XCTAssertEqual(untouched, plan.outcomes)
    }

    func testADoubtfulStopIsKeptAndMarked() throws {
        // A bar selfie that might be a back seat: a glass in it, and the fix says the phone was creeping.
        let taken = night(cabSpeed: 1.2)
        let plan = DeepvisionNight.plan(photos: taken, timeZone: newYork)
        var outcomes = plan.outcomes
        let scenes = ["cab": ride(0.2, [.bar: 0.6])]
        // Without the photos' speeds only "between two places" agrees.
        let kept = DeepvisionNight.leavingOutTransit(plan.stops, scenes: scenes, outcomes: &outcomes)
        XCTAssertEqual(kept.stops.count, 3, "kept")
        XCTAssertEqual(kept.readings[plan.stops[1].id], .doubtful)
        XCTAssertEqual(outcomes, plan.outcomes)
        // With them, two things agree: left out.
        let dropped = DeepvisionNight.leavingOutTransit(plan.stops, scenes: scenes, photos: taken, outcomes: &outcomes)
        XCTAssertEqual(dropped.stops.count, 2)
        XCTAssertEqual(outcomes.first { $0.photoId == "cab" }?.reason, .inTransit)
    }

    // MARK: A photo's own fix

    func testALonePhotosOwnFixCanSayItWasMoving() {
        XCTAssertFalse(PhotoMotion.isDrifting(speed: nil))
        XCTAssertFalse(PhotoMotion.isDrifting(speed: -1), "negative: the fix didn't say")
        XCTAssertFalse(PhotoMotion.isDrifting(speed: 0))
        XCTAssertFalse(PhotoMotion.isDrifting(speed: 1.9))
        XCTAssertTrue(PhotoMotion.isDrifting(speed: PhotoMotion.loneRideFixSpeed))
        XCTAssertTrue(PhotoMotion.isDrifting(speed: 2.5))
        XCTAssertFalse(PhotoMotion.isDrifting(speed: .nan))
        XCTAssertFalse(PhotoMotion.isDrifting(speed: .infinity))
        XCTAssertLessThan(PhotoMotion.loneRideFixSpeed, PhotoMotion.rideFixSpeed, "stricter, so only for a photo on its own")
        XCTAssertFalse(PhotoMotion.isRiding(speed: 2.5), "not fast enough to be a ride outright")
    }

    func testALoneDriftingPhotoIsNotAStop() throws {
        // On its own, its fix saying 9 km/h: a cab in traffic.
        let drifting = photoStopsAndOutcomes([photo("p", at(21, 15), road, speed: 2.5)])
        XCTAssertEqual(drifting.stops, [])
        let outcome = try XCTUnwrap(drifting.outcomes.first)
        XCTAssertEqual(outcome.fate, .dropped)
        XCTAssertEqual(outcome.reason, .moving)
        XCTAssertEqual(outcome.note, "its own fix says 9 km/h, and nothing else was taken there")

        // Standing, strolling, or a fix that doesn't say: one photo is a stop.
        for speed in [nil, -1, 0, 1.5] as [Double?] {
            XCTAssertEqual(photoStops([photo("p", at(21, 15), road, speed: speed)]).count, 1, "\(String(describing: speed))")
        }
        // Among others at the same spot, a fix can drift that much: it stays with its stop.
        let together = [photo("a", at(21), road), photo("p", at(21, 15), road, speed: 2.5), photo("c", at(21, 30), road)]
        XCTAssertEqual(photoStops(together).map(\.photoIds), [["a", "p", "c"]])
        // In a whole night it's gone and the other stops are untouched.
        let stops = photoStops(night(cabSpeed: 2.5))
        XCTAssertEqual(stops.map(\.photoIds), [["d0", "d1", "d2"], ["b0", "b1", "b2"]])
    }

    // MARK: The morning draft

    func testADraftStopIsReadTheSameWay() {
        func stop(_ source: DraftStop.Source = .photos, at spot: Spot, _ from: Date, _ to: Date? = nil, photos: [String] = ["p"],
                  clips: [String] = [], event: String? = nil) -> DraftStop {
            DraftStop(source: source, arrival: from, departure: to ?? from, latitude: spot.lat, longitude: spot.lon,
                      photoIds: photos, eventName: event, clipIds: clips)
        }
        let before = stop(.visit, at: dinner, at(19, 30), at(20, 30), photos: [])
        let lone = stop(at: road, at(21, 15))
        let after = stop(.visit, at: bar, at(22), at(23), photos: [])
        let nightStops = [before, lone, after]
        let clear = StopScene(scores: [.vehicle: 0.9]), faint = StopScene(scores: [.vehicle: 0.2])
        let booth = StopScene(scores: [.vehicle: 0.2, .bar: 0.6])

        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: nightStops, scene: clear), .transit)
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: nightStops, scene: nil), .venue, "not looked at")
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: nightStops, scene: faint), .transit,
                       "between two places, nothing in it like one")
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: [lone], scene: faint), .doubtful, "nowhere to be between")
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: [lone], scene: booth), .venue)
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: [lone], scene: booth, speed: 1.2), .doubtful)
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: nightStops, scene: booth, speed: 1.2), .transit)
        // Stops within a merge's reach aren't "somewhere else".
        let nextDoor = stop(.visit, at: (road.lat + 50.0 / 111_320, road.lon), at(19), at(20), photos: [])
        XCTAssertEqual(NightDraftRules.transitReading(for: lone, among: [nextDoor, lone, after], scene: booth), .venue)

        // A clip counts as one of the stop's media.
        let withClips = stop(at: road, at(21, 15), photos: ["p"], clips: ["v1", "v2"])
        XCTAssertEqual(NightDraftRules.transitReading(for: withClips, among: nightStops, scene: clear), .venue, "three taken there")
        // A visit is the phone's own word that it stopped; a plan is a plan.
        XCTAssertEqual(NightDraftRules.transitReading(for: stop(.visit, at: road, at(21, 15)), among: nightStops, scene: clear), .venue)
        XCTAssertEqual(NightDraftRules.transitReading(for: stop(.calendar, at: road, at(21, 15)), among: nightStops, scene: clear), .venue)
        XCTAssertEqual(NightDraftRules.transitReading(for: stop(at: road, at(21, 15), event: "Restaurant A"), among: nightStops,
                                                      scene: clear), .venue)
        // Minutes of photos at one spot: stayed.
        XCTAssertEqual(NightDraftRules.transitReading(for: stop(at: road, at(21, 15), at(21, 25), photos: ["p", "q"]),
                                                      among: nightStops, scene: clear), .venue)
    }

    // MARK: The verdict

    private func place(_ name: String, north: Double) -> ImportPlace {
        ImportPlace(name: name, category: .drinks, latitude: road.lat + north / 111_320, longitude: road.lon)
    }
    private func rank(_ signals: DeepvisionSignals, among places: [ImportPlace]? = nil) -> DeepvisionRanking<ImportPlace> {
        Deepvision.rank(places ?? [place("Corner Bar", north: 0)], at: StopFix(latitude: road.lat, longitude: road.lon, accuracy: 10),
                        hour: 22, signals: signals, radius: 120, allowsOther: false)
    }

    func testADoubtfulStopIsAskedAboutWhateverElseAgrees() throws {
        // One clear place on a sharp fix: confident on the location alone.
        let sure = try XCTUnwrap(rank(.none).verdict)
        XCTAssertEqual(sure.decision, .confident)
        XCTAssertFalse(sure.transitDoubt)
        XCTAssertFalse(sure.isDisputed)

        let doubted = try XCTUnwrap(rank(DeepvisionSignals(transit: .doubtful)).verdict)
        XCTAssertEqual(doubted.decision, .ask)
        XCTAssertTrue(doubted.transitDoubt)
        XCTAssertLessThanOrEqual(doubted.confidence, Deepvision.transitCap)
        XCTAssertTrue(doubted.isDisputed)
        XCTAssertTrue(doubted.isUnsure)
        XCTAssertFalse(doubted.upgrades)
        XCTAssertEqual(doubted.conflicts, [], "nothing names another place: it's the ride that's in doubt")
        XCTAssertEqual(doubted.fired, sure.fired, "the hints are what they were")
        XCTAssertEqual(rank(DeepvisionSignals(transit: .doubtful)).guesses.map(\.score), rank(.none).guesses.map(\.score),
                       "the scores don't move: only how sure it's shown")

        // A sign and friends both name it: that would show without asking. Not in doubt.
        let crowd = DeepvisionCrowd(friends: [ColocatedFriend(userId: "u1", username: "sam")],
                                    consensus: VenueConsensus(name: "Corner Bar", people: 2, confident: true, weight: 4))
        let backed = DeepvisionSignals(photoText: [["CORNER BAR"]], crowd: crowd)
        XCTAssertTrue(try XCTUnwrap(rank(backed).verdict).upgrades)
        var doubtful = backed
        doubtful.transit = .doubtful
        let asked = try XCTUnwrap(rank(doubtful).verdict)
        XCTAssertEqual(asked.agreeing, 2)
        XCTAssertEqual(asked.decision, .ask)
        XCTAssertFalse(asked.upgrades)
        XCTAssertLessThanOrEqual(asked.confidence, Deepvision.transitCap)

        // A reading of "venue" changes nothing.
        XCTAssertEqual(rank(DeepvisionSignals(transit: .venue)).verdict, sure)
        XCTAssertLessThan(Deepvision.transitCap, Deepvision.likelyFrom)
    }

    func testAPlanThePhoneKeptStillLocks() throws {
        let start = at(21)
        let event = ImportEvent(id: "e", title: "Drinks at Corner Bar", startsAt: start, endsAt: at(23), location: "")
        let plans = CalendarVenueMatch.plans([event], arrival: at(21, 15), departure: at(21, 15), latitude: road.lat,
                                             longitude: road.lon, calendar: cal)
        XCTAssertFalse(plans.isEmpty)
        let verdict = try XCTUnwrap(rank(DeepvisionSignals(plans: plans, witnessed: true, transit: .doubtful)).verdict)
        XCTAssertEqual(verdict.decision, .locked, "someone booked the place")
        XCTAssertFalse(verdict.transitDoubt)
        XCTAssertGreaterThanOrEqual(verdict.confidence, Deepvision.lockedConfidence)
        XCTAssertTrue(verdict.upgrades)
    }

    func testBothPhotoFlowsShowADoubtfulStopAsUnsure() throws {
        // The morning draft: a place right there would be a strong match.
        let stop = DraftStop(source: .photos, arrival: at(21, 15), departure: at(21, 15), latitude: road.lat, longitude: road.lon,
                             photoIds: ["p"], accuracy: 10)
        let candidates = [DraftPlaceCandidate(name: "Corner Bar", category: .drinks, latitude: road.lat, longitude: road.lon),
                          DraftPlaceCandidate(name: "Second Bar", category: .drinks, latitude: road.lat + 60.0 / 111_320,
                                              longitude: road.lon)]
        let plain = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: candidates, calendar: cal))
        XCTAssertTrue(plain.isStrong)
        let doubted = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: candidates, calendar: cal,
                                                              clues: DeepvisionSignals(transit: .doubtful)))
        XCTAssertEqual(doubted.place, plain.place, "the guess is the same")
        XCTAssertFalse(doubted.isStrong, "never shown as sure")
        XCTAssertTrue(doubted.isUnsure)
        XCTAssertEqual(doubted.verdict?.transitDoubt, true)
        XCTAssertEqual(doubted.unsureOptions.map(\.place.name), ["Corner Bar", "Second Bar"], "with the choices to tap")

        // "Add past nights".
        let suggested = try XCTUnwrap(photoStops([photo("p", at(21, 15), road)]).first)
        let places = candidates.map { ImportPlace(name: $0.name, category: $0.category, latitude: $0.latitude, longitude: $0.longitude) }
        let matched = try XCTUnwrap(matchStop(suggested, candidates: places,
                                              clues: Deepvision.signals(for: suggested, transit: .doubtful)))
        XCTAssertEqual(matched.place.name, "Corner Bar")
        XCTAssertEqual(matched.verdict?.decision, .ask)
        XCTAssertEqual(matched.verdict?.transitDoubt, true)
        XCTAssertEqual(matchStop(suggested, candidates: places, clues: Deepvision.signals(for: suggested))?.verdict?.transitDoubt, false)
    }

    func testAReportSaysWhenAStopMayHaveBeenARide() throws {
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: [photo("p", at(21, 15), road)], timeZone: newYork).first)
        let venues = [DeepvisionVenue(place("Corner Bar", north: 0))]
        let doubted = DeepvisionNight.resolve(stop, candidates: venues, transit: .doubtful)
        XCTAssertEqual(doubted.venue?.name, "Corner Bar", "still guessed")
        XCTAssertEqual(doubted.signals.transit, .doubtful)
        XCTAssertTrue(doubted.verdict.transitDoubt)
        let report = DeepvisionReport([doubted], photoCount: 1)
        XCTAssertEqual(report.stops[0].transitDoubt, true)
        XCTAssertEqual(report.stops[0].decision, "ask")
        XCTAssertTrue(report.stops[0].unsure)
        XCTAssertLessThanOrEqual(report.stops[0].confidence, Deepvision.transitCap)
        XCTAssertNil(report.stops[0].dwellMinutes, "one photo: a moment")
        XCTAssertEqual(report.stops[0].dwellFrom, "moment")
        XCTAssertTrue(report.text().contains("   May have been taken on a ride: kept, and asked about."), report.text())

        let plain = DeepvisionReport([DeepvisionNight.resolve(stop, candidates: venues)], photoCount: 1)
        XCTAssertNil(plain.stops[0].transitDoubt, "left out of the JSON when there's no doubt")
        XCTAssertFalse(plain.text().contains("on a ride"))
    }
}
