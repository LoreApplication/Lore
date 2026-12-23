import XCTest
@testable import LoreCore

/// The Orbit bottom nav (OrbitNav.swift): which planets the bar has and what they say, which one
/// is filled in for each tab, where they sit on the arc (labels on one line), the moon and the
/// sun's rings with and without Reduce Motion, and the colors' contrast.
final class OrbitNavTests: XCTestCase {
    private let v2 = MainNav(exploreTab: true, profileV2: true)
    private let explore = MainNav(exploreTab: true, profileV2: false)
    private let plain = MainNav(exploreTab: false, profileV2: false)

    // MARK: Planets, labels and VoiceOver

    func testLaunchBarIsFeedExploreListsYou() {
        let planets = OrbitNav.planets(for: v2)
        XCTAssertEqual(planets.map(\.tab), [.feed, .explore, .lists, .profile])
        XCTAssertEqual(planets.map(\.label), ["feed", "explore", "lists", "you"])
        XCTAssertEqual(planets.map(\.accessibilityLabel), ["Feed", "Explore", "Lists", "Profile"])
    }

    func testProfileSaysYouButVoiceOverSaysProfile() {
        let you = OrbitNav.planet(for: .profile)
        XCTAssertEqual(you.label, "you")
        XCTAssertEqual(you.accessibilityLabel, "Profile")
        XCTAssertNil(you.symbol, "Profile shows your initial, not a symbol")
    }

    /// The UI tests tap the tabs by these, so they stay what the old bar used.
    func testIdentifiersAreTheOldBarsIdentifiers() {
        for tab in MainTab.allCases {
            XCTAssertEqual(OrbitNav.planet(for: tab).identifier, "tab.\(tab.rawValue)")
        }
    }

    func testEveryTabButProfileHasASymbol() {
        for tab in MainTab.allCases where tab != .profile {
            XCTAssertNotNil(OrbitNav.planet(for: tab).symbol, "\(tab)")
        }
    }

    func testActivityDotAndItsLabel() {
        let quiet = OrbitNav.planet(for: .activity, activityUnread: false)
        XCTAssertFalse(quiet.hasDot)
        XCTAssertEqual(quiet.accessibilityLabel, "Activity")
        let new = OrbitNav.planet(for: .activity, activityUnread: true)
        XCTAssertTrue(new.hasDot)
        XCTAssertEqual(new.accessibilityLabel, "Activity, new activity")
        // Only Activity takes the dot.
        XCTAssertFalse(OrbitNav.planets(for: v2, activityUnread: true).contains { $0.hasDot })
    }

    /// The mockup's dot on you, and its VoiceOver label, while follow requests wait.
    func testFollowRequestsPutADotOnYou() {
        XCTAssertFalse(OrbitNav.planet(for: .profile).hasDot)
        let one = OrbitNav.planet(for: .profile, followRequests: 1)
        XCTAssertTrue(one.hasDot)
        XCTAssertEqual(one.accessibilityLabel, "Profile, 1 follow request")
        XCTAssertEqual(OrbitNav.planet(for: .profile, followRequests: 3).accessibilityLabel, "Profile, 3 follow requests")
        XCTAssertEqual(OrbitNav.planet(for: .profile, followRequests: 1).label, "you")
        // Only you takes it.
        XCTAssertEqual(OrbitNav.planets(for: v2, followRequests: 2).filter(\.hasDot).map(\.tab), [.profile])
    }

    func testOtherFlagsKeepTheirBars() {
        XCTAssertEqual(OrbitNav.planets(for: explore).map(\.tab), [.feed, .explore, .activity, .profile])
        XCTAssertEqual(OrbitNav.planets(for: plain).map(\.tab), [.feed, .profile])
    }

    /// No banned copy in the nav (CopyLint covers app strings; this pins the nav's own words).
    func testNavWordsStayClean() {
        let words = MainTab.allCases.flatMap { t -> [String] in
            let p = OrbitNav.planet(for: t, activityUnread: true)
            return [p.label, p.accessibilityLabel]
        }
        for w in words {
            for banned in ["crew", "Priya", "Tacos and a long walk"] {
                XCTAssertFalse(w.localizedCaseInsensitiveContains(banned), w)
            }
        }
    }

