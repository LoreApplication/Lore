import XCTest
@testable import LoreCore

/// Deepvision's scene hint (DeepvisionScene.swift): Vision's labels for a picture become six
/// general kinds of scene, a stop's pictures are pooled, and the scorer weighs the result a little.
/// Every place here is made up, and the rules are about kinds of place only.
final class DeepvisionSceneTests: XCTestCase {
    private func label(_ identifier: String, _ confidence: Double) -> SceneLabel { SceneLabel(identifier, confidence) }

    // MARK: Vision's labels

    func testLabelsBecomeKindsOfScene() {
        let scores = DeepvisionScene.scores([label("plate", 0.8), label("fork", 0.5), label("wine", 0.6),
                                             label("nightclub", 0.03), label("giraffe", 0.9)])
        XCTAssertEqual(scores[.dining] ?? 0, 0.8, accuracy: 0.000_001, "the surest label of a kind, not the labels added up")
        XCTAssertEqual(scores[.bar] ?? 0, 0.6, accuracy: 0.000_001)
        XCTAssertNil(scores[.club], "under \(DeepvisionScene.minConfidence): noise")
        XCTAssertEqual(Set(scores.keys), [.dining, .bar], "a label that's no kind of scene says nothing")
    }

    func testALabelCountsForAsMuchAsItSays() {
        XCTAssertEqual(DeepvisionScene.weight(of: "plate", for: .dining), 1)
        XCTAssertEqual(DeepvisionScene.weight(of: "PLATE", for: .dining), 1, "any case")
        XCTAssertEqual(DeepvisionScene.weight(of: "plate", for: .bar), 0)
        XCTAssertEqual(DeepvisionScene.weight(of: "candle", for: .dining), 0.2, "it goes with dinner; it isn't dinner")
        XCTAssertEqual(DeepvisionScene.weight(of: "giraffe", for: .landmark), 0)
        // A weaker label counts for less, and never more than it's sure.
        let scores = DeepvisionScene.scores([label("candle", 1.0), label("Bedroom", 3.0), label("bar", .nan)])
        XCTAssertEqual(scores[.dining] ?? 0, 0.2, accuracy: 0.000_001)
        XCTAssertEqual(scores[.hotel] ?? 0, 1, accuracy: 0.000_001, "confidence is capped at 1")
        XCTAssertNil(scores[.bar], "a confidence that isn't a number is no sighting")
        XCTAssertEqual(DeepvisionScene.scores([]), [:])
    }

    func testEveryWeightIsAShareAndEveryKindHasLabels() {
        for category in SceneCategory.allCases {
            let weights = DeepvisionScene.weights[category] ?? [:]
            XCTAssertFalse(weights.isEmpty, "\(category)")
            for (identifier, weight) in weights {
                XCTAssertTrue(weight > 0 && weight <= 1, "\(identifier)")
                XCTAssertEqual(identifier, identifier.lowercased(), "labels are matched in lower case")
            }
        }
        XCTAssertEqual(Set(SceneCategory.allCases.map(\.label)).count, SceneCategory.allCases.count)
        XCTAssertTrue(DeepvisionScene.vehicleInterior.isSubset(of: Set((DeepvisionScene.weights[.vehicle] ?? [:]).keys)))
    }

    // MARK: Inside a vehicle, or a car on the street

    func testTheInsideOfAVehicleAddsUpFromItsPieces() {
        // A seat here, a dashboard there: different things, so the chance one is really there.
        let pieces = DeepvisionScene.scores([label("dashboard", 0.4), label("car_seat", 0.3)])
        XCTAssertEqual(pieces[.vehicle] ?? 0, 1 - 0.6 * 0.7, accuracy: 0.000_001)
        // The car itself is one more.
        let withCar = DeepvisionScene.scores([label("dashboard", 0.4), label("car_seat", 0.3), label("car", 0.5)])
        XCTAssertEqual(withCar[.vehicle] ?? 0, 1 - 0.5 * 0.6 * 0.7, accuracy: 0.000_001)
        // "car" and "automobile" are one sighting.
        let named = DeepvisionScene.scores([label("car", 0.5), label("automobile", 0.4)])
        XCTAssertEqual(named[.vehicle] ?? 0, 0.5, accuracy: 0.000_001)
    }

