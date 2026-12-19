import XCTest
@testable import LoreCore

/// New night out opens on the night you mean (`defaultLogNightDate`), and "+" opens last night's
/// draft only when that night is the one it would open on (`NightDraftRules.plusDraftNight`).
final class DefaultLogNightDateTests: XCTestCase {

    private func calendar(_ id: Calendar.Identifier = .gregorian, zone: String = "America/New_York") -> Calendar {
        var cal = Calendar(identifier: id)
        cal.timeZone = TimeZone(identifier: zone)!
        return cal
    }

    /// A moment given as local wall-clock time in `cal`'s time zone.
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, in cal: Calendar) -> Date {
        var greg = Calendar(identifier: .gregorian)
        greg.timeZone = cal.timeZone
        return greg.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func night(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0,
                       logged: Set<String> = [], cal: Calendar? = nil) -> String {
        let cal = cal ?? calendar()
        return defaultLogNightDate(now: at(y, m, d, h, min, in: cal), calendar: cal, loggedNightDates: logged)
    }

    // MARK: Before 7 AM: last night, still going

    func testAfterMidnightIsLastNight() {
        XCTAssertEqual(night(2026, 12, 12, 0, 30), "2026-12-11")
        XCTAssertEqual(night(2026, 12, 12, 6, 59), "2026-12-11")
    }

    func testBefore7AMIsLastNightEvenIfItIsLogged() {
        // Logged at 1 AM and still out: it is still that night.
        XCTAssertEqual(night(2026, 12, 12, 2, logged: ["2026-12-11"]), "2026-12-11")
    }

    // MARK: 7 AM to 5 PM: last night until it's logged

    func testMorningAfterIsLastNightWhenItIsNotLogged() {
        XCTAssertEqual(night(2026, 12, 12, 7, 0), "2026-12-11")
        XCTAssertEqual(night(2026, 12, 12, 11), "2026-12-11")
        XCTAssertEqual(night(2026, 12, 12, 16, 59), "2026-12-11")
    }

    func testMorningAfterIsTodayOnceLastNightIsLogged() {
        XCTAssertEqual(night(2026, 12, 12, 7, 0, logged: ["2026-12-11"]), "2026-12-12")
        XCTAssertEqual(night(2026, 12, 12, 13, logged: ["2026-12-11", "2026-12-04"]), "2026-12-12")
    }

    func testAnOlderLoggedNightDoesNotCount() {
        XCTAssertEqual(night(2026, 12, 12, 10, logged: ["2026-12-10"]), "2026-12-11")
    }

    // MARK: From 5 PM: tonight

    func testFrom5PMIsToday() {
        XCTAssertEqual(night(2026, 12, 12, 17, 0), "2026-12-12")
        XCTAssertEqual(night(2026, 12, 12, 23, 59), "2026-12-12")
    }

    // MARK: Dates

    func testCrossesMonthAndYear() {
        XCTAssertEqual(night(2027, 1, 1, 9), "2026-12-31")
        XCTAssertEqual(night(2027, 1, 1, 3), "2026-12-31")
        XCTAssertEqual(night(2026, 12, 1, 10), "2026-11-30")
    }

    func testDayClocksSpringForward() {
        // US clocks went forward at 2:00 AM on March 8, 2026.
        XCTAssertEqual(night(2026, 3, 8, 3), "2026-03-07")
        XCTAssertEqual(night(2026, 3, 8, 12), "2026-03-07")
        XCTAssertEqual(night(2026, 3, 8, 18), "2026-03-08")
    }

    /// The phone's time zone decides: one instant is a different night in each place.
    func testUsesThePhonesTimeZone() {
        // 15:00 UTC on Dec 12: 7 AM in Los Angeles, 10 AM in New York, midnight in Tokyo.
        let instant = self.at(2026, 12, 12, 15, in: calendar(zone: "UTC"))
        func nightIn(_ zone: String, logged: Set<String> = []) -> String {
            defaultLogNightDate(now: instant, calendar: calendar(zone: zone), loggedNightDates: logged)
        }
        XCTAssertEqual(nightIn("America/Los_Angeles"), "2026-12-11")
        XCTAssertEqual(nightIn("America/New_York"), "2026-12-11")
        XCTAssertEqual(nightIn("America/New_York", logged: ["2026-12-11"]), "2026-12-12")
        // Midnight in Tokyo: still the night of Dec 12 there.
        XCTAssertEqual(nightIn("Asia/Tokyo"), "2026-12-12")
        // 3 PM in London: last night. 10 PM in Bangkok: tonight.
        XCTAssertEqual(nightIn("Europe/London"), "2026-12-11")
        XCTAssertEqual(nightIn("Asia/Bangkok"), "2026-12-12")
    }

    func testNonGregorianPhoneCalendarStillWritesAnISODate() {
        let cal = calendar(.buddhist)
        XCTAssertEqual(night(2026, 12, 12, 10, cal: cal), "2026-12-11")
        XCTAssertEqual(night(2026, 12, 12, 20, cal: cal), "2026-12-12")
    }

    // MARK: "+" and last night's draft

    private func plus(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0,
                      logged: Set<String> = [], cal: Calendar? = nil) -> String? {
        let cal = cal ?? calendar()
        return NightDraftRules.plusDraftNight(now: at(y, m, d, h, min, in: cal), calendar: cal,
                                              loggedNightDates: logged)
    }

    func testPlusOffersLastNightsDraftTheMorningAfter() {
        XCTAssertEqual(plus(2026, 12, 12, 7, 0), "2026-12-11")
        XCTAssertEqual(plus(2026, 12, 12, 11), "2026-12-11")
        XCTAssertEqual(plus(2026, 12, 12, 16, 59), "2026-12-11")
    }

    func testPlusOffersNoDraftWhileTheNightIsGoing() {
        XCTAssertNil(plus(2026, 12, 12, 1))
        XCTAssertNil(plus(2026, 12, 12, 6, 59))
    }

    func testPlusOffersNoDraftFrom5PM() {
        // The morning debrief can still draft last night until 7 PM; "+" is for tonight by then.
        XCTAssertEqual(NightDraftRules.draftNight(now: at(2026, 12, 12, 18, in: calendar()), calendar: calendar()),
                       "2026-12-11")
        XCTAssertNil(plus(2026, 12, 12, 17, 0))
        XCTAssertNil(plus(2026, 12, 12, 18))
        XCTAssertNil(plus(2026, 12, 12, 22))
    }

    func testPlusOffersNoDraftOnceLastNightIsLogged() {
        XCTAssertNil(plus(2026, 12, 12, 10, logged: ["2026-12-11"]))
    }

    func testPlusOpensTheDraftEvenAfterTheDebriefAskedAboutIt() {
        // The debrief asks once; "+" is someone asking, so it still opens the draft.
        let cal = calendar()
        let now = at(2026, 12, 12, 10, in: cal)
        XCTAssertNil(NightDraftRules.promptNight(now: now, calendar: cal, loggedNightDates: [],
                                                 debriefShownNight: "2026-12-11"))
        XCTAssertEqual(plus(2026, 12, 12, 10), "2026-12-11")
    }

    func testPlusDraftNightIsAlwaysTheNightTheFormWouldOpenOn() {
        let cal = calendar()
        var now = at(2026, 12, 12, 0, in: cal)
        let end = at(2026, 12, 13, 0, in: cal)
        while now < end {
            for logged in [Set<String>(), ["2026-12-11"]] {
                if let draft = NightDraftRules.plusDraftNight(now: now, calendar: cal, loggedNightDates: logged) {
                    XCTAssertEqual(draft, defaultLogNightDate(now: now, calendar: cal, loggedNightDates: logged))
                }
            }
            now = now.addingTimeInterval(15 * 60)
        }
    }

    func testPlusUsesThePhonesTimeZone() {
        // 15:00 UTC on Dec 12: 10 AM in New York and 3 PM in London (draft); midnight in Tokyo
        // and 10 PM in Bangkok (none).
        let instant = self.at(2026, 12, 12, 15, in: calendar(zone: "UTC"))
        func draft(_ zone: String) -> String? {
            NightDraftRules.plusDraftNight(now: instant, calendar: calendar(zone: zone), loggedNightDates: [])
        }
        XCTAssertEqual(draft("America/New_York"), "2026-12-11")
        XCTAssertEqual(draft("Europe/London"), "2026-12-11")
        XCTAssertNil(draft("Asia/Tokyo"))
        XCTAssertNil(draft("Asia/Bangkok"))
    }
}
