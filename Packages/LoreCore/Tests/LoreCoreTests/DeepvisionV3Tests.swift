import XCTest
@testable import LoreCore

/// What a set of logged nights showed Deepvision was missing, as rules: gyms and concert halls are
/// somewhere a night goes, a network or a promoter at the same address isn't, "PIZZA" on the wall
/// backs the pizzeria, a venue Apple gave no kind can still be found, and in a dense block a
/// restaurant with a bar is a bar by 11 PM. Every place here is made up.
final class DeepvisionV3Tests: XCTestCase {
    private typealias Spot = (lat: Double, lon: Double)
    private let newYork = TimeZone(identifier: "America/New_York")!
    private let door: Spot = (40.7331, -74.0040)

    private func place(_ name: String, _ category: LoreCore.Category, _ east: Double, north: Double = 0,
                       subtype: String? = nil, isBarToo: Bool = false) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: door.lat + north / 111_320,
                    longitude: door.lon + east / (111_320 * cos(door.lat * .pi / 180)), isBarToo: isBarToo)
    }
    private func gym(_ name: String, _ east: Double) -> ImportPlace {
        place(name, .activity, east, subtype: PlaceKind.fitnessSubtype)
    }
    private func hall(_ name: String, _ east: Double) -> ImportPlace {
        place(name, .activity, east, subtype: PlaceKind.musicVenueSubtype)
    }
    private func stay(_ hour: Int, _ minute: Int = 0) -> StopStay {
        let date = storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: 5, hour: hour, minute: minute))!
        return StopStay(arrival: date, timeZone: newYork)
    }
    /// A stop whose photos don't say how vague their location is, as most don't.
    private func rank(_ places: [ImportPlace], hour: Int, text: [[String]] = [], scene: [SceneCategory: Double]? = nil,
                      accuracy: Double = PlaceGuess.unknownAccuracy) -> DeepvisionRanking<ImportPlace> {
        Deepvision.rank(places, at: StopFix(latitude: door.lat, longitude: door.lon, accuracy: accuracy), hour: hour,
                        signals: DeepvisionSignals(photoText: text, scene: scene.map { StopScene(scores: $0) },
                                                   stay: stay(hour)),
                        radius: 75, allowsOther: false)
    }
    private func names(_ ranking: DeepvisionRanking<ImportPlace>) -> [String] { ranking.offered.map(\.place.name) }
    private func top3(_ ranking: DeepvisionRanking<ImportPlace>) -> [String] { ranking.options().map(\.place.name) }

    // MARK: Gyms and studios

    func testAGymIsItsOwnKindOfPlace() {
        XCTAssertEqual(PlaceKind.read(name: "Northside Cycle", category: .activity, subtype: "Fitness"), .fitness)
        XCTAssertEqual(PlaceKind.fitness.label, "Fitness")
        XCTAssertFalse(PlaceKind.fitness.isNotAPlaceToGo)
        XCTAssertEqual(PlaceKind.fitness.prior, 0)
        // After work, not at midnight. Straight after work a class is a little likelier than a bar;
        // the rest of the night it's under one.
        XCTAssertGreaterThan(PlaceKind.fitness.timeFit(hour: 18)!, PlaceKind.fitness.timeFit(hour: 21)!)
        XCTAssertGreaterThan(PlaceKind.fitness.timeFit(hour: 21)!, PlaceKind.fitness.timeFit(hour: 1)!)
        for hour in 17...19 {
            XCTAssertEqual(PlaceKind.fitness.timeFit(hour: hour)!, 0.65, accuracy: 0.0001, "\(hour)")
        }
        for hour in Array(20...23) + Array(0..<5) {
            XCTAssertLessThan(PlaceKind.fitness.timeFit(hour: hour)!, PlaceGuess.timeFit(.drinks, hour: hour), "\(hour)")
        }
        XCTAssertFalse(DeepvisionPlaceEnricher.typicalHours(category: .activity, kind: .fitness)!
            .isOpen(at: stay(2).arrival, calendar: storedDayCalendar(timeZone: newYork)))
    }

    func testAPhotoOfAWorkoutPicksTheGymOverTheRestaurantsAroundIt() {
        let block = [gym("Northside Cycle", 8), place("Counter Nine", .dinner, 22), place("Halal Corner", .dinner, -24),
                     place("Grain Bowl", .dinner, 24)]
        let workout = rank(block, hour: 17, scene: [.fitness: 0.5])
        XCTAssertEqual(names(workout).first, "Northside Cycle")
        XCTAssertEqual(workout.verdict?.fired.contains(.scene), true)
        // Without one, a gym doesn't crowd out dinner, and is still a candidate.
        XCTAssertEqual(names(rank(block, hour: 19)).first, "Counter Nine")
        XCTAssertTrue(names(rank(block, hour: 19)).contains("Northside Cycle"))
        XCTAssertEqual(names(rank(block, hour: 23, scene: [.bar: 0.7])).last, "Northside Cycle", "nor a bar, late")
    }

    func testAGymAloneOnAPierIsThePick() throws {
        let ranking = rank([gym("Pier Nine Athletic", 0)], hour: 18)
        XCTAssertEqual(names(ranking), ["Pier Nine Athletic"])
        XCTAssertNotNil(ranking.verdict)
    }

    func testVisionsWorkoutLabelsAreAScene() {
        let scores = DeepvisionScene.scores([SceneLabel("health_club", 0.5), SceneLabel("workout", 0.46),
                                             SceneLabel("dumbbell", 0.05)])
        XCTAssertEqual(scores[.fitness] ?? 0, 0.5, accuracy: 0.000_001)
        let scene = StopScene(scores: [.fitness: 0.8])
        XCTAssertGreaterThan(DeepvisionScene.prior(scene, category: .activity, kind: .fitness), DeepvisionScene.boost)
        XCTAssertLessThan(DeepvisionScene.prior(scene, category: .dinner, kind: .usual), 0, "no restaurant looks like that")
        XCTAssertLessThan(DeepvisionScene.fitnessBoost, PlaceGuess.photoTextBoost, "still under a sign")
        XCTAssertLessThan(DeepvisionScene.prior(StopScene(scores: [.club: 0.8]), category: .activity, kind: .fitness), 0,
                          "a gym isn't a club, though both are an Activity")
        // One photo of a class isn't a moment in a cab.
        let evidence = TransitEvidence(photoCount: 1, vehicle: 0.2, venueScene: 0.5)
        XCTAssertEqual(DeepvisionTransit.read(evidence), .venue)
    }

    // MARK: Concerts and events

    func testAMusicVenueAndAnEventSpaceAreTheirOwnKinds() {
        XCTAssertEqual(PlaceKind.read(name: "Hall Six", category: .activity, subtype: "Concert"), .musicVenue)
        XCTAssertEqual(PlaceKind.read(name: "Harbor Warehouse", category: .activity, subtype: "Event space"), .eventSpace)
        XCTAssertEqual(PlaceKind.read(name: "Harbor Arena", category: .activity, subtype: "Sporting event"), .eventSpace)
        XCTAssertEqual(PlaceKind.read(name: "The Playhouse", category: .activity, subtype: "Theater"), .usual)
        // The headliner is on at 11, when a museum is long shut.
        XCTAssertGreaterThan(PlaceKind.musicVenue.timeFit(hour: 23)!, PlaceGuess.timeFit(.activity, hour: 23))
        XCTAssertGreaterThan(PlaceKind.eventSpace.pinMeters, PlaceKind.musicVenue.pinMeters, "a hall fills a block")
        for kind in [PlaceKind.fitness, .musicVenue, .eventSpace] {
            XCTAssertLessThanOrEqual(kind.extraReachMeters, PlaceKind.widestExtraReachMeters, "\(kind): looked for far enough out")
            XCTAssertNotNil(kind.label)
        }
        let crowd = StopScene(scores: [.club: 0.7])
        XCTAssertGreaterThan(DeepvisionScene.prior(crowd, category: .activity, kind: .musicVenue),
                             DeepvisionScene.prior(crowd, category: .activity, kind: .usual))
    }

    func testTheConcertHallBeatsItsPromoterAndTheRestaurantsDownTheStreet() {
        let ranking = rank([place("The Corner Presents", .activity, 5), hall("Hall Six", 20),
                            place("Slice Shack", .dinner, 54), place("Aunt Dee's Kitchen", .dinner, -60)],
                           hour: 19, scene: [.club: 0.67])
        XCTAssertEqual(names(ranking).first, "Hall Six")
        XCTAssertNotEqual(top3(ranking)[1], "The Corner Presents")
    }

    func testAClubBeatsTheActFiledAsAMusicVenueAtItsAddress() {
        // Apple has no kind for a club, and sometimes files who's playing as a venue of its own.
        for (club, act) in [(20.0, -20.0), (21.0, 18.0)] {
            let ranking = rank([place("Warehouse Nine", .drinks, club), hall("The Night Owls", act)], hour: 23,
                               scene: [.club: 0.7])
            XCTAssertEqual(names(ranking), ["Warehouse Nine", "The Night Owls"])
        }
    }

    // MARK: Asking in words

    private func nearby(_ names: String..., night: Bool = false, gym: Bool = false) -> [DeepvisionWordSearch.Nearby] {
        names.map { DeepvisionWordSearch.Nearby(name: $0, isNightVenue: night, isGym: gym) }
    }

    func testVenuesWithoutAKindAreAskedForOnlyWhereThereIsNextToNothing() {
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: []).map(\.words), ["music venue", "event space", "gym"])
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: nearby("Dockside Canteen")).count, 3)
        let block = nearby("Trattoria Nove", "Slice Shack", "Noodle Hut", "Grain Bowl")
        XCTAssertEqual(block.count, DeepvisionWordSearch.sparseBelow)
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: block), [], "a block with places on it is never asked about")
        // One place listed twice is one place, and offices and promoters are none.
        let thin = nearby("Slice Shack", "The Slice Shack", "Granite Holdings LLC", "Riverside Womens Network", "Corner Presents")
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: thin).count, 3)
    }

    func testOnlyTheMissingSortOfVenueIsAskedFor() {
        // A club alone in a warehouse district: the listings at its address are the acts that play there.
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: nearby("Warehouse Nine", night: true)).map(\.words), ["gym"])
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: nearby("Northside Cycle", gym: true)).map(\.words),
                       ["music venue", "event space"])
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: nearby("Warehouse Nine", night: true)
                                                      + nearby("Northside Cycle", gym: true)), [])
        // A promoter is filed as a theater, and isn't one.
        XCTAssertEqual(DeepvisionWordSearch.venueAsks(nearby: nearby("The Corner Presents", night: true)).count, 3)
    }

    func testWhatAnAnswerIsTakenToBe() {
        for ask in DeepvisionWordSearch.venueAsks {
            let kind = PlaceKind.read(name: "Harbor Nine", category: .activity, subtype: ask.subtype)
            XCTAssertTrue([.musicVenue, .eventSpace, .fitness].contains(kind), ask.words)
            XCTAssertEqual(PlaceKind.read(name: "Harbor Nine Management", category: .activity, subtype: ask.subtype), .office,
                           "an office is one whatever it was found by")
        }
    }

    func testBarsAreAskedForLateAndOnlyWhenTheHourIsKnown() {
        for hour in [21, 22, 23, 0, 1, 4] { XCTAssertTrue(DeepvisionWordSearch.asksForBars(hour: hour), "\(hour)") }
        for hour in [5, 9, 12, 17, 20] { XCTAssertFalse(DeepvisionWordSearch.asksForBars(hour: hour), "\(hour)") }
        XCTAssertFalse(DeepvisionWordSearch.asksForBars(hour: nil))
        XCTAssertTrue(DeepvisionWordSearch.isSame("Hall Six", door.lat, door.lon, as: "hall six", door.lat + 0.0001, door.lon))
        XCTAssertFalse(DeepvisionWordSearch.isSame("Hall Six", door.lat, door.lon, as: "Hall Six", door.lat + 0.001, door.lon))
    }

    func testAVenueFoundInWordsBeatsTheOnlyRestaurantAround() {
        let canteen = place("Dockside Canteen", .dinner, 57)
        let warehouse = place("Harbor Warehouse", .activity, 5, subtype: PlaceKind.musicVenueSubtype)
        XCTAssertEqual(names(rank([canteen, warehouse], hour: 23)), ["Harbor Warehouse", "Dockside Canteen"])
    }

    // MARK: The best of a bad lot

    func testTheOnlyPlaceAroundIsAskedAboutWhenItIsFarAndNothingBacksIt() throws {
        let far = place("Dockside Canteen", .dinner, 57)
        let alone = try XCTUnwrap(rank([far], hour: 23).verdict)
        XCTAssertLessThanOrEqual(alone.confidence, Deepvision.farCap)
        XCTAssertEqual(alone.decision, .ask)
        XCTAssertEqual(try XCTUnwrap(rank([far], hour: 23, scene: [.hotel: 0.2]).verdict).decision, .ask,
                       "a scene that doesn't fit is no help")
        // Right there, or with something that says so, it's as sure as it was.
        XCTAssertGreaterThan(try XCTUnwrap(rank([place("Dockside Canteen", .dinner, 10)], hour: 23).verdict).confidence,
                             Deepvision.farCap)
        XCTAssertGreaterThan(try XCTUnwrap(rank([far], hour: 23, scene: [.dining: 0.8]).verdict).confidence, Deepvision.farCap)
        XCTAssertGreaterThan(try XCTUnwrap(rank([far], hour: 23, text: [["DOCKSIDE CANTEEN"]]).verdict).confidence,
                             Deepvision.farCap)
    }

    // MARK: Organizations, promoters and practices

    func testOrganizationsAreOfficesWhateverTheyAreFiledUnder() {
        for name in ["Riverside Womens Network", "Bright Steps Foundation", "Harbor Arts Council", "Tenants Association",
                     "Second Chance Coalition", "Jane Roe, MD", "Jane Roe, LMHC", "Harbor Psychotherapy", "Uptown Dermatology"] {
            for category in [LoreCore.Category.drinks, .dinner, .activity, .other] {
                XCTAssertEqual(PlaceKind.read(name: name, category: category), .office, "\(name) \(category)")
            }
        }
    }

    func testARealPlaceWithOneOfThoseWordsIsStillAPlace() {
        // The word has to come last, after a name, with nothing that says it's a venue.
        for name in ["The Foundation", "Foundation Room", "Network Bar", "The Council", "Alliance Tavern",
                     "Actors Association Theater", "Drs Orders", "Presents of Mind", "The Social Network Lounge"] {
            XCTAssertEqual(PlaceKind.read(name: name, category: .drinks), .usual, name)
        }
        XCTAssertEqual(PlaceKind.read(name: "The Marlow Foundation", category: .other, subtype: PlaceKind.hotelSubtype), .hotel)
    }

    func testPromotersCompaniesAndPracticesAreDemotedNotRuledOut() {
        for name in ["The Corner Presents", "Late Show Tickets", "Harbor Promotions", "Riverside Dance Company", "Dr Jane",
                     "Dr. Jane Roe"] {
            let kind = PlaceKind.read(name: name, category: .activity)
            XCTAssertEqual(kind, .business, name)
            XCTAssertFalse(kind.isNotAPlaceToGo)
        }
        XCTAssertEqual(PlaceKind.read(name: "The Corner Presents", category: .activity, subtype: "Concert"), .business,
                       "a promoter filed as a music venue is a promoter")
        XCTAssertEqual(PlaceKind.read(name: "Dr Pepper Bar", category: .drinks), .usual)
    }

    func testANetworkFiledAsABarNeverTakesASlotFromARealPlace() {
        let ranking = rank([place("Riverside Womens Network", .drinks, 5), place("Lantern Bar", .drinks, 30),
                            place("Trattoria Nove", .dinner, -30), place("Dr Jane", .dinner, 8), place("Slice Shack", .dinner, 35)],
                           hour: 22)
        XCTAssertFalse(names(ranking).contains("Riverside Womens Network"))
        XCTAssertEqual(Set(top3(ranking)), ["Lantern Bar", "Trattoria Nove", "Slice Shack"])
    }

    // MARK: Words about the kind of place

    func testWordsAboutTheKindOfPlaceAreRead() {
        XCTAssertEqual(PlaceTextKind.read([["No Smoking", "I LOVE PIZZA"]]), [.pizza: 1])
        XCTAssertEqual(PlaceTextKind.read([["RAMEN"], ["Sushi & Sashimi"]]), [.ramen: 0.5, .sushi: 0.5],
                       "a menu with everything on it says little about any one")
        XCTAssertEqual(PlaceTextKind.read([["PIZZA", "TAVERN"]]), [.pizza: 1, .pub: 1], "a pizzeria may be a tavern too")
        XCTAssertEqual(PlaceTextKind.read([]), [:])
        XCTAssertEqual(PlaceTextKind.read([["cheers", ""]]), [:])
        XCTAssertEqual(PlaceTextKind.read([["our steak comes with fries, a salad and one sauce"]]), [:], "a sentence isn't a sign")
        XCTAssertEqual(PlaceTextKind.read([["pizzazz"]]), [:], "whole words only")
        // What's on every wall says nothing here either.
        XCTAssertEqual(PlaceTextKind.read([["BAR", "WINE", "BEER", "COCKTAILS", "MENU", "OPEN"]]), [:])
    }

    func testEveryKindOfWordIsLowerCaseAndBelongsToOneKind() {
        var seen = Set<String>()
        for kind in PlaceTextKind.allCases {
            XCTAssertFalse(kind.words.isEmpty, "\(kind)")
            for word in kind.words {
                XCTAssertEqual(nameWords(word), [word], "matched as a name's word is")
                XCTAssertTrue(seen.insert(word).inserted, "\(word) says two things")
            }
            XCTAssertEqual(kind.isGeneral, kind.category == nil, "\(kind)")
        }
    }

    func testWhatTheWordsAddIsUnderASign() {
        let pizza = PlaceTextKind.read([["PIZZA"]])
        func boost(_ name: String, _ category: LoreCore.Category = .dinner, _ kind: PlaceKind = .usual) -> Double {
            PlaceTextKind.boost(pizza, name: name, category: category, kind: kind)
        }
        XCTAssertEqual(boost("Nonna's Pizza"), PlaceTextKind.namedBoost)
        XCTAssertEqual(boost("Corner Pizzeria"), PlaceTextKind.namedBoost, "another word for the same thing")
        XCTAssertEqual(boost("Trattoria Nove"), PlaceTextKind.categoryBoost, "a restaurant may well serve it")
        XCTAssertEqual(boost("Sushi Nine"), 0, "one that says it serves something else doesn't")
        XCTAssertEqual(boost("Lantern Bar", .drinks), 0)
        XCTAssertEqual(boost("Pizza Holdings LLC", .dinner, .office), 0)
        XCTAssertLessThan(PlaceTextKind.namedBoost, PlaceGuess.photoTextBoost)
        XCTAssertLessThan(PlaceTextKind.generalBoost, PlaceTextKind.namedBoost)
        XCTAssertEqual(PlaceTextKind.boost(PlaceTextKind.read([["TAVERN"]]), name: "Harbor Tavern", category: .drinks, kind: .usual),
                       PlaceTextKind.generalBoost)
    }

    func testPizzaOnTheWallPicksThePizzeriaOverTheBarsAt4AM() throws {
        let block = [place("Nonna's One Pizza", .dinner, 2), place("Lantern Bar", .drinks, 30),
                     place("Yesterday Lounge", .drinks, -36), place("Marlow Club", .drinks, 38)]
        XCTAssertNotEqual(names(rank(block, hour: 4)).first, "Nonna's One Pizza", "at that hour, a bar")
        let read = rank(block, hour: 4, text: [["No Smoking", "I LOVE PIZZA", "LOVE YOU"]])
        XCTAssertEqual(names(read).first, "Nonna's One Pizza")
        let pick = try XCTUnwrap(read.guesses.first)
        XCTAssertEqual(pick.parts[.textKind], PlaceTextKind.namedBoost)
        XCTAssertNil(pick.parts[.ocr], "it isn't its name")
        XCTAssertNil(pick.parts[.hours], "it was open: there's pizza in the photo")
        // It says what kind of place it is, not which: it neither agrees nor disagrees with anything.
        let verdict = try XCTUnwrap(read.verdict)
        XCTAssertTrue(verdict.fired.contains(.textKind))
        XCTAssertEqual(verdict.agreeing, 0)
        XCTAssertEqual(verdict.conflicts, [])
    }

    func testASignStillBeatsWordsAboutTheKind() throws {
        let block = [place("Nonna's Pizza", .dinner, 20), place("Marlowe", .dinner, -20)]
        let ranking = rank(block, hour: 20, text: [["MARLOWE"], ["PIZZA"]])
        XCTAssertEqual(names(ranking).first, "Marlowe")
        XCTAssertEqual(ranking.verdict?.conflicts, [])
    }

    func testTheReportSaysWhatKindOfPlaceTheWordsSpeakOf() throws {
        let photo = ImportPhoto(id: "a", takenAt: stay(20).arrival, latitude: door.lat, longitude: door.lon, accuracy: 20)
        let stop = try XCTUnwrap(DeepvisionNight.plan(photos: [photo], timeZone: newYork).stops.first)
        let venue = DeepvisionVenue(name: "Nonna's Pizza", category: "Dinner", latitude: door.lat, longitude: door.lon)
        let report = DeepvisionReport([DeepvisionNight.resolve(stop, candidates: [venue], photoText: [["PIZZA"]])], photoCount: 1)
        XCTAssertEqual(report.stops[0].textKinds, ["pizza"])
        XCTAssertTrue(report.stops[0].signals.contains("textKind"))
        XCTAssertTrue(report.text().contains("   Words about the kind of place: pizza"), report.text())
        XCTAssertNil(DeepvisionReport([DeepvisionNight.resolve(stop, candidates: [venue])], photoCount: 1).stops[0].textKinds)
    }

    // MARK: Dense blocks

    /// A Third Avenue sort of block: seven restaurants within a few doors, and no listed bar.
    private func denseBlock(isBarToo: Bool) -> [ImportPlace] {
        [place("Saffron House", .dinner, 14), place("Thai Nine", .dinner, 15), place("Menu Nine", .dinner, -16),
         place("Rosa's", .dinner, 18, isBarToo: isBarToo), place("Dumpling Yard", .dinner, -22),
         place("Hibachi Nine", .dinner, 30), place("Seoul Wings", .dinner, -32)]
    }

    func testLateARestaurantThatIsABarTooLeadsADenseBlock() {
        XCTAssertFalse(top3(rank(denseBlock(isBarToo: false), hour: 23)).contains("Rosa's"), "all alike: the nearest three")
        XCTAssertEqual(top3(rank(denseBlock(isBarToo: true), hour: 23)).first, "Rosa's")
        // At dinner time it's one of the restaurants.
        XCTAssertEqual(rank(denseBlock(isBarToo: true), hour: 19).guesses.map(\.score),
                       rank(denseBlock(isBarToo: false), hour: 19).guesses.map(\.score))
    }

    func testABarIsStillLikelierThanARestaurantWithABar() {
        let block = [place("Rosa's", .dinner, 15, isBarToo: true), place("Lantern Bar", .drinks, -15), place("Thai Nine", .dinner, 15, north: 3)]
        for hour in [22, 1] {
            XCTAssertEqual(names(rank(block, hour: hour)), ["Lantern Bar", "Rosa's", "Thai Nine"], "\(hour)")
        }
    }

    func testARestaurantWithABarKeepsABarsHoursAndItsDrinksInThePhoto() throws {
        let bar = place("Rosa's", .dinner, 10, isBarToo: true), plain = place("Thai Nine", .dinner, 10, north: 3)
        let ranking = rank([bar, plain], hour: 2, scene: [.bar: 0.6])
        let parts = Dictionary(uniqueKeysWithValues: ranking.guesses.map { ($0.place.name, $0.parts) })
        XCTAssertNil(parts["Rosa's"]?[.hours], "open at 2 AM, as bars are")
        XCTAssertLessThan(try XCTUnwrap(parts["Thai Nine"]?[.hours]), 0)
        XCTAssertGreaterThan(parts["Rosa's"]?[.scene] ?? 0, parts["Thai Nine"]?[.scene] ?? 0)
    }

    func testTheHintReachesTheScorerFromBothFlowsAndTheHarness() {
        let venue = DeepvisionVenue(name: "Rosa's", category: "Dinner", latitude: door.lat, longitude: door.lon, isBarToo: true)
        XCTAssertTrue(venue.place.isBarToo)
        XCTAssertEqual(DeepvisionVenue(venue.place).isBarToo, true)
        XCTAssertTrue(DraftPlaceCandidate(name: "Rosa's", category: .dinner, latitude: 1, longitude: 1, isBarToo: true).isBarToo)
        // A venues fixture written before the hint reads as it did.
        let old = Data(#"{"name": "Rosa's", "category": "Dinner", "latitude": 40.7, "longitude": -74}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DeepvisionVenue.self, from: old).isBarToo, nil)
    }

    func testTwoPlacesAtOneAddressBothStayAmongTheOptions() {
        // A bar and a restaurant behind one door are two answers, not one: neither hides the other.
        let ranking = rank([place("Harbor Nights", .drinks, 0), place("Trattoria Nove", .dinner, 0), place("Noodle Hut", .dinner, 9),
                            place("Lantern Bar", .drinks, 16)], hour: 19, scene: [.bar: 0.6, .dining: 0.5])
        XCTAssertTrue(Set(top3(ranking)).isSuperset(of: ["Harbor Nights", "Trattoria Nove"]))
    }
}
