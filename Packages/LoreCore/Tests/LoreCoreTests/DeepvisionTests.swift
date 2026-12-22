import XCTest
@testable import LoreCore

/// Deepvision's scorer (Deepvision.swift): every hint about a stop weighed in one place. These
/// are the cross-signal rules, on a made-up dense block: five bars within 40 m of where the phone
/// says it was, indoors, give or take 35 m. The location alone can't tell them apart.
final class DeepvisionTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    // MARK: The block

    private let here = (lat: 40.7290, lon: -74.0010)
    private func spot(north: Double, east: Double) -> (lat: Double, lon: Double) {
        (here.lat + north / 111_320, here.lon + east / (111_320 * cos(here.lat * .pi / 180)))
    }
    private func bar(_ name: String, north: Double, east: Double, _ category: LoreCore.Category = .drinks) -> ImportPlace {
        let s = spot(north: north, east: east)
        return ImportPlace(name: name, category: category, latitude: s.lat, longitude: s.lon)
    }
    private var cornerTap: ImportPlace { bar("Corner Tap", north: 0, east: 6) }
    private var goto: ImportPlace { bar("Bar Goto", north: -20, east: 0) }
    private var attaboy: ImportPlace { bar("Attaboy", north: 0, east: -28) }
    private var dante: ImportPlace { bar("Dante", north: 33, east: 0) }
    private var tenBells: ImportPlace { bar("The Ten Bells", north: -27, east: 27) }
    private var bars: [ImportPlace] { [cornerTap, goto, attaboy, dante, tenBells] }

    private func rank(_ signals: DeepvisionSignals = .none, among candidates: [ImportPlace]? = nil,
                      from fix: (north: Double, east: Double) = (0, 0), accuracy: Double = 35,
                      history: PlaceHistory = .empty) -> DeepvisionRanking<ImportPlace> {
        let s = spot(north: fix.north, east: fix.east)
        return Deepvision.rank(candidates ?? bars, at: StopFix(latitude: s.lat, longitude: s.lon, accuracy: accuracy),
                               hour: 22, history: history, signals: signals, radius: 120, allowsOther: false)
    }

    // MARK: The hints

    private func sign(_ name: String) -> [[String]] { [[name.uppercased(), "COCKTAILS"]] }

    private func plans(_ title: String, location: String = "", from: Int = 21) -> [PlannedVenue] {
        let event = ImportEvent(id: title, title: title, startsAt: at(5, from), endsAt: at(5, from + 2), location: location)
        return CalendarVenueMatch.plans([event], arrival: at(5, 21, 20), departure: at(5, 22, 40), latitude: here.lat,
                                        longitude: here.lon, calendar: cal)
    }

    private func friends(at name: String, people: Int = 1, confident: Bool = false, weight: Int = 2) -> DeepvisionCrowd {
        DeepvisionCrowd(friends: [ColocatedFriend(userId: "u1", username: "mia")],
                        consensus: VenueConsensus(name: name, people: people, confident: confident, weight: weight))
    }

    /// A crowd place, with its pin rounded to 3 decimals as the server sends it.
    private func crowd(_ place: ImportPlace, strength: Int = 2, friends: Int = 0) -> DeepvisionCrowd {
        DeepvisionCrowd(venues: [CrowdVenue(name: place.name, category: place.category.rawValue,
                                            latitude: (place.latitude * 1000).rounded() / 1000,
                                            longitude: (place.longitude * 1000).rounded() / 1000,
                                            strength: strength, friends: friends)])
    }

    // MARK: Nothing but the location

    func testWithNoHintsItIsTheOldGuessAndNotSure() throws {
        let ranking = rank()
        let old = PlaceGuess.rank(bars, at: StopFix(latitude: here.lat, longitude: here.lon, accuracy: 35), hour: 22,
                                  radius: 120, allowsOther: false)
        XCTAssertEqual(ranking.guesses.map(\.place), old.map(\.place))
        XCTAssertEqual(ranking.guesses.map(\.score), old.map(\.score))
        XCTAssertEqual(ranking.guesses.first?.place, cornerTap, "the nearest")
        let verdict = try XCTUnwrap(ranking.verdict)
        XCTAssertEqual(verdict.fired, [.gps, .hour])
        XCTAssertEqual(verdict.decision, .ask, "five bars in reach: the location alone doesn't say")
        XCTAssertLessThan(verdict.confidence, 0.35)
        XCTAssertEqual(verdict.agreeing, 0)
        XCTAssertFalse(verdict.upgrades)
        XCTAssertEqual(ranking.guesses.reduce(0) { $0 + $1.probability }, 1, accuracy: 0.05, "shares of belief, less 'none of these'")
        XCTAssertLessThan(ranking.guesses.reduce(0) { $0 + $1.probability }, 1)
    }

    func testOneClearPlaceNearbyIsConfidentOnTheLocationAlone() throws {
        let verdict = try XCTUnwrap(rank(among: [cornerTap], accuracy: 10).verdict)
        XCTAssertEqual(verdict.decision, .confident)
        XCTAssertNil(rank(among: []).verdict, "nothing nearby: no verdict")
    }

    func testEachHintSaysWhatItAdded() throws {
        let level = rank(DeepvisionSignals(level: .above), among: [bar("Skyline Rooftop", north: 5, east: 0), cornerTap])
        XCTAssertEqual(level.guesses.first?.place.name, "Skyline Rooftop")
        XCTAssertEqual(level.verdict?.fired.contains(.altitude), true)

        let ranking = rank(DeepvisionSignals(photoText: sign("Dante"), plans: plans("Drinks at Dante"), witnessed: true,
                                             crowd: DeepvisionCrowd(venues: crowd(dante, strength: 3, friends: 2).venues,
                                                                    friends: [], consensus: VenueConsensus(name: "Dante"))))
        let top = try XCTUnwrap(ranking.guesses.first)
        XCTAssertEqual(top.place, dante)
        XCTAssertEqual(top.parts[.ocr], PlaceGuess.photoTextBoost)
        XCTAssertEqual(top.parts[.calendar], CalendarVenueMatch.plannedBoost)
        XCTAssertEqual(top.parts[.crowd], Deepvision.crowdBoost[2] + Deepvision.friendsBeenBoost[1])
        XCTAssertEqual(top.parts[.colocation], Deepvision.colocationBoost)
        XCTAssertEqual(top.score, top.parts.values.reduce(0, +), accuracy: 0.000_001, "the score is the sum of its parts")
        XCTAssertEqual(ranking.verdict?.fired, [.gps, .hour, .ocr, .calendar, .crowd, .colocation])
        XCTAssertNil(ranking.guesses.last?.parts[.ocr], "a hint that said nothing about a place isn't listed")
    }

    // MARK: Agreement multiplies confidence

    func testASignPicksTheBarAndAgreementMultipliesConfidence() throws {
        let gps = try XCTUnwrap(rank().verdict)
        let signed = rank(DeepvisionSignals(photoText: sign("Dante")))
        XCTAssertEqual(signed.guesses.first?.place, dante, "33 m away, but its name is in the photos")
        let one = try XCTUnwrap(signed.verdict)
        XCTAssertGreaterThan(one.confidence, 2 * gps.confidence)
        XCTAssertEqual(one.agreeing, 1)

        let two = try XCTUnwrap(rank(DeepvisionSignals(photoText: sign("Dante"), crowd: friends(at: "Dante"))).verdict)
        let friendsOnly = try XCTUnwrap(rank(DeepvisionSignals(crowd: friends(at: "Dante"))).verdict)
        XCTAssertEqual(two.agreeing, 2)
        XCTAssertGreaterThan(two.confidence, one.confidence)
        XCTAssertGreaterThan(two.confidence, friendsOnly.confidence)
        XCTAssertEqual(two.decision, .confident)
        XCTAssertTrue(two.upgrades, "two hints naming the place: sure on more than the location")
        XCTAssertFalse(one.upgrades)
        // More than either hint's own odds: the doubt left by the first is halved by the second.
        XCTAssertLessThan(1 - two.confidence, (1 - one.confidence) * (1 - friendsOnly.confidence) + 0.05)

        let three = try XCTUnwrap(rank(DeepvisionSignals(photoText: sign("Dante"), plans: plans("Drinks at Dante"),
                                                         crowd: friends(at: "Dante"))).verdict)
        XCTAssertEqual(three.agreeing, 3)
        XCTAssertGreaterThan(three.confidence, two.confidence)
        XCTAssertGreaterThan(three.confidence, 0.97)
    }

    // MARK: A plan and the phone lock the stop

    func testACalendarPlanAndPhotosAtThatTimeLockTheStop() throws {
        let planned = plans("Drinks at Dante")
        XCTAssertEqual(planned.first?.names, ["Dante"])
        let locked = try XCTUnwrap(rank(DeepvisionSignals(plans: planned, witnessed: true)).verdict)
        XCTAssertEqual(locked.decision, .locked)
        XCTAssertGreaterThanOrEqual(locked.confidence, Deepvision.lockedConfidence)
        XCTAssertEqual(locked.fired.contains(.calendar), true)

        let planOnly = try XCTUnwrap(rank(DeepvisionSignals(plans: planned, witnessed: false)).verdict)
        XCTAssertNotEqual(planOnly.decision, .locked, "a plan is not proof")
        XCTAssertLessThan(planOnly.confidence, locked.confidence)

        XCTAssertEqual(plans("Drinks at Dante", from: 15), [], "an afternoon event isn't the evening's plan")
        XCTAssertEqual(rank(DeepvisionSignals(plans: plans("Drinks at Nowhere Bar"), witnessed: true)).verdict?.decision, .ask,
                       "a plan for a place that isn't on the block changes nothing")
    }

    func testTheImportFlowLocksAStopItsCalendarEventNames() throws {
        func stop(photos: Int, hint: String?) -> SuggestedStop {
            SuggestedStop(id: "s", arrivedAt: at(5, 21, 20), photoCount: photos, photoIds: (0..<photos).map { "p\($0)" },
                          placeHint: hint, latitude: here.lat, longitude: here.lon, timeZone: newYork, accuracy: 35)
        }
        // The event's location names the place (the old path), and there are photos there.
        let named = try XCTUnwrap(matchStop(stop(photos: 3, hint: "Dante"), candidates: bars))
        XCTAssertEqual(named.place, dante)
        XCTAssertEqual(named.verdict?.decision, .locked)
        XCTAssertEqual(named.verdict?.fired, [.gps, .hour, .calendar])
        // The same event with no photos: a plan, likely, never locked.
        let planOnly = try XCTUnwrap(matchStop(stop(photos: 0, hint: "Dante"), candidates: bars))
        XCTAssertEqual(planOnly.verdict, DeepvisionVerdict.planned(witnessed: false))
        XCTAssertEqual(planOnly.verdict?.decision, .likely)
        // The plan is only in the event's title: Deepvision's own reading of the calendar.
        let titled = try XCTUnwrap(matchStop(stop(photos: 3, hint: nil), candidates: bars,
                                             clues: StopClues(plans: plans("Resy: Dante"))))
        XCTAssertEqual(titled.place, dante)
        XCTAssertEqual(titled.verdict?.decision, .locked)
        XCTAssertEqual(titled.alternatives.count, NightImportConfig.standard.maxAlternatives)
        // No hints at all: the nearest, as before, and not sure.
        let plain = try XCTUnwrap(matchStop(stop(photos: 3, hint: nil), candidates: bars))
        XCTAssertEqual(plain.place, cornerTap)
        XCTAssertEqual(plain.verdict?.decision, .ask)
    }

    // MARK: A sign and the crowd's list resolve the exact venue

    func testASignPlusTheCrowdListFindsAPlaceAppleMapsDidNotReturn() throws {
        let fromMaps = [cornerTap, goto, attaboy, tenBells]
        XCTAssertEqual(rank(DeepvisionSignals(photoText: sign("Dante")), among: fromMaps).guesses.first?.place, cornerTap,
                       "a sign can't name a place nobody offered")
        let ranking = rank(DeepvisionSignals(photoText: sign("Dante"), crowd: crowd(dante, strength: 2)), among: fromMaps)
        let top = try XCTUnwrap(ranking.guesses.first)
        XCTAssertEqual(top.place.name, "Dante", "the crowd logged it on this block, and the photos say its name")
        XCTAssertEqual(top.place.category, .drinks)
        XCTAssertNotNil(top.parts[.ocr])
        XCTAssertNotNil(top.parts[.crowd])
        let verdict = try XCTUnwrap(ranking.verdict)
        XCTAssertEqual(verdict.agreeing, 2)
        XCTAssertEqual(verdict.decision, .confident)
        // The crowd's list alone only nudges: without the sign the nearest bar still leads.
        XCTAssertEqual(rank(DeepvisionSignals(crowd: crowd(dante, strength: 1)), among: fromMaps).guesses.first?.place, cornerTap)
        // A candidate Apple Maps did return isn't doubled by the crowd's copy of it.
        XCTAssertEqual(rank(DeepvisionSignals(crowd: crowd(dante))).guesses.filter { $0.place.name == "Dante" }.count, 1)
    }

    // MARK: Friends share the surest signal

    func testTheGroupBenefitsFromItsSurestMember() throws {
        let weak = try XCTUnwrap(rank(DeepvisionSignals(crowd: friends(at: "Dante", weight: 2))).verdict)
        let strong = try XCTUnwrap(rank(DeepvisionSignals(crowd: friends(at: "Dante", weight: 4))).verdict)
        let group = try XCTUnwrap(rank(DeepvisionSignals(crowd: friends(at: "Dante", people: 3, confident: true, weight: 5))).verdict)
        XCTAssertGreaterThan(strong.confidence, weak.confidence, "one friend's clean match counts for more than a guess")
        XCTAssertGreaterThan(group.confidence, strong.confidence)
        XCTAssertEqual(rank(DeepvisionSignals(crowd: friends(at: "Dante", weight: 4))).guesses.first?.place, dante)

        func member(_ id: String, _ venue: String, _ decision: DeepvisionVerdict.Decision, _ confidence: Double) -> Deepvision.MemberAnswer {
            Deepvision.MemberAnswer(userId: id, venue: venue,
                                    verdict: DeepvisionVerdict(confidence: confidence, decision: decision, fired: [.gps]))
        }
        let mia = member("mia", "Dante", .locked, 0.97), kai = member("kai", "Corner Tap", .ask, 0.3)
        let lee = member("lee", "Dante NYC", .confident, 0.8)
        XCTAssertEqual(Deepvision.groupAnswer([kai, lee, mia]), mia, "the one with the plan and the photos names it for all")
        XCTAssertNil(Deepvision.groupAnswer([kai]), "nobody is sure")
        XCTAssertNil(Deepvision.groupAnswer([mia, member("ada", "Attaboy", .confident, 0.9)]), "the sure ones disagree")
        XCTAssertNil(Deepvision.groupAnswer([]))
    }

    // MARK: Disagreement lowers confidence, and the draft asks

    func testHintsThatDisagreeCapConfidence() throws {
        let agreeing = try XCTUnwrap(rank(DeepvisionSignals(plans: plans("Drinks at Attaboy"), witnessed: true)).verdict)
        XCTAssertEqual(agreeing.decision, .locked)

        let split = rank(DeepvisionSignals(photoText: sign("Dante"), plans: plans("Drinks at Attaboy"), witnessed: true))
        XCTAssertEqual(split.guesses.first?.place, attaboy)
        let verdict = try XCTUnwrap(split.verdict)
        XCTAssertEqual(verdict.conflicts, [.ocr], "the photos say another bar's name")
        XCTAssertEqual(verdict.decision, .ask, "not locked, though the plan and the phone agree")
        XCTAssertLessThanOrEqual(verdict.confidence, Deepvision.conflictCap)
        XCTAssertFalse(verdict.upgrades)

        let friendsElsewhere = try XCTUnwrap(rank(DeepvisionSignals(photoText: sign("Dante"),
                                                                    crowd: friends(at: "Attaboy"))).verdict)
        XCTAssertEqual(friendsElsewhere.conflicts, [.colocation])
        XCTAssertEqual(friendsElsewhere.decision, .ask)

        // A passing mention isn't a disagreement: only a sign with the whole name is.
        let mention = try XCTUnwrap(rank(DeepvisionSignals(photoText: [["meet me at dante later ok"]],
                                                           plans: plans("Drinks at Attaboy"), witnessed: true)).verdict)
        XCTAssertEqual(mention.conflicts, [])
        XCTAssertEqual(mention.decision, .locked)
    }

    private func candidates(_ places: [ImportPlace]) -> [DraftPlaceCandidate] {
        places.map { DraftPlaceCandidate(name: $0.name, category: $0.category, latitude: $0.latitude, longitude: $0.longitude) }
    }

    func testTheMorningDraftAsksWhenHintsDisagreeAndIsSureWhenTheyAgree() throws {
        let stop = DraftStop(source: .photos, arrival: at(5, 21, 20), departure: at(5, 22, 40), latitude: here.lat,
                             longitude: here.lon, photoIds: ["a", "b", "c"], accuracy: 35)
        let plain = try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: candidates(bars), calendar: cal))
        XCTAssertEqual(plain.place.name, "Corner Tap")
        XCTAssertEqual(plain.verdict?.decision, .ask)
        XCTAssertTrue(plain.isTied, "several bars about as likely: close by doesn't settle it")
        XCTAssertFalse(plain.isStrong)
        XCTAssertEqual(plain.unsureOptions.map(\.place.name).first, "Corner Tap")

        let split = try XCTUnwrap(NightDraftRules.pickVenue(
            for: stop, candidates: candidates(bars), calendar: cal,
            clues: StopClues(photoText: sign("Dante"), plans: plans("Drinks at Attaboy"))))
        XCTAssertEqual(split.place.name, "Attaboy")
        XCTAssertFalse(split.isStrong)
        XCTAssertFalse(NightDraftRules.isSure(stop, match: split), "Were you here?")

        let agreed = try XCTUnwrap(NightDraftRules.pickVenue(
            for: stop, candidates: candidates(bars), calendar: cal,
            clues: StopClues(photoText: sign("Dante"), plans: plans("Drinks at Dante"))))
        XCTAssertEqual(agreed.place.name, "Dante")
        XCTAssertEqual(agreed.verdict?.decision, .locked)
        XCTAssertTrue(NightDraftRules.isSure(stop, match: agreed))
    }

    func testAgreementMakesAFarMatchStrongOnTheMorningDraft() throws {
        // A vague stop, and the place 100 m off: too far to trust on the location alone.
        let far = bar("Dante", north: 100, east: 0)
        let visit = DraftStop(source: .visit, arrival: at(5, 21, 20), departure: at(5, 21, 32), latitude: here.lat,
                              longitude: here.lon, accuracy: 80)
        let plain = try XCTUnwrap(NightDraftRules.pickVenue(for: visit, candidates: candidates([far]), calendar: cal))
        XCTAssertFalse(plain.isStrong)

        let planned = try XCTUnwrap(NightDraftRules.pickVenue(for: visit, candidates: candidates([far]), calendar: cal,
                                                              clues: StopClues(plans: plans("Drinks at Dante"))))
        XCTAssertTrue(planned.isStrong, "the plan and the visit lock it")
        XCTAssertTrue(NightDraftRules.isSure(visit, match: planned), "a 12 minute visit, but locked")

        let signedAndFriends = try XCTUnwrap(NightDraftRules.pickVenue(
            for: visit, candidates: candidates([far]), calendar: cal,
            clues: StopClues(photoText: sign("Dante"), crowd: friends(at: "Dante", people: 2, confident: true))))
        XCTAssertTrue(signedAndFriends.isStrong, "two hints naming it")
        XCTAssertFalse(NightDraftRules.isSure(visit, match: signedAndFriends), "still a short visit, and no plan")

        // A calendar stop with nothing from the phone is always asked about.
        let event = DraftStop(source: .calendar, arrival: at(5, 21), departure: at(5, 23), latitude: far.latitude,
                              longitude: far.longitude, eventName: "Dante")
        let plan = try XCTUnwrap(NightDraftRules.pickVenue(for: event, candidates: candidates([far]), calendar: cal,
                                                           clues: StopClues(plans: plans("Drinks at Dante"))))
        XCTAssertNotEqual(plan.verdict?.decision, .locked)
        XCTAssertFalse(NightDraftRules.isSure(event, match: plan))
    }

    // MARK: Motion

    func testAVisitThePhoneStayedStillForIsSureSooner() throws {
        func stop(minutes: Double) -> DraftStop {
            DraftStop(source: .visit, arrival: at(5, 21), departure: at(5, 21).addingTimeInterval(minutes * 60),
                      latitude: here.lat, longitude: here.lon, accuracy: 10)
        }
        func match(_ stop: DraftStop, _ samples: [MotionSample]) throws -> DraftVenueMatch {
            let reading = samples.isEmpty ? nil : VisitMotionFilter.read(arrival: stop.arrival, departure: stop.departure, samples: samples)
            return try XCTUnwrap(NightDraftRules.pickVenue(for: stop, candidates: candidates([cornerTap]), calendar: cal,
                                                           clues: StopClues(visit: reading)))
        }
        let still = [MotionSample(startsAt: at(5, 20, 55), kind: .stationary)]
        let eighteen = stop(minutes: 18)
        XCTAssertFalse(NightDraftRules.isSure(eighteen, match: try match(eighteen, [])), "under 25 minutes: asked, as before")
        let backed = try match(eighteen, still)
        XCTAssertEqual(backed.verdict?.fired.contains(.motion), true)
        XCTAssertTrue(NightDraftRules.isSure(eighteen, match: backed), "18 minutes standing still is a stop")
        let ten = stop(minutes: 10)
        XCTAssertFalse(NightDraftRules.isSure(ten, match: try match(ten, still)), "10 minutes isn't, even still")
        let unknown = [MotionSample(startsAt: at(5, 20, 55), kind: .unknown)]
        XCTAssertFalse(NightDraftRules.isSure(eighteen, match: try match(eighteen, unknown)), "motion that says nothing changes nothing")
    }

    // MARK: Gathering a stop's hints

    func testSignalsAreGatheredForOneStop() {
        let tonight = ImportEvent(id: "a", title: "Resy: Dante", startsAt: at(5, 21), endsAt: at(5, 23), location: "")
        let tomorrow = ImportEvent(id: "b", title: "Drinks at Attaboy", startsAt: at(6, 21), endsAt: at(6, 23), location: "")
        func photo(_ id: String, _ meters: Double) -> LocatedAltitude? {
            LocatedAltitude(photoId: id, takenAt: at(5, 21, 30), latitude: here.lat, longitude: here.lon,
                            altitude: PhotoAltitude(meters: meters, accuracy: 3))
        }
        let altitudes = [photo("street", 10), photo("p1", 40), photo("p2", 41)].compactMap { $0 }
        let signals = Deepvision.signals(arrival: at(5, 21, 20), departure: at(5, 22, 40), latitude: here.lat,
                                         longitude: here.lon, timeZone: newYork, photoIds: ["p1", "p2"],
                                         photoText: sign("Dante"), events: [tonight, tomorrow],
                                         crowd: friends(at: "Dante"), altitudes: altitudes, companions: 2)
        XCTAssertEqual(signals.plans.map(\.names.first), ["Dante"], "only the plan at the stop's time")
        XCTAssertEqual(signals.plans.first?.source, .resy)
        XCTAssertEqual(signals.level, .above, "30 m over the photo from the street")
        XCTAssertTrue(signals.witnessed)
        XCTAssertEqual(signals.companions, 2)
        XCTAssertEqual(signals.photoText, sign("Dante"))

        let bare = Deepvision.signals(arrival: at(5, 21, 20), latitude: here.lat, longitude: here.lon, timeZone: newYork)
        // Deepvision v2 changed this on purpose: a stop's stay is always worked out from its own
        // times, so opening hours can be weighed. With nothing read it's a moment (no length known,
        // on its own in the night), and every other hint is still absent.
        XCTAssertEqual(bare, DeepvisionSignals(stay: StopStay(arrival: at(5, 21, 20), timeZone: newYork, measure: .moment)),
                       "nothing read: no hints but when it was")
        XCTAssertEqual(bare.stay?.dwell, 0)
        XCTAssertEqual(signals.stay?.measure, .photos, "two photos: at least as long as they span")
        XCTAssertEqual(signals.stay?.dwell, 80 * 60)
    }

    // MARK: The dense block, scored

    /// The core claim. Fifteen stops on the block: each of the five bars, from three places the
    /// phone might say it was. For each, one or two hints name the bar it really was. The location
    /// alone gets a few right; Deepvision gets them all, and knows it.
    func testFusionBeatsGPSAloneOnADenseBlock() throws {
        let fixes: [(north: Double, east: Double)] = [(0, 0), (10, -10), (-15, 5)]
        var gpsRight = 0, fusedRight = 0, total = 0
        var gpsConfidence = 0.0, fusedConfidence = 0.0
        var wrongButSure = 0
        for (f, fix) in fixes.enumerated() {
            for (b, truth) in bars.enumerated() {
                let hints: DeepvisionSignals
                switch (f + b) % 5 {
                case 0: hints = DeepvisionSignals(photoText: sign(truth.name))
                case 1: hints = DeepvisionSignals(plans: plans("Drinks at \(truth.name)"), witnessed: true)
                case 2: hints = DeepvisionSignals(crowd: friends(at: truth.name, people: 2, confident: true))
                case 3: hints = DeepvisionSignals(photoText: sign(truth.name), crowd: crowd(truth, strength: 3, friends: 1))
                default: hints = DeepvisionSignals(photoText: sign(truth.name), plans: plans("Resy: \(truth.name)"), witnessed: true)
                }
                let gps = rank(from: fix), fused = rank(hints, from: fix)
                let gpsVerdict = try XCTUnwrap(gps.verdict), fusedVerdict = try XCTUnwrap(fused.verdict)
                total += 1
                if gps.guesses.first?.place == truth { gpsRight += 1 }
                if fused.guesses.first?.place == truth { fusedRight += 1 }
                gpsConfidence += gpsVerdict.confidence
                fusedConfidence += fusedVerdict.confidence
                // Being wrong and saying "confident" is the failure that matters most.
                if gps.guesses.first?.place != truth, gpsVerdict.decision == .confident || gpsVerdict.decision == .locked {
                    wrongButSure += 1
                }
                XCTAssertGreaterThan(fusedVerdict.confidence, gpsVerdict.confidence, "\(truth.name) from \(fix)")
            }
        }
        XCTAssertEqual(total, 15)
        XCTAssertEqual(fusedRight, total, "every stop, with a hint or two")
        XCTAssertLessThanOrEqual(gpsRight, total / 3, "the location alone: mostly the wrong bar")
        XCTAssertGreaterThan(fusedRight, 2 * gpsRight)
        XCTAssertEqual(wrongButSure, 0, "and on the location alone it knows not to be sure")
        XCTAssertGreaterThan(fusedConfidence / Double(total), 0.7)
        XCTAssertLessThan(gpsConfidence / Double(total), 0.4)
    }
}
