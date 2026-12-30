import XCTest
@testable import LoreCore

/// Photo nudges (EveningNudge.swift): the 7 PM to midnight window, one push a day and one a
/// night, the morning "Out last night?" staying quiet after a nudged night, no place names, and
/// the three triggers.
final class EveningNudgeTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// Dec 18 2026 is a Friday.
    private func at(_ d: Int, _ h: Int, _ m: Int = 0, month: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: d, hour: h, minute: m))!
    }

    private func state(now: Date, fire: Date, trigger: EveningNudgeTrigger = .usualNight,
                       enabled: Bool = true, logged: Set<String> = [], stayedIn: Set<String> = [],
                       others: [LorePush] = []) -> EveningNudgeState {
        EveningNudgeState(enabled: enabled, now: now,
                          candidates: [EveningNudgeCandidate(trigger: trigger, fireDate: fire)],
                          loggedNightDates: logged, stayedInNightDates: stayedIn, otherPushes: others)
    }

    // MARK: The window

    func testWindowIsSevenPMToMidnight() {
        XCTAssertFalse(isInEveningNudgeWindow(at(18, 18, 59), calendar: calendar))
        XCTAssertTrue(isInEveningNudgeWindow(at(18, 19), calendar: calendar))
        XCTAssertTrue(isInEveningNudgeWindow(at(18, 23, 59), calendar: calendar))
        XCTAssertFalse(isInEveningNudgeWindow(at(19, 0), calendar: calendar), "never after midnight")
        XCTAssertFalse(isInEveningNudgeWindow(at(19, 1), calendar: calendar))
        XCTAssertFalse(isInEveningNudgeWindow(at(19, 9), calendar: calendar), "never in the morning")
        XCTAssertFalse(isInEveningNudgeWindow(at(19, 12), calendar: calendar))
    }

    func testDecisionOnlySchedulesInsideTheWindow() {
        let noon = at(18, 12)
        XCTAssertEqual(eveningNudgeDecision(state(now: noon, fire: at(18, 21)), calendar: calendar),
                       .schedule(trigger: .usualNight, fireDate: at(18, 21), nightDate: "2026-12-18",
                                 dropsLastNightReminder: false))
        XCTAssertEqual(eveningNudgeDecision(state(now: noon, fire: at(18, 18, 30)), calendar: calendar), .none)
        XCTAssertEqual(eveningNudgeDecision(state(now: noon, fire: at(19, 0, 15)), calendar: calendar), .none,
                       "12:15 AM is past midnight")
        XCTAssertEqual(eveningNudgeDecision(state(now: noon, fire: at(19, 21)), calendar: calendar), .none,
                       "only tonight's nudge is set, never tomorrow's")
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 22), fire: at(18, 21)), calendar: calendar), .none,
                       "a time that has passed isn't set")
    }

    func testOffMeansNoNudge() {
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 12), fire: at(18, 21), enabled: false),
                                            calendar: calendar), .none)
    }

    func testNoSignalNoNudge() {
        let s = EveningNudgeState(enabled: true, now: at(18, 12), candidates: [])
        XCTAssertEqual(eveningNudgeDecision(s, calendar: calendar), .none)
    }

    func testLoggedOrStayedInNightGetsNoNudge() {
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 12), fire: at(18, 21), logged: ["2026-12-18"]),
                                            calendar: calendar), .none)
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 12), fire: at(18, 21), stayedIn: ["2026-12-18"]),
                                            calendar: calendar), .none)
    }

    func testEarliestSignalWins() {
        let s = EveningNudgeState(enabled: true, now: at(18, 12), candidates: [
            EveningNudgeCandidate(trigger: .usualNight, fireDate: at(18, 22)),
            EveningNudgeCandidate(trigger: .calendarPlan, fireDate: at(18, 20, 30)),
        ])
        guard case .schedule(let trigger, let fire, _, _) = eveningNudgeDecision(s, calendar: calendar) else {
            return XCTFail("expected a nudge")
        }
        XCTAssertEqual(trigger, .calendarPlan)
        XCTAssertEqual(fire, at(18, 20, 30))
    }

    // MARK: At most one push a day

    func testAnyOtherLorePushTodayMeansNoNudge() {
        // This morning's "Out last night?" (about last night) already went off.
        let morning = LorePush(kind: .lastNightReminder, fireDate: at(18, 11), nightDate: "2026-12-17")
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 14), fire: at(18, 21), others: [morning]),
                                            calendar: calendar), .none)
        // A friend's tag earlier today, still in Notification Center.
        let tag = LorePush(kind: .server, fireDate: at(18, 17, 40))
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 18), fire: at(18, 21), others: [tag]),
                                            calendar: calendar), .none)
        // Yesterday's push doesn't count against today.
        let yesterday = LorePush(kind: .server, fireDate: at(17, 22))
        XCTAssertNotEqual(eveningNudgeDecision(state(now: at(18, 12), fire: at(18, 21), others: [yesterday]),
                                               calendar: calendar), .none)
    }

    func testOneNudgeANight() {
        let delivered = LorePush(kind: .eveningNudge, fireDate: at(18, 20), nightDate: "2026-12-18")
        let s = EveningNudgeState(enabled: true, now: at(18, 21, 30), candidates: [
            EveningNudgeCandidate(trigger: .settledIn, fireDate: at(18, 21, 50)),
        ], otherPushes: [delivered])
        XCTAssertEqual(eveningNudgeDecision(s, calendar: calendar), .none)
    }

    func testAtMostOnePushOnAnyDay() {
        let a = LorePush(kind: .server, fireDate: at(18, 9))
        let b = LorePush(kind: .eveningNudge, fireDate: at(18, 21), nightDate: "2026-12-18")
        XCTAssertFalse(OnePushADay.allows(b, alongside: [a], calendar: calendar))
        XCTAssertTrue(OnePushADay.allows(b, alongside: [], calendar: calendar))
        let tomorrow = LorePush(kind: .server, fireDate: at(19, 9))
        XCTAssertTrue(OnePushADay.allows(b, alongside: [tomorrow], calendar: calendar))
    }

    // MARK: The morning push after a nudged night

    /// The nudge was that night's one push: the next morning's "Out last night?" doesn't fire.
    func testMorningReminderDoesNotFireAfterTheEveningNudge() {
        let nudge = LorePush(kind: .eveningNudge, fireDate: at(18, 21), nightDate: "2026-12-18")
        XCTAssertFalse(OnePushADay.allowsLastNightReminder(fireDate: at(19, 11), nightDate: "2026-12-18",
                                                           eveningNudges: [nudge], calendar: calendar))
        // A nudge on another night doesn't stop it.
        let lastWeek = LorePush(kind: .eveningNudge, fireDate: at(11, 21), nightDate: "2026-12-11")
        XCTAssertTrue(OnePushADay.allowsLastNightReminder(fireDate: at(19, 11), nightDate: "2026-12-18",
                                                          eveningNudges: [lastWeek], calendar: calendar))
        XCTAssertTrue(OnePushADay.allowsLastNightReminder(fireDate: at(19, 11), nightDate: "2026-12-18",
                                                          eveningNudges: [], calendar: calendar))
    }

    /// And never on the same calendar day as a nudge.
    func testMorningReminderNeverSharesADayWithTheNudge() {
        let nudge = LorePush(kind: .eveningNudge, fireDate: at(18, 21), nightDate: "2026-12-18")
        XCTAssertFalse(OnePushADay.allowsLastNightReminder(fireDate: at(18, 13), nightDate: "2026-12-17",
                                                           eveningNudges: [nudge], calendar: calendar))
    }

    /// A pending "Out last night?" for the same night (it would come tomorrow morning) gives way
    /// to the nudge, which is set and takes it out.
    func testNudgeTakesOverThatNightsPendingMorningReminder() {
        let pendingMorning = LorePush(kind: .lastNightReminder, fireDate: at(19, 11), nightDate: "2026-12-18")
        XCTAssertEqual(eveningNudgeDecision(state(now: at(18, 19, 30), fire: at(18, 21), others: [pendingMorning]),
                                            calendar: calendar),
                       .schedule(trigger: .usualNight, fireDate: at(18, 21), nightDate: "2026-12-18",
                                 dropsLastNightReminder: true))
    }

    // MARK: Copy: no place names, no guilt, points to the Camera

    func testLocationNudgeIsGeneric() {
        let copy = EveningNudgeCopy.forTrigger(.settledIn, weekday: 6)
        XCTAssertEqual(copy.title, "Settled in somewhere good?")
    }

    func testNoNudgeNamesAPlace() {
        // The candidate type has no place to carry, and no copy takes one. Check the words too.
        let places = ["Dante", "Bar Pisellino", "Le Bain", "Pacha", "Joe's Pub", " at "]
        for trigger in EveningNudgeTrigger.allCases {
            for weekday in 1...7 {
                let copy = EveningNudgeCopy.forTrigger(trigger, weekday: weekday)
                for place in places {
                    XCTAssertFalse(copy.title.contains(place), "\(trigger) title names a place: \(copy.title)")
                    XCTAssertFalse(copy.body.contains(place), "\(trigger) body names a place: \(copy.body)")
                }
            }
        }
    }

    func testCopyInvitesAndPointsToTheCamera() {
        let banned = ["don't miss", "miss out", "missing out", "crew", "priya", "tacos and a long walk",
                      "streak", "haven't", "everyone", "last chance", "friends are", "you missed"]
        for trigger in EveningNudgeTrigger.allCases {
            let copy = EveningNudgeCopy.forTrigger(trigger, weekday: 6)
            let text = (copy.title + " " + copy.body).lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            for phrase in banned { XCTAssertFalse(text.contains(phrase), "\(trigger): \"\(phrase)\" in \(text)") }
            XCTAssertTrue(copy.body.contains("camera"), "\(trigger) should point to the Camera")
            XCTAssertTrue(copy.body.contains("in the morning"), "\(trigger) should say Lore finds the photos later")
        }
        for line in [EveningNudgeCopy.turnOffAction, EveningNudgeCopy.settingsTitle, EveningNudgeCopy.settingsFooter] {
            for phrase in banned { XCTAssertFalse(line.lowercased().contains(phrase)) }
        }
        XCTAssertEqual(EveningNudgeCopy.forTrigger(.usualNight, weekday: 6).title, "Fridays tend to be good to you")
    }

    // MARK: Usual night

    func testUsualNightNeedsThreeOfTheLastFourWeekdays() {
        let friday = at(18, 12)
        let three: [String: Int?] = ["2026-12-11": 22 * 60, "2026-12-04": 21 * 60, "2026-11-20": 23 * 60]
        XCTAssertEqual(usualNightNudgeDate(today: friday, nights: three, calendar: calendar), at(18, 23),
                       "median first stop 10 PM, plus an hour")
        let two: [String: Int?] = ["2026-12-11": 22 * 60, "2026-12-04": 21 * 60, "2026-12-10": 21 * 60]
        XCTAssertNil(usualNightNudgeDate(today: friday, nights: two, calendar: calendar))
        // Five weeks back doesn't count.
        let old: [String: Int?] = ["2026-12-11": 22 * 60, "2026-12-04": 21 * 60, "2026-11-13": 21 * 60]
        XCTAssertNil(usualNightNudgeDate(today: friday, nights: old, calendar: calendar))
    }

    func testUsualNightTimeStaysBetweenSevenAndElevenThirty() {
        let friday = at(18, 12)
        let early: [String: Int?] = ["2026-12-11": 17 * 60, "2026-12-04": 17 * 60, "2026-11-27": 17 * 60]
        XCTAssertEqual(usualNightNudgeDate(today: friday, nights: early, calendar: calendar), at(18, 19))
        // After-midnight first stops sort late, and the nudge still comes before midnight.
        let late: [String: Int?] = ["2026-12-11": 60, "2026-12-04": 30, "2026-11-27": 23 * 60]
        XCTAssertEqual(usualNightNudgeDate(today: friday, nights: late, calendar: calendar), at(18, 23, 30))
        let noTimes: [String: Int?] = ["2026-12-11": nil, "2026-12-04": nil, "2026-11-27": nil]
        XCTAssertEqual(usualNightNudgeDate(today: friday, nights: noTimes, calendar: calendar), at(18, 21))
    }

    func testUsualNightInputsReadFirstStopsAndAfterMidnightLogs() {
        let items: [String: Venue] = [
            "a": Venue(id: "a", name: "A", category: .drinks, eveningId: "n1", timeMinutes: 23 * 60),
            "b": Venue(id: "b", name: "B", category: .club, eveningId: "n1", timeMinutes: 60),
            "c": Venue(id: "c", name: "C", category: .dinner, eveningId: "n2"),
        ]
        let evenings = [
            Evening(id: "n1", title: "", person: "", date: "2026-12-11", stopIds: ["b", "a"]),
            // Logged at 2 AM on the 5th, dated the 5th: it's about the evening of the 4th.
            Evening(id: "n2", title: "", person: "", date: "2026-12-05", stopIds: ["c"], loggedAt: at(5, 2)),
            Evening(id: "old", title: "", person: "", date: "2026-10-01", stopIds: []),
        ]
        let inputs = usualNightInputs(evenings, items: items, now: at(18, 12), calendar: calendar)
        XCTAssertEqual(inputs.count, 2)
        XCTAssertEqual(inputs["2026-12-11"], .some(23 * 60))
        XCTAssertEqual(inputs["2026-12-04"], .some(nil))
        XCTAssertFalse(inputs.keys.contains("2026-10-01"))
    }

    // MARK: Calendar plan

    func testCalendarPlanNudgesNinetyMinutesIn() {
        let today = at(18, 12)
        let dinner = EveningNudgePlan(start: at(18, 20), isAllDay: false, hasPlace: true)
        XCTAssertEqual(calendarPlanNudgeDate(plans: [dinner], today: today, calendar: calendar), at(18, 21, 30))
        let early = EveningNudgePlan(start: at(18, 17), isAllDay: false, hasPlace: true)
        XCTAssertEqual(calendarPlanNudgeDate(plans: [early], today: today, calendar: calendar), at(18, 19),
                       "no earlier than 7 PM")
        let late = EveningNudgePlan(start: at(18, 22, 45), isAllDay: false, hasPlace: true)
        XCTAssertNil(calendarPlanNudgeDate(plans: [late], today: today, calendar: calendar), "12:15 AM is too late")
    }

    func testCalendarPlanSkipsAllDayPlacelessAndOtherDays() {
        let today = at(18, 12)
        XCTAssertNil(calendarPlanNudgeDate(plans: [EveningNudgePlan(start: at(18, 20), isAllDay: true, hasPlace: true)],
                                           today: today, calendar: calendar))
        XCTAssertNil(calendarPlanNudgeDate(plans: [EveningNudgePlan(start: at(18, 20), isAllDay: false, hasPlace: false)],
                                           today: today, calendar: calendar))
        XCTAssertNil(calendarPlanNudgeDate(plans: [EveningNudgePlan(start: at(18, 14), isAllDay: false, hasPlace: true)],
                                           today: today, calendar: calendar), "an afternoon meeting isn't a night out")
        XCTAssertNil(calendarPlanNudgeDate(plans: [EveningNudgePlan(start: at(19, 20), isAllDay: false, hasPlace: true)],
                                           today: today, calendar: calendar))
    }

    // MARK: Settled in (Always location)

    func testSettledInComesTwentyMinutesAfterArriving() {
        XCTAssertEqual(settledInNudgeDate(arrival: at(18, 21, 10), now: at(18, 21, 12), calendar: calendar),
                       at(18, 21, 30))
        // Told late: in a minute.
        XCTAssertEqual(settledInNudgeDate(arrival: at(18, 21, 10), now: at(18, 21, 50), calendar: calendar),
                       at(18, 21, 51))
        XCTAssertNil(settledInNudgeDate(arrival: at(18, 21, 10), now: at(18, 22, 20), calendar: calendar),
                     "over an hour old")
        XCTAssertNil(settledInNudgeDate(arrival: at(18, 20, 30), now: at(18, 20, 31), calendar: calendar),
                     "before 9 PM")
        XCTAssertNil(settledInNudgeDate(arrival: at(18, 23, 50), now: at(18, 23, 51), calendar: calendar),
                     "would land after midnight")
        XCTAssertNil(settledInNudgeDate(arrival: at(19, 0, 30), now: at(19, 0, 31), calendar: calendar))
    }
}
