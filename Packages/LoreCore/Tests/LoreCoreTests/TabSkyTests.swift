import XCTest
@testable import LoreCore

/// The star trails behind the main tabs (`TabSkySpec`): how many, how bright, and that text over
/// them still reads.
final class TabSkyTests: XCTestCase {
    private let tabsWithSky: [MainTab] = [.feed, .explore, .profile]

    /// The trails' colors as the app draws them: the sky's ink, then the faces' three.
    private func trailInks(dark: Bool) -> [UInt32] {
        dark ? [0xF3EEE6, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6] : [0x1A1614, 0xD4578E, 0xD9773A, 0x8B62D6]
    }

    private func hex(_ pair: ColorPair, dark: Bool) -> UInt32 { dark ? pair.dark : pair.light }

    // MARK: Whose trails

    func testANewAccountsSkyIsNotBare() {
        XCTAssertEqual(TabSkySpec.landedFaces(following: nil), TabSkySpec.restingFaces)
        XCTAssertEqual(TabSkySpec.landedFaces(following: 0), TabSkySpec.restingFaces)
        XCTAssertGreaterThan(TabSkySpec.restingFaces, 0)
    }

    func testEachPersonYouFollowAddsATrailUpToTheMost() {
        XCTAssertEqual(TabSkySpec.landedFaces(following: 1), TabSkySpec.restingFaces + 1)
        XCTAssertEqual(TabSkySpec.landedFaces(following: 4), TabSkySpec.restingFaces + 4)
        XCTAssertEqual(TabSkySpec.landedFaces(following: 500), StarTrailsSpec.maxFaceTrails)
        XCTAssertEqual(TabSkySpec.landedFaces(following: .max), StarTrailsSpec.maxFaceTrails)
        XCTAssertEqual(TabSkySpec.landedFaces(following: -2), TabSkySpec.restingFaces)
    }

    // MARK: How bright

    func testEachSkyIsNoBrighterThanFirstRunsAndActivityAndListsHaveNone() {
        for dark in [true, false] {
            for tab in tabsWithSky {
                let opacity = TabSkySpec.opacity(on: tab, dark: dark)
                XCTAssertGreaterThan(opacity, 0, "\(tab)")
                XCTAssertLessThanOrEqual(opacity, StarTrailsSpec.maxOpacity, "\(tab)")
            }
            XCTAssertEqual(TabSkySpec.opacity(on: .activity, dark: dark), 0)
            XCTAssertEqual(TabSkySpec.opacity(on: .lists, dark: dark), 0, "a plain page (Ben, Dec 27)")
        }
    }

    func testLightIsQuieterThanDarkAndExploreIsTheQuietest() {
        for tab in tabsWithSky {
            XCTAssertLessThan(TabSkySpec.opacity(on: tab, dark: false), TabSkySpec.opacity(on: tab, dark: true), "\(tab)")
            for dark in [true, false] {
                XCTAssertGreaterThanOrEqual(TabSkySpec.opacity(on: tab, dark: dark),
                                            TabSkySpec.opacity(on: .explore, dark: dark), "\(tab)")
            }
        }
    }

    /// Bright enough to see: the sky's own ink stands off the page by 1.4:1 on every tab with a sky.
    func testTheTrailsShowOnEveryTab() {
        for dark in [true, false] {
            let page = hex(Palette.background, dark: dark)
            for tab in tabsWithSky {
                let pixel = TabSkySpec.brightestPixel(ink: trailInks(dark: dark)[0], background: page, on: tab, dark: dark)
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(pixel, page), 1.4, "\(tab) dark: \(dark)")
            }
        }
    }

    // MARK: Text over it

    func testMainTextReadsStraightOnTheTrails() {
        for dark in [true, false] {
            let page = hex(Palette.background, dark: dark)
            for tab in tabsWithSky {
                for ink in trailInks(dark: dark) {
                    let pixel = TabSkySpec.brightestPixel(ink: ink, background: page, on: tab, dark: dark)
                    XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(Palette.text, dark: dark), pixel), 4.5,
                                                String(format: "%@ dark %d on %06X", tab.rawValue, dark ? 1 : 0, pixel))
                }
            }
        }
    }

    func testQuieterTextReadsOnTheScrim() {
        let quiet = [Palette.textSecondary, Palette.accent]
        for dark in [true, false] {
            let page = hex(Palette.background, dark: dark)
            for tab in tabsWithSky {
                for ink in trailInks(dark: dark) {
                    let pixel = TabSkySpec.scrimmedPixel(ink: ink, background: page, on: tab, dark: dark)
                    for text in quiet {
                        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(text, dark: dark), pixel), 4.5,
                                                    String(format: "%@ dark %d on %06X", tab.rawValue, dark ? 1 : 0, pixel))
                    }
                }
            }
        }
    }

    // MARK: Clear of the nav, and when it rests

    func testTheTrailsFadeOutAboveTheNav() {
        XCTAssertEqual(TabSkySpec.strength(atHeight: 0), 1)
        XCTAssertEqual(TabSkySpec.strength(atHeight: TabSkySpec.fadeStart), 1, accuracy: 0.0001)
        XCTAssertEqual(TabSkySpec.strength(atHeight: (TabSkySpec.fadeStart + TabSkySpec.fadeEnd) / 2), 0.5, accuracy: 0.0001)
        XCTAssertEqual(TabSkySpec.strength(atHeight: TabSkySpec.fadeEnd), 0, accuracy: 0.0001)
        XCTAssertEqual(TabSkySpec.strength(atHeight: 1), 0)
    }

    func testKeepsMovingInLowPowerModeButNotWithReduceMotion() {
        XCTAssertFalse(TabSkySpec.isStill(reduceMotion: false, lowPower: false))
        XCTAssertFalse(TabSkySpec.isStill(reduceMotion: false, lowPower: true))
        XCTAssertTrue(TabSkySpec.isStill(reduceMotion: true, lowPower: false))
        XCTAssertTrue(TabSkySpec.isStill(reduceMotion: true, lowPower: true))
    }

    func testTurnsAndGrowsTwiceAsFastAsFirstRun() {
        for t in [1.0, 10, 60, 600] {
            XCTAssertEqual(TabSkySpec.turn(elapsed: t, still: false),
                           2 * StarTrailsSpec.turn(elapsed: t, still: false), accuracy: 0.0001)
            // The same arc in half the time.
            XCTAssertEqual(TabSkySpec.arc(elapsed: t, pulses: 0, still: false),
                           StarTrailsSpec.arc(elapsed: 2 * t, pulses: 0, still: false), accuracy: 0.0001)
        }
        XCTAssertEqual(TabSkySpec.turn(elapsed: 10, still: false), 5, accuracy: 0.0001)
        XCTAssertEqual(StarTrailsSpec.turn(elapsed: 10, still: false), 2.5, accuracy: 0.0001, "first run unchanged")
        XCTAssertEqual(TabSkySpec.turn(elapsed: 10, still: true), 0)
        XCTAssertEqual(TabSkySpec.arc(elapsed: 10, pulses: 0, still: true), StarTrailsSpec.stillArc)
    }

    func testIncreaseContrastTakesItAway() {
        XCTAssertTrue(TabSkySpec.isShown(increasedContrast: false))
        XCTAssertFalse(TabSkySpec.isShown(increasedContrast: true))
    }
}
