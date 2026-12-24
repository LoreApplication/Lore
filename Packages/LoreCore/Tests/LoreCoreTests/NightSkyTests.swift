import XCTest
@testable import LoreCore

/// The sky over your night: the astronomy against known positions (fixed dates, reference values
/// from astronomy-engine 2.1.19, which drew the mockups), the window's geometry, the words, and the
/// contrast of the words on the sky.
final class NightSkyAstronomyTests: XCTestCase {
    /// What the sky must be within, in degrees (the spec asks for about 1°).
    let tolerance = 0.5

    private func at(_ iso: String, _ lat: Double, _ lon: Double) throws -> NightSkySnapshot {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: iso))
        return NightSkySnapshot(place: NightSkyPlace(latitude: lat, longitude: lon), time: time)
    }

    private func assertNear(_ p: SkyPosition?, _ alt: Double, _ az: Double, _ what: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        guard let p else { return XCTFail("\(what) missing", file: file, line: line) }
        let d = p.degrees(to: SkyPosition(altitude: alt, azimuth: az))
        XCTAssertLessThan(d, tolerance, "\(what): \(p.altitude), \(p.azimuth) is \(d)° from \(alt), \(az)",
                          file: file, line: line)
    }

    private func planet(_ sky: NightSkySnapshot, _ name: String) -> SkyPosition? {
        sky.planets.first { $0.name == name }?.position
    }

    /// Orion over Smalls (West Village) at 1:20 AM on Dec 20 2026, the crawl's last stop.
    func testOrionOverNYCAt120AMOnDec20() throws {
        let sky = try at("2026-12-20T06:20:00Z", 40.7344, -74.0027)
        assertNear(sky.stars["aOri"], 51.93, 214.62, "Betelgeuse")
        assertNear(sky.stars["aCMa"], 32.04, 189.34, "Sirius")
        assertNear(sky.stars["aUMi"], 41.03, 359.26, "Polaris")
        XCTAssertLessThan(try XCTUnwrap(sky.stars["aLyr"]).altitude, 0, "Vega is down")
        assertNear(sky.moon.position, 19.64, 276.58, "the Moon")
        XCTAssertEqual(sky.moon.litFraction, 0.8032, accuracy: 0.01)
        XCTAssertEqual(sky.moon.phase, 127.37, accuracy: 1)
        XCTAssertEqual(sky.moon.phaseName, "waxing gibbous")
        assertNear(sky.sun, -64.74, 52.96, "the Sun")
        assertNear(planet(sky, "Jupiter"), 45.97, 116.85, "Jupiter")
        assertNear(planet(sky, "Mars"), 36.77, 108.66, "Mars")
        assertNear(planet(sky, "Saturn"), -7.53, 278.23, "Saturn")
        assertNear(planet(sky, "Venus"), -23.58, 86.02, "Venus")
    }

    func testBarPisellinoAt910PM() throws {
        let sky = try at("2026-12-20T02:10:00Z", 40.7330, -74.0033)
        assertNear(sky.stars["aOri"], 40.02, 120.02, "Betelgeuse rising in the east")
        assertNear(sky.stars["aCMa"], 13.62, 126.77, "Sirius")
        assertNear(sky.moon.position, 61.40, 218.34, "the Moon")
        XCTAssertEqual(sky.moon.litFraction, 0.7874, accuracy: 0.01)
        assertNear(planet(sky, "Saturn"), 36.90, 231.62, "Saturn")
        assertNear(planet(sky, "Jupiter"), 0.19, 71.93, "Jupiter on the horizon")
    }

    func testSummerRooftopJul31() throws {
        let sky = try at("2026-08-01T02:30:00Z", 40.7220, -73.9573)
        assertNear(sky.stars["aLyr"], 84.87, 109.93, "Vega overhead")
        assertNear(sky.moon.position, 11.72, 112.48, "the Moon rising")
        XCTAssertEqual(sky.moon.litFraction, 0.9393, accuracy: 0.01)
        XCTAssertEqual(sky.moon.phaseName, "waning gibbous")
        assertNear(sky.sun, -20.94, 320.97, "the Sun")
    }

    func testDinnerAtDanteMoonDown() throws {
        let sky = try at("2026-12-05T00:00:00Z", 40.7290, -74.0006)
        XCTAssertLessThan(sky.moon.position.altitude, 0)
        assertNear(sky.moon.position, -56.94, 313.97, "the Moon, below")
        XCTAssertEqual(sky.moon.litFraction, 0.1497, accuracy: 0.01)
        XCTAssertEqual(sky.moon.phaseName, "waning crescent")
        assertNear(planet(sky, "Saturn"), 49.34, 166.87, "Saturn")
        assertNear(sky.stars["aOri"], 5.47, 84.79, "Betelgeuse just up")
    }

    /// Other places and years: the maths isn't tuned to New York in December.
    func testOtherPlacesAndYears() throws {
        let london = try at("2030-06-21T22:30:00Z", 51.5074, -0.1278)
        assertNear(london.stars["aLyr"], 64.44, 107.16, "Vega over London")
        assertNear(london.stars["aUMi"], 50.94, 0.32, "Polaris over London")
        assertNear(planet(london, "Jupiter"), 19.77, 201.56, "Jupiter over London")
        assertNear(london.moon.position, -6.94, 79.27, "the Moon, London")

        let sydney = try at("2028-03-10T11:00:00Z", -33.8688, 151.2093)
        assertNear(sydney.stars["aCMa"], 63.02, 303.59, "Sirius over Sydney")
        assertNear(sydney.moon.position, 37.57, 50.45, "the Moon, Sydney")
        XCTAssertEqual(sydney.moon.litFraction, 0.9939, accuracy: 0.01)
        XCTAssertEqual(sydney.moon.phaseName, "full")
        assertNear(planet(sydney, "Jupiter"), 30.04, 60.67, "Jupiter over Sydney")

        let la = try at("2025-02-14T06:00:00Z", 34.0522, -118.2437)
        assertNear(la.stars["aOri"], 53.47, 229.43, "Betelgeuse over LA")
        assertNear(planet(la, "Mars"), 80.32, 217.73, "Mars over LA")
        assertNear(planet(la, "Jupiter"), 47.65, 265.50, "Jupiter over LA")
        assertNear(la.moon.position, 35.68, 108.41, "the Moon, LA")
    }

    func testBrightPlanetsAreBright() throws {
        let sky = try at("2026-12-20T06:20:00Z", 40.7344, -74.0027)
        let mags = Dictionary(uniqueKeysWithValues: sky.planets.map { ($0.name, $0.magnitude) })
        XCTAssertEqual(try XCTUnwrap(mags["Venus"]), -4.71, accuracy: 0.3)
        XCTAssertEqual(try XCTUnwrap(mags["Jupiter"]), -2.34, accuracy: 0.3)
        XCTAssertEqual(try XCTUnwrap(mags["Mars"]), 0.12, accuracy: 0.3)
        XCTAssertEqual(try XCTUnwrap(mags["Saturn"]), 0.68, accuracy: 0.3)
    }

    func testCatalogIsWhole() {
        XCTAssertGreaterThan(NightSkyCatalog.stars.count, 150)
        XCTAssertEqual(NightSkyCatalog.figures.count, 23)
        XCTAssertEqual(Set(NightSkyCatalog.stars.map(\.key)).count, NightSkyCatalog.stars.count, "keys are unique")
        for figure in NightSkyCatalog.figures {
            for (a, b) in figure.segments {
                XCTAssertNotNil(NightSkyCatalog.byKey[a], "\(figure.name): \(a)")
                XCTAssertNotNil(NightSkyCatalog.byKey[b], "\(figure.name): \(b)")
            }
            XCTAssertTrue(NightSkyScene.fame.contains(figure.name), figure.name)
        }
        XCTAssertEqual(NightSkyCatalog.byKey["aOri"]?.name, "Betelgeuse")
        XCTAssertEqual(NightSkyCatalog.byKey["aCMa"]?.magnitude, -1.46)
    }
}

