import XCTest
@testable import LoreCore

/// Deepvision's correction feedback (DeepvisionFeedback.swift): what the person said a stop was,
/// as the small, rounded payload for Lore's crowd data, and the queue that holds it on the phone
/// until the night is kept. Nothing here sends anything. Every place is made up.
final class DeepvisionFeedbackTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours before noon are Sunday the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }

    private func place(_ name: String, _ category: LoreCore.Category = .drinks, subtype: String? = nil,
                       latitude: Double = 40.72912345, longitude: Double = -74.00098765) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: latitude, longitude: longitude)
    }
    private let pin = ImportSpot(latitude: 40.729177, longitude: -74.001033)
    private let offered = ["Alpha Tavern", "Corner Bar", "Bravo Lounge"]

    private func feedback(_ name: String = "Corner Bar", guess: String = "Alpha Tavern", options: [String]? = nil,
                          pin: ImportSpot? = nil, arrival: Date? = nil, fromSearch: Bool = false) -> DeepvisionFeedback? {
        DeepvisionFeedback(picked: place(name), pin: pin ?? self.pin, altitude: 23.6, accuracy: 32, arrival: arrival ?? at(21, 44),
                           calendar: cal, guess: guess, options: options ?? offered, fromSearch: fromSearch)
    }

    // MARK: The flag

    func testSendingIsOn() {
        // A new kind of data on Lore's server (where a kept stop's photos were): built off, and
        // turned on on Dec 20 (Ben's call), with the privacy policy saying so. This used to assert
        // the flag was off; it follows the decision.
        XCTAssertTrue(LaunchFlags.deepvisionFeedback)
    }

    // MARK: One answer

    func testAnAnswerIsThePlaceAndARoundedWhereAndWhen() throws {
        let answer = try XCTUnwrap(feedback("  Corner Bar \n"))
        XCTAssertEqual(answer.venue, "Corner Bar")
        XCTAssertEqual(answer.category, "Drinks")
        XCTAssertEqual(answer.venueLatitude, 40.72912345, "the place's own pin, as it is on the map")
        XCTAssertEqual(answer.venueLongitude, -74.00098765)
        XCTAssertEqual(answer.latitude, 40.7292, "where the photos were, to about 11 m")
        XCTAssertEqual(answer.longitude, -74.001)
        XCTAssertEqual(answer.altitudeMeters, 24, "whole meters")
        XCTAssertEqual(answer.accuracyMeters, 35, "rounded up to 5 m")
        XCTAssertEqual(answer.minutes, 21 * 60 + 30, "9:44 PM, to the quarter hour below")
        XCTAssertEqual(answer.nightDate, "2026-12-05")
        XCTAssertEqual(answer.choice, .option2)
        XCTAssertEqual(answer.rank, 2)
        XCTAssertEqual(answer.guess, "Alpha Tavern")
    }

    func testAfterMidnightBelongsToTheNightBefore() throws {
        let late = try XCTUnwrap(feedback(arrival: at(1, 10)))
        XCTAssertEqual(late.nightDate, "2026-12-05", "as the night itself is dated")
        XCTAssertEqual(late.minutes, 60)
        XCTAssertEqual(try XCTUnwrap(feedback(arrival: at(0, 14))).minutes, 0)
        XCTAssertEqual(try XCTUnwrap(feedback(arrival: at(23, 59))).minutes, 23 * 60 + 45)
        // On the stop's own clock, wherever the phone is now.
        let paris = storedDayCalendar(timeZone: TimeZone(identifier: "Europe/Paris")!)
        let abroad = try XCTUnwrap(DeepvisionFeedback(picked: place("Corner Bar"), pin: pin, arrival: at(17), calendar: paris,
                                                      guess: "Corner Bar"))
        XCTAssertEqual(abroad.minutes, 23 * 60, "5 PM in New York is 11 PM in Paris")
    }

    func testHeightAndAccuracyAreRoundedOrLeftOut() throws {
        func answer(altitude: Double?, accuracy: Double?) throws -> DeepvisionFeedback {
            try XCTUnwrap(DeepvisionFeedback(picked: place("Corner Bar"), pin: pin, altitude: altitude, accuracy: accuracy,
                                             arrival: at(21), calendar: cal, guess: "Corner Bar"))
        }
        XCTAssertNil(try answer(altitude: nil, accuracy: nil).altitudeMeters)
        XCTAssertNil(try answer(altitude: nil, accuracy: nil).accuracyMeters)
        XCTAssertEqual(try answer(altitude: -3.4, accuracy: 35).altitudeMeters, -3, "below sea level is somewhere")
        XCTAssertEqual(try answer(altitude: 0, accuracy: 35).accuracyMeters, 35, "already a multiple of 5")
        XCTAssertEqual(try answer(altitude: 0, accuracy: 0.5).accuracyMeters, 5)
        XCTAssertEqual(try answer(altitude: 0, accuracy: 65.1).accuracyMeters, 70)
        for bad in [Double.nan, .infinity, 10_000, -10_000] {
            XCTAssertNil(try answer(altitude: bad, accuracy: 35).altitudeMeters, "\(bad)")
        }
        for bad in [Double.nan, .infinity, 0, -1, 10_000] {
            XCTAssertNil(try answer(altitude: 0, accuracy: bad).accuracyMeters, "\(bad)")
        }
    }

    func testNothingToLearnFromOrNothingThatShouldLeaveThePhone() {
        // Someone's place never leaves the phone.
        XCTAssertNil(DeepvisionFeedback(picked: place("Sam's place", .other, subtype: PrivatePlace.subtype), pin: pin,
                                        arrival: at(21), calendar: cal, guess: "Corner Bar"))
        // No real spot for the stop: an event with only a name, or a missing location.
        XCTAssertNil(feedback(pin: .some(ImportSpot(latitude: 0, longitude: 0))))
        XCTAssertNil(feedback(pin: .some(ImportSpot(latitude: 95, longitude: 10))))
        XCTAssertNil(DeepvisionFeedback(picked: place("Corner Bar"), pin: nil, arrival: at(21), calendar: cal, guess: "Corner Bar"))
        // A place with no pin, or no name.
        XCTAssertNil(DeepvisionFeedback(picked: place("Corner Bar", latitude: 0, longitude: 0), pin: pin, arrival: at(21),
                                        calendar: cal, guess: "Corner Bar"))
        XCTAssertNil(feedback("   "))
        XCTAssertNotNil(feedback())
    }

    func testNamesAreTrimmedAndCapped() throws {
        let long = String(repeating: "a", count: 300)
        let answer = try XCTUnwrap(feedback(long, guess: "  " + long + "b  "))
        XCTAssertEqual(answer.venue.count, DeepvisionFeedback.maxName)
        XCTAssertEqual(answer.guess?.count, DeepvisionFeedback.maxName)
        XCTAssertEqual(try XCTUnwrap(feedback("Corner Bar", guess: "  ")).guess, nil, "no guess to report")
    }

    // MARK: How the answer was given

    func testHowAnAnswerWasGiven() {
        func choice(_ picked: String, guess: String = "Alpha Tavern", search: Bool = false) -> DeepvisionFeedback.Choice {
            DeepvisionFeedback.choice(picked: picked, guess: guess, options: offered, fromSearch: search).choice
        }
        func rank(_ picked: String, options: [String]? = nil, guess: String = "Alpha Tavern") -> Int? {
            DeepvisionFeedback.choice(picked: picked, guess: guess, options: options ?? offered).rank
        }
        XCTAssertEqual(choice("Alpha Tavern"), .confirmed, "kept Lore's guess")
        XCTAssertEqual(choice("alpha  tavern"), .confirmed, "case and spacing aside")
        XCTAssertEqual(rank("Alpha Tavern"), 1)
        XCTAssertEqual(rank("Alpha Tavern", options: []), 1, "the guess is first whether or not choices were shown")
        XCTAssertEqual(choice("Corner Bar"), .option2)
        XCTAssertEqual(rank("Corner Bar"), 2)
        XCTAssertEqual(choice("Bravo Lounge"), .option3)
        XCTAssertEqual(rank("Bravo Lounge"), 3)
        XCTAssertEqual(choice("Delta Hall"), .changed, "another of the places nearby")
        XCTAssertNil(rank("Delta Hall"), "wasn't one of the top choices")
        XCTAssertEqual(choice("Delta Hall", search: true), .searched)
        XCTAssertEqual(choice("Corner Bar", search: true), .option2, "found by Search, but it was on offer")
        XCTAssertEqual(rank("Delta Hall", options: offered + ["Delta Hall"]), 4)
        XCTAssertEqual(DeepvisionFeedback.choice(picked: "Delta Hall", guess: "Alpha Tavern", options: offered + ["Delta Hall"]).choice,
                       .changed, "only the second and third have a name of their own")

        XCTAssertFalse(DeepvisionFeedback.Choice.confirmed.pickedByHand)
        for choice in [DeepvisionFeedback.Choice.option2, .option3, .changed, .searched] { XCTAssertTrue(choice.pickedByHand) }
        XCTAssertEqual([DeepvisionFeedback.Choice.confirmed, .option2, .option3, .changed, .searched].map(\.rawValue),
                       ["confirmed", "option2", "option3", "changed", "searched"], "the server's own words")
    }

    func testAConfirmedGuessSendsNoOtherGuess() throws {
        let kept = try XCTUnwrap(feedback("Alpha Tavern"))
        XCTAssertEqual(kept.choice, .confirmed)
        XCTAssertEqual(kept.rank, 1)
        XCTAssertNil(kept.guess)
        let third = try XCTUnwrap(feedback("Bravo Lounge"))
        XCTAssertEqual(third.choice, .option3)
        XCTAssertEqual(third.guess, "Alpha Tavern")
        let searched = try XCTUnwrap(feedback("Delta Hall", fromSearch: true))
        XCTAssertEqual(searched.choice, .searched)
        XCTAssertNil(searched.rank)
        XCTAssertEqual(searched.guess, "Alpha Tavern")
    }

    func testHowHighAStopsPhotosWere() {
        func height(_ id: String, _ meters: Double) -> LocatedAltitude? {
            LocatedAltitude(photoId: id, takenAt: at(21), latitude: pin.latitude, longitude: pin.longitude,
                            altitude: PhotoAltitude(meters: meters, accuracy: 3))
        }
        let all = [height("a", 41), height("b", 10), height("c", 40), height("street", 2)].compactMap { $0 }
        XCTAssertEqual(DeepvisionFeedback.pinAltitude(photoIds: ["a", "b", "c"], among: all), 40, "the middle one")
        XCTAssertEqual(DeepvisionFeedback.pinAltitude(photoIds: ["a", "b"], among: all), 10, "of two, the lower")
        XCTAssertEqual(DeepvisionFeedback.pinAltitude(photoIds: ["a", "nope"], among: all), 41)
        XCTAssertNil(DeepvisionFeedback.pinAltitude(photoIds: ["nope"], among: all))
        XCTAssertNil(DeepvisionFeedback.pinAltitude(photoIds: [], among: all))
        XCTAssertNil(DeepvisionFeedback.pinAltitude(photoIds: ["a"], among: []))
    }

    // MARK: The payload

    func testThePayloadIsOnlyWhatItSaysItIs() throws {
        let answer = try XCTUnwrap(feedback())
        let batch = try XCTUnwrap(DeepvisionFeedbackBatch(nightDate: answer.nightDate, stops: [answer]))
        let body = batch.body
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        XCTAssertEqual(Set(body.keys), ["p_night_date", "p_stops"])
        XCTAssertEqual(body["p_night_date"] as? String, "2026-12-05")
        let stop = try XCTUnwrap((body["p_stops"] as? [[String: Any]])?.first)
        XCTAssertEqual(Set(stop.keys), ["venue", "category", "venue_lat", "venue_lng", "lat", "lng", "altitude_m", "accuracy_m",
                                        "minutes", "choice", "rank", "guess"],
                       "never a photo, a face, words from a photo, a calendar entry, or an id of any of them")
        XCTAssertEqual(stop["venue"] as? String, "Corner Bar")
        XCTAssertEqual(stop["category"] as? String, "Drinks")
        XCTAssertEqual(stop["venue_lat"] as? Double, 40.72912345)
        XCTAssertEqual(stop["venue_lng"] as? Double, -74.00098765)
        XCTAssertEqual(stop["lat"] as? Double, 40.7292)
        XCTAssertEqual(stop["lng"] as? Double, -74.001)
        XCTAssertEqual(stop["altitude_m"] as? Int, 24)
        XCTAssertEqual(stop["accuracy_m"] as? Int, 35)
        XCTAssertEqual(stop["minutes"] as? Int, 1290)
        XCTAssertEqual(stop["choice"] as? String, "option2")
        XCTAssertEqual(stop["rank"] as? Int, 2)
        XCTAssertEqual(stop["guess"] as? String, "Alpha Tavern")
        // It survives being made into JSON and back.
        let data = try JSONSerialization.data(withJSONObject: body)
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((back["p_stops"] as? [[String: Any]])?.count, 1)
    }

    func testWhatIsNotKnownIsLeftOutOfThePayload() throws {
        let bare = try XCTUnwrap(DeepvisionFeedback(picked: place("Delta Hall"), pin: pin, arrival: at(21), calendar: cal,
                                                    guess: "Alpha Tavern", options: offered, fromSearch: true))
        XCTAssertEqual(Set(bare.json.keys), ["venue", "category", "venue_lat", "venue_lng", "lat", "lng", "minutes", "choice", "guess"],
                       "no height, no accuracy, no rank")
        let kept = try XCTUnwrap(DeepvisionFeedback(picked: place("Alpha Tavern"), pin: pin, arrival: at(21), calendar: cal,
                                                    guess: "Alpha Tavern"))
        XCTAssertNil(kept.json["guess"])
        XCTAssertEqual(kept.json["rank"] as? Int, 1)
        XCTAssertEqual(kept.json["choice"] as? String, "confirmed")
    }

    func testABatchIsOneNightsAnswersAndNotTooMany() throws {
        XCTAssertNil(DeepvisionFeedbackBatch(nightDate: "2026-12-05", stops: []), "nothing to send")
        let many = try (0..<20).map { i in
            try XCTUnwrap(feedback(pin: .some(ImportSpot(latitude: 40.72 + Double(i) * 0.001, longitude: -74.001))))
        }
        let batch = try XCTUnwrap(DeepvisionFeedbackBatch(nightDate: "2026-12-05", stops: many))
        XCTAssertEqual(batch.stops.count, DeepvisionFeedbackBatch.maxStops)
        XCTAssertEqual(batch.stops, Array(many.prefix(12)), "the first ones")
        XCTAssertEqual((batch.body["p_stops"] as? [Any])?.count, 12)
        XCTAssertEqual(batch.nightDate, "2026-12-05")
    }

    // MARK: Waiting for the night to be kept

    func testAnswersWaitAndGoOnlyWhenTheirNightIsKept() throws {
        var queue = DeepvisionFeedbackQueue()
        XCTAssertEqual(queue.held, [])
        let first = try XCTUnwrap(feedback("Corner Bar", arrival: at(21, 44)))
        let second = try XCTUnwrap(feedback("Bravo Lounge", pin: .some(ImportSpot(latitude: 40.7255, longitude: -73.9985)),
                                            arrival: at(23, 40)))
        queue.hold(first)
        queue.hold(second)
        XCTAssertEqual(queue.held, [first, second])

        let batch = try XCTUnwrap(queue.release(nightDate: "2026-12-05", venues: ["corner bar", "Bravo Lounge"]))
        XCTAssertEqual(batch.nightDate, "2026-12-05")
        XCTAssertEqual(batch.stops, [first, second])
        XCTAssertEqual(queue.held, [], "handed over once")
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: ["Corner Bar", "Bravo Lounge"]), "nothing is sent twice")
    }

    func testOnlyAStopStillOnTheSavedNightGoes() throws {
        var queue = DeepvisionFeedbackQueue()
        let kept = try XCTUnwrap(feedback("Corner Bar", arrival: at(21, 44)))
        let changedAgain = try XCTUnwrap(feedback("Bravo Lounge", pin: .some(ImportSpot(latitude: 40.7255, longitude: -73.9985)),
                                                  arrival: at(23, 40)))
        queue.hold(kept)
        queue.hold(changedAgain)
        // The second stop was changed again in the log flow, to a place nobody told Deepvision about.
        let batch = try XCTUnwrap(queue.release(nightDate: "2026-12-05", venues: ["Corner Bar", "Delta Hall"]))
        XCTAssertEqual(batch.stops, [kept])
        XCTAssertEqual(queue.held, [], "the dropped answer is gone too")

        // Every stop removed or changed: nothing goes, and nothing lingers.
        queue.hold(kept)
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: ["Delta Hall"]))
        XCTAssertEqual(queue.held, [])
        queue.hold(kept)
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: []))
        XCTAssertEqual(queue.held, [])
    }

    func testTheLastThingSaidAboutAStopIsWhatCounts() throws {
        var queue = DeepvisionFeedbackQueue()
        queue.hold(try XCTUnwrap(feedback("Corner Bar")))
        // The same stop (night, spot and quarter hour), answered again.
        let again = try XCTUnwrap(feedback("Bravo Lounge", arrival: at(21, 40)))
        queue.hold(again)
        XCTAssertEqual(queue.held, [again])
        // Another stop of the night is its own answer: later, or somewhere else.
        let later = try XCTUnwrap(feedback("Corner Bar", arrival: at(22, 5)))
        let elsewhere = try XCTUnwrap(feedback("Corner Bar", pin: .some(ImportSpot(latitude: 40.7302, longitude: -74.001))))
        queue.hold(later)
        queue.hold(elsewhere)
        XCTAssertEqual(queue.held, [again, later, elsewhere])
    }

    /// A stop answered with a bar, then made a house party: its answer goes, even when another stop
    /// of the night is at that bar.
    func testAStopThatBecameSomeonesPlaceForgetsItsAnswer() throws {
        func context(_ arrival: Date) -> DeepvisionFeedbackContext {
            DeepvisionFeedbackContext(nightDate: "2026-12-05", pin: ImportSpot(latitude: 40.7302, longitude: -74.001),
                                      arrival: arrival, timeZone: TimeZone(identifier: "America/New_York")!,
                                      guess: "Bravo Lounge")
        }
        let bar = ImportPlace(name: "Corner Bar", category: .drinks, latitude: 40.7303, longitude: -74.0011)
        let party = context(at(21, 44)), later = context(at(23, 40))
        let stays = try XCTUnwrap(later.answer(picked: bar))
        var queue = DeepvisionFeedbackQueue()
        queue.hold(try XCTUnwrap(party.answer(picked: bar)))
        queue.hold(stays)
        queue.forget(party)
        XCTAssertEqual(queue.held, [stays])
        XCTAssertEqual(queue.release(nightDate: "2026-12-05", venues: ["House party", "Corner Bar"])?.stops, [stays])
    }

    func testASkippedNightForgetsItsAnswersAndOtherNightsKeepTheirs() throws {
        var queue = DeepvisionFeedbackQueue()
        let saturday = try XCTUnwrap(feedback())
        let sunday = try XCTUnwrap(feedback(arrival: at(21, 44).addingTimeInterval(24 * 3600)))
        XCTAssertEqual(sunday.nightDate, "2026-12-06")
        queue.hold(saturday)
        queue.hold(sunday)
        queue.discard(nightDate: "2026-12-05")
        XCTAssertEqual(queue.held, [sunday])
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: ["Corner Bar"]), "skipped: nothing to send")

        queue.hold(saturday)
        XCTAssertEqual(queue.release(nightDate: "2026-12-06", venues: ["Corner Bar"])?.stops, [sunday])
        XCTAssertEqual(queue.held, [saturday], "another night's answers wait for their own night")
        queue.discard(nightDate: "2026-01-01")
        XCTAssertEqual(queue.held, [saturday])
    }

    func testAnswersForNightsNeverKeptDoNotPileUp() throws {
        var queue = DeepvisionFeedbackQueue()
        let answers = try (0..<(DeepvisionFeedbackQueue.maxHeld + 5)).map { i in
            try XCTUnwrap(feedback(pin: .some(ImportSpot(latitude: 40.0 + Double(i) * 0.001, longitude: -74.001))))
        }
        for answer in answers { queue.hold(answer) }
        XCTAssertEqual(queue.held.count, DeepvisionFeedbackQueue.maxHeld)
        XCTAssertEqual(queue.held.first, answers[5], "the oldest go first")
        XCTAssertEqual(queue.held.last, answers.last)
    }

    // MARK: What a flow keeps about a guess

    func testAFlowsContextTurnsATapIntoAnAnswer() throws {
        let context = DeepvisionFeedbackContext(nightDate: "2026-12-05", pin: pin, altitude: 23.6, accuracy: 32,
                                                arrival: at(21, 44), timeZone: newYork, guess: "Alpha Tavern",
                                                options: offered)
        let third = try XCTUnwrap(context.answer(picked: place("Bravo Lounge")))
        XCTAssertEqual(third.choice, .option3)
        XCTAssertEqual(third.rank, 3)
        XCTAssertEqual(third.guess, "Alpha Tavern")
        XCTAssertEqual(third.nightDate, "2026-12-05")
        XCTAssertEqual(third.latitude, 40.7292)
        XCTAssertEqual(third.altitudeMeters, 24)
        XCTAssertEqual(third.accuracyMeters, 35)
        XCTAssertEqual(third.minutes, 21 * 60 + 30, "on the stop's own clock")
        XCTAssertEqual(third, feedback("Bravo Lounge"), "the same answer as building it by hand")

        XCTAssertEqual(context.answer(picked: place("Alpha Tavern"))?.choice, .confirmed)
        XCTAssertEqual(context.answer(picked: place("Delta Room"))?.choice, .changed)
        XCTAssertEqual(context.answer(picked: place("Delta Room"), fromSearch: true)?.choice, .searched)
        // Someone's place, or a stop with no spot of its own (a plan): nothing to send.
        XCTAssertNil(context.answer(picked: place("A friend's", .other, subtype: PrivatePlace.subtype)))
        let plan = DeepvisionFeedbackContext(nightDate: "2026-12-05", pin: nil, arrival: at(21, 44), timeZone: newYork,
                                             guess: "Alpha Tavern")
        XCTAssertNil(plan.answer(picked: place("Alpha Tavern")))
    }

    func testAStopFromTheMorningAfterGoesWithItsNight() throws {
        // Brunch at 11:15 the next morning is still on last night's card: the flow says which night.
        let brunch = DeepvisionFeedbackContext(nightDate: "2026-12-05", pin: pin, arrival: at(11, 15), timeZone: newYork,
                                               guess: "Alpha Tavern")
        let answer = try XCTUnwrap(brunch.answer(picked: place("Alpha Tavern")))
        XCTAssertEqual(answer.nightDate, "2026-12-05", "the night it was shown on, not the day it was taken")
        XCTAssertEqual(answer.minutes, 11 * 60 + 15, "its real time of day")
        // Left to itself, the time decides.
        XCTAssertEqual(try XCTUnwrap(feedback(arrival: at(11, 15))).nightDate, "2026-12-06")

        var queue = DeepvisionFeedbackQueue()
        queue.hold(answer)
        XCTAssertEqual(queue.release(nightDate: "2026-12-05", venues: ["Alpha Tavern"])?.stops, [answer])
    }

    func testLoggingOutForgetsEveryAnswer() throws {
        var queue = DeepvisionFeedbackQueue()
        queue.hold(try XCTUnwrap(feedback()))
        queue.hold(try XCTUnwrap(feedback(arrival: at(23, 10))))
        XCTAssertEqual(queue.held.count, 2)
        queue.removeAll()
        XCTAssertEqual(queue.held, [])
        XCTAssertNil(queue.release(nightDate: "2026-12-05", venues: ["Corner Bar"]))
    }
}