    func testACarOnTheStreetIsNotARide() {
        let indoors = DeepvisionScene.scores([label("car", 0.9)])
        XCTAssertEqual(indoors[.vehicle] ?? 0, 0.9, accuracy: 0.000_001)

        let street = DeepvisionScene.scores([label("car", 0.9), label("street", 0.5)])
        XCTAssertEqual(street[.vehicle] ?? 0, 0.9 * DeepvisionScene.vehicleOutside, accuracy: 0.000_001,
                       "outdoors, a car in the picture is one parked on the street")
        XCTAssertLessThan(street[.vehicle] ?? 0, DeepvisionTransit.clearVehicle)
        XCTAssertEqual(street[.landmark] ?? 0, 0.25, accuracy: 0.000_001)

        let faintSky = DeepvisionScene.scores([label("car", 0.9), label("sky", 0.2)])
        XCTAssertEqual(faintSky[.vehicle] ?? 0, 0.9, accuracy: 0.000_001, "not sure enough it's outdoors")

        // Through the windscreen: outdoors is in the picture, and so is the dashboard, in full.
        let through = DeepvisionScene.scores([label("car", 0.9), label("street", 0.5), label("dashboard", 0.6)])
        XCTAssertEqual(through[.vehicle] ?? 0, 1 - (1 - 0.27) * (1 - 0.6), accuracy: 0.000_001)
        XCTAssertGreaterThanOrEqual(through[.vehicle] ?? 0, DeepvisionTransit.clearVehicle)
    }

    func testASelfieIsLookedPast() {
        XCTAssertTrue(DeepvisionScene.isMostlyPeople([label("People", 0.6)]))
        XCTAssertTrue(DeepvisionScene.isMostlyPeople([label("adult", 0.5)]))
        XCTAssertFalse(DeepvisionScene.isMostlyPeople([label("people", 0.4), label("plate", 0.9)]))

        let whole = [label("people", 0.9), label("bed", 0.6)]
        let parts = [[label("dashboard", 0.5)], [label("bed", 0.9), label("plate", 0.9)], []]
        let scores = DeepvisionScene.lookingPastPeople(whole: whole, parts: parts)
        XCTAssertEqual(scores[.vehicle] ?? 0, 0.5, accuracy: 0.000_001, "the dashboard behind the face")
        XCTAssertEqual(scores[.hotel] ?? 0, 0.6, accuracy: 0.000_001, "everything else is the whole frame's")
        XCTAssertNil(scores[.dining], "a corner of a picture can't make it dinner")

        // The parts only ever add.
        let clear = DeepvisionScene.lookingPastPeople(whole: [label("dashboard", 0.8)], parts: [[label("dashboard", 0.2)]])
        XCTAssertEqual(clear[.vehicle] ?? 0, 0.8, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.lookingPastPeople(whole: whole, parts: []), DeepvisionScene.scores(whole))
    }

    // MARK: One photo, one stop

    func testAPhotosSceneKeepsOnlyWhatWasSeen() {
        let photo = PhotoScene(photoId: "p1", scores: [.dining: 0.7, .bar: 0, .club: -1])
        XCTAssertEqual(photo.scores, [.dining: 0.7])
        XCTAssertEqual(photo[.dining], 0.7)
        XCTAssertEqual(photo[.hotel], 0)
        XCTAssertEqual(PhotoScene(photoId: "p2", labels: [label("cocktail", 0.9)]).scores, [.bar: 0.9])
    }

    func testAStopsPhotosArePooled() throws {
        XCTAssertNil(StopScene.pooling([]))
        let plates = PhotoScene(photoId: "a", scores: [.dining: 0.9, .vehicle: 0.8])
        let selfie = PhotoScene(photoId: "b", scores: [.dining: 0.1, .bar: 0.6])
        let scene = try XCTUnwrap(StopScene.pooling([plates, selfie]))
        // 70% from the clearest photo, the rest from their average.
        XCTAssertEqual(scene[.dining], 0.7 * 0.9 + 0.3 * 0.5, accuracy: 0.000_001)
        XCTAssertEqual(scene[.bar], 0.7 * 0.6 + 0.3 * 0.3, accuracy: 0.000_001)
        XCTAssertEqual(scene[.club], 0)
        XCTAssertEqual(scene.photoCount, 2)
        XCTAssertEqual(scene.vehicle, 0, "one photo isn't a ride, so the stop isn't one")
        XCTAssertEqual(scene.dominant, .dining, "the vehicle only counts when every photo is one")
        XCTAssertEqual(scene.summary, "Dining 78%, Vehicle 68%, Bar 51%")

        let one = try XCTUnwrap(StopScene.pooling([plates]))
        XCTAssertEqual(one[.dining], 0.9, accuracy: 0.000_001, "one photo is itself")
        XCTAssertEqual(one.vehicle, 0.8)
    }