final class NightSkySceneTests: XCTestCase {
    private func smalls() throws -> NightSkySnapshot {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z"))
        return NightSkySnapshot(place: NightSkyPlace(latitude: 40.7344, longitude: -74.0027), time: time)
    }

    private func dante() throws -> NightSkySnapshot {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-05T00:00:00Z"))
        return NightSkySnapshot(place: NightSkyPlace(latitude: 40.7290, longitude: -74.0006), time: time)
    }

    /// V4: the moon sits in the free corner between the buttons, above the print.
    func testTheMoonLandsInItsSlot() throws {
        let scene = NightSkyScene(sky: try smalls(), width: 393, height: 560, slot: NightSkyVariant.print.slot)
        XCTAssertEqual(scene.hero, .moon)
        let moon = try XCTUnwrap(scene.moon)
        XCTAssertEqual(moon.center.x, 196.5, accuracy: 0.001)
        XCTAssertEqual(moon.center.y, 32, accuracy: 0.001)
        XCTAssertEqual(moon.radius, 9)
        XCTAssertEqual(moon.litFraction, 0.8032, accuracy: 0.01)
        // Overhead is toward the middle of the block: straight down from a moon at the top.
        XCTAssertEqual(scene.zenith.x, 196.5, accuracy: 0.001)
        XCTAssertGreaterThan(scene.zenith.y, moon.center.y)
        XCTAssertEqual(scene.horizonRadius, 320, accuracy: 0.001)
    }

