import Foundation
import XCTest
@testable import LoreCore

/// The Jan 1 pack's entry rules and the "On this day" push's scheduling rules and copy
/// (HallOfFameMoments.swift).
final class JanFirstPackTests: XCTestCase {
    private let ny = TimeZone(identifier: "America/New_York")!
    private var calendar: Calendar { storedDayCalendar(timeZone: ny) }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private let marks = [
        HallOfFameMark(nightId: "b", day: "2026-11-07"),
        HallOfFameMark(nightId: "a", day: "2026-03-14"),
        HallOfFameMark(nightId: "old", day: "2025-12-31"),
        HallOfFameMark(nightId: "c", day: "2026-11-07"),
    ]

    func testYearIsTheOneThatJustEndedInJanuaryOnly() {
        XCTAssertEqual(JanFirstPack.year(now: at(2027, 1, 1), calendar: calendar), 2026)
        XCTAssertEqual(JanFirstPack.year(now: at(2027, 1, 31, 23, 59), calendar: calendar), 2026)
        XCTAssertNil(JanFirstPack.year(now: at(2027, 2, 1, 0, 1), calendar: calendar))
        XCTAssertNil(JanFirstPack.year(now: at(2026, 12, 31, 23, 59), calendar: calendar))
    }

    func testNewYearsDayIsAllOfJanuaryFirstOnTheLocalClock() {
        XCTAssertTrue(JanFirstPack.isNewYearsDay(now: at(2027, 1, 1, 0, 0), calendar: calendar))
        XCTAssertTrue(JanFirstPack.isNewYearsDay(now: at(2027, 1, 1, 23, 59), calendar: calendar))
        XCTAssertFalse(JanFirstPack.isNewYearsDay(now: at(2027, 1, 2, 0, 0), calendar: calendar))
        XCTAssertFalse(JanFirstPack.isNewYearsDay(now: at(2026, 12, 31, 23, 59), calendar: calendar))
        // 5 AM UTC on Jan 1 is still Dec 31 in New York.
        let utcMorning = storedDayCalendar(timeZone: TimeZone(identifier: "UTC")!)
            .date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 4))!
        XCTAssertFalse(JanFirstPack.isNewYearsDay(now: utcMorning, calendar: calendar))
    }

    func testThePackHoldsOnlyThatYearsMarkedNightsOldestFirst() {
        XCTAssertEqual(JanFirstPack.nights(marks, year: 2026).map(\.nightId), ["a", "b", "c"])
        XCTAssertEqual(JanFirstPack.nights(marks, year: 2025).map(\.nightId), ["old"])
        XCTAssertTrue(JanFirstPack.nights(marks, year: 2024).isEmpty)
    }

    func testOpensByItselfOnlyOnJanuaryFirstOncePerYearWithMarkedNights() {
        XCTAssertEqual(JanFirstPack.autoOpenYear(now: at(2027, 1, 1), calendar: calendar, marks: marks, seenYear: nil), 2026)
        XCTAssertEqual(JanFirstPack.autoOpenYear(now: at(2027, 1, 1), calendar: calendar, marks: marks, seenYear: 2025), 2026)
        // Already shown this year.
        XCTAssertNil(JanFirstPack.autoOpenYear(now: at(2027, 1, 1), calendar: calendar, marks: marks, seenYear: 2026))
        // Not on Jan 2, nor on Dec 31.
        XCTAssertNil(JanFirstPack.autoOpenYear(now: at(2027, 1, 2), calendar: calendar, marks: marks, seenYear: nil))
        XCTAssertNil(JanFirstPack.autoOpenYear(now: at(2026, 12, 31), calendar: calendar, marks: marks, seenYear: nil))
    }

    func testNoMarkedNightsMeansNothingAtAll() {
        XCTAssertNil(JanFirstPack.autoOpenYear(now: at(2027, 1, 1), calendar: calendar, marks: [], seenYear: nil))
        // Only nights from other years.
        let other = [HallOfFameMark(nightId: "x", day: "2025-06-01")]
        XCTAssertNil(JanFirstPack.autoOpenYear(now: at(2027, 1, 1), calendar: calendar, marks: other, seenYear: nil))
        XCTAssertNil(JanFirstPack.reviewYear(now: at(2027, 1, 10), calendar: calendar, marks: other))
    }

    func testYearInReviewHoldsItAllJanuary() {
        XCTAssertEqual(JanFirstPack.reviewYear(now: at(2027, 1, 1), calendar: calendar, marks: marks), 2026)
        XCTAssertEqual(JanFirstPack.reviewYear(now: at(2027, 1, 31, 22), calendar: calendar, marks: marks), 2026)
        XCTAssertNil(JanFirstPack.reviewYear(now: at(2027, 2, 1), calendar: calendar, marks: marks))
        XCTAssertNil(JanFirstPack.reviewYear(now: at(2026, 12, 20), calendar: calendar, marks: marks))
    }

    func testDateLineAndName() {
        XCTAssertEqual(JanFirstPack.dateLine(now: at(2027, 1, 1), calendar: calendar,
                                             locale: Locale(identifier: "en_US")), "Fri, Jan 1, 2027")
        XCTAssertEqual(JanFirstPack.firstName(displayName: "Noah Kim", username: "noahk"), "Noah")
        XCTAssertEqual(JanFirstPack.firstName(displayName: "  ", username: "noahk"), "Noahk")
        XCTAssertEqual(JanFirstPack.firstName(displayName: nil, username: "sam"), "Sam")
        XCTAssertNil(JanFirstPack.firstName(displayName: nil, username: ""))
    }

    func testCopy() {
        XCTAssertEqual(JanFirstPack.title, "Happy new year")
        XCTAssertEqual(JanFirstPack.keepTitle, "The nights you'll keep.")
        XCTAssertEqual(JanFirstPack.liftHint, "tap a card to lift it")
        XCTAssertEqual(JanFirstPack.makeCard, "Make the share card")
        XCTAssertEqual(JanFirstPack.slideToOpen, "Slide to open")
        XCTAssertEqual(JanFirstPack.cardTitle(year: 2026), "Your 2026 pack")
        XCTAssertEqual(JanFirstPack.insideLine(year: 2026), "Your 2026 pack is inside")
        // Someone who wasn't here on January 1 hasn't opened it yet, so it isn't "again".
        XCTAssertEqual(JanFirstPack.cardAction(seen: false), "Open it")
        XCTAssertEqual(JanFirstPack.cardAction(seen: true), "Open it again")
        // An honour, never a tally (docs/emotion-guardrails.md, Hall of Fame).
        for line in [JanFirstPack.title, JanFirstPack.packLine, JanFirstPack.keepTitle, JanFirstPack.liftHint,
                     JanFirstPack.cardTitle(year: 2026), JanFirstPack.insideLine(year: 2026)] {
            XCTAssertNil(line.range(of: #"\d+ (nights|of)"#, options: .regularExpression), line)
            XCTAssertFalse(line.contains("!"), line)
        }
    }
}

final class OnThisDayTests: XCTestCase {
    private let ny = TimeZone(identifier: "America/New_York")!
    private var calendar: Calendar { storedDayCalendar(timeZone: ny) }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: Copy

    func testTitleAndBody() {
        XCTAssertEqual(OnThisDay.title, "A year ago tonight")
        XCTAssertEqual(OnThisDay.body(title: "WV Holiday Bar Crawl", person: "Sam and Maya"),
                       "A Hall of Fame night. WV Holiday Bar Crawl with Sam and Maya.")
        XCTAssertEqual(OnThisDay.body(title: "Dante, then dancing", person: "Sam, Nia and Maya"),
                       "A Hall of Fame night. Dante, then dancing with Sam, Nia and Maya.")
    }

    func testBodyWithoutFriendsLeavesOutWith() {
        XCTAssertEqual(OnThisDay.body(title: "Jazz at Smalls", person: ""), "A Hall of Fame night. Jazz at Smalls.")
        XCTAssertEqual(OnThisDay.body(title: "Jazz at Smalls", person: "just me"), "A Hall of Fame night. Jazz at Smalls.")
        XCTAssertEqual(OnThisDay.body(title: "", person: ""), "A Hall of Fame night.")
        // One full stop, even when the title has its own.
        XCTAssertEqual(OnThisDay.body(title: "What a night!", person: "Jo"), "A Hall of Fame night. What a night with Jo.")
    }

    func testFriendsAreNamedNaturallyUpToThreeThenAndFriends() {
        XCTAssertEqual(OnThisDay.withNames(["Sam"]), "Sam")
        XCTAssertEqual(OnThisDay.withNames(["Ben", "Jake"]), "Ben and Jake")
        XCTAssertEqual(OnThisDay.withNames(["Sam", "Nia", "Maya"]), "Sam, Nia and Maya")
        XCTAssertEqual(OnThisDay.withNames(["Sam", "Nia", "Maya", "Jo"]), "Sam, Nia, Maya and friends")
        XCTAssertNil(OnThisDay.withNames([]))
        XCTAssertNil(OnThisDay.withNames(["  "]))
        XCTAssertEqual(OnThisDay.friendNames(person: "Sam & Maya"), ["Sam", "Maya"])
        XCTAssertEqual(OnThisDay.friendNames(person: "Sam and 2 more"), ["Sam"])
        XCTAssertEqual(OnThisDay.friendNames(person: "me"), [])
    }

    func testCopyStaysWarm() {
        for line in [OnThisDay.title, OnThisDay.body(title: "A night", person: "Sam"),
                     OnThisDay.turnOffAction] {
            XCTAssertFalse(line.contains("!"), line)
            XCTAssertFalse(line.lowercased().contains("miss"), line)
            XCTAssertFalse(line.lowercased().contains("streak"), line)
        }
    }

    /// The note is off, so Settings no longer has its switch or its footer.
    func testSettingsHasNoOnThisDaySwitchOrFooter() throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("LoreApp/Views/SettingsView.swift"), encoding: .utf8)
        let settings = source.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        XCTAssertFalse(settings.localizedCaseInsensitiveContains("On this day"))
        XCTAssertFalse(settings.contains("OnThisDay"))
        XCTAssertFalse(settings.contains("onThisDay"))
        XCTAssertTrue(settings.contains("photoNudgesToggle"))
        XCTAssertTrue(settings.contains("EveningNudgeCopy.settingsFooter"))
    }

    // MARK: Dates

    func testAnniversaryIsTheSameDayNextYear() {
        XCTAssertEqual(OnThisDay.anniversary(of: "2025-12-20"), "2026-12-20")
        XCTAssertEqual(OnThisDay.anniversary(of: "2025-12-31"), "2026-12-31")
        XCTAssertNil(OnThisDay.anniversary(of: "Dec 20"))
        XCTAssertNil(OnThisDay.anniversary(of: ""))
    }

    func testLeapDayFallsOnFebruary28() {
        XCTAssertEqual(OnThisDay.anniversary(of: "2024-02-29"), "2025-02-28")
        // A leap day whose next year is a leap year too can't happen, but Feb 28 stays Feb 28.
        XCTAssertEqual(OnThisDay.anniversary(of: "2027-02-28"), "2028-02-28")
        XCTAssertEqual(OnThisDay.anniversary(of: "2027-03-01"), "2028-03-01")
    }

    func testItGoesOffAtSixInTheEveningNeverBeforeNine() {
        let fire = OnThisDay.fireDate(on: "2026-12-20", calendar: calendar)!
        XCTAssertEqual(fire, at(2026, 12, 20, 18, 0))
        XCTAssertGreaterThanOrEqual(OnThisDay.fireMinutes, OnThisDay.earliestMinutes)
        XCTAssertEqual(OnThisDay.earliestMinutes, 9 * 60)
        let hour = calendar.component(.hour, from: fire)
        XCTAssertGreaterThanOrEqual(hour, 9)
    }

    // MARK: Scheduling

    private let nights = [
        OnThisDayNight(nightId: "dec", day: "2025-12-27", title: "Holiday crawl", person: "Sam", score: 8.1),
        OnThisDayNight(nightId: "jan", day: "2026-01-09", title: "Smalls", person: "", score: 9.4),
        OnThisDayNight(nightId: "dec2", day: "2025-12-22", title: "Dumplings", person: "Jo", score: nil),
    ]

    func testNextIsTheSoonestAnniversaryStillToCome() {
        let plan = OnThisDay.next(nights: nights, now: at(2026, 12, 20), calendar: calendar,
                                  authorized: true, enabled: true, otherPushes: [])
        XCTAssertEqual(plan, OnThisDayPlan(nightId: "dec2", fireDate: at(2026, 12, 22, 18), day: "2026-12-22"))
    }

    func testOnTheDayAfterSixItWaitsForTheNextOne() {
        let plan = OnThisDay.next(nights: nights, now: at(2026, 12, 22, 18, 30), calendar: calendar,
                                  authorized: true, enabled: true, otherPushes: [])
        XCTAssertEqual(plan?.nightId, "dec")
        let before = OnThisDay.next(nights: nights, now: at(2026, 12, 22, 17, 59), calendar: calendar,
                                    authorized: true, enabled: true, otherPushes: [])
        XCTAssertEqual(before?.nightId, "dec2")
    }

    func testOnlyWhenNotificationsAreAllowedAndSwitchedOn() {
        XCTAssertNil(OnThisDay.next(nights: nights, now: at(2026, 12, 20), calendar: calendar,
                                    authorized: false, enabled: true, otherPushes: []))
        XCTAssertNil(OnThisDay.next(nights: nights, now: at(2026, 12, 20), calendar: calendar,
                                    authorized: true, enabled: false, otherPushes: []))
        XCTAssertNil(OnThisDay.next(nights: [], now: at(2026, 12, 20), calendar: calendar,
                                    authorized: true, enabled: true, otherPushes: []))
    }

    func testOnePushADaySkipsADayThatAlreadyHasOne() {
        // "Out last night?" is set for the morning of Dec 22: that day is its, so Dec 27 is next.
        let reminder = LorePush(kind: .lastNightReminder, fireDate: at(2026, 12, 22, 11), nightDate: "2026-12-21")
        let plan = OnThisDay.next(nights: nights, now: at(2026, 12, 20), calendar: calendar,
                                  authorized: true, enabled: true, otherPushes: [reminder])
        XCTAssertEqual(plan?.nightId, "dec")
        // A friend's push already in Notification Center that day counts too.
        let server = LorePush(kind: .server, fireDate: at(2026, 12, 22, 9, 30))
        XCTAssertEqual(OnThisDay.next(nights: nights, now: at(2026, 12, 22, 10), calendar: calendar,
                                      authorized: true, enabled: true, otherPushes: [server])?.nightId, "dec")
        // A push on another day doesn't matter.
        let tomorrow = LorePush(kind: .eveningNudge, fireDate: at(2026, 12, 23, 21), nightDate: "2026-12-23")
        XCTAssertEqual(OnThisDay.next(nights: nights, now: at(2026, 12, 20), calendar: calendar,
                                      authorized: true, enabled: true, otherPushes: [tomorrow])?.nightId, "dec2")
    }

    func testTwoNightsOnOneDayGiveOnePushForTheHigherScore() {
        let same = [
            OnThisDayNight(nightId: "first", day: "2025-12-24", title: "A", person: "", score: 7.0),
            OnThisDayNight(nightId: "better", day: "2025-12-24", title: "B", person: "", score: 9.0),
            OnThisDayNight(nightId: "unscored", day: "2025-12-24", title: "C", person: "", score: nil),
        ]
        let plan = OnThisDay.next(nights: same, now: at(2026, 12, 20), calendar: calendar,
                                  authorized: true, enabled: true, otherPushes: [])
        XCTAssertEqual(plan?.nightId, "better")
        // Neither scored: the first one.
        let plain = [
            OnThisDayNight(nightId: "one", day: "2025-12-24", title: "A", person: ""),
            OnThisDayNight(nightId: "two", day: "2025-12-24", title: "B", person: ""),
        ]
        XCTAssertEqual(OnThisDay.next(nights: plain, now: at(2026, 12, 20), calendar: calendar,
                                      authorized: true, enabled: true, otherPushes: [])?.nightId, "one")
    }

    func testItCountsAsTheDaysPushForTheEveningNudge() {
        // Set for 6 PM, it is the day's one push: the evening nudge (7 PM or later) steps aside.
        let onThisDay = LorePush(kind: .onThisDay, fireDate: at(2026, 12, 22, 18))
        let nudge = LorePush(kind: .eveningNudge, fireDate: at(2026, 12, 22, 21), nightDate: "2026-12-22")
        XCTAssertFalse(OnePushADay.allows(nudge, alongside: [onThisDay], calendar: calendar))
        XCTAssertLessThan(OnThisDay.fireMinutes, usualNightNudgeEarliestMinutes)
    }

    func testMemoryScreenLines() {
        XCTAssertEqual(OnThisDay.neighborhood(["West Village", nil, "SoHo", "West Village"]), "West Village")
        XCTAssertEqual(OnThisDay.neighborhood(["SoHo", "West Village"]), "SoHo")
        XCTAssertNil(OnThisDay.neighborhood([nil, " "]))
        XCTAssertEqual(OnThisDay.dateLine(day: "2025-12-20", neighborhood: "West Village", locale: Locale(identifier: "en_US")),
                       "Sat, Dec 20, 2025 · West Village")
        XCTAssertEqual(OnThisDay.dateLine(day: "2025-12-20", neighborhood: nil, locale: Locale(identifier: "en_US")),
                       "Sat, Dec 20, 2025")
        XCTAssertEqual(OnThisDay.route(["Bar Pisellino", "Dante"]), "Bar Pisellino  →  Dante")
        XCTAssertNil(OnThisDay.route([]))
    }

    func testNightsKeepOnThePhone() throws {
        let data = try JSONEncoder().encode(nights)
        XCTAssertEqual(try JSONDecoder().decode([OnThisDayNight].self, from: data), nights)
    }
}