    func testTheClearKindAndTheSummary() {
        XCTAssertEqual(StopScene(scores: [.bar: 0.66, .dining: 0.26]).summary, "Bar 66%, Dining 26%")
        XCTAssertEqual(StopScene(scores: [.bar: 0.66, .dining: 0.26]).dominant, .bar)
        let faint = StopScene(scores: [.bar: 0.4, .dining: 0.1])
        XCTAssertNil(faint.dominant, "nothing from \(DeepvisionScene.clearFrom)")
        XCTAssertEqual(faint.summary, "Bar 40%", "a kind is listed from \(DeepvisionScene.seenFrom)")
        XCTAssertNil(StopScene(scores: [.club: 0.1]).summary)
        XCTAssertNil(StopScene(scores: [:]).dominant)
        // A tie goes the same way every time.
        XCTAssertEqual(StopScene(scores: [.dining: 0.6, .bar: 0.6]).dominant, .bar)
        // Every photo a ride: the vehicle is the scene.
        let ride = StopScene(scores: [.vehicle: 0.9])
        XCTAssertEqual(ride.vehicle, 0.9)
        XCTAssertEqual(ride.dominant, .vehicle)
        XCTAssertEqual(ride.summary, "Vehicle 90%")
    }

    // MARK: Weighing it

    func testTheSceneFavorsTheKindOfPlaceItLooksLike() {
        let plates = StopScene(scores: [.dining: 0.8])
        XCTAssertEqual(DeepvisionScene.prior(plates, category: .dinner, kind: .usual), 0.48, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(plates, category: .coffee, kind: .usual), 0.48 * 0.6, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(plates, category: .drinks, kind: .usual), 0.48 * 0.3, accuracy: 0.000_001,
                       "bars serve food too, a little")
        XCTAssertEqual(DeepvisionScene.prior(plates, category: .dinner, kind: .quickBite), 0.48, accuracy: 0.000_001)

        let glasses = StopScene(scores: [.bar: 0.9])
        XCTAssertEqual(DeepvisionScene.prior(glasses, category: .drinks, kind: .usual), 0.54, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(glasses, category: .club, kind: .usual), 0.27, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(glasses, category: .dinner, kind: .usual), 0.216, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(glasses, category: .other, kind: .hotel), 0.162, accuracy: 0.000_001, "the hotel's bar")

        let crowd = StopScene(scores: [.club: 0.9])
        XCTAssertEqual(DeepvisionScene.prior(crowd, category: .club, kind: .usual), 0.54, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(crowd, category: .activity, kind: .usual), 0.27, accuracy: 0.000_001, "a concert hall")
        XCTAssertGreaterThan(DeepvisionScene.prior(crowd, category: .club, kind: .usual),
                             DeepvisionScene.prior(crowd, category: .drinks, kind: .usual))

        let room = StopScene(scores: [.hotel: 0.9])
        XCTAssertEqual(DeepvisionScene.prior(room, category: .other, kind: .hotel), 0.54, accuracy: 0.000_001)
        let tower = StopScene(scores: [.landmark: 0.9])
        XCTAssertEqual(DeepvisionScene.prior(tower, category: .other, kind: .landmark), 0.54, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(tower, category: .other, kind: .worship), 0.54, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(tower, category: .activity, kind: .usual), 0.27, accuracy: 0.000_001)
    }