    /// C1: the moon low on the right, under the route.
    func testCardMoonLowOnTheRight() throws {
        let scene = NightSkyScene(sky: try smalls(), width: 306, height: 544, slot: NightSkyCardVariant.c1Slot)
        let moon = try XCTUnwrap(scene.moon)
        XCTAssertEqual(moon.center.x, 266, accuracy: 0.001)
        XCTAssertEqual(moon.center.y, 474, accuracy: 0.001)
    }

    /// Every star is where it really was relative to the moon: the angle on the block matches the
    /// angle in the sky, at 160 points per radian near overhead (stereographic).
    func testStarsKeepTheirPlaceAroundTheMoon() throws {
        let sky = try smalls()
        let scene = NightSkyScene(sky: sky, width: 393, height: 560, slot: NightSkyVariant.print.slot)
        let rr = { (alt: Double) in 2 * 160 * tan((90 - alt) * Double.pi / 180 / 2) }
        // Distance from overhead on the block is the stereographic radius of the star's altitude.
        let betelgeuse = try XCTUnwrap(sky.stars["aOri"])
        let dot = try XCTUnwrap(scene.dots.first { d in
            let dx = d.center.x - scene.zenith.x, dy = d.center.y - scene.zenith.y
            return abs((dx * dx + dy * dy).squareRoot() - rr(betelgeuse.altitude)) < 0.01
                && d.radius == NightSkyScene.starRadius(0.50)
        })
        XCTAssertEqual(dot.opacity, 1)
        XCTAssertEqual(dot.fill, .solid(0xFBBCD4), "Betelgeuse keeps its red tint")
    }

    /// Stars sized and lit by magnitude, as in the mockup.
    func testStarSizesAndBrightness() {
        XCTAssertEqual(NightSkyScene.starRadius(-1.46), 0.55 + 5.86 * 0.34, accuracy: 1e-9)
        XCTAssertEqual(NightSkyScene.starRadius(0.5), 1.876, accuracy: 1e-9)
        XCTAssertEqual(NightSkyScene.starRadius(4.29), 0.6, "never smaller than 0.6")
        XCTAssertEqual(NightSkyScene.starOpacity(0.5), 1)
        XCTAssertEqual(NightSkyScene.starOpacity(1.5), 0.92)
        XCTAssertEqual(NightSkyScene.starOpacity(2.5), 0.78)
        XCTAssertEqual(NightSkyScene.starOpacity(3.5), 0.58)
    }

    /// Hairline constellations; the best-known one up is a little brighter.
    func testOrionIsTheHighlightedFigure() throws {
        let scene = NightSkyScene(sky: try smalls(), width: 393, height: 560, slot: NightSkyVariant.print.slot)
        XCTAssertEqual(scene.highlighted, "Orion")
        XCTAssertFalse(scene.lines.isEmpty)
        XCTAssertTrue(scene.lines.allSatisfy { ($0.width == 0.65 && $0.opacity == 0.34) || ($0.width == 0.5 && $0.opacity == 0.16) })
        XCTAssertTrue(scene.lines.contains { $0.opacity == 0.34 }, "Orion's lines are on the block")
        // Only the brightest stars (1.2 or brighter) get a halo, at 30%.
        let starHalos = scene.halos.filter { if case .solid = $0.fill { return true } else { return false } }
        XCTAssertFalse(starHalos.isEmpty)
        XCTAssertTrue(starHalos.allSatisfy { $0.opacity == 0.3 })
    }

    /// With the moon down, the brightest planet takes its corner, with a glow.
    func testBrightestPlanetTakesTheMoonsCornerWhenItsDown() throws {
        let scene = NightSkyScene(sky: try dante(), width: 393, height: 560, slot: NightSkyVariant.print.slot)
        XCTAssertNil(scene.moon)
        XCTAssertEqual(scene.hero, .planet("Saturn"))
        let glow = try XCTUnwrap(scene.halos.first { $0.fill == .moonGlow })
        XCTAssertEqual(glow.center.x, 196.5, accuracy: 0.001)
        XCTAssertEqual(glow.center.y, 32, accuracy: 0.001)
        XCTAssertEqual(glow.radius, 27)
    }

