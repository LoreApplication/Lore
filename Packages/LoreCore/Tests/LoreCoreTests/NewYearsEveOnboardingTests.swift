import XCTest
@testable import LoreCore

/// First run ends on New Year's Eve from January 1 to 7, and its photos step says a little about it
/// from December 31; the rest of the year it stays as it is.
final class NewYearsEveOnboardingTests: XCTestCase {

    private func calendar(_ zone: String, _ id: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: id)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0,
                    in zone: String = "America/New_York") -> Date {
        calendar(zone).date(from: DateComponents(year: year, month: month, day: day,
                                                 hour: hour, minute: minute, second: second))!
    }

    private func night(_ now: Date, zone: String = "America/New_York", logged: Set<String> = []) -> String? {
        NewYearsEveOnboarding.night(now: now, calendar: calendar(zone), loggedNightDates: logged)
    }

    // MARK: Where first run ends

    /// Before midnight there's no night yet.
    func testDecember31EndsAsUsual() {
        for now in [at(2026, 12, 31, 0), at(2026, 12, 31, 18), at(2026, 12, 31, 23, 59, 59)] {
            XCTAssertNil(night(now), "\(now)")
        }
    }

    func testJanuary1To7EndsOnTheNight() {
        for now in [at(2027, 1, 1, 7), at(2027, 1, 1, 12), at(2027, 1, 2, 0), at(2027, 1, 7, 23, 59, 59)] {
            XCTAssertEqual(night(now), "2026-12-31", "\(now)")
        }
    }

    /// Regression: someone who joined at the party, at half past midnight, was sent to log a night that
    /// was still going, under "Start with New Year's Eve".
    func testTheNightIsLeftAloneUntilItIsOver() throws {
        let cal = calendar("America/New_York")
        for now in [at(2027, 1, 1, 0), at(2027, 1, 1, 0, 30), at(2027, 1, 1, 6, 59)] {
            XCTAssertNil(night(now), "\(now)")
            let words = try XCTUnwrap(NewYearsEveOnboarding.photosStep(now: now, calendar: cal))
            XCTAssertEqual(words.title, FirstRunCopy.nightsTitle, "\(now)")
            XCTAssertEqual(words.line, NewYearsEveOnboarding.eveLine, "\(now)")
        }
        XCTAssertEqual(NewYearsEveOnboarding.photosStep(now: at(2027, 1, 1, 7), calendar: cal)?.title,
                       NewYearsEveOnboarding.headline)
    }

    func testEveryOtherDayEndsAsUsual() {
        for now in [at(2026, 12, 20, 12), at(2027, 1, 8, 0), at(2027, 6, 15, 12), at(2027, 12, 1, 12)] {
            XCTAssertNil(night(now), "\(now)")
        }
    }

    func testFollowsTheYear() {
        XCTAssertEqual(night(at(2028, 1, 1, 10)), "2027-12-31")
    }

    // MARK: Time zones and calendars

    /// 10 PM on Dec 31 in New York is already Jan 1 in Tokyo.
    func testFollowsThePhonesTimeZone() {
        XCTAssertNil(night(at(2026, 12, 31, 22)))
        XCTAssertEqual(night(at(2026, 12, 31, 22), zone: "Asia/Tokyo"), "2026-12-31", "noon there")
        XCTAssertEqual(night(at(2027, 1, 7, 22)), "2026-12-31")
        XCTAssertNil(night(at(2027, 1, 7, 22), zone: "Europe/London"))
    }

    /// A phone set to another calendar still gets the Gregorian New Year's Eve, as nights are stored.
    func testAnyCalendarGivesTheGregorianNight() {
        let now = at(2027, 1, 1, 10)
        for id in [Calendar.Identifier.buddhist, .japanese, .hebrew, .islamicUmmAlQura] {
            var c = Calendar(identifier: id)
            c.timeZone = TimeZone(identifier: "America/New_York")!
            XCTAssertEqual(NewYearsEveOnboarding.night(now: now, calendar: c), "2026-12-31", "\(id)")
        }
    }

    // MARK: Already logged

    /// An account that had Lore on another phone may have logged the night already: then the
    /// usual onboarding.
    func testAnAlreadyLoggedNightKeepsTheUsualOnboarding() {
        XCTAssertNil(night(at(2027, 1, 1, 10), logged: ["2026-12-31"]))
        XCTAssertEqual(night(at(2027, 1, 1, 10), logged: ["2025-12-31", "2026-12-30"]), "2026-12-31")
    }

    // MARK: Copy

    func testThePhotosStepSaysALittleAboutTheNight() throws {
        let cal = calendar("America/New_York")
        let eve = try XCTUnwrap(NewYearsEveOnboarding.photosStep(now: at(2026, 12, 31, 20), calendar: cal))
        XCTAssertEqual(eve.title, FirstRunCopy.nightsTitle, "the night isn't there to start with yet")
        let after = try XCTUnwrap(NewYearsEveOnboarding.photosStep(now: at(2027, 1, 2, 11), calendar: cal))
        XCTAssertEqual(after.title, "Start with New Year's Eve")
        XCTAssertNil(after.line, "the title says it; the usual line about photos is under it")
        XCTAssertNotNil(NewYearsEveOnboarding.photosStep(now: at(2027, 1, 7, 23), calendar: cal))
        for now in [at(2026, 12, 30, 12), at(2027, 1, 8, 0), at(2027, 7, 1, 12)] {
            XCTAssertNil(NewYearsEveOnboarding.photosStep(now: now, calendar: cal), "\(now)")
        }
        for words in [eve, after] {
            for text in [words.overline, words.title, words.line ?? ""] { XCTAssertFalse(text.contains("!"), text) }
        }
    }

    /// The night it leads with is one the add flow names "New Year's Eve" (`isNewYearsEve`).
    func testTheNightIsADecember31() {
        let n = night(at(2027, 1, 1, 9))
        XCTAssertTrue(n.map(isNewYearsEve) ?? false)
    }
}
