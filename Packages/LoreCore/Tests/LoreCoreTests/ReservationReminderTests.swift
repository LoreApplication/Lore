import XCTest
@testable import LoreCore

/// When a reservation's reminder fires, and what should be set and what should go
/// (docs/universe/reservations.md, section 13, `ReservationReminderRules`). Offline: the seed's made-up
/// reservations and the fake scheduler. Nothing reaches a phone's notification center.
final class ReservationReminderTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now
    private let you = ReservationSeed.you

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }
    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    private func reconcile(_ reservations: [Reservation], wanted: Set<String>, pending: [ReservationReminder] = [],
                           others: [LorePush] = [], now: Date? = nil,
                           policy: ReservationReminderRules.Policy = .onePushADay) -> (schedule: [ReservationReminder], cancel: [String]) {
        ReservationReminderRules.reconcile(reservations: reservations, wanted: wanted, pending: pending, others: others,
                                           now: now ?? self.now, calendar: calendar, policy: policy)
    }

    private func reminder(_ reservation: Reservation, now: Date? = nil) -> ReservationReminder? {
        ReservationReminderRules.reminder(for: reservation, now: now ?? self.now, calendar: calendar)
    }

    // MARK: When it fires

    func testItFiresTwoHoursBefore() {
        XCTAssertEqual(ReservationReminderRules.lead, 2 * 3600)
        XCTAssertEqual(ReservationReminderRules.fireDate(for: ReservationSeed.resy(), now: now), at(14, 18))
        XCTAssertEqual(ReservationReminderRules.fireDate(for: ReservationSeed.openTable(), now: now), at(15, 17, 30))
        XCTAssertEqual(ReservationReminderRules.fireDate(for: ReservationSeed.sevenRoomsMoved, now: now), at(16, 19, 45))
    }

    func testNoReminderOnceItsMomentHasPassedOrTheTableIsClose() {
        let resy = ReservationSeed.resy()   // 8:00 PM on the 14th
        XCTAssertEqual(ReservationReminderRules.fireDate(for: resy, now: at(14, 17, 59)), at(14, 18), "a minute to go")
        XCTAssertNil(ReservationReminderRules.fireDate(for: resy, now: at(14, 18)), "its moment is now: too late to set")
        XCTAssertNil(ReservationReminderRules.fireDate(for: resy, now: at(14, 18, 30)), "the two-hour mark has gone by")
        XCTAssertNil(ReservationReminderRules.fireDate(for: resy, now: at(14, 19, 45)), "under 30 minutes away")
        XCTAssertNil(ReservationReminderRules.fireDate(for: resy, now: at(14, 20)), "it has started")
        XCTAssertNil(ReservationReminderRules.fireDate(for: resy, now: at(15, 9)), "it has been")
        XCTAssertEqual(ReservationReminderRules.tooClose, 30 * 60)
    }

    func testNoReminderForACancelledOrLoggedReservation() throws {
        XCTAssertNil(ReservationReminderRules.fireDate(for: ReservationSeed.cancelled, now: now))
        let logged = try ReservationStoreRules.logging(ReservationSeed.resy(), nightId: "night-1")
        XCTAssertNil(ReservationReminderRules.fireDate(for: logged, now: now))
        XCTAssertNil(reminder(ReservationSeed.cancelled))
    }

    /// Two hours is 7,200 seconds, whatever the clocks do in between. New York springs forward at
    /// 2 AM on Sunday March 14 2027 and falls back at 2 AM on Sunday November 7 2027.
    func testTheFireDateIsRightAcrossADaylightSavingChange() {
        func table(_ start: Date) -> Reservation {
            var r = ReservationSeed.resy()
            r.startsAt = start
            return r
        }
        func clock(_ d: Date) -> [Int] {
            let parts = calendar.dateComponents([.day, .hour, .minute], from: d)
            return [parts.day ?? -1, parts.hour ?? -1, parts.minute ?? -1]
        }
        // Spring forward: a 3:30 AM table (the clock went 1:59 -> 3:00). Two real hours before is 12:30 AM.
        let spring = date(2027, 3, 14, 3, 30)
        let springFire = ReservationReminderRules.fireDate(for: table(spring), now: date(2027, 3, 13, 12))
        XCTAssertEqual(springFire.map { spring.timeIntervalSince($0) }, 7_200)
        XCTAssertEqual(springFire.map(clock), [14, 0, 30], "three hours back on the wall clock, two real hours")
        // A dinner that Sunday evening, after the change, is just two hours on the wall clock.
        let sundayDinner = date(2027, 3, 14, 19)
        XCTAssertEqual(ReservationReminderRules.fireDate(for: table(sundayDinner), now: date(2027, 3, 13, 12)).map(clock), [14, 17, 0])
        // A late table on the Saturday, two hours before a midnight that loses no time.
        let lateSaturday = date(2027, 3, 13, 23, 30)
        XCTAssertEqual(ReservationReminderRules.fireDate(for: table(lateSaturday), now: date(2027, 3, 13, 12)).map(clock), [13, 21, 30])

        // Fall back: a 2:30 AM table (after 1:59 the clock went back to 1:00). Two real hours before is
        // the first 1:30 AM, an hour back on the wall clock.
        let fall = date(2027, 11, 7, 2, 30)
        let fallFire = ReservationReminderRules.fireDate(for: table(fall), now: date(2027, 11, 6, 12))
        XCTAssertEqual(fallFire.map { fall.timeIntervalSince($0) }, 7_200)
        XCTAssertEqual(fallFire.map(clock), [7, 1, 30])
        XCTAssertEqual(fallFire.map { calendar.timeZone.isDaylightSavingTime(for: $0) }, true, "the first 1:30, still on summer time")
    }

    // MARK: What it says

    func testTheRemindersWords() throws {
        let r = try XCTUnwrap(reminder(ReservationSeed.resy()))
        XCTAssertEqual(r.id, "lore.reservation.seed-resy")
        XCTAssertEqual(r.reservationId, "seed-resy")
        XCTAssertEqual(r.planId, ReservationSeed.planCarbone)
        XCTAssertEqual(r.fireDate, at(14, 18))
        XCTAssertEqual(r.title, "Table at 8 PM")
        XCTAssertEqual(r.body, "Carbone, for 4.")
        XCTAssertEqual(r.revision, 1)
        let half = try XCTUnwrap(reminder(ReservationSeed.openTable()))
        XCTAssertEqual(half.title, "Table at 7:30 PM")
        XCTAssertEqual(half.body, "Gramercy Tavern, for 2.")
        XCTAssertNil(half.planId)
    }

    /// The copy never mentions other people, and the notification carries no confirmation details: for
    /// every seed reservation, as its booker and as a member would have it.
    func testARemindersTextHasNoConfirmationDetailsAndNobodysName() throws {
        let names = [ReservationSeed.sam, ReservationSeed.ava, ReservationSeed.jo, ReservationSeed.leo, ReservationSeed.noah,
                     ReservationSeed.yourName]
        var checked = 0
        for reservation in ReservationSeed.reservations() {
            for viewer in [reservation.bookedBy, "a-member"] {
                guard let r = reminder(ReservationStoreRules.asSeen(reservation, by: viewer)) else { continue }
                checked += 1
                for text in [r.title, r.body, r.id] {
                    for private_ in [reservation.confirmation.number, reservation.confirmation.manageURL?.absoluteString,
                                     reservation.confirmation.experience, reservation.notes].compactMap({ $0 }) {
                        XCTAssertFalse(text.contains(private_), "\(text) holds \(private_)")
                    }
                    for name in names {
                        XCTAssertNil(text.range(of: #"\b"# + name + #"\b"#, options: .regularExpression), "\(text) names \(name)")
                    }
                    XCTAssertFalse(text.lowercased().contains("confirmation"), text)
                    XCTAssertFalse(text.lowercased().contains("prepaid"), text)
                    XCTAssertFalse(text.contains("http"), text)
                }
                XCTAssertEqual(r.body, "\(reservation.venue.name), for \(reservation.partySize).")
            }
        }
        XCTAssertEqual(checked, 12, "six booked seed tables, each as its booker and as a member")
        XCTAssertEqual(ReservationCopy.reminderTurnOff, "Turn off this reminder")
    }

    // MARK: Reconcile

    func testReconcileSchedulesWhatIsWantedAndNothingElse() throws {
        let all = ReservationSeed.reservations()
        let out = reconcile(all, wanted: ["seed-resy", "seed-tock"])
        XCTAssertEqual(out.schedule.map(\.reservationId), ["seed-resy", "seed-tock"], "soonest first")
        XCTAssertEqual(out.schedule.map(\.fireDate), [at(14, 18), at(23, 16)])
        XCTAssertEqual(out.cancel, [])
        // Nothing wanted, nothing set: a reminder never comes unasked.
        let none = reconcile(all, wanted: [])
        XCTAssertEqual(none.schedule, [])
        XCTAssertEqual(none.cancel, [])
        // A wish for something that isn't there sets nothing.
        XCTAssertEqual(reconcile(all, wanted: ["no-such-table"]).schedule, [])
    }

    func testReconcileIsIdempotent() throws {
        let all = ReservationSeed.reservations()
        let first = reconcile(all, wanted: ["seed-resy", "seed-tock"])
        let again = reconcile(all, wanted: ["seed-resy", "seed-tock"], pending: first.schedule)
        XCTAssertEqual(again.schedule, [], "what is set is what should be")
        XCTAssertEqual(again.cancel, [])
        // The same reservation listed twice is one reminder.
        let twice = reconcile(all + [ReservationSeed.resy()], wanted: ["seed-resy"])
        XCTAssertEqual(twice.schedule.count, 1)
    }

    func testReconcileMovesAReminderWhenTheTimeChanges() throws {
        let set = try XCTUnwrap(reminder(ReservationSeed.resy()))
        let moved = try ReservationStoreRules.changing(ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: nil, by: you, at: now)
        let out = reconcile([moved], wanted: ["seed-resy"], pending: [set])
        XCTAssertEqual(out.schedule.count, 1)
        XCTAssertEqual(out.schedule.first?.id, set.id, "the same identifier: the new request replaces the old one")
        XCTAssertEqual(out.schedule.first?.fireDate, at(14, 18, 30))
        XCTAssertEqual(out.schedule.first?.title, "Table at 8:30 PM")
        XCTAssertEqual(out.schedule.first?.revision, 2)
        XCTAssertEqual(out.cancel, [], "nothing to take away: it is replaced")
        // And again on its own result: nothing.
        let again = reconcile([moved], wanted: ["seed-resy"], pending: out.schedule)
        XCTAssertEqual(again.schedule, [])
        XCTAssertEqual(again.cancel, [])
    }

    func testReconcileSetsItAgainWhenThePartySizeChanges() throws {
        let set = try XCTUnwrap(reminder(ReservationSeed.resy()))
        let resized = try ReservationStoreRules.changing(ReservationSeed.resy(), startsAt: nil, partySize: 6, by: you, at: now)
        let out = reconcile([resized], wanted: ["seed-resy"], pending: [set])
        XCTAssertEqual(out.schedule.first?.body, "Carbone, for 6.")
        XCTAssertEqual(out.schedule.first?.fireDate, set.fireDate)
        XCTAssertEqual(out.cancel, [])
    }

    func testReconcileCancelsOnCancellationWhenUnwantedAndWhenGone() throws {
        let resy = try XCTUnwrap(reminder(ReservationSeed.resy()))
        let tock = try XCTUnwrap(reminder(ReservationSeed.tock()))
        // Cancelled by its booker.
        let cancelled = try ReservationStoreRules.cancelling(ReservationSeed.resy(), by: you, at: now)
        var out = reconcile([cancelled, ReservationSeed.tock()], wanted: ["seed-resy", "seed-tock"], pending: [resy, tock])
        XCTAssertEqual(out.cancel, [resy.id])
        XCTAssertEqual(out.schedule, [])
        // The switch turned off.
        out = reconcile(ReservationSeed.reservations(), wanted: ["seed-tock"], pending: [resy, tock])
        XCTAssertEqual(out.cancel, [resy.id])
        XCTAssertEqual(out.schedule, [])
        // Taken off the phone altogether.
        out = reconcile([ReservationSeed.tock()], wanted: ["seed-resy", "seed-tock"], pending: [resy, tock])
        XCTAssertEqual(out.cancel, [resy.id])
        // Logged: it became a night.
        let logged = try ReservationStoreRules.logging(ReservationSeed.resy(), nightId: "night-1")
        out = reconcile([logged], wanted: ["seed-resy"], pending: [resy])
        XCTAssertEqual(out.cancel, [resy.id])
        // Nothing at all is known any more (signed out): everything goes.
        out = reconcile([], wanted: [], pending: [tock, resy])
        XCTAssertEqual(out.cancel, [resy.id, tock.id].sorted())
    }

    func testAReminderMovedInsideTwoHoursIsTakenAway() throws {
        let set = try XCTUnwrap(reminder(ReservationSeed.resy()))
        // At 5 PM on the day, the table moves up to 6:30 PM: its two-hour mark is already behind.
        let late = at(14, 17)
        let moved = try ReservationStoreRules.changing(ReservationSeed.resy(), startsAt: at(14, 18, 30), partySize: nil, by: you, at: late)
        let out = reconcile([moved], wanted: ["seed-resy"], pending: [set], now: late)
        XCTAssertEqual(out.schedule, [])
        XCTAssertEqual(out.cancel, [set.id], "the old one would fire for a time that is no longer the table's")
    }

    // MARK: One push a day (decision D1)

    func testTheDefaultPolicyIsOnePushADay() {
        XCTAssertEqual(ReservationReminderRules.policy, .onePushADay)
        let other = LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14")
        let out = ReservationReminderRules.reconcile(reservations: [ReservationSeed.resy()], wanted: ["seed-resy"], pending: [],
                                                     others: [other], now: now, calendar: calendar)
        XCTAssertEqual(out.schedule, [], "the caller that passes no policy gets one push a day")
    }

    func testUnderOnePushADayADayWithAnotherLorePushGetsNoReminderAndSaysSo() throws {
        let resy = ReservationSeed.resy()   // fires at 6 PM on Thursday the 14th
        for other in [LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14"),
                      LorePush(kind: .lastNightReminder, fireDate: at(14, 11), nightDate: "2027-01-13"),
                      LorePush(kind: .server, fireDate: at(14, 9)),
                      LorePush(kind: .onThisDay, fireDate: at(14, 19))] {
            let out = reconcile([resy], wanted: ["seed-resy"], others: [other])
            XCTAssertEqual(out.schedule, [], "\(other.kind)")
            XCTAssertEqual(out.cancel, [])
            // One that was set steps aside for a push that arrived on its day.
            let set = try XCTUnwrap(reminder(resy))
            XCTAssertEqual(reconcile([resy], wanted: ["seed-resy"], pending: [set], others: [other]).cancel, [set.id], "\(other.kind)")
        }
        // The row tells the truth: asked for, allowed, and not set.
        let standing = ReservationReminderRules.standing(of: resy, isWanted: true, pending: [], authorization: .allowed, now: now)
        XCTAssertEqual(standing, .notThatDay)
        let line = try XCTUnwrap(ReservationReminderRules.line(for: standing, now: now, calendar: calendar))
        XCTAssertEqual(line, ReservationCopy.reminderNotThatDay)
        XCTAssertTrue(line.contains("one notification a day"))
        XCTAssertFalse(line.hasPrefix("Set for"), "it never says it is set when it isn't")

        // A Lore push on another day is no reason to hold it back.
        let otherDay = [LorePush(kind: .server, fireDate: at(13, 21)), LorePush(kind: .eveningNudge, fireDate: at(15, 21), nightDate: "2027-01-15")]
        XCTAssertEqual(reconcile([resy], wanted: ["seed-resy"], others: otherDay).schedule.map(\.fireDate), [at(14, 18)])
    }

    func testUnderAlwaysFiresItIsSetAnyway() throws {
        let other = LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14")
        let out = reconcile([ReservationSeed.resy()], wanted: ["seed-resy"], others: [other], policy: .alwaysFires)
        XCTAssertEqual(out.schedule.map(\.fireDate), [at(14, 18)])
        XCTAssertEqual(out.cancel, [])
        let set = try XCTUnwrap(reminder(ReservationSeed.resy()))
        let kept = reconcile([ReservationSeed.resy()], wanted: ["seed-resy"], pending: [set], others: [other], policy: .alwaysFires)
        XCTAssertEqual(kept.schedule, [])
        XCTAssertEqual(kept.cancel, [])
    }

    /// Two tables on one day: under one push a day the earlier one's reminder is the day's, and under
    /// "always fires" both are set. The seed's Carbone (8 PM) and Juniper Room (10:30 PM) are both on
    /// Thursday the 14th.
    func testTwoWantedTablesOnOneDay() {
        let both = [ReservationSeed.lore(), ReservationSeed.resy()]
        let one = reconcile(both, wanted: ["seed-resy", "seed-lore"])
        XCTAssertEqual(one.schedule.map(\.reservationId), ["seed-resy"])
        let all = reconcile(both, wanted: ["seed-resy", "seed-lore"], policy: .alwaysFires)
        XCTAssertEqual(all.schedule.map(\.reservationId), ["seed-resy", "seed-lore"])
        XCTAssertEqual(all.schedule.map(\.fireDate), [at(14, 18), at(14, 20, 30)])
        // Running it again on the one that was set changes nothing, and the later one stays unset.
        let again = reconcile(both, wanted: ["seed-resy", "seed-lore"], pending: one.schedule)
        XCTAssertEqual(again.schedule, [])
        XCTAssertEqual(again.cancel, [])
    }

    // MARK: What the switch may say

    func testTheRowSaysSetOnlyWhenAReminderIsSet() throws {
        let resy = ReservationSeed.resy()
        let set = try XCTUnwrap(reminder(resy))
        func standing(wanted: Bool, pending: [ReservationReminder] = [], authorization: ReminderAuthorization = .allowed,
                      now: Date? = nil) -> ReservationReminderRules.Standing {
            ReservationReminderRules.standing(of: resy, isWanted: wanted, pending: pending, authorization: authorization,
                                              now: now ?? self.now)
        }
        func line(_ s: ReservationReminderRules.Standing, now: Date? = nil) -> String? {
            ReservationReminderRules.line(for: s, now: now ?? self.now, calendar: calendar)
        }
        XCTAssertEqual(standing(wanted: false), .off)
        XCTAssertNil(line(.off))
        // Off is off, even with a stray request still on the phone.
        XCTAssertEqual(standing(wanted: false, pending: [set]), .off)

        XCTAssertEqual(standing(wanted: true, pending: [set]), .set(at(14, 18)))
        XCTAssertEqual(line(.set(at(14, 18))), "Set for Thu, Jan 14 \u{00B7} 6 PM")
        XCTAssertEqual(line(.set(at(14, 18)), now: at(14, 9)), "Set for 6 PM", "on the day itself, just the time")

        XCTAssertEqual(standing(wanted: true), .notThatDay, "asked for and not set")
        XCTAssertEqual(standing(wanted: true, authorization: .denied), .notAllowed)
        XCTAssertEqual(line(.notAllowed), ReservationCopy.reminderNotAllowed)
        XCTAssertEqual(standing(wanted: true, pending: [set], authorization: .notAsked), .off, "iOS was never asked: turning it on asks")

        XCTAssertEqual(standing(wanted: true, pending: [set], now: at(14, 18, 30)), .tooClose)
        XCTAssertEqual(standing(wanted: false, now: at(14, 19)), .tooClose)
        XCTAssertEqual(line(.tooClose), "It's less than 2 hours away.")

        // Another table's reminder is not this one's.
        let tock = try XCTUnwrap(reminder(ReservationSeed.tock()))
        XCTAssertEqual(standing(wanted: true, pending: [tock]), .notThatDay)
    }

    // MARK: With the fake scheduler

    /// The rules and the fake together, as the app's model uses them: set, moved, then gone.
    func testSetMovedAndCancelledThroughTheFakeScheduler() async throws {
        let fake = FakeReservationReminderScheduler()
        func run(_ reservations: [Reservation], wanted: Set<String>) async throws {
            let plan = reconcile(reservations, wanted: wanted, pending: await fake.pending(), others: await fake.otherLorePushes())
            if !plan.cancel.isEmpty { await fake.cancel(ids: plan.cancel) }
            for r in plan.schedule { try await fake.schedule(r) }
        }
        try await run([ReservationSeed.resy()], wanted: ["seed-resy"])
        try await run([ReservationSeed.resy()], wanted: ["seed-resy"])
        var scheduled = await fake.scheduled
        XCTAssertEqual(scheduled.count, 1, "asked twice, set once")

        let moved = try ReservationStoreRules.changing(ReservationSeed.resy(), startsAt: at(14, 21), partySize: nil, by: you, at: now)
        try await run([moved], wanted: ["seed-resy"])
        scheduled = await fake.scheduled
        XCTAssertEqual(scheduled.map(\.fireDate), [at(14, 18), at(14, 19)])
        var pending = await fake.pending()
        XCTAssertEqual(pending.map(\.fireDate), [at(14, 19)], "one reminder for a reservation, at its new time")

        let cancelled = try ReservationStoreRules.cancelling(moved, by: you, at: now)
        try await run([cancelled], wanted: ["seed-resy"])
        pending = await fake.pending()
        XCTAssertEqual(pending, [])
        let gone = await fake.cancelled
        XCTAssertEqual(gone, ["lore.reservation.seed-resy"])

        // Another Lore push lands on the day of a table that is still wanted: under one push a day it stays unset.
        await fake.setOthers([LorePush(kind: .server, fireDate: at(23, 10))])
        try await run([ReservationSeed.tock()], wanted: ["seed-tock"])
        pending = await fake.pending()
        XCTAssertEqual(pending, [])
    }
}