    /// Nothing is drawn far outside the block.
    func testEverythingDrawnIsNearTheBlock() throws {
        let scene = NightSkyScene(sky: try smalls(), width: 306, height: 544, slot: NightSkyCardVariant.c1Slot)
        for d in scene.dots {
            XCTAssertTrue(d.center.x > -40 && d.center.x < 346 && d.center.y > -40 && d.center.y < 584)
        }
    }

    func testMoonShape() throws {
        XCTAssertNil(NightSkyScene.moonLitOutline(radius: 9, litFraction: 0), "new: nothing lit")
        let full = try XCTUnwrap(NightSkyScene.moonLitOutline(radius: 9, litFraction: 1))
        XCTAssertTrue(full.allSatisfy { abs(($0.x * $0.x + $0.y * $0.y).squareRoot() - 9) < 1e-9 })
        // Gibbous: the terminator bulges past the middle, away from the lit limb (+x).
        let gibbous = try XCTUnwrap(NightSkyScene.moonLitOutline(radius: 9, litFraction: 0.8, segments: 32))
        XCTAssertEqual(try XCTUnwrap(gibbous.map(\.x).min()), -9 * 0.6, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(gibbous.map(\.x).max()), 9, accuracy: 1e-9)
        // Crescent: lit only on the +x side.
        let crescent = try XCTUnwrap(NightSkyScene.moonLitOutline(radius: 9, litFraction: 0.2, segments: 32))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(crescent.map(\.x).min()), -1e-9)
    }

    func testThePocketsAroundTheWords() {
        let p = NightSkyPocket(x: 10, y: 20, width: 100, height: 78)
        let lines = p.lines(2)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[1].y, 59)
        XCTAssertEqual(lines[1].height, 39)
        let box = lines[0].box(pad: 6)
        XCTAssertEqual(box.x, 4)
        XCTAssertEqual(box.y, 20 - 3.6, accuracy: 1e-9)
        XCTAssertEqual(box.width, 112)
        XCTAssertEqual(box.radius, 25.5)
    }

    /// One switch: V4 today, V2 and V3 one value away.
    func testTheVariantSwitch() {
        XCTAssertEqual(NightSkyVariant.current, .print)
        XCTAssertEqual(Set(NightSkyVariant.allCases), [.skyHeader, .skyCard, .print])
    }
}

final class NightSkyWordsTests: XCTestCase {
    func testVoiceOverLine() throws {
        let time = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z"))
        let sky = NightSkySnapshot(place: NightSkyPlace(latitude: 40.7344, longitude: -74.0027), time: time)
        XCTAssertEqual(NightSkyWords.voiceOver(sky, stopName: "Smalls", time: "1:20 AM"),
                       "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion.")
        let dinner = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-05T00:00:00Z"))
        let dante = NightSkySnapshot(place: NightSkyPlace(latitude: 40.7290, longitude: -74.0006), time: dinner)
        XCTAssertEqual(NightSkyWords.voiceOver(dante, stopName: "Dante", time: "7:00 PM"),
                       "Sky over Dante at 7:00 PM: no moon yet, Saturn.")
    }

    func testCardCaption() {
        XCTAssertEqual(NightSkyWords.caption(stopName: "Smalls", time: "1:20 AM"), "sky over smalls · 1:20 am")
        XCTAssertEqual(NightSkyWords.caption(stopName: " ", time: "11:00 PM"), "sky at 11:00 pm")
    }

    func testCardRouteAndDateLine() {
        XCTAssertEqual(NightSkyWords.cardRoute([(name: "Bar Pisellino", minutes: 1270), (name: "Employees Only", minutes: 1385),
                                                (name: "Smalls", minutes: 80)]),
                       "Bar Pisellino \u{2192} Employees Only \u{2192} Smalls")
        XCTAssertEqual(NightSkyWords.cardRoute([(name: "Westlight", minutes: 22 * 60 + 30)]), "Westlight, 10:30 PM")
        XCTAssertEqual(NightSkyWords.cardRoute([(name: "Dante", minutes: nil)]), "Dante")
        XCTAssertNil(NightSkyWords.cardRoute([]))
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(NightSkyWords.cardDateLine(date: "2026-12-19", area: "West Village", locale: us),
                       "sat, dec 19\u{00A0}· west village")
        XCTAssertEqual(NightSkyWords.cardDateLine(date: "2026-12-19", area: nil, locale: us), "sat, dec 19")
    }