    func testAClearSceneCountsAgainstAPlaceItPlainlyIsNot() {
        let crowd = StopScene(scores: [.club: 0.9])
        XCTAssertEqual(DeepvisionScene.prior(crowd, category: .coffee, kind: .usual), -0.27, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(crowd, category: .other, kind: .hotel), -0.27, accuracy: 0.000_001)
        XCTAssertEqual(DeepvisionScene.prior(StopScene(scores: [.hotel: 0.9]), category: .dinner, kind: .usual), -0.27,
                       accuracy: 0.000_001, "a bed isn't a restaurant")
        XCTAssertEqual(DeepvisionScene.prior(StopScene(scores: [.dining: 0.8]), category: .other, kind: .landmark), -0.24,
                       accuracy: 0.000_001)
        // Only a clear scene: a faint one that fits nothing says nothing.
        XCTAssertEqual(DeepvisionScene.prior(StopScene(scores: [.club: 0.4]), category: .coffee, kind: .usual), 0)
        // And never when something seen does fit, however little.
        XCTAssertGreaterThan(DeepvisionScene.prior(StopScene(scores: [.club: 0.9, .bar: 0.2]), category: .dinner, kind: .usual), 0)
    }

    func testTheSceneIsSmallAndSaysNothingWhenItShowsNothing() {
        // Everything at once is still at most the boost.
        let all = StopScene(scores: [.dining: 1, .bar: 1, .club: 1, .hotel: 1, .landmark: 1])
        for category in LoreCore.Category.allCases {
            for kind in [PlaceKind.usual, .hotel, .landmark, .worship, .quickBite, .business, .office] {
                let prior = DeepvisionScene.prior(all, category: category, kind: kind)
                XCTAssertLessThanOrEqual(prior, DeepvisionScene.boost, "\(category) \(kind)")
                XCTAssertGreaterThanOrEqual(prior, DeepvisionScene.mismatch, "\(category) \(kind)")
            }
        }
        XCTAssertEqual(DeepvisionScene.prior(all, category: .dinner, kind: .usual), DeepvisionScene.boost)
        // Smaller than a sign in a photo or a plan, and about one "accuracy" of distance.
        XCTAssertLessThan(DeepvisionScene.boost, PlaceGuess.photoTextBoost / 2)
        XCTAssertLessThan(DeepvisionScene.boost, CalendarVenueMatch.plannedBoost / 2)
        XCTAssertLessThan(abs(DeepvisionScene.mismatch), DeepvisionScene.boost)

        XCTAssertEqual(DeepvisionScene.prior(StopScene(scores: [:]), category: .dinner, kind: .usual), 0)
        XCTAssertEqual(DeepvisionScene.prior(StopScene(scores: [.dining: 0.1]), category: .dinner, kind: .usual), 0,
                       "under \(DeepvisionScene.seenFrom): not seen")
        XCTAssertEqual(DeepvisionScene.prior(all, category: .other, kind: .office), 0, "an office is no kind of scene")
        // A ride fits nowhere, and isn't held against anywhere: it's weighed as transit instead.
        let ride = StopScene(scores: [.vehicle: 0.9])
        for category in LoreCore.Category.allCases {
            XCTAssertEqual(DeepvisionScene.prior(ride, category: category, kind: .usual), 0, "\(category)")
        }
        XCTAssertEqual(DeepvisionScene.prior(ride, category: .other, kind: .hotel), 0)
    }

    // MARK: In the one scorer

    private let here = (lat: 40.7290, lon: -74.0010)
    private func place(_ name: String, _ category: LoreCore.Category, north: Double, east: Double = 0,
                       subtype: String? = nil) -> ImportPlace {
        ImportPlace(name: name, category: category, subtype: subtype, latitude: here.lat + north / 111_320,
                    longitude: here.lon + east / (111_320 * cos(here.lat * .pi / 180)))
    }
    private func rank(_ places: [ImportPlace], _ signals: DeepvisionSignals = .none, hour: Int? = nil,
                      accuracy: Double = 35) -> DeepvisionRanking<ImportPlace> {
        Deepvision.rank(places, at: StopFix(latitude: here.lat, longitude: here.lon, accuracy: accuracy), hour: hour,
                        signals: signals, radius: 120, allowsOther: false)
    }
    private var restaurant: ImportPlace { place("Restaurant A", .dinner, north: 15) }
    private var bar: ImportPlace { place("Corner Bar", .drinks, north: -15) }

