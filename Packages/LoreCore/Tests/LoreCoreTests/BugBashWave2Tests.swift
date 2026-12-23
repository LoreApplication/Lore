import XCTest
@testable import LoreCore

/// Regressions for the bugs wave 2 of the December 23 bug bash fixed.
final class BugBashWave2Tests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private let nightId = "33333333-3333-4333-8333-333333333333"
    private let s1 = "55555555-5555-4555-8555-555555555555"
    private let s2 = "66666666-6666-4666-8666-666666666666"
    private let sam = "99999999-9999-4999-8999-999999999991"
    private let maya = "99999999-9999-4999-8999-999999999992"

    // MARK: "New group from here" on a night that hasn't saved

    private func night() -> OutboxNight {
        OutboxNight(ownerId: me,
                    evening: Evening(id: nightId, title: "Night", person: "", date: "2026-12-18", stopIds: [s1, s2]),
                    stops: [s1, s2].map { Venue(id: $0, name: "Stop", category: .drinks, eveningId: nightId, bucket: .loved) },
                    bucket: .loved, rankIndex: 0, createdAt: Date(timeIntervalSince1970: 1_000))
    }

    func testWhoWasAtEachStopIsOnDiskWithItsNight() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BugBashWave2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        NightOutbox(root: root).save(night())
        let people = [OutboxStopPeople(stopId: s1, userIds: [sam]), OutboxStopPeople(stopId: s2, userIds: [maya])]
        NightOutbox(root: root).update(nightId, ownerId: me) { $0.setStopPeople(people) }
        XCTAssertEqual(NightOutbox(root: root).night(nightId, ownerId: me)?.stopPeople, people)
    }

    func testStopPeopleFollowTheNight() {
        var n = night()
        n.setStopPeople([OutboxStopPeople(stopId: s1, userIds: [sam, maya]), OutboxStopPeople(stopId: s2, userIds: [maya])])
        // Asked again: the newer list wins for its stop.
        n.setStopPeople([OutboxStopPeople(stopId: s2, userIds: [sam])])
        XCTAssertEqual(n.stopPeople, [OutboxStopPeople(stopId: s1, userIds: [sam, maya]),
                                      OutboxStopPeople(stopId: s2, userIds: [sam])])
        // Sam is taken off the night: no stop brings them back.
        n.takeOff([sam.uppercased()])
        XCTAssertEqual(n.stopPeople.map(\.userIds), [[maya], []])
        // An edit takes the second stop off, and the rest stays through the re-read.
        var db = emptyDatabase()
        n.insert(into: &db)
        db.evenings[nightId]?.stopIds = [s1]
        XCTAssertEqual(n.refreshed(from: db).stopPeople, [OutboxStopPeople(stopId: s1, userIds: [maya])])
    }

    func testANightWithStopPeopleLeftIsNotDone() {
        var n = night()
        n.markOnlyEditsLeft()
        XCTAssertTrue(n.isDone)
        let people = [OutboxStopPeople(stopId: s1, userIds: [sam])]
        n.setStopPeople(people)
        XCTAssertFalse(n.isDone)
        n.stopPeopleLanded(people)
        XCTAssertTrue(n.isDone)
    }

    func testAStopWithNoTimeSaysSo() {
        XCTAssertEqual(stopTimeLabel(20 * 60, hasTime: false), "No time")
        XCTAssertEqual(stopTimeLabel(20 * 60, hasTime: true), "8:00 PM")
    }

    // MARK: A visit home, and "Were you out?"

    private func calendar(_ zone: String) -> Calendar { storedDayCalendar(timeZone: TimeZone(identifier: zone)!) }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, _ zone: String = "America/New_York") -> Date {
        calendar(zone).date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testAVisitHomeIsNotANightOut() {
        let ny = calendar("America/New_York")
        let slept = DraftVisit(arrival: at(17, 22), departure: at(18, 8, 30), latitude: 40.70, longitude: -73.95)
        // Home for dinner, then back in for the night.
        let home = DraftVisit(arrival: at(18, 18, 30), departure: at(18, 21), latitude: 40.70, longitude: -73.95)
        let bar = DraftVisit(arrival: at(18, 21, 30), departure: at(18, 23), latitude: 40.74, longitude: -74.00)
        let quick = DraftVisit(arrival: at(18, 21, 30), departure: at(18, 21, 40), latitude: 40.74, longitude: -74.00)
        func visited(_ log: [DraftVisit]) -> Bool {
            NightDraftRules.visitedSomewhere(log, nightDate: "2026-12-18", now: at(19, 10), calendar: ny)
        }
        XCTAssertFalse(visited([slept, home]))
        XCTAssertTrue(visited([slept, home, bar]))
        XCTAssertFalse(visited([slept, home, quick]), "too short for the debrief to ask about")
        XCTAssertFalse(visited([]))
    }

    // MARK: The morning draft after travel

    func testANightKeepsItsOwnTimeZoneAfterTravel() {
        let la = "America/Los_Angeles"
        // 11 PM to 1 AM in Los Angeles, read the next day in Tokyo.
        let bar = DraftVisit(arrival: at(18, 23, 0, la), departure: at(19, 1, 0, la), latitude: 34.05, longitude: -118.25,
                             timeZoneId: la)
        let tokyo = calendar("Asia/Tokyo")
        XCTAssertTrue(NightDraftRules.nightVisits([bar], nightDate: "2026-12-18", now: at(19, 12, 0, la), calendar: tokyo).isEmpty,
                      "in the phone's new zone the stop is outside the night")
        let night = NightDraftRules.nightCalendar(nightDate: "2026-12-18", visits: [bar], calendar: tokyo)
        XCTAssertEqual(night.timeZone.identifier, la)
        XCTAssertEqual(NightDraftRules.nightVisits([bar], nightDate: "2026-12-18", now: at(19, 12, 0, la), calendar: night).count, 1)
        XCTAssertEqual(NightDraftRules.timelineMinutes(bar.arrival, calendar: night), 23 * 60)
        // A visit of another night, or one that doesn't say, changes nothing.
        XCTAssertEqual(NightDraftRules.nightCalendar(nightDate: "2026-12-15", visits: [bar], calendar: tokyo).timeZone,
                       tokyo.timeZone)
        let unknown = DraftVisit(arrival: bar.arrival, departure: bar.departure, latitude: 34.05, longitude: -118.25)
        XCTAssertEqual(NightDraftRules.nightCalendar(nightDate: "2026-12-18", visits: [unknown], calendar: tokyo).timeZone,
                       tokyo.timeZone)
    }

    func testAVisitKeepsTheZoneItBeganIn() throws {
        let arrived = DraftVisit(arrival: at(18, 23), departure: nil, latitude: 40.74, longitude: -74.00,
                                 timeZoneId: "America/New_York")
        // The departure is reported after landing somewhere else.
        let left = DraftVisit(arrival: at(18, 23), departure: at(19, 1), latitude: 40.74, longitude: -74.00,
                              timeZoneId: "Europe/London")
        let log = NightVisitLog.upsert(left, into: [arrived], now: at(19, 10))
        XCTAssertEqual(log.map(\.timeZoneId), ["America/New_York"])
        XCTAssertNotNil(log.first?.departure)
        // A log kept by an earlier version still reads.
        let old = Data(#"[{"arrival":0,"latitude":40.7,"longitude":-74}]"#.utf8)
        XCTAssertNil(try JSONDecoder().decode([DraftVisit].self, from: old).first?.timeZoneId)
    }

    // MARK: "Good morning" the same evening

    func testTheRecapComesUpOnlyTheMorningAfter() {
        let ny = calendar("America/New_York")
        func up(_ now: Date, _ dates: String...) -> Bool {
            MorningRecap.comesUp(now: now, calendar: ny, nightDates: dates)
        }
        XCTAssertTrue(up(at(19, 9), "2026-12-18"))
        XCTAssertTrue(up(at(19, 16, 59), "2026-12-18"))
        XCTAssertFalse(up(at(19, 17), "2026-12-18"), "evening")
        XCTAssertFalse(up(at(19, 18, 30), "2026-12-18"))
        XCTAssertFalse(up(at(19, 12), "2026-12-19"), "logged for tonight: it hasn't happened")
        XCTAssertFalse(up(at(19, 1), "2026-12-18"), "still going")
        XCTAssertFalse(up(at(19, 9), "2026-12-17"))
        XCTAssertFalse(MorningRecap.isEvening(now: at(19, 9), calendar: ny))
        XCTAssertTrue(MorningRecap.isEvening(now: at(19, 17), calendar: ny))
        XCTAssertEqual(MorningRecap.lastNight(now: at(19, 18), calendar: ny), "2026-12-18", "one left up keeps its night")
    }

    // MARK: Weekly streak where the clocks change at midnight

    func testWeeksCountInARowWhereAWeekStartsAtOneAM() throws {
        var chile = Calendar(identifier: .gregorian)
        chile.timeZone = TimeZone(identifier: "America/Santiago")!
        chile.firstWeekday = 1
        // Sunday September 6, 2026 has no midnight there: the week starts at 1 AM.
        let days = ["2026-08-29", "2026-09-04", "2026-09-09", "2026-09-18"]
            .compactMap { storedDayDate($0, timeZone: chile.timeZone) }
        XCTAssertEqual(days.count, 4)
        let starts = days.compactMap { chile.dateInterval(of: .weekOfYear, for: $0)?.start }
        XCTAssertNotEqual(chile.date(byAdding: .weekOfYear, value: 1, to: starts[2]), starts[3],
                          "why comparing the weeks' starts broke the streak")

        let weeks = days.map { weekIndex(of: $0, calendar: chile) }
        XCTAssertEqual(weeks.map { $0 - weeks[0] }, [0, 1, 2, 3])
        let r = try XCTUnwrap(weekStreaks(weeks: Set(weeks), thisWeek: weeks[3]))
        XCTAssertEqual(r.current, 4)
        XCTAssertEqual(r.longest, 4)
    }

    func testWeekIndexFollowsTheCalendarsFirstDay() {
        for zone in ["America/New_York", "Asia/Tokyo", "Africa/Cairo", "Pacific/Auckland"] {
            for first in 1...7 {
                var cal = calendar(zone)
                cal.firstWeekday = first
                var day = cal.date(from: DateComponents(year: 2025, month: 12, day: 20, hour: 12))!
                for _ in 0..<400 {
                    let next = cal.date(byAdding: .day, value: 1, to: day)!
                    let step = weekIndex(of: next, calendar: cal) - weekIndex(of: day, calendar: cal)
                    XCTAssertEqual(step, cal.component(.weekday, from: next) == first ? 1 : 0, "\(zone) \(first) \(next)")
                    day = next
                }
            }
        }
    }

    func testWeekStreaks() throws {
        XCTAssertNil(weekStreaks(weeks: [], thisWeek: 5))
        let r = try XCTUnwrap(weekStreaks(weeks: [1, 2, 3, 7, 8], thisWeek: 9))
        XCTAssertEqual(r.current, 2, "this week isn't over")
        XCTAssertEqual(r.longest, 3)
        XCTAssertEqual(weekStreaks(weeks: [1, 2, 3, 7, 8], thisWeek: 10)?.current, 0)
        XCTAssertEqual(weekStreaks(weeks: [9], thisWeek: 9)?.current, 1)
    }

    // MARK: Year in Review on another calendar

    func testYearsAreGregorianWhateverThePhonesCalendar() throws {
        let day = try XCTUnwrap(storedDayDate("2026-12-18", timeZone: TimeZone(identifier: "Asia/Tokyo")!))
        for id in [Calendar.Identifier.japanese, .buddhist, .hebrew, .islamicUmmAlQura] {
            var phone = Calendar(identifier: id)
            phone.timeZone = TimeZone(identifier: "Asia/Tokyo")!
            phone.firstWeekday = 2
            XCTAssertNotEqual(phone.component(.year, from: day), 2026)
            let c = gregorianCalendar(like: phone)
            XCTAssertEqual(c.component(.year, from: day), 2026)
            XCTAssertEqual(c.component(.month, from: day), 12)
            XCTAssertEqual(c.standaloneMonthSymbols.count, 12)
            XCTAssertEqual(c.timeZone, phone.timeZone)
            XCTAssertEqual(c.firstWeekday, 2)
        }
    }

    // MARK: The once-a-day morning prompt on another calendar

    /// The day saved for "one a day" was written in the phone's calendar ("2569-12-23").
    func testMorningPromptDayIsGregorianWhateverThePhonesCalendar() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Bangkok"))
        func at(_ day: Int, _ hour: Int) throws -> Date {
            try XCTUnwrap(storedDayCalendar(timeZone: zone).date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour)))
        }
        for id in [Calendar.Identifier.japanese, .buddhist, .hebrew, .islamicUmmAlQura] {
            var phone = Calendar(identifier: id)
            phone.timeZone = zone
            XCTAssertEqual(morningPromptDay(now: try at(23, 9), calendar: phone), "2026-12-23", "\(id)")
            XCTAssertEqual(morningPromptDay(now: try at(24, 1), calendar: phone), "2026-12-23", "\(id), after midnight")
        }
    }
}
