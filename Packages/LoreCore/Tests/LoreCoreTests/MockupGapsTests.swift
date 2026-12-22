import XCTest
@testable import LoreCore

/// Launch 1.1's mockup gaps (items 11 to 17): the shared haptics, the loading and empty marks, the
/// people carousel, the Hall of Fame seal, the star trails and the faces flying in.
final class MockupGapsTests: XCTestCase {

    // MARK: 11 · haptics

    func testTheSharedSetHasSelectionSuccessAndError() {
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .selection, enabled: true).map(\.kind), [.selection])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .saved, enabled: true).map(\.kind), [.success])
        XCTAssertEqual(FaceliftHapticPlan.steps(for: .failed, enabled: true).map(\.kind), [.error])
        XCTAssertTrue(FaceliftHapticPlan.steps(for: .failed, enabled: false).isEmpty, "off is silent")
    }

    func testAFailureIsFeltOnceWhenItsLineShowsUp() {
        XCTAssertTrue(FaceliftHapticPlan.playsFailure(old: nil, new: "Couldn't save. Try again."))
        XCTAssertTrue(FaceliftHapticPlan.playsFailure(old: "Couldn't save.", new: "You're offline."))
        XCTAssertFalse(FaceliftHapticPlan.playsFailure(old: "Couldn't save.", new: "Couldn't save."))
        XCTAssertFalse(FaceliftHapticPlan.playsFailure(old: "Couldn't save.", new: nil), "clearing it is quiet")
        XCTAssertFalse(FaceliftHapticPlan.playsFailure(old: nil, new: "  "))
    }

    // MARK: 12 · loading and empty

    func testEveryScreenSaysOneShortLine() {
        for screen in StateScreen.allCases {
            for line in [screen.loadingLine, screen.emptyLine] {
                XCTAssertTrue(line.hasSuffix("."), "\(screen): \(line)")
                XCTAssertEqual(line.filter { $0 == "." }.count, 1, "\(screen): one sentence")
                XCTAssertLessThanOrEqual(line.count, 80, "\(screen): \(line)")
                XCTAssertFalse(line.contains("!"), "\(screen): \(line)")
            }
            XCTAssertLessThanOrEqual(screen.loadingLine.count, 26, "\(screen): \(screen.loadingLine)")
        }
    }

    func testMarksStayInsideTheirBox() {
        for kind in StateMarkKind.allCases {
            for time in [nil] + stride(from: 0.0, through: 5, by: 0.1).map(Optional.some) {
                let shapes = StateMarkSpec.shapes(kind, time: time)
                XCTAssertFalse(shapes.isEmpty)
                for s in shapes {
                    XCTAssertGreaterThanOrEqual(s.x - s.width / 2, -0.001, "\(kind) at \(String(describing: time))")
                    XCTAssertLessThanOrEqual(s.x + s.width / 2, 1.001, "\(kind) at \(String(describing: time))")
                    XCTAssertGreaterThanOrEqual(s.y - s.height / 2, -0.001, "\(kind) at \(String(describing: time))")
                    XCTAssertLessThanOrEqual(s.y + s.height / 2, 1.001, "\(kind) at \(String(describing: time))")
                    XCTAssertTrue((0...1).contains(s.opacity), "\(kind): \(s.opacity)")
                    XCTAssertTrue((0...2).contains(s.tint))
                }
            }
        }
    }

    func testMarksMoveButTheirStillFrameIsComplete() {
        for kind in StateMarkKind.allCases {
            let still = StateMarkSpec.shapes(kind, time: nil)
            XCTAssertEqual(still, StateMarkSpec.shapes(kind, time: nil))
            XCTAssertNotEqual(StateMarkSpec.shapes(kind, time: 0.2), StateMarkSpec.shapes(kind, time: 1.1), "\(kind) moves")
            XCTAssertEqual(StateMarkSpec.shapes(kind, time: 0.2).count, still.count, "\(kind): the same shapes")
            // A loop ends where it starts.
            let a = StateMarkSpec.shapes(kind, time: 0.3), b = StateMarkSpec.shapes(kind, time: 0.3 + StateMarkSpec.period)
            for (p, q) in zip(a, b) {
                XCTAssertEqual(p.x, q.x, accuracy: 0.0001)
                XCTAssertEqual(p.opacity, q.opacity, accuracy: 0.0001)
            }
        }
        XCTAssertTrue(StateMarkSpec.shapes(.route, time: nil).allSatisfy { $0.opacity == 1 })
        XCTAssertFalse(StateMarkSpec.shapes(.route, time: .nan).isEmpty)
    }

    // MARK: 14 · the people carousel

    func testCarouselPagesAreEachPersonOnce() {
        XCTAssertEqual(PeopleCarousel.pages(["sam", "ava", "sam", "jake"]), ["sam", "ava", "jake"])
        XCTAssertTrue(PeopleCarousel.isNear(0, to: "ava", in: ["sam", "ava", "jake"]))
        XCTAssertTrue(PeopleCarousel.isNear(1, to: "ava", in: ["sam", "ava", "jake"]))
        XCTAssertFalse(PeopleCarousel.isNear(2, to: "sam", in: ["sam", "ava", "jake"]))
        XCTAssertFalse(PeopleCarousel.isNear(0, to: nil, in: ["sam"]))
    }

    func testASwipeIsFeltAndOpeningIsNot() {
        XCTAssertTrue(PeopleCarousel.taps(from: "sam", to: "ava"))
        XCTAssertFalse(PeopleCarousel.taps(from: nil, to: "sam"))
        XCTAssertFalse(PeopleCarousel.taps(from: "sam", to: "sam"))
        XCTAssertFalse(PeopleCarousel.taps(from: "sam", to: nil))
    }

    func testCarouselStaysPutWhenSomeoneLeavesIt() {
        let old = ["sam", "ava", "jake", "ben"]
        XCTAssertEqual(PeopleCarousel.landing(current: "ava", old: old, new: ["sam", "ava", "ben"]), "ava")
        XCTAssertEqual(PeopleCarousel.landing(current: "ava", old: old, new: ["sam", "jake", "ben"]), "jake")
        XCTAssertEqual(PeopleCarousel.landing(current: "ben", old: old, new: ["sam", "ava", "jake"]), "jake")
        XCTAssertNil(PeopleCarousel.landing(current: "ava", old: old, new: []))
    }

    // MARK: 15 · Hall of Fame

    func testTheSealLandsInsideThePhotosCorner() {
        let c = HallOfFameSeal.landing(minX: 16, minY: 60, maxX: 377, maxY: 336)
        XCTAssertEqual(c, CirclePoint(x: 377 - 42, y: 336 - 42))
        XCTAssertEqual(HallOfFameSeal.photo, 56)
        XCTAssertEqual(HallOfFameSeal.slot, 62)
        // A tiny photo: never off its left or top.
        XCTAssertEqual(HallOfFameSeal.landing(minX: 0, minY: 0, maxX: 60, maxY: 60), CirclePoint(x: 30, y: 30))
    }

    func testTheOrbFliesOnlyWhenMarkedHereWithMotionOn() {
        XCTAssertTrue(HallOfFameSeal.flies(markedOnArrival: false, animates: true, still: false))
        XCTAssertFalse(HallOfFameSeal.flies(markedOnArrival: true, animates: true, still: false))
        XCTAssertFalse(HallOfFameSeal.flies(markedOnArrival: false, animates: true, still: true))
        XCTAssertFalse(HallOfFameSeal.flies(markedOnArrival: false, animates: false, still: false))
    }

    // MARK: 17 · star trails

    func testTrailsAreTheSameEveryTimeAndFillTheSky() {
        let trails = StarTrailsSpec.trails()
        XCTAssertEqual(trails, StarTrailsSpec.trails())
        XCTAssertEqual(trails.count, StarTrailsSpec.skyTrails)
        for t in trails {
            XCTAssertTrue((0.08...1).contains(t.radius))
            XCTAssertTrue((0.45...1).contains(t.share))
            XCTAssertTrue((0.35...0.9).contains(t.brightness))
        }
        XCTAssertGreaterThan(trails.map(\.radius).max() ?? 0, 0.95)
        XCTAssertTrue(StarTrailsSpec.trails(count: -1).isEmpty)
    }

    func testTrailsGrowSlowlyAndStop() {
        XCTAssertEqual(StarTrailsSpec.arc(elapsed: 0, pulses: 0, still: false), StarTrailsSpec.shortArc, accuracy: 0.001)
        XCTAssertGreaterThan(StarTrailsSpec.arc(elapsed: 20, pulses: 0, still: false),
                             StarTrailsSpec.arc(elapsed: 5, pulses: 0, still: false))
        XCTAssertLessThanOrEqual(StarTrailsSpec.arc(elapsed: 1e9, pulses: 0, still: false), StarTrailsSpec.longArc)
        // The leading end (turn plus growth) stays under a degree a second.
        for t in stride(from: 0.0, through: 60, by: 5) {
            let speed = StarTrailsSpec.arc(elapsed: t + 1, pulses: 0, still: false) - StarTrailsSpec.arc(elapsed: t, pulses: 0, still: false)
                + StarTrailsSpec.turn(elapsed: t + 1, still: false) - StarTrailsSpec.turn(elapsed: t, still: false)
            XCTAssertLessThan(speed, 1)
        }
        // A success moment lengthens them, only so far.
        XCTAssertEqual(StarTrailsSpec.arc(elapsed: 0, pulses: 1, still: false), StarTrailsSpec.shortArc + StarTrailsSpec.pulseArc, accuracy: 0.001)
        XCTAssertEqual(StarTrailsSpec.arc(elapsed: 0, pulses: 99, still: true), StarTrailsSpec.arc(elapsed: 0, pulses: StarTrailsSpec.maxPulses, still: true))
    }

    func testReduceMotionGetsOneStillFrame() {
        XCTAssertEqual(StarTrailsSpec.arc(elapsed: 3, pulses: 0, still: true), StarTrailsSpec.stillArc)
        XCTAssertEqual(StarTrailsSpec.arc(elapsed: 90, pulses: 0, still: true), StarTrailsSpec.stillArc)
        XCTAssertEqual(StarTrailsSpec.turn(elapsed: 90, still: true), 0)
        XCTAssertEqual(StarTrailsSpec.faceDraw(life: 0, still: true), 1)
    }

    func testFaceTrailsAddUpAndNeverMove() {
        XCTAssertEqual(StarTrailsSpec.faceTrailCount(landedFaces: -1), 0)
        XCTAssertEqual(StarTrailsSpec.faceTrailCount(landedFaces: 3), 3)
        XCTAssertEqual(StarTrailsSpec.faceTrailCount(landedFaces: 400), StarTrailsSpec.maxFaceTrails)
        let radii = (0..<StarTrailsSpec.maxFaceTrails).map { StarTrailsSpec.faceTrail($0).radius }
        XCTAssertEqual(Set(radii).count, radii.count, "each on its own ring")
        XCTAssertLessThan(radii.max() ?? 1, 0.8)
        XCTAssertEqual(StarTrailsSpec.faceDraw(life: 0, still: false), 0)
        XCTAssertEqual(StarTrailsSpec.faceDraw(life: 5, still: false), 1)
    }

    /// Words over the trails keep 4.5:1: the layer is no brighter than the stars the rule covers.
    func testTrailsKeepTheTextContrastRule() {
        XCTAssertLessThanOrEqual(StarTrailsSpec.maxOpacity, OnboardingBackdropSpec.maxStarOpacity)
        XCTAssertGreaterThan(StarTrailsSpec.reach(width: 393, height: 700), 350)
        XCTAssertEqual(StarTrailsSpec.reach(width: 0, height: 0), 0)
    }

    // MARK: 17 · faces flying in from the list

    func testAFaceFliesFromItsRowToTheWeb() {
        let row = CirclePoint(x: 46, y: 410), web = CirclePoint(x: 288, y: 258)
        XCTAssertEqual(FaceFlightSpec.point(from: row, to: web, progress: 0), row)
        XCTAssertEqual(FaceFlightSpec.point(from: row, to: web, progress: 1), web)
        XCTAssertEqual(FaceFlightSpec.scale(progress: 0), 1)
        XCTAssertEqual(FaceFlightSpec.scale(progress: 1), 34.0 / 44, accuracy: 0.0001)
        // It bows off the straight line, but not far.
        let mid = FaceFlightSpec.point(from: row, to: web, progress: 0.5)
        let straight = CirclePoint(x: (row.x + web.x) / 2, y: (row.y + web.y) / 2)
        let off = ((mid.x - straight.x) * (mid.x - straight.x) + (mid.y - straight.y) * (mid.y - straight.y)).squareRoot()
        XCTAssertGreaterThan(off, 5)
        XCTAssertLessThanOrEqual(off, FaceFlightSpec.maxBow + 0.001)
        XCTAssertEqual(FaceFlightSpec.point(from: web, to: web, progress: 0.4), web)
        XCTAssertEqual(FaceFlightSpec.point(from: row, to: web, progress: .nan), web)
    }

    func testARowScrolledAwayStartsAtTheListsEdge() {
        XCTAssertEqual(FaceFlightSpec.start(row: CirclePoint(x: 46, y: 900), listTop: 378, listBottom: 706).y, 706)
        XCTAssertEqual(FaceFlightSpec.start(row: CirclePoint(x: 46, y: 100), listTop: 378, listBottom: 706).y, 378)
        XCTAssertEqual(FaceFlightSpec.start(row: CirclePoint(x: 46, y: 500), listTop: 378, listBottom: 706).y, 500)
    }

    // MARK: 16 · the invite card's neighborhood and sky

    private typealias CardStop = (name: String, latitude: Double?, longitude: Double?)

    /// The card's stops are in timeline order, the logged ones as they were typed.
    func testTheInviteCardPutsEachStopWhereItWasLogged() {
        let stops: [CardStop] = [("Smalls", 40.7344, -74.0027), ("Bar Pisellino", 40.7344, -74.0035), ("Home", nil, nil)]
        let places = InviteCardScene.places(venues: ["bar pisellino", "Home", "Smalls", "Dante"], stops: stops)
        XCTAssertEqual(places, [NightSkyPlace(latitude: 40.7344, longitude: -74.0035), nil,
                                NightSkyPlace(latitude: 40.7344, longitude: -74.0027), nil])
    }

    /// Two stops with one name keep their own spots, and a broken coordinate is no spot.
    func testTwoStopsWithOneNameKeepTheirOwnSpots() {
        let stops: [CardStop] = [("Joe's", 40.73, -74.0), ("Joe's", 40.71, -73.95), ("Nowhere", 400, .nan)]
        let places = InviteCardScene.places(venues: ["Joe's", "Joe's", "Nowhere"], stops: stops)
        XCTAssertEqual(places, [NightSkyPlace(latitude: 40.73, longitude: -74.0),
                                NightSkyPlace(latitude: 40.71, longitude: -73.95), nil])
        XCTAssertEqual(InviteCardScene.places(venues: [], stops: stops), [])
    }

    func testTheInviteCardNamesTheNeighborhoodFromTheStopsOrTheirSpots() {
        let village = NightSkyPlace(latitude: 40.7350, longitude: -74.0035)
        XCTAssertEqual(InviteCardScene.area(areas: ["Chelsea", nil], places: [village, nil]), "Chelsea",
                       "a stop's own name for it comes first")
        XCTAssertEqual(InviteCardScene.area(areas: [nil, nil], places: [village, nil]), "West Village")
        XCTAssertNil(InviteCardScene.area(areas: [nil], places: [NightSkyPlace(latitude: 51.5, longitude: -0.12)]),
                     "far from any neighborhood it knows: no guess")
        XCTAssertNil(InviteCardScene.area(areas: [], places: []))
    }
}
