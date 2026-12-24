import XCTest
@testable import LoreCore

/// The New Year's look (`NewYearsLook`): on for two days by the date alone, and never harder to read
/// than any other day.
final class NewYearsLookTests: XCTestCase {
    private func calendar(_ zone: String = "America/New_York", _ id: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: id)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0, _ mi: Int = 0, _ s: Int = 0) -> Date {
        calendar().date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi, second: s))!
    }

    private func moment(_ now: Date, _ cal: Calendar? = nil) -> NewYearsLook.Moment? {
        NewYearsLook.at(now, calendar: cal ?? calendar())?.moment
    }

    // MARK: When

    func testOnForTheTwoDaysOnly() {
        XCTAssertNil(moment(at(2026, 12, 30, 23, 59, 59)))
        XCTAssertEqual(moment(at(2026, 12, 31)), .eve)
        XCTAssertEqual(moment(at(2026, 12, 31, 23, 59, 59)), .eve)
        XCTAssertEqual(moment(at(2027, 1, 1)), .midnight)
        XCTAssertEqual(moment(at(2027, 1, 1, 0, 0, 59)), .midnight)
        XCTAssertEqual(moment(at(2027, 1, 1, 0, 1)), .day)
        XCTAssertEqual(moment(at(2027, 1, 1, 23, 59, 59)), .day)
        XCTAssertNil(moment(at(2027, 1, 2)))
    }

    /// Two days in a year, whatever the day.
    func testItIsOffEveryOtherDayOfTheYear() {
        let on = (0..<365).filter { moment(calendar().date(byAdding: .day, value: $0, to: at(2026, 6, 1, 12))!) != nil }
        XCTAssertEqual(on.count, 2)
    }

    func testAnyPhoneCalendarAndTheLocalDay() {
        for id in [Calendar.Identifier.buddhist, .japanese, .hebrew, .islamicUmmAlQura] {
            let look = NewYearsLook.at(at(2026, 12, 31, 20), calendar: calendar("America/New_York", id))
            XCTAssertEqual(look?.newYear, 2027, "\(id)")
        }
        XCTAssertEqual(moment(at(2026, 12, 31, 22), calendar("Europe/London")), .day)
        XCTAssertNil(moment(at(2027, 1, 1, 22), calendar("Europe/London")))
    }

    func testItKnowsWhenItNextChanges() {
        func next(_ now: Date) -> Date? { NewYearsLook.nextChange(after: now, calendar: calendar()) }
        XCTAssertEqual(next(at(2026, 12, 30, 12)), at(2026, 12, 31))
        XCTAssertEqual(next(at(2026, 12, 31, 12)), at(2027, 1, 1))
        XCTAssertEqual(next(at(2027, 1, 1)), at(2027, 1, 1, 0, 1))
        XCTAssertEqual(next(at(2027, 1, 1, 9)), at(2027, 1, 2), "off by itself")
        XCTAssertNil(next(at(2027, 1, 2)))
        XCTAssertNil(next(at(2026, 7, 4)))
    }

    // MARK: Midnight

    func testTheSweepRunsOnceAndNotForReduceMotion() throws {
        let look = try XCTUnwrap(NewYearsLook.at(at(2026, 12, 31, 23), calendar: calendar()))
        XCTAssertEqual(look.turn, at(2027, 1, 1))
        XCTAssertEqual(look.sweep(at: at(2026, 12, 31, 23, 59, 59), still: false), 0)
        let mid = look.sweep(at: look.turn.addingTimeInterval(NewYearsLook.sweepDuration / 2), still: false)
        XCTAssertEqual(mid, NewYearsLook.sweepArc / 2, accuracy: 0.001)
        XCTAssertEqual(look.sweep(at: at(2027, 1, 1, 9), still: false), NewYearsLook.sweepArc)
        XCTAssertEqual(look.sweep(at: at(2027, 1, 1, 9), still: true), 0)
    }

    func testTheDateLine() {
        func line(_ now: Date) -> String? { NewYearsLook.at(now, calendar: calendar())?.kicker }
        XCTAssertEqual(line(at(2026, 12, 31, 20)), "new year's eve · dec 31")
        XCTAssertEqual(line(at(2027, 1, 1)), "2026 → 2027")
        XCTAssertEqual(line(at(2027, 1, 1, 3)), "new year's day · jan 1")
        XCTAssertEqual(NewYearsLook.at(at(2027, 1, 1), calendar: calendar())?.spokenKicker, "2026 to 2027")
    }

    // MARK: Text over it

    private func hex(_ pair: ColorPair, _ dark: Bool) -> UInt32 { dark ? pair.dark : pair.light }

    /// The everyday trails' inks, as `TabSkyTests` has them.
    private func everyday(_ dark: Bool) -> [UInt32] {
        dark ? [0xF3EEE6, 0xF9A8C9, 0xFFCBA4, 0xCDB4F6] : [0x1A1614, 0xD4578E, 0xD9773A, 0x8B62D6]
    }

    /// On every tab and in first run, the worst pixel under text is no worse than any other day's.
    func testTextReadsAtLeastAsWellAsEveryOtherDay() {
        for dark in [true, false] {
            let page = hex(Palette.background, dark)
            let layers = [MainTab.feed, .explore, .lists, .profile].map { TabSkySpec.opacity(on: $0, dark: dark) }
                + [StarTrailsSpec.maxOpacity]
            for opacity in layers {
                func worst(_ inks: [UInt32], _ alpha: Double, _ text: UInt32, scrim: Bool) -> Double {
                    inks.map { ink in
                        var pixel = OnboardingBackdropSpec.blend(ink, over: page, alpha: alpha)
                        if scrim {
                            pixel = OnboardingBackdropSpec.blend(page, over: pixel, alpha: OnboardingBackdropSpec.scrimOpacity)
                        }
                        return ColorMath.contrastRatio(text, pixel)
                    }.min() ?? 0
                }
                let lifted = opacity * NewYearsLook.lift(dark: dark)
                for (text, scrim) in [(Palette.text, false), (Palette.textSecondary, true), (Palette.accent, true)] {
                    XCTAssertGreaterThanOrEqual(
                        worst(NewYearsLook.inks(dark: dark), lifted, hex(text, dark), scrim: scrim),
                        worst(everyday(dark), opacity, hex(text, dark), scrim: scrim), "dark \(dark) at \(opacity)")
                }
            }
        }
    }

    /// The warmed wordmark sits straight on the Feed's trails.
    func testTheWordmarkReadsOnTheTrails() {
        for dark in [true, false] {
            let alpha = TabSkySpec.opacity(on: .feed, dark: dark) * NewYearsLook.lift(dark: dark)
            for ink in NewYearsLook.inks(dark: dark) {
                let pixel = OnboardingBackdropSpec.blend(ink, over: hex(Palette.background, dark), alpha: alpha)
                XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(hex(NewYearsLook.wordmarkEnd, dark), pixel), 4.5)
            }
        }
    }

    func testThePlusReadsOnTheSun() {
        for stop in NewYearsLook.sun {
            XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(FaceliftPalette.ink, stop.hex), 4.5)
        }
    }

    func testMostTrailsAreGold() {
        let gold = Set(NewYearsLook.inks(dark: true).prefix(2))
        let inks = (0..<StarTrailsSpec.skyTrails).map { NewYearsLook.ink(forTrail: $0, dark: true) }
        XCTAssertGreaterThan(inks.filter(gold.contains).count, inks.count * 3 / 4)
        XCTAssertEqual(Set(inks), Set(NewYearsLook.inks(dark: true)), "and every pastel is there")
    }
}
