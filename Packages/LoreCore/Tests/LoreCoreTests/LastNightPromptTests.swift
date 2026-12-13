import XCTest
@testable import LoreCore

/// The morning debrief and the "Out last night?" reminder share one rule
/// (`lastNightPrompt`, option (b) in #123): the reminder is set for every unlogged night and
/// opens the debrief when a detected visit belongs to that night, otherwise the add flow;
/// once the debrief has asked about a night, nothing asks about it again.
final class LastNightPromptTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func local(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    private func prompt(logged: Bool = false, debriefShown: Bool = false, authorized: Bool = true,
                        visit: String? = "2026-12-04") -> LastNightPrompt {
        lastNightPrompt(nightDate: "2026-12-04", nightLogged: logged, debriefShown: debriefShown,
                        locationAuthorized: authorized, visitNightDate: visit)
    }

    // MARK: lastNightPrompt

    /// Ben's option (b): a detected visit no longer stops the reminder; the reminder opens
    /// the debrief instead of a blank log.
    func testWithAVisitThatNightTheReminderIsSetAndOpensTheDebrief() {
        let p = prompt()
        XCTAssertEqual(p, .morningDebrief)
        XCTAssertTrue(p.setsReminder)
        XCTAssertTrue(p.opensDebrief)
    }

    func testWithoutLocationPermissionTheReminderOpensTheLogFlow() {
        // A visit saved before permission was revoked doesn't count.
        let p = prompt(authorized: false)
        XCTAssertEqual(p, .logFlow)
        XCTAssertTrue(p.setsReminder)
        XCTAssertFalse(p.opensDebrief)
    }

    func testWithPermissionButNoVisitTheReminderOpensTheLogFlow() {
        XCTAssertEqual(prompt(visit: nil), .logFlow)
    }

    func testAVisitFromAnotherNightOpensTheLogFlow() {
        XCTAssertEqual(prompt(visit: "2026-12-03"), .logFlow)
        XCTAssertEqual(prompt(visit: "2026-12-05"), .logFlow)
    }

    func testNothingAsksAboutALoggedNight() {
        for shown in [true, false] {
            for authorized in [true, false] {
                for visit in [nil, "2026-12-04"] as [String?] {
                    let p = prompt(logged: true, debriefShown: shown, authorized: authorized, visit: visit)
                    XCTAssertEqual(p, .none)
                    XCTAssertFalse(p.setsReminder)
                    XCTAssertFalse(p.opensDebrief)
                }
            }
        }
    }

    /// The debrief asked about the night (the reminder was tapped, or Lore was opened that
    /// morning): the reminder isn't set or kept for it, and the debrief cover doesn't come
    /// up for it again.
    func testOnceTheDebriefAskedNothingAsksAgain() {
        for authorized in [true, false] {
            for visit in [nil, "2026-12-03", "2026-12-04"] as [String?] {
                let p = prompt(debriefShown: true, authorized: authorized, visit: visit)
                XCTAssertEqual(p, .none)
                XCTAssertFalse(p.setsReminder)
                XCTAssertFalse(p.opensDebrief)
            }
        }
    }

    /// Every combination: an unlogged night the debrief hasn't asked about always gets the
    /// reminder, which opens exactly one thing (the debrief iff location is allowed and the
    /// visit is that night's, otherwise the add flow). A logged night, or one the debrief
    /// already asked about, gets nothing. So a night is asked about once, never twice.
    func testEveryCombination() {
        for logged in [true, false] {
            for shown in [true, false] {
                for authorized in [true, false] {
                    for visit in [nil, "2026-12-03", "2026-12-04"] as [String?] {
                        let p = prompt(logged: logged, debriefShown: shown, authorized: authorized, visit: visit)
                        let label = "logged \(logged) shown \(shown) authorized \(authorized) visit \(visit ?? "nil")"
                        let open = !logged && !shown
                        XCTAssertEqual(p.setsReminder, open, label)
                        let debrief = open && authorized && visit == "2026-12-04"
                        XCTAssertEqual(p.opensDebrief, debrief, label)
                        XCTAssertEqual(p, !open ? .none : (debrief ? .morningDebrief : .logFlow), label)
                        // The reminder opens exactly one thing when it's set.
                        let destinations = [p == .morningDebrief, p == .logFlow].filter { $0 }.count
                        XCTAssertEqual(destinations, open ? 1 : 0, label)
                        // After the debrief asks, the same night gets nothing.
                        if debrief {
                            let after = prompt(logged: logged, debriefShown: true, authorized: authorized, visit: visit)
                            XCTAssertEqual(after, .none, label)
                        }
                    }
                }
            }
        }
    }

    // MARK: visitNightDate

    func testEveningVisitBelongsToThatNight() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 4, 21, 30), calendar: calendar), "2026-12-04")
    }

    func testAfterMidnightVisitBelongsToTheNightBefore() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 5, 1), calendar: calendar), "2026-12-04")
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 5, 4, 59), calendar: calendar), "2026-12-04")
    }

    /// The night ends at 7 AM now (it was 5 AM).
    func testSevenAMStartsTheNewDay() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 5, 7), calendar: calendar), "2026-12-05")
    }

    func testAfterMidnightOnNewYearsDayIsNewYearsEve() {
        XCTAssertEqual(visitNightDate(arrivedAt: local(2027, 1, 1, 0, 30), calendar: calendar), "2026-12-31")
    }

    /// A visit at 1 AM and the reminder set when leaving the app at 1 AM are about the same night.
    func testVisitAndReminderAgreeOnTheNight() throws {
        let leftApp = local(2026, 12, 5, 1)
        let fire = try XCTUnwrap(lastNightReminderDate(now: leftApp, calendar: calendar))
        let reminderNight = lastNightReminderNightDate(fireDate: fire, calendar: calendar)
        let visitNight = visitNightDate(arrivedAt: local(2026, 12, 4, 23), calendar: calendar)
        XCTAssertEqual(reminderNight, visitNight)
        XCTAssertEqual(lastNightPrompt(nightDate: reminderNight, nightLogged: false, debriefShown: false,
                                       locationAuthorized: true, visitNightDate: visitNight),
                       .morningDebrief)
    }

    /// Stored nights are Gregorian, so a phone on the Buddhist calendar still matches them.
    func testVisitNightIsGregorianOnABuddhistCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = calendar.timeZone
        XCTAssertEqual(visitNightDate(arrivedAt: local(2026, 12, 4, 22), calendar: buddhist), "2026-12-04")
    }
}
