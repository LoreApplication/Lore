import XCTest
@testable import LoreCore

/// January 1's "Out last night?" (`NewYearsReminder`), the New Year's Eve 2026 badge's date rule,
/// and the feed card's words about both.
final class NewYearsReminderTests: XCTestCase {
    private func calendar(_ id: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: id)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        calendar().date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: m))!
    }

    private func decide(_ now: Date, allowed: Bool = true, done: Set<String> = [],
                        pending: Date? = nil) -> NewYearsReminder.Decision {
        NewYearsReminder.decide(now: now, calendar: calendar(), allowed: allowed, doneNights: done, pending: pending)
    }

    func testElevenOnJanuaryFirstFromAnyTimeInDecember() {
        let eleven = at(2027, 1, 1, 11)
        for now in [at(2026, 12, 1, 0), at(2026, 12, 30, 13), at(2026, 12, 31, 12), at(2026, 12, 31, 23, 59),
                    at(2027, 1, 1, 0), at(2027, 1, 1, 3, 59), at(2027, 1, 1, 7), at(2027, 1, 1, 10, 59)] {
            XCTAssertEqual(NewYearsReminder.fireDate(now: now, calendar: calendar()), eleven, "\(now)")
            XCTAssertEqual(NewYearsReminder.fireDate(now: now, calendar: calendar(.buddhist)), eleven, "\(now)")
        }
        XCTAssertEqual(NewYearsReminder.fireDate(now: at(2027, 12, 30, 9), calendar: calendar()), at(2028, 1, 1, 11))
        XCTAssertEqual(lastNightReminderNightDate(fireDate: eleven, calendar: calendar()), "2026-12-31")
    }

    func testOnePMAfterAVeryLateNight() {
        for now in [at(2027, 1, 1, 4), at(2027, 1, 1, 6, 59)] {
            XCTAssertEqual(NewYearsReminder.fireDate(now: now, calendar: calendar()), at(2027, 1, 1, 13))
        }
    }

    func testNothingOnceItHasPassedOrBeforeDecember() {
        for now in [at(2027, 1, 1, 11), at(2027, 1, 1, 12), at(2027, 1, 2, 5), at(2026, 11, 30, 23)] {
            XCTAssertNil(NewYearsReminder.fireDate(now: now, calendar: calendar()), "\(now)")
            // Whatever is set stays: at noon that is the 1 PM one.
            XCTAssertEqual(decide(now, pending: at(2027, 1, 1, 13)), .leave)
        }
    }

    func testSetOnceAndTheLaterHourIsKept() {
        let eleven = at(2027, 1, 1, 11), one = at(2027, 1, 1, 13)
        XCTAssertEqual(decide(at(2026, 12, 30, 13)), .set(eleven))
        XCTAssertEqual(decide(at(2026, 12, 31, 20), pending: eleven), .leave)
        XCTAssertEqual(decide(at(2027, 1, 1, 5), pending: eleven), .set(one))
        XCTAssertEqual(decide(at(2027, 1, 1, 9), pending: one), .leave)
    }

    func testLoggedAskedOrNudgedTakesItOut() {
        for now in [at(2026, 12, 31, 22), at(2027, 1, 1, 1), at(2027, 1, 1, 8)] {
            XCTAssertEqual(decide(now, done: ["2026-12-31"], pending: at(2027, 1, 1, 11)), .remove)
            XCTAssertEqual(decide(now, done: ["2026-12-30", "2025-12-31"]), .set(at(2027, 1, 1, 11)))
        }
    }

    func testNotificationsOffSetsNothing() {
        XCTAssertEqual(decide(at(2026, 12, 30, 13), allowed: false), .leave)
        XCTAssertEqual(decide(at(2026, 12, 31, 23), allowed: false, done: ["2026-12-31"]), .remove)
    }

    /// "Take a picture!" that night and the reminder on January 1. Any other night has one of them.
    func testNewYearsEveGetsBoth() {
        func decision(_ day: Int, reminder: Date?) -> EveningNudgeDecision {
            let night = String(format: "2026-12-%02d", day)
            return eveningNudgeDecision(EveningNudgeState(
                enabled: true, now: at(2026, 12, day, 20),
                candidates: [EveningNudgeCandidate(trigger: .settledIn, fireDate: at(2026, 12, day, 22))],
                otherPushes: reminder.map { [LorePush(kind: .lastNightReminder, fireDate: $0, nightDate: night)] } ?? []),
                calendar: calendar())
        }
        for reminder in [at(2027, 1, 1, 11), nil] {
            XCTAssertEqual(decision(31, reminder: reminder),
                           .schedule(trigger: .settledIn, fireDate: at(2026, 12, 31, 22), nightDate: "2026-12-31",
                                     dropsLastNightReminder: false))
        }
        XCTAssertEqual(decision(30, reminder: at(2026, 12, 31, 11)),
                       .schedule(trigger: .settledIn, fireDate: at(2026, 12, 30, 22), nightDate: "2026-12-30",
                                 dropsLastNightReminder: true))
    }

    func testTheBadgeIsForThatOneNight() {
        XCTAssertTrue(NewYearsBadge.isEarned(nightDates: ["2026-12-04", "2026-12-31"]))
        for other in ["2025-12-31", "2027-12-31", "2026-12-30", "2027-01-01"] {
            XCTAssertFalse(NewYearsBadge.isEarned(nightDates: [other]), other)
        }
        XCTAssertFalse(NewYearsBadge.isEarned(nightDates: []))
        XCTAssertEqual(NewYearsBadge.line, "You logged New Year's Eve 2026")
    }

    /// Something is waiting only for a night with a badge: everyone who logs it gets that.
    func testTheReminderPromisesOnlyWhatIsThere() {
        XCTAssertEqual(NewYearsReminder.body(night: "2026-12-31"), "Add your New Year's Eve. Something special is waiting.")
        XCTAssertEqual(NewYearsReminder.body(night: "2027-12-31"), "Add your New Year's Eve and its photos.")
    }

    func testTheCardSaysWhatWaits() {
        XCTAssertEqual(NewYearsEvePromptCopy.message(now: at(2027, 1, 1, 9), calendar: calendar()),
                       "Add the night and your photos. You get the New Year's Eve 2026 badge, and once the friends you tag rank it too, you all get a pack to open.")
        // No badge is promised for a year that has none.
        XCTAssertFalse(NewYearsEvePromptCopy.message(now: at(2028, 1, 1, 9), calendar: calendar()).contains("badge"))
    }
}