    // MARK: Which planet is filled in

    func testEachTabSelectsItsOwnPlanet() {
        for (i, tab) in v2.tabs.enumerated() {
            XCTAssertEqual(OrbitNav.selectedIndex(for: tab, in: v2), i, "\(tab)")
        }
    }

    /// A tab the bar doesn't have fills in the one MainNav sends it to.
    func testTabsOffTheBarSelectWhereTheyLand() {
        XCTAssertEqual(OrbitNav.selectedIndex(for: .activity, in: v2), 0, "Activity is on Feed")
        XCTAssertEqual(OrbitNav.selectedIndex(for: .lists, in: explore), 3, "Lists is on Profile")
        XCTAssertEqual(OrbitNav.selectedIndex(for: .explore, in: plain), 0)
        XCTAssertEqual(OrbitNav.selectedIndex(for: .profile, in: plain), 1)
    }

    // MARK: Where things sit

    /// On the mockup's 393 pt phone, the planets sit where the mockup put them.
    func testPlanetsSitWhereTheMockupPutThem() {
        let c = OrbitNav.planetCenters(count: 4, width: 393)
        let expected: [(Double, Double)] = [(44, 60), (118, 37), (275, 37), (349, 60)]
        for (p, e) in zip(c, expected) {
            XCTAssertEqual(p.x, e.0, accuracy: 0.6)
            XCTAssertEqual(p.y, e.1, accuracy: 0.6)
        }
        XCTAssertEqual(OrbitNav.sunCenter(width: 393), OrbitPoint(x: 196.5, y: 85))
    }

    func testPlanetsSitOnTheArcOnEveryWidth() {
        for width in [320.0, 375, 393, 430, 440] {
            for p in OrbitNav.planetCenters(count: 4, width: width) {
                XCTAssertEqual(p.y, OrbitNav.arcY(x: p.x, width: width), accuracy: 0.001)
            }
        }
    }

    /// The fix to the mockup: every label on one line, under the lowest planets.
    func testLabelsShareOneLine() {
        for width in [375.0, 393, 430] {
            let top = OrbitNav.labelTop(count: 4, width: width)
            let lowest = OrbitNav.planetCenters(count: 4, width: width).map(\.y).max()!
            XCTAssertEqual(top, lowest + OrbitNav.planetDiameter / 2 + OrbitNav.labelGap)
            for p in OrbitNav.planetCenters(count: 4, width: width) {
                XCTAssertGreaterThanOrEqual(top, p.y + OrbitNav.planetDiameter / 2, "label under every planet")
            }
        }
        XCTAssertEqual(OrbitNav.labelTop(count: 4, width: 393), 91, accuracy: 0.6)
    }

    /// Tap areas are at least 44 pt and don't overlap each other or the sun, from the 375 pt phones
    /// (SE, mini) up.
    func testTapTargetsAreBigEnoughAndApart() {
        XCTAssertGreaterThanOrEqual(OrbitNav.planetDiameter, 44)
        XCTAssertGreaterThanOrEqual(OrbitNav.planetButtonWidth, 44)
        XCTAssertGreaterThanOrEqual(OrbitNav.sunDiameter, 44)
        for width in [375.0, 393, 402, 430, 440] {
            let xs = OrbitNav.planetCenters(count: 4, width: width).map(\.x)
            let half = OrbitNav.planetButtonWidth / 2
            for (a, b) in zip(xs, xs.dropFirst()) where !(a < width / 2 && b > width / 2) {
                XCTAssertGreaterThanOrEqual(b - a, OrbitNav.planetButtonWidth, "\(width): planets overlap")
            }
            let sunLeft = width / 2 - OrbitNav.sunDiameter / 2, sunRight = width / 2 + OrbitNav.sunDiameter / 2
            XCTAssertLessThanOrEqual(xs[1] + half, sunLeft + 0.5, "\(width): Explore runs into the sun")
            XCTAssertGreaterThanOrEqual(xs[2] - half, sunRight - 0.5, "\(width): Lists runs into the sun")
            XCTAssertGreaterThanOrEqual(xs[0] - half, 0, "\(width): Feed off the edge")
            XCTAssertLessThanOrEqual(xs[3] + half, width, "\(width): you off the edge")
        }
    }

