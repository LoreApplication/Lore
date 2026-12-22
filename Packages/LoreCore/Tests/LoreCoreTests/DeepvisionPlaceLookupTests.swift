import XCTest
@testable import LoreCore

/// Deepvision's closer look (DeepvisionPlaceLookup.swift): when a stop is worth asking Lore's
/// server about, what is asked, and how sparingly `SupabasePlaceEnrichmentProvider` asks it: never
/// for a stop Deepvision is sure of, once per stop, three places at most, and not at all once the
/// server says the budget is spent. Nothing here touches the network: the "server" is a stand-in
/// that counts its calls. Every place is made up.
final class DeepvisionPlaceLookupTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours before noon are Sunday the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }
    private let barSpot = (lat: 40.7290, lon: -74.0010)
    private var evening: DateInterval { DateInterval(start: at(22), end: at(23)) }

    private func place(_ name: String, _ category: LoreCore.Category = .drinks, north: Double = 0,
                       subtype: String? = nil) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: barSpot.lat + north / 111_320,
                    longitude: barSpot.lon)
    }
    private func option(_ place: ImportPlace, _ confidence: Double?, score: Double? = -1) -> DeepvisionOption<ImportPlace> {
        DeepvisionOption(place: place, distance: 20, score: score, confidence: confidence)
    }
    private func verdict(_ decision: DeepvisionVerdict.Decision, _ confidence: Double, transitDoubt: Bool = false) -> DeepvisionVerdict {
        DeepvisionVerdict(confidence: confidence, decision: decision, fired: [.gps], transitDoubt: transitDoubt)
    }

    private var cornerBar: ImportPlace { place("Corner Bar", north: 10) }
    private var secondBar: ImportPlace { place("Second Bar", north: -12) }
    private var thirdBar: ImportPlace { place("Third Bar", north: 40) }

    /// Two bars about as likely as each other: the stop the closer look is for.
    private func closeCall(_ key: String = "stop-1", places: [ImportPlace]? = nil) -> PlaceEnrichmentAsk {
        let places = places ?? [cornerBar, secondBar]
        let options = places.enumerated().map { i, p in option(p, 0.34 - Double(i) * 0.05) }
        return PlaceEnrichmentAsk(stopKey: key, verdict: verdict(.ask, 0.34), options: options, stay: evening)
    }

    // MARK: The stand-in server

    /// Counts what it's asked and answers as told. Never the network.
    private final class Server: @unchecked Sendable {
        enum Mode {
            case answer(String)
            case fail
            /// Answers after this long. Gives up when cancelled, as URLSession does.
            case slow(TimeInterval, String)
            /// Answers after this long and can't be cancelled.
            case stuck(TimeInterval, String)
        }
        private let lock = NSLock()
        private var asked: [PlaceEnrichmentQuery] = []
        private var mode: Mode

        init(_ mode: Mode) { self.mode = mode }

        var queries: [PlaceEnrichmentQuery] {
            lock.lock(); defer { lock.unlock() }
            return asked
        }
        var calls: Int { queries.count }
        func now(_ mode: Mode) {
            lock.lock(); defer { lock.unlock() }
            self.mode = mode
        }

        func respond(_ query: PlaceEnrichmentQuery) async throws -> Data {
            let mode: Mode = {
                lock.lock(); defer { lock.unlock() }
                asked.append(query)
                return self.mode
            }()
            switch mode {
            case .answer(let json):
                return Data(json.utf8)
            case .fail:
                throw URLError(.notConnectedToInternet)
            case .slow(let seconds, let json):
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                return Data(json.utf8)
            case .stuck(let seconds, let json):
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                    DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done.resume() }
                }
                return Data(json.utf8)
            }
        }
    }

    private func provider(_ server: Server, timeout: TimeInterval = 2) -> SupabasePlaceEnrichmentProvider {
        SupabasePlaceEnrichmentProvider(timeout: timeout) { query in try await server.respond(query) }
    }

    /// The server's reply: listed hours for the places at `open` (by their place in the question),
    /// as [index: (opens, closes)] in hours, every day.
    private func reply(_ open: [Int: (Int, Int)] = [:], capped: Bool = false, fallback: Bool = false,
                       reason: String? = nil) -> String {
        let results = open.keys.sorted().map { i -> String in
            let (from, to) = open[i]!
            return """
            {"index": \(i), "name": "ignored", "lat": 0, "lng": 0, "cached": false, "found": true,
             "place_id": "place-\(i)",
             "open_hours": {"spans": [{"weekday": null, "opens": \(from * 60), "closes": \(to * 60)}]}}
            """
        }
        return """
        {"results": [\(results.joined(separator: ","))], "capped": \(capped), "fallback": \(fallback),
         "reason": \(reason.map { "\"\($0)\"" } ?? "null")}
        """
    }

    // MARK: The flag

    func testTheCloserLookIsOn() {
        // Asking sends up to three public places' names and pins to Lore's server: on since
        // Dec 20, with the privacy policy saying so.
        XCTAssertTrue(LaunchFlags.deepvisionPlaces)
    }

    // MARK: Whether to ask

    func testAStopDeepvisionIsSureOfIsNeverWorthAsking() {
        // Even with two places neck and neck in the options.
        let options = [option(cornerBar, 0.5), option(secondBar, 0.45)]
        for decision in [DeepvisionVerdict.Decision.locked, .confident] {
            XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(decision, 0.9), options: options), "\(decision)")
            XCTAssertEqual(DeepvisionEnrichmentGate.places(verdict: verdict(decision, 0.9), options: options), [])
            XCTAssertFalse(PlaceEnrichmentAsk(stopKey: "s", verdict: verdict(decision, 0.9), options: options,
                                              stay: evening).isWorthAsking)
        }
    }

    func testACloseCallBetweenTheTopTwoIsWorthAsking() {
        let options = [option(cornerBar, 0.32), option(secondBar, 0.26)]
        for decision in [DeepvisionVerdict.Decision.ask, .likely] {
            XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(decision, 0.32), options: options), .closeCall)
        }
        let ask = PlaceEnrichmentAsk(stopKey: "s", verdict: verdict(.ask, 0.32), options: options, stay: evening)
        XCTAssertTrue(ask.isWorthAsking)
        XCTAssertEqual(ask.places.map(\.name), ["Corner Bar", "Second Bar"], "best first")
        XCTAssertEqual(ask.stay, evening)
        // Just inside and just outside the margin.
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.34),
                                                       options: [option(cornerBar, 0.34), option(secondBar, 0.15)]), .closeCall)
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.34),
                                                     options: [option(cornerBar, 0.34), option(secondBar, 0.13)]))
    }

    func testAnUnsureStopWithAClearLeaderAndKnownHoursIsNotWorthAsking() {
        // Likely, not confident: but one bar is well ahead, and the phone knows when bars are open.
        let options = [option(cornerBar, 0.6), option(secondBar, 0.15), option(thirdBar, 0.1)]
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.likely, 0.6), options: options))
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.4), options: [option(cornerBar, 0.4)]),
                     "one place and nothing to tell it from")
    }

    func testConfidenceThresholdSkipsEnrichmentAtOrAboveThresholdAndFiresBelow() async {
        // Default threshold is 0.35: even with an unknown-hours deli in the top options, a pick
        // at or above the threshold skips Google Places completely.
        let deli = place("Night Deli", .dinner, north: -20, subtype: "Deli")
        let atThreshold = [option(cornerBar, 0.35), option(deli, 0.12)]
        let aboveThreshold = [option(cornerBar, 0.37), option(deli, 0.12)]
        let belowThreshold = [option(cornerBar, 0.34), option(deli, 0.12)]

        XCTAssertEqual(DeepvisionEnrichmentGate.enrichmentConfidenceThreshold, 0.35, accuracy: 0.0001)
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.35), options: atThreshold))
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.37), options: aboveThreshold))
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.34), options: belowThreshold), .noHours)

        // Configurable threshold: lowering it to 0.50 skips a 0.55 close call; raising to 0.60 allows it.
        let closeOptions = [option(cornerBar, 0.55), option(secondBar, 0.40)]
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.likely, 0.55), options: closeOptions,
                                                     confidenceThreshold: 0.50))
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(.likely, 0.55), options: closeOptions,
                                                       confidenceThreshold: 0.60), .closeCall)

        // End-to-end with SupabasePlaceEnrichmentProvider: 0 calls above threshold, 1 call below.
        let provider = SupabasePlaceEnrichmentProvider { _ in
            Data(#"{"results":[{"index":0,"found":true,"open_hours":{"spans":[{"opens":1080,"closes":1560}]}}]}"#.utf8)
        }
        let skipAsk = PlaceEnrichmentAsk(stopKey: "above", verdict: verdict(.ask, 0.37),
                                         options: aboveThreshold, stay: evening)
        XCTAssertFalse(skipAsk.isWorthAsking)
        let skipped = await provider.closerLook(skipAsk)
        XCTAssertTrue(skipped.isEmpty)
        let callsAfterSkip = await provider.callCount
        XCTAssertEqual(callsAfterSkip, 0)

        let fireAsk = PlaceEnrichmentAsk(stopKey: "below", verdict: verdict(.ask, 0.34),
                                         options: belowThreshold, stay: evening)
        XCTAssertTrue(fireAsk.isWorthAsking)
        let enriched = await provider.closerLook(fireAsk)
        XCTAssertEqual(enriched.count, 1)
        let callsAfterFire = await provider.callCount
        XCTAssertEqual(callsAfterFire, 1)
    }

    func testAPlaceWhoseHoursThePhoneCantGuessIsWorthAsking() {
        // A deli keeps any hours: the phone has no idea whether it was open at 10 PM.
        let deli = place("Night Deli", .dinner, north: -20, subtype: "Deli")
        XCTAssertEqual(PlaceKind.read(name: deli.name, category: deli.category, subtype: deli.subtype), .quickBite)
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.34),
                                                       options: [option(cornerBar, 0.34), option(deli, 0.12)]), .noHours)
        // A hotel never closes: nothing to learn.
        let hotel = place("Grand Hotel", .other, north: -20, subtype: "Hotel")
        XCTAssertEqual(PlaceKind.read(name: hotel.name, category: hotel.category, subtype: hotel.subtype), .hotel)
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.34),
                                                     options: [option(cornerBar, 0.34), option(hotel, 0.12)]))
        // And a sure pick is still never asked about, whatever is next to it.
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.confident, 0.8),
                                                     options: [option(cornerBar, 0.8), option(deli, 0.1)]))
    }

    func testNoVerdictOrNoConfidenceIsWorthAsking() {
        let options = [option(cornerBar, 0.9), option(secondBar, 0.05)]
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: nil, options: options), .noConfidence)
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.3),
                                                       options: [option(cornerBar, nil), option(secondBar, 0.05)]), .noConfidence)
    }

    func testAPlaceOnlyTheCalendarNamesIsNotWorthAsking() {
        // No photos to weigh: the scorer never ran, so listed hours would change nothing.
        let options = [option(cornerBar, nil, score: nil), option(secondBar, nil, score: nil)]
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: DeepvisionVerdict.planned(witnessed: false), options: options))
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: nil, options: options))
    }

    func testARideOrNoPlacesIsNotWorthAsking() {
        let options = [option(cornerBar, 0.3), option(secondBar, 0.28)]
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.3, transitDoubt: true), options: options),
                     "hours don't say whether a cab stopped")
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.3), options: [DeepvisionOption<ImportPlace>]()))
    }

    func testAtMostThreePlacesAndNeverSomeonesPlace() {
        let five = (0..<5).map { place("Bar \($0)", north: Double($0) * 10) }
        let options = five.enumerated().map { i, p in option(p, 0.2 - Double(i) * 0.01) }
        XCTAssertEqual(DeepvisionEnrichmentGate.places(verdict: verdict(.ask, 0.2), options: options).map(\.name),
                       ["Bar 0", "Bar 1", "Bar 2"])
        XCTAssertEqual(PlaceEnrichmentAsk(stopKey: "s", places: five.map { PlaceEnrichmentRequest($0) }, stay: evening).places.count, 3)

        // Someone's home is never sent anywhere, and neither is a place with no name.
        let home = place("Sam's place", north: 5, subtype: PrivatePlace.subtype)
        let blank = place("  ", north: 6)
        let mixed = [option(cornerBar, 0.3), option(home, 0.28), option(blank, 0.2)]
        XCTAssertEqual(DeepvisionEnrichmentGate.places(verdict: verdict(.ask, 0.3), options: mixed).map(\.name), ["Corner Bar"])
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(.ask, 0.3), options: [option(home, 0.3)]))
        // When the pick is someone's home, nothing is asked about what's around it either.
        XCTAssertEqual(DeepvisionEnrichmentGate.places(verdict: verdict(.ask, 0.3),
                                                       options: [option(home, 0.3), option(cornerBar, 0.28)]), [])
    }

    func testAStopsKeyIsAboutWhereAndWhen() {
        let key = PlaceEnrichmentAsk.stopKey(latitude: 40.72912, longitude: -74.00098, arrival: at(22, 5))
        XCTAssertEqual(key, PlaceEnrichmentAsk.stopKey(latitude: 40.72914, longitude: -74.00102, arrival: at(22, 40)),
                       "the same stop read again a moment later")
        XCTAssertNotEqual(key, PlaceEnrichmentAsk.stopKey(latitude: 40.72912, longitude: -74.00098, arrival: at(23, 5)))
        XCTAssertNotEqual(key, PlaceEnrichmentAsk.stopKey(latitude: 40.73912, longitude: -74.00098, arrival: at(22, 5)))
        XCTAssertTrue(key.hasPrefix("40.729,-74.001@"), key)
        XCTAssertTrue(PlaceEnrichmentAsk.stopKey(latitude: nil, longitude: nil, arrival: at(22)).hasPrefix("nowhere@"))
    }

    // MARK: The question

    func testTheQuestionIsUpToThreeNamesAndPinsAndNothingElse() throws {
        let places = [cornerBar, secondBar, thirdBar, place("Fourth Bar", north: 60)].map { PlaceEnrichmentRequest($0) }
        let query = PlaceEnrichmentQuery(places)
        XCTAssertEqual(query.candidates.map(\.name), ["Corner Bar", "Second Bar", "Third Bar"])

        let body = query.body
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        XCTAssertEqual(Array(body.keys), ["candidates"])
        let sent = try XCTUnwrap(body["candidates"] as? [[String: Any]])
        XCTAssertEqual(sent.count, 3)
        for candidate in sent {
            XCTAssertEqual(Set(candidate.keys), ["name", "lat", "lng"], "no time, no photos, nothing about the phone")
        }
        XCTAssertEqual(sent[0]["name"] as? String, "Corner Bar")
        XCTAssertEqual(try XCTUnwrap(sent[0]["lat"] as? Double), cornerBar.latitude, accuracy: 0.000_01)
        XCTAssertEqual(try XCTUnwrap(sent[0]["lng"] as? Double), cornerBar.longitude, accuracy: 0.000_01)

        // Tidied: one line, clipped, and a place off the map is left out.
        let odd = PlaceEnrichmentQuery([
            PlaceEnrichmentRequest(name: "  Corner\nBar ", category: .drinks, latitude: 40.1234567, longitude: -74.7654321),
            PlaceEnrichmentRequest(name: String(repeating: "x", count: 300), category: .drinks, latitude: 40, longitude: -74),
            PlaceEnrichmentRequest(name: "Nowhere Bar", category: .drinks, latitude: .nan, longitude: -74),
        ])
        XCTAssertEqual(odd.candidates.count, 2)
        XCTAssertEqual(odd.candidates[0], PlaceEnrichmentQuery.Candidate(name: "Corner Bar", latitude: 40.12346, longitude: -74.76543))
        XCTAssertEqual(odd.candidates[1].name.count, 120)
        XCTAssertTrue(PlaceEnrichmentQuery([]).candidates.isEmpty)
    }

    func testTheSamePlacesGiveTheSameKeyWhateverTheirOrder() {
        let one = PlaceEnrichmentQuery([cornerBar, secondBar].map { PlaceEnrichmentRequest($0) })
        let other = PlaceEnrichmentQuery([secondBar, cornerBar].map { PlaceEnrichmentRequest($0) })
        XCTAssertEqual(one.key, other.key)
        XCTAssertEqual(one.key, "corner bar|40.729|-74.001;second bar|40.729|-74.001")
        XCTAssertNotEqual(one.key, PlaceEnrichmentQuery([cornerBar, thirdBar].map { PlaceEnrichmentRequest($0) }).key)
    }

    // MARK: The answer

    func testAnAnswerBecomesListedHoursUnderEachPlacesOwnName() throws {
        let query = PlaceEnrichmentQuery([cornerBar, secondBar, thirdBar].map { PlaceEnrichmentRequest($0) })
        // The server's answer: a place's Google ID and its hour windows, nothing else of
        // Google's (no type, no rating). The first row has more, as an earlier draft of the
        // server sent it: whatever else is there is ignored, never read or kept.
        let json = """
        {"results": [
          {"index": 0, "name": "Corner Bar", "lat": 1, "lng": 2, "cached": true, "found": true, "place_id": "p0",
           "primary_type": "bar", "rating": 4.4, "user_rating_count": 312,
           "open_hours": {"spans": [{"weekday": 7, "opens": 1020, "closes": 1560}, {"weekday": null, "opens": 600, "closes": 900}]}},
          {"index": 1, "name": "Second Bar", "lat": 1, "lng": 2, "cached": false, "found": false, "place_id": null,
           "open_hours": null},
          {"index": 2, "name": "Third Bar", "lat": 1, "lng": 2, "cached": false, "found": true, "place_id": "p2",
           "open_hours": null},
          {"index": 7, "name": "Out Of Range", "found": true, "open_hours": {"spans": [{"weekday": 1, "opens": 0, "closes": 60}]}},
          {"index": 0, "name": "Twice", "found": true, "open_hours": {"spans": [{"weekday": 1, "opens": 0, "closes": 60}]}}
        ], "capped": false, "fallback": false, "reason": null}
        """
        let answer = try XCTUnwrap(PlaceEnrichmentAnswer.decoding(Data(json.utf8), for: query))
        XCTAssertFalse(answer.capped)
        XCTAssertFalse(answer.fallback)
        XCTAssertNil(answer.reason)
        XCTAssertEqual(answer.enrichments.count, 1, "only a place with listed hours: the rest keep the phone's own guess")
        let listed = try XCTUnwrap(answer.enrichments.first)
        XCTAssertEqual(listed.name, "Corner Bar")
        XCTAssertEqual(listed.latitude, query.candidates[0].latitude, "the place's own pin, as asked: the scorer finds it by that")
        XCTAssertTrue(listed.isAbout(name: cornerBar.name, latitude: cornerBar.latitude, longitude: cornerBar.longitude))
        XCTAssertEqual(listed.hours, PlaceHours([PlaceHours.Span(weekday: 7, opens: 1020, closes: 1560),
                                                 PlaceHours.Span(weekday: nil, opens: 600, closes: 900)], source: .listed))
        XCTAssertTrue(listed.popularity.isEmpty, "Google lists no busy hours: none are made up")
        // Saturday 10 PM: open. Sunday 1:30 AM: still Saturday's span. Sunday 3 AM: closed.
        XCTAssertTrue(try XCTUnwrap(listed.hours).isOpen(at: at(22), calendar: cal))
        XCTAssertTrue(try XCTUnwrap(listed.hours).isOpen(at: at(1, 30), calendar: cal))
        XCTAssertFalse(try XCTUnwrap(listed.hours).isOpen(at: at(3), calendar: cal))
    }

    func testHoursThatMakeNoSenseAreLeftOut() throws {
        let query = PlaceEnrichmentQuery([PlaceEnrichmentRequest(cornerBar)])
        func spans(_ text: String) -> PlaceEnrichmentAnswer? {
            PlaceEnrichmentAnswer.decoding(Data("""
            {"results": [{"index": 0, "found": true, "open_hours": {"spans": [\(text)]}}], "capped": false, "fallback": false}
            """.utf8), for: query)
        }
        for bad in ["{\"weekday\": 8, \"opens\": 0, \"closes\": 60}", "{\"weekday\": 1, \"opens\": -5, \"closes\": 60}",
                    "{\"weekday\": 1, \"opens\": 600, \"closes\": 600}", "{\"weekday\": 1, \"opens\": 1500, \"closes\": 1600}",
                    "{\"weekday\": 1, \"opens\": 0, \"closes\": 5000}", ""] {
            XCTAssertEqual(try XCTUnwrap(spans(bad), bad).enrichments, [], bad)
        }
        XCTAssertEqual(spans("{\"weekday\": 1, \"opens\": 0, \"closes\": 60}")?.enrichments.count, 1)
    }

    func testCappedAndFallbackAreRead() throws {
        let query = PlaceEnrichmentQuery([PlaceEnrichmentRequest(cornerBar)])
        let capped = try XCTUnwrap(PlaceEnrichmentAnswer.decoding(Data(reply(capped: true, fallback: true,
                                                                             reason: "monthly_cap_reached").utf8), for: query))
        XCTAssertEqual(capped, PlaceEnrichmentAnswer(enrichments: [], capped: true, fallback: true, reason: "monthly_cap_reached"))
        let unset = try XCTUnwrap(PlaceEnrichmentAnswer.decoding(Data(reply(fallback: true, reason: "missing_key").utf8), for: query))
        XCTAssertEqual(unset, PlaceEnrichmentAnswer(enrichments: [], capped: false, fallback: true, reason: "missing_key"))
    }

    func testAnythingButAReplyIsNoAnswer() {
        let query = PlaceEnrichmentQuery([PlaceEnrichmentRequest(cornerBar)])
        for text in ["", "<html>502 Bad Gateway</html>", "{\"error\": \"Unauthorized\"}", "[]", "null",
                     "{\"results\": \"none\", \"capped\": false}", "{\"results\": [{\"index\": \"zero\"}]}"] {
            XCTAssertNil(PlaceEnrichmentAnswer.decoding(Data(text.utf8), for: query), text)
        }
    }

    // MARK: The provider: when it calls

    func testAConfidentStopMakesNoCall() async {
        let server = Server(.answer(reply([0: (11, 26)])))
        let asker = provider(server)
        for decision in [DeepvisionVerdict.Decision.locked, .confident] {
            let ask = PlaceEnrichmentAsk(stopKey: "sure-\(decision)", verdict: verdict(decision, 0.9),
                                         options: [option(cornerBar, 0.5), option(secondBar, 0.45)], stay: evening)
            let listed = await asker.closerLook(ask)
            XCTAssertEqual(listed, [])
        }
        XCTAssertEqual(server.calls, 0, "a stop Deepvision is sure of never reaches the server")
        let made = await asker.callCount
        XCTAssertEqual(made, 0)
    }

    func testTheFirstLookIsOnThePhoneAndNeverCalls() async {
        let server = Server(.answer(reply([0: (11, 26)])))
        let asker = provider(server)
        let requests = [cornerBar, secondBar, place("Grand Hotel", .other, subtype: "Hotel")].map { PlaceEnrichmentRequest($0) }
        let usual = await asker.enrichments(for: requests, during: evening)
        XCTAssertEqual(usual, DeepvisionPlaceEnricher.onDevice(requests), "the hours a kind of place usually keeps")
        XCTAssertEqual(usual.map(\.hours?.source), [.typical, .typical])
        XCTAssertEqual(server.calls, 0)
    }

    func testAnUnsureStopMakesOneCallAboutThreePlacesAtMost() async throws {
        let server = Server(.answer(reply([0: (11, 20), 1: (17, 26)])))
        let asker = provider(server)
        let five = (0..<5).map { place("Bar \($0)", north: Double($0) * 10) }
        let listed = await asker.closerLook(closeCall(places: five))
        XCTAssertEqual(server.calls, 1)
        let query = try XCTUnwrap(server.queries.first)
        XCTAssertEqual(query.candidates.map(\.name), ["Bar 0", "Bar 1", "Bar 2"], "the top three, best first")
        XCTAssertEqual(listed.map(\.name), ["Bar 0", "Bar 1"])
        XCTAssertEqual(listed.map(\.hours?.source), [.listed, .listed])
        let made = await asker.callCount
        XCTAssertEqual(made, 1)
        let stopped = await asker.stopped
        XCTAssertNil(stopped)
    }

    func testTheSameStopAskedAgainIsNotCalledAgain() async {
        let server = Server(.answer(reply([0: (11, 20)])))
        let asker = provider(server)
        let first = await asker.closerLook(closeCall())
        // A screen drawn again, a second pass over the night: as often as you like.
        for _ in 0..<10 {
            let again = await asker.closerLook(closeCall())
            XCTAssertEqual(again, first)
        }
        XCTAssertEqual(server.calls, 1)

        // The same places under another stop's key (the other photo flow looking at the same night).
        let sameplaces = await asker.closerLook(closeCall("stop-read-again"))
        XCTAssertEqual(sameplaces, first)
        // The same stop with its places in another order, or with different ones: still one call a stop.
        let reordered = await asker.closerLook(closeCall(places: [secondBar, cornerBar]))
        XCTAssertEqual(reordered, first)
        let reshuffled = await asker.closerLook(closeCall(places: [cornerBar, thirdBar]))
        XCTAssertEqual(reshuffled, first)
        XCTAssertEqual(server.calls, 1)

        // Another stop is another call.
        _ = await asker.closerLook(closeCall("stop-2", places: [thirdBar, place("Fourth Bar", north: 60)]))
        XCTAssertEqual(server.calls, 2)
    }

    func testManyAsksAtOnceForOneStopAreOneCall() async {
        let server = Server(.slow(0.2, reply([0: (11, 20)])))
        let asker = provider(server)
        let ask = closeCall()
        let answers = await withTaskGroup(of: [PlaceEnrichment].self) { group -> [[PlaceEnrichment]] in
            for _ in 0..<20 { group.addTask { await asker.closerLook(ask) } }
            var all: [[PlaceEnrichment]] = []
            for await answer in group { all.append(answer) }
            return all
        }
        XCTAssertEqual(server.calls, 1, "the ones that arrive while it's in the air wait for it")
        XCTAssertEqual(answers.count, 20)
        XCTAssertTrue(answers.allSatisfy { $0.map(\.name) == ["Corner Bar"] })
    }

    // MARK: The provider: falling back

    func testCappedFallsBackAndStopsAskingForTheSession() async {
        // The month's budget is spent. What was cached still comes back with it.
        let server = Server(.answer(reply([1: (17, 26)], capped: true, fallback: true, reason: "monthly_cap_reached")))
        let asker = provider(server)
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed.map(\.name), ["Second Bar"], "the cached one is still used")
        XCTAssertEqual(server.calls, 1)
        let stopped = await asker.stopped
        XCTAssertEqual(stopped, .capped("monthly_cap_reached"))

        // Every other unsure stop for the rest of the session: no call, the phone's own guess.
        server.now(.answer(reply([0: (11, 20)])))
        for i in 2...6 {
            let later = await asker.closerLook(closeCall("stop-\(i)", places: [place("Bar \(i)"), place("Pub \(i)", north: 30)]))
            XCTAssertEqual(later, [])
        }
        XCTAssertEqual(server.calls, 1, "capped: nothing more is asked")
        let made = await asker.callCount
        XCTAssertEqual(made, 1)
    }

    func testTheDailyCapStopsTheSessionToo() async {
        let server = Server(.answer(reply(capped: true, fallback: true, reason: "user_daily_cap_reached")))
        let asker = provider(server)
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed, [])
        _ = await asker.closerLook(closeCall("stop-2", places: [thirdBar, secondBar]))
        XCTAssertEqual(server.calls, 1)
        let stopped = await asker.stopped
        XCTAssertEqual(stopped, .capped("user_daily_cap_reached"))
    }

    func testMissingKeyFallsBackAndStopsAskingForTheSession() async {
        for reason in ["missing_key", "quota_unavailable"] {
            let server = Server(.answer(reply(fallback: true, reason: reason)))
            let asker = provider(server)
            let listed = await asker.closerLook(closeCall())
            XCTAssertEqual(listed, [], reason)
            _ = await asker.closerLook(closeCall("stop-2", places: [thirdBar, secondBar]))
            XCTAssertEqual(server.calls, 1, "the server isn't set up: no point asking again")
            let stopped = await asker.stopped
            XCTAssertEqual(stopped, .notSetUp(reason))
        }
    }

    func testOnePlaceGoogleCouldntAnswerForDoesNotStopTheSession() async {
        let server = Server(.answer(reply([0: (11, 20)], fallback: true, reason: "provider_error")))
        let asker = provider(server)
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed.map(\.name), ["Corner Bar"])
        _ = await asker.closerLook(closeCall("stop-2", places: [thirdBar, secondBar]))
        XCTAssertEqual(server.calls, 2)
        let stopped = await asker.stopped
        XCTAssertNil(stopped)
    }

    func testATimeoutFallsBackInTime() async {
        // The server takes 5 seconds; the guess waits a fraction of one.
        let server = Server(.slow(5, reply([0: (11, 20)])))
        let asker = provider(server, timeout: 0.15)
        let started = Date()
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed, [])
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "never waits for a slow answer")
        // And the stop that timed out is not asked about again.
        let again = await asker.closerLook(closeCall())
        XCTAssertEqual(again, [])
        XCTAssertEqual(server.calls, 1)
    }

    func testATimeoutDoesNotWaitForACallThatWontCancel() async {
        let server = Server(.stuck(1.5, reply([0: (11, 20)])))
        let asker = provider(server, timeout: 0.1)
        let started = Date()
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed, [])
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testTheTimeoutIsShort() {
        XCTAssertEqual(SupabasePlaceEnrichmentProvider.timeout, 2.5)
    }

    func testAnErrorFallsBackAndIsNotTriedAgain() async {
        let server = Server(.fail)
        let asker = provider(server)
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed, [])
        for _ in 0..<5 {
            let again = await asker.closerLook(closeCall())
            XCTAssertEqual(again, [])
        }
        XCTAssertEqual(server.calls, 1, "one call per stop, even when it failed")
        let stopped = await asker.stopped
        XCTAssertNil(stopped, "one failure isn't a pattern")
    }

    func testFailuresInARowStopTheSession() async {
        // Offline, or the function isn't deployed: after two stops came to nothing, stop trying.
        let server = Server(.fail)
        let asker = provider(server)
        for i in 1...6 {
            let listed = await asker.closerLook(closeCall("stop-\(i)", places: [place("Bar \(i)"), place("Pub \(i)", north: 30)]))
            XCTAssertEqual(listed, [])
        }
        XCTAssertEqual(server.calls, SupabasePlaceEnrichmentProvider.maxFailures)
        XCTAssertEqual(SupabasePlaceEnrichmentProvider.maxFailures, 2)
        let stopped = await asker.stopped
        XCTAssertEqual(stopped, .failing)
    }

    func testAGoodAnswerBetweenFailuresStartsTheCountAgain() async {
        let server = Server(.fail)
        let asker = provider(server)
        func ask(_ i: Int) async { _ = await asker.closerLook(closeCall("stop-\(i)", places: [place("Bar \(i)"), place("Pub \(i)", north: 30)])) }
        await ask(1)
        server.now(.answer(reply([0: (11, 20)])))
        await ask(2)
        server.now(.fail)
        await ask(3)
        let stopped = await asker.stopped
        XCTAssertNil(stopped, "fail, fine, fail: never two in a row")
        server.now(.answer("<html>502 Bad Gateway</html>"))
        await ask(4)
        let after = await asker.stopped
        XCTAssertEqual(after, .failing, "a reply that isn't one counts as a failure")
        XCTAssertEqual(server.calls, 4)
    }

    func testLoggingOutStartsANewSession() async {
        let server = Server(.answer(reply(capped: true, fallback: true, reason: "user_daily_cap_reached")))
        let asker = provider(server)
        _ = await asker.closerLook(closeCall())
        await asker.reset()
        let stopped = await asker.stopped
        XCTAssertNil(stopped)
        server.now(.answer(reply([0: (11, 20)])))
        let listed = await asker.closerLook(closeCall())
        XCTAssertEqual(listed.map(\.name), ["Corner Bar"], "the next account has its own day")
        XCTAssertEqual(server.calls, 2)
    }

    func testAProviderOnThePhoneHasNoCloserLook() async {
        let onPhone: PlaceEnrichmentProvider = DeepvisionPlaceEnricher()
        let listed = await onPhone.closerLook(closeCall())
        XCTAssertEqual(listed, [])
    }

    // MARK: Through the scorer, as the app does it

    /// Three photos over an hour among four bars: a first guess with the phone's own hours, a
    /// closer look when that's unsure, and a second guess with whatever came back.
    private func guess(with asker: PlaceEnrichmentProvider, places: [ImportPlace]? = nil,
                       photoText: [[String]] = []) async throws -> (first: DeepvisionNight.Resolved, final: DeepvisionNight.Resolved) {
        let photos = [22, 22, 23].enumerated().map { i, hour in
            ImportPhoto(id: "p\(i)", takenAt: at(hour, i * 20 % 60), latitude: barSpot.lat, longitude: barSpot.lon, accuracy: 15)
        }
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos, timeZone: newYork).first)
        let venues = (places ?? [cornerBar, secondBar, sideBar, backBar]).map { DeepvisionVenue($0) }
        let request = DeepvisionNight.enrichmentRequest(for: stop, candidates: venues)
        let usual = await asker.enrichments(for: request.places, during: request.stay)
        let first = DeepvisionNight.resolve(stop, candidates: venues, photoText: photoText, enrichments: usual)
        let ask = DeepvisionNight.closerLookAsk(for: first)
        let listed = ask.isWorthAsking ? await asker.closerLook(ask) : []
        guard !listed.isEmpty else { return (first, first) }
        return (first, DeepvisionNight.resolve(stop, candidates: venues, photoText: photoText, enrichments: listed + usual))
    }

    private var sideBar: ImportPlace { place("Side Bar", north: 14) }
    private var backBar: ImportPlace { place("Back Bar", north: -16) }

    func testAnUnsureStopIsSettledByListedHours() async throws {
        // The nearest bar shut at 8; the next was open until 2.
        let server = Server(.answer(reply([0: (11, 20), 1: (17, 26)])))
        let asker = provider(server)
        let (first, final) = try await guess(with: asker)
        XCTAssertEqual(first.venue?.name, "Corner Bar", "the nearest of the bars")
        XCTAssertTrue(first.verdict.isUnsure, "four bars a few doors apart: \(first.verdict)")
        XCTAssertEqual(server.calls, 1)
        XCTAssertEqual(server.queries.first?.candidates.map(\.name), ["Corner Bar", "Second Bar", "Side Bar"])
        XCTAssertEqual(final.venue?.name, "Second Bar", "the one that was open")
        XCTAssertTrue(final.verdict.fired.contains(.hours))
    }

    func testASureStopGoesThroughTheWholePathWithoutACall() async throws {
        // The sign in the photos names the bar: nothing to ask.
        let server = Server(.answer(reply([0: (11, 20), 1: (17, 26)])))
        let asker = provider(server)
        let (first, final) = try await guess(with: asker, photoText: [["CORNER BAR", "Cocktails"]])
        XCTAssertFalse(first.verdict.isUnsure, "\(first.verdict)")
        XCTAssertFalse(DeepvisionNight.closerLookAsk(for: first).isWorthAsking)
        XCTAssertEqual(server.calls, 0, "a confident stop makes zero calls")
        XCTAssertEqual(final, first)
    }

    func testCappedOfflineOrUnsetTheGuessIsThePhonesOwn() async throws {
        let onPhone = try await guess(with: DeepvisionPlaceEnricher())
        let modes: [Server.Mode] = [
            .answer(reply(capped: true, fallback: true, reason: "monthly_cap_reached")),
            .answer(reply(fallback: true, reason: "missing_key")),
            .fail,
            .slow(5, reply([0: (11, 20), 1: (17, 26)])),
            .answer("not a reply"),
        ]
        for mode in modes {
            let server = Server(mode)
            let (first, final) = try await guess(with: provider(server, timeout: 0.15))
            XCTAssertEqual(server.calls, 1)
            XCTAssertEqual(final, first, "nothing came back: the first guess stands")
            XCTAssertEqual(final, onPhone.final, "exactly what the phone works out with no provider at all")
            XCTAssertEqual(final.signals.enrichments.map(\.hours?.source), [.typical, .typical, .typical, .typical])
        }
    }

    func testTheSameNightReadAgainAsksNothingNew() async throws {
        let server = Server(.answer(reply([0: (11, 20), 1: (17, 26)])))
        let asker = provider(server)
        let once = try await guess(with: asker)
        for _ in 0..<4 {
            let again = try await guess(with: asker)
            XCTAssertEqual(again.final, once.final, "and the answer is the same each time")
        }
        XCTAssertEqual(server.calls, 1)
    }
}
