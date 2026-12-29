import XCTest
@testable import LoreCore

/// Loading (Noah, Dec 23 2026): nothing for the first moment, then a calm route that never blinks.
final class RouteLoaderTests: XCTestCase {

    // MARK: When

    func testALoaderThatNeverShowedIsNotHeld() {
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: nil, now: 12), 0)
    }

    func testALoaderIsHeldBrieflyOnceItShows() {
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: 10, now: 10), 0.4, accuracy: 0.0001)
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: 10, now: 10.1), 0.3, accuracy: 0.0001)
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: 10, now: 10.4), 0, accuracy: 0.0001)
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: 10, now: 60), 0)
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: 10, now: 3), 0.4, "never longer than the hold")
        XCTAssertEqual(LoaderTiming.holdLeft(shownAt: .nan, now: 3), 0)
    }

    func testTheWordsComeTwoSecondsIn() {
        XCTAssertEqual(LoaderTiming.quiet, 0.35, accuracy: 0.0001)
        XCTAssertEqual(LoaderTiming.quiet + LoaderTiming.wordsAfterShowing, 2, accuracy: 0.0001)
    }

    func testThePeriodGlowsOnceAndNeverWithReduceMotion() {
        XCTAssertTrue(LaunchGlowSpec.plays(hasPlayed: false, reduceMotion: false, still: false))
        XCTAssertFalse(LaunchGlowSpec.plays(hasPlayed: true, reduceMotion: false, still: false))
        XCTAssertFalse(LaunchGlowSpec.plays(hasPlayed: false, reduceMotion: true, still: false))
        XCTAssertFalse(LaunchGlowSpec.plays(hasPlayed: false, reduceMotion: false, still: true))
        XCTAssertGreaterThanOrEqual(LaunchGlowSpec.rise, 1, "slow, not a flash")
        XCTAssertGreaterThanOrEqual(LaunchGlowSpec.fall, 1, "slow, not a flash")
    }

    // MARK: The curve

    func testALegStartsAndEndsOnItsStops() {
        for route in RouteLoader.routes {
            let legs = RouteLeg.through(route)
            XCTAssertEqual(legs.count, route.count - 1)
            for (i, leg) in legs.enumerated() {
                XCTAssertEqual(leg.from, route[i])
                XCTAssertEqual(leg.to, route[i + 1])
                XCTAssertEqual(leg.first(1), leg, "whole at the stop, so the head lands on it")
                XCTAssertEqual(leg.first(0).to, leg.from)
            }
        }
        XCTAssertTrue(RouteLeg.through([]).isEmpty)
        XCTAssertTrue(RouteLeg.through([.zero]).isEmpty)
    }

    func testPartOfALegStaysOnItsCurve() {
        let leg = RouteLeg(from: .zero, control1: CGPoint(x: 0, y: 8), control2: CGPoint(x: 8, y: 8), to: CGPoint(x: 8, y: 0))
        let half = leg.first(0.5).to
        XCTAssertEqual(Double(half.x), 4, accuracy: 0.0001)
        XCTAssertEqual(Double(half.y), 6, accuracy: 0.0001)
        XCTAssertEqual(leg.first(7).to, leg.to)
        XCTAssertEqual(leg.first(-7).to, leg.from)
    }

    // MARK: The drawing

    func testTheStillPictureIsAWholeRouteWithEveryStopLit() {
        for time in [nil, Double.nan, Double.infinity] {
            let still = RouteLoader.frame(at: time)
            XCTAssertEqual(still.wholeLegs, RouteLoader.routes[0].count - 1)
            XCTAssertEqual(still.lit, RouteLoader.routes[0].map { _ in 1 })
            XCTAssertEqual(still.opacity, 1)
            XCTAssertEqual(still.head, 0, "nothing is travelling")
        }
    }

    /// Calm: nothing jumps between two frames, in brightness or in place, all the way round.
    func testNothingFlashesOrJumps() {
        let step = 1.0 / 30
        let loop = RouteLoader.routes.indices.reduce(0.0) { $0 + RouteLoader.seconds($1) }
        var before = RouteLoader.frame(at: 0)
        for time in stride(from: step, through: loop * 1.5, by: step) {
            let now = RouteLoader.frame(at: time)
            XCTAssertLessThan(abs(now.opacity - before.opacity), 0.1, "at \(time)")
            if now.route == before.route {
                for (a, b) in zip(before.lit, now.lit) { XCTAssertLessThan(abs(a - b), 0.1, "at \(time)") }
                XCTAssertLessThan(abs(now.head - before.head), 0.15, "at \(time)")
                XCTAssertLessThan(distance(headSpot(before), headSpot(now)), 0.06, "at \(time)")
            } else {
                XCTAssertLessThan(before.opacity + now.opacity, 0.02, "routes change while nothing shows, at \(time)")
            }
            before = now
        }
    }

    func testAStopLightsOnlyWhenTheLineReachesIt() {
        for time in stride(from: 0.0, through: 30, by: 0.05) {
            let now = RouteLoader.frame(at: time)
            XCTAssertEqual(now.lit.count, RouteLoader.routes[now.route].count)
            for (stop, lit) in now.lit.enumerated() where lit > 0 {
                XCTAssertLessThanOrEqual(stop, now.wholeLegs, "at \(time)")
            }
            XCTAssertTrue((0...1).contains(now.share))
            XCTAssertTrue((0...1).contains(now.opacity))
        }
    }

    func testEveryRouteTakesItsTurn() {
        let seen = Set(stride(from: 0.0, through: 30, by: 0.1).map { RouteLoader.frame(at: $0).route })
        XCTAssertEqual(seen, Set(RouteLoader.routes.indices))
        XCTAssertGreaterThan(RouteLoader.seconds(0), 5, "slow: a route a few seconds long, not a fast repeat")
    }

    func testStopsKeepRoomForTheirGlow() {
        XCTAssertGreaterThanOrEqual(RouteLoader.margin, max(RouteLoader.stopGlow, RouteLoader.headGlow))
        for point in RouteLoader.routes.flatMap({ $0 }) {
            XCTAssertTrue((0...1).contains(point.x) && (0...1).contains(point.y))
            let spot = RouteLoader.place(point, width: RouteLoader.width, height: RouteLoader.height)
            XCTAssertTrue((RouteLoader.margin...(RouteLoader.width - RouteLoader.margin)).contains(Double(spot.x)))
            XCTAssertTrue((RouteLoader.margin...(RouteLoader.height - RouteLoader.margin)).contains(Double(spot.y)))
        }
    }

    private func headSpot(_ frame: RouteLoader.Frame) -> CGPoint {
        let route = RouteLoader.routes[frame.route]
        let legs = RouteLeg.through(route)
        guard frame.wholeLegs < legs.count else { return route[route.count - 1] }
        return legs[frame.wholeLegs].first(frame.share).to
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        let dx = Double(a.x - b.x), dy = Double(a.y - b.y)
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: The launch screen

    /// The launch screen is the app's own dark ground, on any phone: Lore opens in Dark unless you
    /// chose otherwise, and a white screen before it was the flash.
    func testTheLaunchScreenIsTheAppsGround() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let plist = try String(contentsOf: root.appendingPathComponent("LoreApp/Info.plist"), encoding: .utf8)
        XCTAssertTrue(plist.contains("<key>UILaunchScreen</key>"))
        XCTAssertTrue(plist.contains("<string>LaunchGround</string>"))
        // A generated, empty one would sit beside it.
        let project = try String(contentsOf: root.appendingPathComponent("LoreApp.xcodeproj/project.pbxproj"), encoding: .utf8)
        let app = project.components(separatedBy: "INFOPLIST_FILE = LoreApp/Info.plist;").dropFirst()
        XCTAssertEqual(app.count, 2, "Debug and Release")
        for settings in app {
            let own = settings.components(separatedBy: "name = ").first ?? ""
            XCTAssertFalse(own.contains("UILaunchScreen_Generation = YES"))
        }
        let colour = try Data(contentsOf: root.appendingPathComponent("LoreApp/Assets.xcassets/LaunchGround.colorset/Contents.json"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: colour) as? [String: Any])
        let colors = try XCTUnwrap(json["colors"] as? [[String: Any]])
        XCTAssertEqual(colors.count, 1, "the same on a light phone")
        let parts = try XCTUnwrap((colors[0]["color"] as? [String: Any])?["components"] as? [String: String])
        let hex = try ["red", "green", "blue"].map { try XCTUnwrap(parts[$0]).replacingOccurrences(of: "0x", with: "") }.joined()
        XCTAssertEqual(UInt32(hex, radix: 16), Palette.background.dark)
    }

    // MARK: The small one

    func testTheSmallStarsLightInTurnAndStartOver() {
        let start = SmallLoader.frame(at: 0)
        XCTAssertEqual(start.drawn, 0, accuracy: 0.001)
        XCTAssertEqual(start.lit.last ?? 1, 0, accuracy: 0.001)
        let whole = SmallLoader.frame(at: SmallLoader.loop - SmallLoader.fade)
        XCTAssertEqual(whole.drawn, 2, accuracy: 0.001)
        XCTAssertEqual(whole.lit, [1, 1, 1])
        XCTAssertEqual(whole.opacity, 1, accuracy: 0.001)
        let again = SmallLoader.frame(at: SmallLoader.loop + 0.3), later = SmallLoader.frame(at: SmallLoader.loop * 3 + 0.3)
        XCTAssertEqual(again.drawn, later.drawn, accuracy: 0.001)
        XCTAssertEqual(again.lit[0], later.lit[0], accuracy: 0.001)
        XCTAssertLessThan(SmallLoader.frame(at: SmallLoader.loop - 0.01).opacity, 0.01, "gone before it starts over")
    }

    func testTheSmallStarsNeverJump() {
        var last = SmallLoader.frame(at: 0)
        for step in 1..<Int(SmallLoader.loop * 60) {
            let now = SmallLoader.frame(at: Double(step) / 60)
            XCTAssertLessThan(abs(now.drawn - last.drawn), 0.12, "step \(step)")
            for (a, b) in zip(now.lit, last.lit) { XCTAssertLessThan(abs(a - b), 0.12, "step \(step)") }
            XCTAssertLessThan(abs(now.opacity - last.opacity), 0.12, "step \(step)")
            last = now
        }
    }

    func testTheSmallStarsHeldStill() {
        XCTAssertEqual(SmallLoader.frame(at: nil), SmallLoader.Frame(drawn: 2, lit: [1, 1, 1], opacity: 1))
        for step in 0...40 { XCTAssertGreaterThanOrEqual(SmallLoader.breath(at: Double(step) / 10), 0.399) }
        for star in SmallLoader.stars {
            for side in [star.x, star.y] {
                XCTAssertGreaterThanOrEqual(Double(side) * SmallLoader.side, SmallLoader.dot)
                XCTAssertLessThanOrEqual(Double(side) * SmallLoader.side, SmallLoader.side - SmallLoader.dot)
            }
        }
    }
}