    func testTheSceneSettlesATieBetweenNeighbors() throws {
        // A restaurant and a bar the same 15 m either side of where the photos were.
        let plain = rank([restaurant, bar])
        XCTAssertEqual(plain.guesses.first?.place, bar, "with nothing to go on, a night out is a bar")
        XCTAssertNil(plain.guesses.first?.parts[.scene], "not looked at: the hint isn't there")
        XCTAssertEqual(plain.verdict?.fired.contains(.scene), false)

        let plates = rank([restaurant, bar], DeepvisionSignals(scene: StopScene(scores: [.dining: 0.9])))
        let top = try XCTUnwrap(plates.guesses.first)
        XCTAssertEqual(top.place, restaurant, "the plates say which of the two")
        XCTAssertEqual(top.parts[.scene] ?? 0, 0.54, accuracy: 0.000_001)
        XCTAssertEqual(plates.guesses.last?.parts[.scene] ?? 0, 0.162, accuracy: 0.000_001)
        XCTAssertEqual(top.score, top.parts.values.reduce(0, +), accuracy: 0.000_001)
        let verdict = try XCTUnwrap(plates.verdict)
        XCTAssertTrue(verdict.fired.contains(.scene))
        XCTAssertEqual(verdict.agreeing, 0, "a plate says somewhere with food, never which restaurant")
        XCTAssertFalse(verdict.upgrades)
        XCTAssertNotEqual(verdict.decision, .locked)

        // Glasses leave it the bar, and surer.
        let glasses = rank([restaurant, bar], DeepvisionSignals(scene: StopScene(scores: [.bar: 0.9])))
        XCTAssertEqual(glasses.guesses.first?.place, bar)
        XCTAssertGreaterThan(try XCTUnwrap(glasses.guesses.first?.probability), try XCTUnwrap(plain.guesses.first?.probability))
        // A scene that shows nothing in particular changes nothing.
        let nothing = rank([restaurant, bar], DeepvisionSignals(scene: StopScene(scores: [.dining: 0.05])))
        XCTAssertEqual(nothing.guesses.map(\.score), plain.guesses.map(\.score))
    }

    func testTheSceneNeverOutvotesASignAPlanOrAGoodLocation() throws {
        let plates = StopScene(scores: [.dining: 1.0])
        // A sign in the photo names the bar.
        let signed = rank([restaurant, bar], DeepvisionSignals(photoText: [["CORNER BAR", "EST. 2011"]], scene: plates))
        XCTAssertEqual(signed.guesses.first?.place, bar)

        // A plan the phone kept names the bar.
        let zone = TimeZone(identifier: "America/New_York")!
        let calendar = storedDayCalendar(timeZone: zone)
        let start = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 21))!
        let event = ImportEvent(id: "e", title: "Drinks at Corner Bar", startsAt: start, endsAt: start.addingTimeInterval(7200),
                                location: "")
        let plans = CalendarVenueMatch.plans([event], arrival: start, departure: start.addingTimeInterval(3600),
                                             latitude: here.lat, longitude: here.lon, calendar: calendar)
        XCTAssertFalse(plans.isEmpty)
        let planned = rank([restaurant, bar], DeepvisionSignals(plans: plans, witnessed: true, scene: plates))
        XCTAssertEqual(planned.guesses.first?.place, bar)
        XCTAssertEqual(planned.verdict?.decision, .locked)

        // A sharp fix on the bar's doorstep, the restaurant 60 m off.
        let far = place("Restaurant A", .dinner, north: 60)
        let near = place("Corner Bar", .drinks, north: 0)
        let located = rank([far, near], DeepvisionSignals(scene: plates), accuracy: 10)
        XCTAssertEqual(located.guesses.first?.place, near)
        let gap = try XCTUnwrap(located.guesses.first?.score) - (try XCTUnwrap(located.guesses.last?.score))
        XCTAssertGreaterThan(gap, 1, "not close")
    }

    func testAHotelRoomPointsAtTheHotelNotTheBarDownstairs() {
        let hotel = place("Hotel B", .other, north: 10, subtype: PlaceKind.hotelSubtype)
        let lobbyBar = place("Corner Bar", .drinks, north: -10)
        XCTAssertEqual(rank([hotel, lobbyBar], hour: 23).guesses.first?.place, lobbyBar, "at 11 PM a bar is the likelier")
        let room = rank([hotel, lobbyBar], DeepvisionSignals(scene: StopScene(scores: [.hotel: 0.95])), hour: 23)
        XCTAssertEqual(room.guesses.first?.place, hotel)
        XCTAssertLessThan(room.guesses.last?.parts[.scene] ?? 0, 0, "a bed isn't a bar")
    }
}