    func testTwoTabsTakeTheOuterPlaces() {
        let c = OrbitNav.planetCenters(count: 2, width: 393)
        XCTAssertEqual(c.map(\.x)[0], 44, accuracy: 0.6)
        XCTAssertEqual(c.map(\.x)[1], 349, accuracy: 0.6)
        XCTAssertEqual(OrbitNav.shares(count: 0), [])
        XCTAssertEqual(OrbitNav.shares(count: 3).count, 3)
    }

    func testRoomUnderTheSunWithoutAHomeIndicator() {
        XCTAssertEqual(OrbitNav.extraBottomPadding(bottomInset: 34), 0)
        XCTAssertEqual(OrbitNav.extraBottomPadding(bottomInset: 0), 14)
        XCTAssertEqual(OrbitNav.extraBottomPadding(bottomInset: -3), 14)
    }

    // MARK: Motion

    func testMoonGoesAroundOnceEvery14Seconds() {
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: 0, reduceMotion: false), -40)
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: 3.5, reduceMotion: false), 50, accuracy: 0.001)
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: 7, reduceMotion: false), 140, accuracy: 0.001)
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: 14, reduceMotion: false), -40, accuracy: 0.001)
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: 17.5, reduceMotion: false), 50, accuracy: 0.001)
        XCTAssertTrue(OrbitNav.moonMoves(reduceMotion: false))
    }

    func testMoonStaysStillWithReduceMotion() {
        XCTAssertFalse(OrbitNav.moonMoves(reduceMotion: true))
        for t in [0.0, 1, 3.5, 7, 100] {
            XCTAssertEqual(OrbitNav.moonAngle(elapsed: t, reduceMotion: true), OrbitNav.moonStartAngle)
        }
    }

    func testMoonAngleHandlesOddTimes() {
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: -5, reduceMotion: false), -40)
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: .nan, reduceMotion: false), -40)
        XCTAssertEqual(OrbitNav.moonAngle(elapsed: .infinity, reduceMotion: false), -40)
    }

    func testMoonCirclesAt29Points() {
        for angle in [-40.0, 0, 90, 200] {
            let o = OrbitNav.moonOffset(angle: angle)
            XCTAssertEqual((o.x * o.x + o.y * o.y).squareRoot(), 29, accuracy: 0.0001)
        }
        // -40° is up and to the right (y grows downward).
        let start = OrbitNav.moonOffset(angle: -40)
        XCTAssertGreaterThan(start.x, 0)
        XCTAssertLessThan(start.y, 0)
    }

    func testSunSendsOutTwoRings() {
        let rings = OrbitNav.sunRings(reduceMotion: false)
        XCTAssertEqual(rings.count, 2)
        XCTAssertEqual(rings.map(\.delay), [0, 0.18])
        XCTAssertTrue(rings.allSatisfy { $0.endScale == 2.3 && $0.duration == 0.9 && $0.startOpacity == 0.8 })
    }

    func testReduceMotionDropsTheRingsAndPresses() {
        XCTAssertEqual(OrbitNav.sunRings(reduceMotion: true), [])
        XCTAssertEqual(OrbitNav.planetPressScale(reduceMotion: true), 1)
        XCTAssertEqual(OrbitNav.sunPressScale(reduceMotion: true), 1)
        XCTAssertLessThan(OrbitNav.planetPressScale(reduceMotion: false), 1)
        XCTAssertLessThan(OrbitNav.sunPressScale(reduceMotion: false), 1)
    }

    /// The plus turns over once, whole turns only so it lands the right way round, goes a little
    /// past, and is done while the rings are still going out.
    func testThePlusFlipsOnceWithTheRings() throws {
        let flip = try XCTUnwrap(OrbitNav.plusFlip(reduceMotion: false))
        XCTAssertEqual(flip.degrees, 360)
        XCTAssertGreaterThan(flip.overshootDegrees, 5)
        XCTAssertLessThan(flip.overshootDegrees, 45, "a settle, not a second flip")
        let ringsEnd = OrbitNav.sunRings(reduceMotion: false).map { $0.delay + $0.duration }.max() ?? 0
        XCTAssertLessThan(flip.peakTime, 0.3, "quick: it's over before the opening covers it")
        XCTAssertLessThan(flip.peakTime, ringsEnd)
        XCTAssertNil(OrbitNav.plusFlip(reduceMotion: true), "Reduce Motion: the sun only brightens")
    }

    // MARK: The fade

    func testFadeIsSolidUnderTheLabels() {
        let stops = OrbitNav.scrimStops(reduceTransparency: false)
        XCTAssertEqual(stops.first?.opacity, 0)
        XCTAssertEqual(stops.last?.opacity, 1)
        let solidFrom = stops.first { $0.opacity == 1 }!.location * OrbitNav.referenceHeight
        XCTAssertLessThanOrEqual(solidFrom, OrbitNav.labelTop(count: 4, width: 393) + 4,
                                 "labels sit on the solid page, never on a photo")
    }

    func testReduceTransparencyMakesTheFadeSolid() {
        let stops = OrbitNav.scrimStops(reduceTransparency: true)
        let solidFrom = stops.first { $0.opacity == 1 }!.location * OrbitNav.referenceHeight
        XCTAssertEqual(solidFrom, 12, accuracy: 0.001)
        XCTAssertLessThan(solidFrom, OrbitNav.planetCenters(count: 4, width: 393).map(\.y).min()! - 22,
                          "solid behind every planet")
    }

    // MARK: Contrast (WCAG 2)

    private func ratio(_ a: UInt32, _ b: UInt32) -> Double { ColorMath.contrastRatio(a, b) }

    /// The labels sit on the page (the app's and the facelift's grounds); the off icons sit on
    /// the planet. Both need 4.5:1 in light and dark. The mockup's light off color was 4.17:1.
    func testOffLabelsAndIconsReadInLightAndDark() {
        let grounds: [(ColorPair, String)] = [(FaceliftPalette.navBar, "planet"),
                                              (FaceliftPalette.background, "facelift page"),
                                              (Palette.background, "page")]
        for (ground, name) in grounds {
            for (fg, mode, bg) in [(FaceliftPalette.navOff.light, "light", ground.light),
                                   (FaceliftPalette.navOff.dark, "dark", ground.dark)] {
                let r = ratio(fg, bg)
                XCTAssertGreaterThanOrEqual(r, 4.5, "off on \(name), \(mode): \((r * 100).rounded() / 100):1")
            }
        }
        XCTAssertLessThan(ratio(0x7A716A, FaceliftPalette.navBar.light), 4.5, "the mockup's value, for the record")
    }

    func testOnLabelAndFilledPlanetRead() {
        for page in [FaceliftPalette.background, Palette.background] {
            XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.navOn.light, page.light), 4.5)
            XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.navOn.dark, page.dark), 4.5)
        }
        // The icon on a filled planet is drawn in the page color.
        XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.background.light, FaceliftPalette.navOn.light), 4.5)
        XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.background.dark, FaceliftPalette.navOn.dark), 4.5)
    }

    func testInkReadsOnTheSun() {
        for stop in FaceliftPalette.pastel {
            XCTAssertGreaterThanOrEqual(ratio(FaceliftPalette.ink, stop.hex), 3, String(format: "%06X", stop.hex))
        }
    }

    // MARK: Profile's initial

    func testProfileInitial() {
        XCTAssertEqual(OrbitNav.initial(for: "maya"), "M")
        XCTAssertEqual(OrbitNav.initial(for: ""), "")
        XCTAssertEqual(OrbitNav.initial(for: "_noah"), "N")
    }

    /// Log a night's opening starts at the nav's sun, on either kind of phone, open or folded.
    func testSunCenterMeasuredFromTheScreensBottom() {
        XCTAssertEqual(OrbitNav.sunCenterFromBottom(bottomInset: 34, collapsed: false), 65)
        XCTAssertEqual(OrbitNav.sunCenterFromBottom(bottomInset: 0, collapsed: false), 45)
        XCTAssertEqual(OrbitNav.sunCenterFromBottom(bottomInset: 34, collapsed: true),
                       65 - OrbitCollapse.collapsedSunDrop)
        XCTAssertEqual(OrbitNav.sunCenterFromBottom(bottomInset: 0, collapsed: true),
                       45 - OrbitCollapse.collapsedSunDrop)
    }
}