    func testNoBannedWords() {
        let words = [NightSkyWords.caption(stopName: "Smalls", time: "1:20 AM")] + NightSkyScene.fame
        for w in words {
            XCTAssertNil(w.range(of: "crew", options: .caseInsensitive), w)
        }
    }
}

final class NightSkyMomentTests: XCTestCase {
    private let ny = TimeZone(identifier: "America/New_York")!

    /// The crawl: the sky is over its last stop, Smalls, at 1:20 AM, the morning after the night's date.
    func testLastStopAfterMidnight() throws {
        let m = try XCTUnwrap(NightSkyMoment.of(date: "2026-12-19", stops: [
            (name: "Employees Only", minutes: 23 * 60 + 5, latitude: 40.7335, longitude: -74.0061),
            (name: "Smalls", minutes: 80, latitude: 40.7344, longitude: -74.0027),
            (name: "Bar Pisellino", minutes: 21 * 60 + 10, latitude: 40.7330, longitude: -74.0033),
        ], timeZone: ny))
        XCTAssertEqual(m.stopName, "Smalls")
        XCTAssertEqual(m.place, NightSkyPlace(latitude: 40.7344, longitude: -74.0027))
        XCTAssertEqual(m.time, ISO8601DateFormatter().date(from: "2026-12-20T06:20:00Z"))
        XCTAssertEqual(m.minutes, 80)
    }

    /// A last stop with no place: the latest stop that has one.
    func testLatestStopWithAPlace() throws {
        let m = try XCTUnwrap(NightSkyMoment.of(date: "2026-12-04", stops: [
            (name: "Dante", minutes: 19 * 60, latitude: 40.7290, longitude: -74.0006),
            (name: "Somewhere", minutes: 22 * 60, latitude: nil, longitude: nil),
        ], timeZone: ny))
        XCTAssertEqual(m.stopName, "Dante")
        XCTAssertEqual(m.time, ISO8601DateFormatter().date(from: "2026-12-05T00:00:00Z"))
    }

    /// The stop's own 11 PM, wherever the phone is when the night is looked at.
    func testATimeIsThePlacesOwn() throws {
        let london = try XCTUnwrap(NightSkyMoment.known(date: "2026-12-19", stops: [
            (name: "Swift Soho", minutes: 23 * 60, latitude: 51.5136, longitude: -0.1310)]))
        XCTAssertEqual(london.time, ISO8601DateFormatter().date(from: "2026-12-19T23:00:00Z"))
        let la = try XCTUnwrap(NightSkyMoment.of(date: "2026-12-19", stops: [
            (name: "Tenants", minutes: 60, latitude: 34.0522, longitude: -118.2437)]))
        XCTAssertEqual(la.time, ISO8601DateFormatter().date(from: "2026-12-20T09:00:00Z"))
    }

    /// No place anywhere: New York's sky, over the last stop, and 11 PM when it has no time.
    func testNoPlaceIsNewYork() throws {
        let m = try XCTUnwrap(NightSkyMoment.of(date: "2026-07-31", stops: [
            (name: "Westlight", minutes: nil, latitude: nil, longitude: nil),
        ], timeZone: ny))
        XCTAssertEqual(m.place, .newYork)
        XCTAssertEqual(m.stopName, "Westlight")
        XCTAssertEqual(m.time, ISO8601DateFormatter().date(from: "2026-08-01T03:00:00Z"))
        XCTAssertNil(NightSkyMoment.of(date: "", stops: [], timeZone: ny))
        XCTAssertNotNil(NightSkyMoment.of(date: "2026-07-31", stops: [], timeZone: ny))
    }
}

/// Words stay 4.5:1 or better on the sky. The sky block is the same dark night in light and dark
/// mode, so one check covers both.
final class NightSkyContrastTests: XCTestCase {
    func testEveryWordClearsAAOnTheBrightestSkyBehindIt() {
        let bg = NightSkyInk.brightestBehindWords
        for ink in NightSkyInk.words {
            let ratio = ColorMath.contrastRatio(ink, bg)
            XCTAssertGreaterThanOrEqual(ratio, 4.5, String(format: "%06X on %06X is %.2f:1", ink, bg, ratio))
        }
    }

    func testEveryWordClearsAAOnEverySkyStop() {
        for (stop, _) in NightSkyInk.gradient {
            for ink in NightSkyInk.words {
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(ink, stop), 4.5)
            }
        }
    }

    func testBrightestBehindWordsIsStillNight() {
        // The pocket keeps the sky dark under the words: well under 10% luminance.
        XCTAssertLessThan(ColorMath.relativeLuminance(NightSkyInk.brightestBehindWords), 0.1)
    }
}
