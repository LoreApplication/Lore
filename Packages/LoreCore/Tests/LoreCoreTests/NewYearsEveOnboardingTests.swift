import XCTest
@testable import LoreCore

/// A first run on December 31 or January 1 leads with New Year's Eve; every other day onboarding
/// stays as it is.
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

    // MARK: The two days

    func testAllOfDecember31LeadsWithTonight() {
        for now in [at(2026, 12, 31, 0), at(2026, 12, 31, 9), at(2026, 12, 31, 18), at(2026, 12, 31, 23, 59, 59)] {
            XCTAssertEqual(night(now), "2026-12-31", "\(now)")
        }
    }

    func testAllOfJanuary1LeadsWithLastNight() {
        for now in [at(2027, 1, 1, 0), at(2027, 1, 1, 3), at(2027, 1, 1, 12), at(2027, 1, 1, 23, 59, 59)] {
            XCTAssertEqual(night(now), "2026-12-31", "\(now)")
        }
    }

    func testEveryOtherDayKeepsTheUsualOnboarding() {
        for now in [at(2026, 12, 30, 23, 59, 59), at(2027, 1, 2, 0), at(2026, 12, 20, 12),
                    at(2027, 6, 15, 12), at(2027, 1, 31, 12), at(2027, 12, 1, 12)] {
            XCTAssertNil(night(now), "\(now)")
        }
    }

    func testFollowsTheYear() {
        XCTAssertEqual(night(at(2027, 12, 31, 20)), "2027-12-31")
        XCTAssertEqual(night(at(2028, 1, 1, 10)), "2027-12-31")
    }

    // MARK: The log that opens by itself after first run

    /// At noon on December 31 there's no New Year's Eve to log yet, and one already logged (on
    /// another phone) isn't logged twice.
    func testTheLogOpensOnlyForANightThatHasStartedAndIsNotLogged() {
        func opens(_ now: Date, logged: Set<String> = []) -> Bool {
            NewYearsEveOnboarding.opensLog("2026-12-31", now: now, calendar: calendar("America/New_York"),
                                           loggedNightDates: logged)
        }
        XCTAssertFalse(opens(at(2026, 12, 31, 0)))
        XCTAssertFalse(opens(at(2026, 12, 31, 12)))
        XCTAssertTrue(opens(at(2026, 12, 31, 18)))
        XCTAssertTrue(opens(at(2027, 1, 1, 1)))
        XCTAssertTrue(opens(at(2027, 1, 1, 14)))
        XCTAssertFalse(opens(at(2027, 1, 1, 14), logged: ["2026-12-31"]))
    }

    // MARK: Time zones and calendars

    /// 10 PM on Dec 30 in New York is already Dec 31 in Tokyo; 10 PM on Jan 1 in New York is
    /// already Jan 2 in London.
    func testFollowsThePhonesTimeZone() {
        XCTAssertNil(night(at(2026, 12, 30, 22)))
        XCTAssertEqual(night(at(2026, 12, 30, 22), zone: "Asia/Tokyo"), "2026-12-31")
        XCTAssertEqual(night(at(2027, 1, 1, 22)), "2026-12-31")
        XCTAssertNil(night(at(2027, 1, 1, 22), zone: "Europe/London"))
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

    func testCopyNamesNewYearsEveAndReusesThePromptWording() {
        XCTAssertEqual(NewYearsEveOnboarding.headline, "Start with New Year's Eve")
        XCTAssertTrue(NewYearsEveOnboarding.primaryAction.hasPrefix("Log your New Year's Eve"),
                      "the same words as the Jan 1 prompt")
        XCTAssertTrue(NewYearsEveOnboarding.primaryAction.hasSuffix("→"), "moves into a flow, like Log last night →")
        XCTAssertTrue(NewYearsEveOnboarding.subhead.hasPrefix("Big night or a quiet one, it's a story."))
        XCTAssertEqual(NewYearsEveOnboarding.overline, NewYearsEveOnboarding.overline.uppercased())
        for line in [NewYearsEveOnboarding.headline, NewYearsEveOnboarding.subhead, NewYearsEveOnboarding.primaryAction] {
            XCTAssertFalse(line.contains("!"), line)
        }
    }

    /// The night it leads with is one the add flow names "New Year's Eve" (`isNewYearsEve`).
    func testTheNightIsADecember31() {
        let n = night(at(2027, 1, 1, 9))
        XCTAssertTrue(n.map(isNewYearsEve) ?? false)
    }
}
