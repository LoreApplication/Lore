import XCTest
@testable import LoreCore

/// Deepvision V4 on the nights that are hardest to read: a dense New York block, a phone whose
/// location wanders between tall buildings, photos with no location, someone's apartment, a night
/// that starts with a matinee, and two bars at one address. Then the numbers that decide when
/// Google Places is asked. Made-up places on a made-up block: nothing is read or sent.
final class DeepvisionV4StressTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    /// Saturday Dec 5, 2026. Hours before noon are the 6th.
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }

    private typealias Spot = (lat: Double, lon: Double)
    private let block: Spot = (40.7290, -74.0010)
    private func move(_ s: Spot, north: Double, east: Double) -> Spot {
        (s.lat + north / 111_320, s.lon + east / (111_320 * cos(s.lat * .pi / 180)))
    }
    private func venue(_ name: String, _ category: LoreCore.Category = .drinks, _ subtype: String? = nil, near s: Spot? = nil,
                       north: Double = 0, east: Double = 0) -> DeepvisionVenue {
        let p = move(s ?? block, north: north, east: east)
        return DeepvisionVenue(ImportPlace(name: name, category: category, subtype: subtype, area: "New York, NY",
                                           latitude: p.lat, longitude: p.lon))
    }
    private func photos(_ prefix: String, near s: Spot? = nil, _ times: [Date], accuracy: Double = 12,
                        altitude: Double? = nil) -> [ImportPhoto] {
        times.enumerated().map { i, t in
            ImportPhoto(id: "\(prefix)\(i)", takenAt: t, latitude: (s ?? block).lat, longitude: (s ?? block).lon,
                        accuracy: accuracy, altitude: altitude.map { PhotoAltitude(meters: $0, accuracy: 3) })
        }
    }

    /// The same made-up numbers every run.
    private struct Dice {
        var state: UInt64
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 33) / Double(UInt64(1) << 31)
        }
        mutating func next(in range: ClosedRange<Double>) -> Double {
            range.lowerBound + next() * (range.upperBound - range.lowerBound)
        }
    }

    /// Counts what Google Places would have been asked, the way the app decides it.
    private func googleCalls(_ resolved: [DeepvisionNight.Resolved]) -> Int {
        resolved.filter { DeepvisionNight.closerLookAsk(for: $0).isWorthAsking }.count
    }
    private func reason(_ r: DeepvisionNight.Resolved) -> DeepvisionEnrichmentGate.Reason? {
        DeepvisionEnrichmentGate.reason(verdict: r.verdict, options: r.topOptions.map {
            DeepvisionOption(place: $0.venue.place, distance: $0.distance, score: $0.score, confidence: $0.confidence)
        })
    }
    private func top3(_ r: DeepvisionNight.Resolved) -> [String] { r.topOptions.map(\.venue.name) }

    // MARK: 1. Dense blocks

    /// Fifteen listings within 25 m, only some of them open at 10 PM on a Saturday.
    private func denseBlock() -> [DeepvisionVenue] {
        [venue("Copper Still", north: 6, east: 4), venue("Night Owl", north: -9, east: 5),
         venue("Little Ghost", north: 10, east: -9), venue("Halyard Room", north: -14, east: -12),
         venue("Marlow Street Tavern", north: 20, east: 10),
         venue("Osteria Lena", .dinner, north: -4, east: -7), venue("Pho Corner", .dinner, north: 12, east: 14),
         venue("Golden Slice", .dinner, north: -18, east: 8),
         venue("Daybreak Coffee", .coffee, north: 2, east: -3), venue("Second Cup Cafe", .coffee, north: 8, east: 16),
         venue("Hart Realty Management", .other, north: 0, east: 1), venue("Block Dental", .other, north: 3, east: -2),
         venue("Sunrise Pharmacy", .other, north: -2, east: 2), venue("Main Street Bank", .other, north: 5, east: 5),
         venue("Bleecker Dry Cleaners", .other, north: -6, east: 0)]
    }

    func testTheTrueBarIsInTheTopThreeOnADenseBlock() throws {
        for (i, truth) in ["Copper Still", "Night Owl", "Little Ghost"].enumerated() {
            let bars = denseBlock()
            let bar = try XCTUnwrap(bars.first { $0.name == truth })
            let stop = try XCTUnwrap(DeepvisionNight.stops(
                photos: photos("p", near: (bar.latitude, bar.longitude), [at(22), at(22, 20), at(22, 50)], accuracy: 10),
                timeZone: newYork).first, "\(i)")
            let r = DeepvisionNight.resolve(stop, candidates: bars)
            XCTAssertTrue(top3(r).contains(truth), "\(truth): \(top3(r))")
            XCTAssertTrue(r.verdict.isUnsure, "the location alone can't settle a block like this: \(r.verdict)")
        }
    }

    /// Two hundred made-up blocks: the true bar somewhere among a dozen places within 25 m, the
    /// phone up to 10 m off.
    func testTopThreeRecallHoldsAcrossManyDenseBlocks() throws {
        var dice = Dice(state: 4)
        var first = 0, three = 0
        let rounds = 200
        for round in 0..<rounds {
            var places = (0..<4).map { venue("Bar \($0)", north: dice.next(in: -17...17), east: dice.next(in: -17...17)) }
            places += (0..<3).map { venue("Kitchen \($0)", .dinner, north: dice.next(in: -17...17), east: dice.next(in: -17...17)) }
            places += (0..<2).map { venue("Beans \($0)", .coffee, north: dice.next(in: -17...17), east: dice.next(in: -17...17)) }
            places += (0..<3).map { venue("Shop \($0)", .other, north: dice.next(in: -17...17), east: dice.next(in: -17...17)) }
            let truth = places[round % 4]
            let phone = move((truth.latitude, truth.longitude), north: dice.next(in: -7...7), east: dice.next(in: -7...7))
            let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("p", near: phone, [at(22), at(22, 30)]),
                                                           timeZone: newYork).first)
            let r = DeepvisionNight.resolve(stop, candidates: places)
            first += r.venue?.name == truth.name ? 1 : 0
            three += top3(r).contains(truth.name) ? 1 : 0
        }
        XCTAssertGreaterThanOrEqual(Double(three) / Double(rounds), 0.95, "top-3 \(three) of \(rounds)")
        XCTAssertGreaterThan(three, first, "the picker earns its place: one tap fixes what the guess missed")
    }

    func testOnlyGenuineAmbiguityIsACloseCall() throws {
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("p", [at(22), at(22, 20), at(22, 50)]),
                                                       timeZone: newYork).first)
        let tied = [venue("Bar A", north: 12), venue("Bar B", north: -13), venue("Bar C", east: 14), venue("Bar D", east: -15)]
        let tangle = DeepvisionNight.resolve(stop, candidates: tied)
        XCTAssertEqual(reason(tangle), .closeCall, "four bars a few steps apart")
        XCTAssertEqual(DeepvisionNight.closerLookAsk(for: tangle).places.count, 3, "its top three, never the block")

        // Two neck and neck: unsure, so the card asks. Each is surer than the gate, so Google isn't.
        let pair = DeepvisionNight.resolve(stop, candidates: Array(tied.prefix(2)))
        XCTAssertTrue(pair.verdict.isUnsure)
        XCTAssertNil(reason(pair))

        // One bar at the pin with shops around it isn't ambiguous, however many shops there are.
        let clear = DeepvisionNight.resolve(stop, candidates: [venue("Bar A", north: 3)]
            + (0..<12).map { venue("Shop \($0)", .other, north: Double($0) - 6, east: 4) })
        XCTAssertEqual(clear.venue?.name, "Bar A")
        XCTAssertNil(reason(clear))

        // A sign settles the tangle.
        let signed = DeepvisionNight.resolve(stop, candidates: tied + [venue("Copper Still", north: 16)],
                                             photoText: [["COPPER STILL", "COCKTAILS"]])
        XCTAssertEqual(signed.venue?.name, "Copper Still")
        XCTAssertNil(reason(signed))
    }

    // MARK: 2. A location that wanders

    /// Eight photos at one bar, each fix 15 to 60 m off in any direction: one stop, not several,
    /// with the bar among its choices though the nearest others are 45 m away.
    func testScatteredFixesAreOneStopWithTheTrueBarOnOffer() throws {
        var dice = Dice(state: 15)
        var three = 0, split = 0
        let rounds = 100
        for _ in 0..<rounds {
            let taken = (0..<8).map { i -> ImportPhoto in
                let off = dice.next(in: 15...60), angle = dice.next(in: 0...(2 * .pi))
                let p = move(block, north: off * cos(angle), east: off * sin(angle))
                return ImportPhoto(id: "p\(i)", takenAt: at(22, i * 6), latitude: p.lat, longitude: p.lon, accuracy: off)
            }
            let stops = DeepvisionNight.stops(photos: taken, timeZone: newYork)
            split += stops.count == 1 ? 0 : 1
            let stop = try XCTUnwrap(stops.max { $0.photoIds.count < $1.photoIds.count })
            let r = DeepvisionNight.resolve(stop, candidates: [
                venue("Copper Still"), venue("Night Owl", north: 45), venue("Little Ghost", east: 48),
                venue("Halyard Room", north: -50), venue("Marlow Street Tavern", east: -55),
            ])
            three += top3(r).contains("Copper Still") ? 1 : 0
        }
        XCTAssertEqual(split, 0)
        XCTAssertGreaterThanOrEqual(three, 95)
    }

    /// The worse the fixes, the less sure the guess.
    func testVagueFixesAreNeverSurerThanSharpOnes() throws {
        let around = [venue("Copper Still", north: 4), venue("Night Owl", north: 45), venue("Little Ghost", east: -50)]
        let sureness = try [15.0, 30, 45, 60].map { accuracy -> Double in
            let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("p", [at(22), at(22, 30)], accuracy: accuracy),
                                                           timeZone: newYork).first)
            let r = DeepvisionNight.resolve(stop, candidates: around)
            XCTAssertEqual(r.venue?.name, "Copper Still", "\(accuracy) m")
            return r.verdict.confidence
        }
        XCTAssertEqual(sureness, sureness.sorted(by: >), "\(sureness)")
    }

    // MARK: 3. Photos with no location

    private func withUnlocated(_ unlocated: [(id: String, takenAt: Date)], _ located: [ImportPhoto] = [],
                               config: NightImportConfig = .standard)
        -> (stops: [DeepvisionNight.Stop], outcomes: [PhotoOutcome]) {
        var outcomes: [PhotoOutcome] = []
        let found = DeepvisionNight.stops(photos: located, timeZone: newYork)
        let stops = DeepvisionNight.addingUnlocatedEveningPhotos(unlocated, to: found, outcomes: &outcomes,
                                                                 timeZone: newYork, config: config)
        return (stops, outcomes)
    }

    func testEveningPhotosWithNoLocationAreAHousePartyAndAskNothing() throws {
        let party = withUnlocated([("a", at(20)), ("b", at(20, 40)), ("c", at(21, 30))]).stops
        XCTAssertEqual(party.map(\.photoIds), [["a", "b", "c"]])
        // Even with bars to choose from, nothing says the photos were near them.
        let r = DeepvisionNight.resolve(try XCTUnwrap(party.first), candidates: denseBlock())
        XCTAssertEqual(r.venue?.name, DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertEqual(r.venue?.kind, PrivatePlace.subtype)
        XCTAssertEqual(r.verdict.decision, .ask, "always asked about, never assumed")
        XCTAssertEqual(googleCalls([r]), 0)
        XCTAssertFalse(DeepvisionNight.isWorthACloserRead(r))
    }

    func testUnlocatedPhotosJoinTheStopTheyWereTakenAtOrSplitByTime() {
        let bar = photos("bar", [at(22), at(22, 30)])
        let (stops, outcomes) = withUnlocated([("during", at(22, 10)), ("after", at(23, 10)), ("party", at(19)),
                                               ("late", at(2)), ("noon", at(12, 30))], bar)
        XCTAssertEqual(stops.map(\.photoIds), [["party"], ["bar0", "bar1", "during", "after"], ["late"]])
        XCTAssertEqual(outcomes.first { $0.photoId == "noon" }?.reason, .daytime, "before 2 PM is no part of the night")
        XCTAssertEqual(outcomes.count, 5, "every photo is accounted for")
    }

    func testTwoPartiesWithNoLocationStayTwoStops() {
        let stops = withUnlocated([("a", at(18)), ("b", at(18, 30)), ("c", at(23)), ("d", at(23, 20))]).stops
        let merged = DeepvisionNight.merging(stops.map { DeepvisionNight.resolve($0, candidates: []) })
        XCTAssertEqual(merged.map(\.stop.photoIds), [["a", "b"], ["c", "d"]], "same name, but they could be anywhere")
        XCTAssertEqual(googleCalls(merged), 0)
    }

    // MARK: 4. A home on the map

    private let home: Spot = (40.7180, -73.9570)

    func testPhotosAtAnApartmentAreAHousePartyAndAskNothing() throws {
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("h", near: home, [at(20), at(21), at(21, 45)]),
                                                       timeZone: newYork).first)
        // Nothing near it, and nothing near it but an office and a shop.
        for around in [[], [venue("Hart Realty Management", .other, near: home, north: 4),
                            venue("Sunrise Pharmacy", .other, near: home, north: 30)]] {
            let r = DeepvisionNight.resolve(stop, candidates: around)
            XCTAssertEqual(r.venue?.name, DeepvisionConfig.defaultHousePartyLabel, "\(around.map(\.name))")
            XCTAssertEqual(r.verdict.decision, .ask)
            XCTAssertEqual(googleCalls([r]), 0)
        }
    }

    /// The bars at the end of the block are a guess, not an answer: a house party is offered too,
    /// and Google isn't told about the block a home is on.
    func testBarsDownTheBlockFromAnApartmentAskNothingAndOfferAHouseParty() throws {
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("h", near: home, [at(20), at(21)], accuracy: 30),
                                                       timeZone: newYork).first)
        let r = DeepvisionNight.resolve(stop, candidates: [
            venue("Bar A", near: home, north: 45), venue("Bar B", near: home, north: -46),
            venue("Bar C", near: home, east: 47), venue("Bar D", near: home, east: -48),
        ])
        XCTAssertLessThan(r.verdict.confidence, DeepvisionEnrichmentGate.enrichmentConfidenceThreshold)
        XCTAssertEqual(googleCalls([r]), 0)
        XCTAssertEqual(r.topOptions.last?.venue.kind, PrivatePlace.subtype, "\(top3(r))")
    }

    func testTheLabelIsOneSetting() throws {
        var config = NightImportConfig.standard
        XCTAssertEqual(config.housePartyLabel, DeepvisionConfig.defaultHousePartyLabel)
        XCTAssertEqual(PrivatePlace.defaultName, DeepvisionConfig.defaultHousePartyLabel)
        config.housePartyLabel = "Someone's place"
        let located = try XCTUnwrap(DeepvisionNight.stops(photos: photos("h", near: home, [at(20), at(21)]), timeZone: newYork).first)
        let unlocated = try XCTUnwrap(withUnlocated([("a", at(20))], config: config).stops.first)
        for stop in [located, unlocated] {
            let r = DeepvisionNight.resolve(stop, candidates: [], config: config)
            XCTAssertEqual(r.venue?.name, "Someone's place")
            XCTAssertEqual(r.venue?.kind, PrivatePlace.subtype, "still someone's place, whatever it's called")
            XCTAssertEqual(googleCalls([r]), 0)
        }
    }

    /// The four tied bars and the lone home of the app's own tests (DeepvisionV2AppTests), through
    /// the match the app makes.
    func testTheAppsMatchAsksForATangleAndNeverForAHome() throws {
        let spot: Spot = (40.73310, -74.00370)
        func bar(_ name: String, _ lat: Double) -> ImportPlace {
            ImportPlace(name: name, category: .drinks, subtype: "Bar", area: "New York, NY", latitude: spot.lat + lat,
                        longitude: spot.lon)
        }
        let bars = [bar("North Bar", 0.00018), bar("South Bar", -0.00018), bar("Upper Bar", 0.00019), bar("West Bar", -0.00020)]
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("p", near: spot, [at(22), at(22, 5), at(22, 10)], accuracy: 10),
                                                       timeZone: newYork).first).suggested
        let stay = DateInterval(start: at(22), end: at(22, 10))
        func ask(_ places: [ImportPlace], hours: [PlaceEnrichment] = []) throws -> (pick: String, asked: [String]) {
            let clues = Deepvision.signals(for: stop, photoText: [], position: (0, 1), enrichments: hours)
            let match = try XCTUnwrap(matchStop(stop, candidates: places, clues: clues))
            let ask = PlaceEnrichmentAsk(stopKey: "s", verdict: match.verdict, options: match.topOptions, stay: stay)
            return (match.place.name, ask.places.map(\.name))
        }
        let tangle = try ask(bars)
        XCTAssertEqual(tangle.pick, "North Bar")
        XCTAssertEqual(tangle.asked, ["North Bar", "South Bar", "Upper Bar"])
        let settled = try ask(bars, hours: [
            PlaceEnrichment(name: "North Bar", latitude: bars[0].latitude, longitude: bars[0].longitude,
                            hours: .daily(from: 11, to: 20, source: .listed)),
            PlaceEnrichment(name: "South Bar", latitude: bars[1].latitude, longitude: bars[1].longitude,
                            hours: .daily(from: 17, to: 26, source: .listed)),
        ])
        XCTAssertEqual(settled.pick, "South Bar", "the one that was open")
        let pair = try ask(Array(bars.prefix(2)))
        XCTAssertEqual(pair.asked, [])
        XCTAssertNil(matchStop(stop, candidates: []), "no guess at all")
        let party = try XCTUnwrap(DeepvisionHouseParty.match(for: stop))
        XCTAssertFalse(PlaceEnrichmentAsk(stopKey: "s", verdict: party.verdict, options: party.topOptions, stay: stay).isWorthAsking)
    }

    // MARK: 5. Afternoon to late night

    func testAMatineeAClassDinnerAndABarAreFourStopsInOrder() throws {
        let hall: Spot = (40.7650, -73.9800), gym: Spot = (40.7560, -73.9860), table: Spot = (40.7400, -73.9950)
        let taken = photos("m", near: hall, [at(14, 5), at(14, 50), at(15, 40)])
            + photos("g", near: gym, [at(17, 30), at(18, 10)])
            + photos("d", near: table, [at(19, 30), at(20, 40)])
            + photos("b", [at(23), at(0, 30), at(1, 15)])
        let around: [[DeepvisionVenue]] = [
            [venue("Tully Recital Hall", .activity, PlaceKind.musicVenueSubtype, near: hall, north: 8),
             venue("Hall Bar", near: hall, north: -10), venue("Stage Door Grill", .dinner, near: hall, east: 14)],
            [venue("Forge Fitness", .activity, PlaceKind.fitnessSubtype, near: gym, north: 5),
             venue("Midtown Deli", .dinner, near: gym, north: -9)],
            [venue("Osteria Lena", .dinner, near: table, north: 5), venue("Daybreak Coffee", .coffee, near: table, north: -6)],
            [venue("Copper Still", north: 5), venue("Pho Corner", .dinner, north: -8)],
        ]
        let stops = DeepvisionNight.stops(photos: taken, timeZone: newYork)
        XCTAssertEqual(stops.map(\.photoIds.count), [3, 2, 2, 3], "one night from 2 PM to past 1 AM")
        XCTAssertFalse(stops.contains(where: \.isNextDay))
        var resolved: [DeepvisionNight.Resolved] = []
        for (i, stop) in stops.enumerated() {
            resolved.append(DeepvisionNight.resolve(stop, candidates: around[i], position: (i, stops.count),
                                                    earlier: DeepvisionNight.earlier(resolved)))
        }
        XCTAssertEqual(resolved.map { $0.venue?.name }, ["Tully Recital Hall", "Forge Fitness", "Osteria Lena", "Copper Still"])
        XCTAssertEqual(googleCalls(resolved), 0)
    }

    func testTheNightStartsAtTwo() {
        XCTAssertEqual(NightImportConfig.standard.eveningStartHour, 14)
        XCTAssertEqual(DeepvisionNight.stops(photos: photos("p", [at(13, 40), at(13, 59)]), timeZone: newYork), [])
        XCTAssertEqual(DeepvisionNight.stops(photos: photos("p", [at(14), at(14, 20)]), timeZone: newYork).count, 1)
    }

    /// The hour moves each kind the way a day goes.
    func testKindsFitTheirHours() throws {
        func fit(_ kind: PlaceKind, _ hour: Int) throws -> Double { try XCTUnwrap(kind.timeFit(hour: hour)) }
        for kind in [PlaceKind.musicVenue, .eventSpace] {
            XCTAssertGreaterThanOrEqual(try fit(kind, 14), 0.5, "a matinee")
            XCTAssertGreaterThanOrEqual(try fit(kind, 21), try fit(kind, 14), "the evening show is still likelier")
        }
        XCTAssertGreaterThan(try fit(.fitness, 18), try fit(.fitness, 20))
        XCTAssertLessThan(try fit(.fitness, 23), 0)
    }

    // MARK: 6. One address, several floors

    func testARooftopAndABasementAtOneAddressAreToldApartByHeight() throws {
        let tower = [venue("Skyline Rooftop"), venue("Cellar Bar"), venue("Lobby Lounge", north: 1)]
        let street = photos("s", near: move(block, north: 40, east: 0), [at(20), at(20, 5)], altitude: 10)
        func pick(_ meters: Double?) throws -> DeepvisionNight.Resolved {
            let inside = photos("p", [at(22), at(22, 20), at(22, 40)], altitude: meters)
            let stop = try XCTUnwrap(DeepvisionNight.stops(photos: inside, timeZone: newYork).first)
            return DeepvisionNight.resolve(stop, candidates: tower, altitudes: (inside + street).compactMap { LocatedAltitude($0) })
        }
        XCTAssertEqual(try pick(70).venue?.name, "Skyline Rooftop")
        XCTAssertEqual(try pick(3).venue?.name, "Cellar Bar")
        // No height to go on: every floor is one tap away.
        XCTAssertEqual(Set(top3(try pick(nil))), Set(tower.map(\.name)))
        XCTAssertTrue(try pick(nil).verdict.isUnsure)
    }

    /// A tower's whole directory on one pin doesn't crowd the bar next door off the choices.
    func testABuildingsDirectoryDoesntBuryTheBarNextDoor() throws {
        let stop = try XCTUnwrap(DeepvisionNight.stops(photos: photos("p", [at(22), at(22, 30)]), timeZone: newYork).first)
        let r = DeepvisionNight.resolve(stop, candidates: (0..<20).map { venue("Suite \($0) Kitchen", .dinner, north: 3) }
            + [venue("Copper Still", north: 9)])
        XCTAssertEqual(r.venue?.name, "Copper Still", "\(top3(r))")
    }

    // MARK: 7. The gate and the shortlist

    private func options(_ shares: [Double]) -> [DeepvisionOption<ImportPlace>] {
        shares.enumerated().map { i, p in
            DeepvisionOption(place: venue("Bar \(i)", north: Double(i) * 5).place, distance: Double(i) * 5, score: 0.5, confidence: p)
        }
    }
    private func verdict(_ confidence: Double) -> DeepvisionVerdict {
        DeepvisionVerdict(confidence: confidence,
                          decision: confidence >= Deepvision.confidentFrom ? .confident
                              : confidence >= Deepvision.likelyFrom ? .likely : .ask, fired: [.gps])
    }

    func testTheGateAsksOnlyUnderItsThreshold() {
        let gate = DeepvisionEnrichmentGate.enrichmentConfidenceThreshold
        XCTAssertEqual(gate, 0.35)
        for share in [0.95, 0.75, 0.6, 0.45, gate] {
            XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(share), options: options([share, 0.3, 0.2])), "\(share)")
        }
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(0.34), options: options([0.34, 0.3, 0.2])), .closeCall)
        XCTAssertNil(DeepvisionEnrichmentGate.reason(verdict: verdict(0.34), options: options([0.34, 0.1])),
                     "under it, but not close, and both keep usual bar hours")
        // The threshold is still a setting.
        XCTAssertEqual(DeepvisionEnrichmentGate.reason(verdict: verdict(0.45), options: options([0.45, 0.4]),
                                                       confidenceThreshold: 0.7), .closeCall)
    }

    /// Fifty also-rans take no belief from the leader: only the best five and "none of these" share.
    func testALongTailOfPlacesDoesntDiluteTheLeader() {
        let fix = StopFix(latitude: block.lat, longitude: block.lon, accuracy: 12)
        func leader(_ extras: Int) -> Double {
            let places = [venue("Copper Still", north: 2).place]
                + (0..<extras).map { venue("Kitchen \($0)", .dinner, north: 24, east: Double($0) * 2).place }
            let ranking = Deepvision.rank(places, at: fix, hour: 23, radius: 150, allowsOther: false)
            XCTAssertEqual(ranking.guesses.count, extras + 1)
            XCTAssertEqual(ranking.guesses.first?.place.name, "Copper Still")
            return ranking.guesses.first?.probability ?? 0
        }
        XCTAssertEqual(leader(4), leader(50), accuracy: 0.001)
        XCTAssertGreaterThan(leader(50), DeepvisionEnrichmentGate.enrichmentConfidenceThreshold)
    }

    /// One place listed five times counts once, so its copies don't push out a real rival.
    func testRepeatedListingsCountOnceInTheShortlist() throws {
        let fix = StopFix(latitude: block.lat, longitude: block.lon, accuracy: 12)
        let rival = venue("Night Owl", north: 6).place
        let once = Deepvision.rank([venue("Copper Still", north: 4).place, rival], at: fix, hour: 22, radius: 60, allowsOther: false)
        let copies = (0..<5).map { venue("Copper Still", north: 4 + Double($0) * 2).place }
        let many = Deepvision.rank(copies + [rival], at: fix, hour: 22, radius: 60, allowsOther: false)
        XCTAssertEqual(try XCTUnwrap(once.guesses.first?.probability), try XCTUnwrap(many.guesses.first?.probability), accuracy: 0.001)
    }

    func testSharesOfBeliefAddUpToLessThanOneAndFollowTheScores() {
        let fix = StopFix(latitude: block.lat, longitude: block.lon, accuracy: 12)
        let ranking = Deepvision.rank(denseBlock().map(\.place), at: fix, hour: 22, radius: 60, allowsOther: false)
        let shares = ranking.guesses.map(\.probability)
        XCTAssertEqual(shares, shares.sorted(by: >))
        let shortlist = shares.prefix(Deepvision.shortlistCount).reduce(0, +)
        XCTAssertLessThan(shortlist, 1, "\"none of these\" keeps some")
        XCTAssertGreaterThan(shortlist, 0.9)
    }
}
