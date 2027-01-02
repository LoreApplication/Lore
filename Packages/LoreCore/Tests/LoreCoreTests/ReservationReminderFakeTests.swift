import XCTest
@testable import LoreCore

/// The reminder's boundary and the fake scheduler every later test uses (docs/universe/reservations.md,
/// section 13). The rules for when a reminder is set are Part 4: this is only that the fake behaves as
/// the phone does, and that nothing reaches a real notification center.
final class ReservationReminderFakeTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    private func reminder(_ id: String = "seed-resy", fire: Date? = nil, revision: Int = 1) -> ReservationReminder {
        ReservationReminder(reservationId: id, planId: ReservationSeed.planCarbone, fireDate: fire ?? at(14, 18),
                            title: "Table at 8 PM", body: "Carbone, for 4.", revision: revision)
    }

    func testAReminderIsNamedForItsReservation() {
        XCTAssertEqual(reminder().id, "lore.reservation.seed-resy")
        XCTAssertEqual(ReservationReminder.id(for: "abc"), "lore.reservation.abc")
        XCTAssertEqual(ReservationReminder.reservationId(in: "lore.reservation.seed-resy"), "seed-resy")
        XCTAssertNil(ReservationReminder.reservationId(in: "lore.reservation."))
        XCTAssertNil(ReservationReminder.reservationId(in: "lore.evening-nudge"))
        XCTAssertNil(ReservationReminder.reservationId(in: ""))
    }

    /// The reminder says when, where and for how many. Never a confirmation detail, never another person.
    func testTheSeedReminderCarriesNothingPrivate() {
        let r = reminder()
        let mine = ReservationSeed.resy().confirmation
        for text in [r.title, r.body, r.id] {
            XCTAssertFalse(text.contains(mine.number ?? "?"), text)
            for name in [ReservationSeed.sam, ReservationSeed.ava, ReservationSeed.noah] { XCTAssertFalse(text.contains(name), text) }
        }
    }

    func testSchedulingIsRecordedAndReplacesTheOneWithItsId() async throws {
        let fake = FakeReservationReminderScheduler()
        try await fake.schedule(reminder())
        try await fake.schedule(reminder("seed-tock", fire: at(23, 16)))
        try await fake.schedule(reminder(fire: at(14, 18, 30), revision: 2))
        let pending = await fake.pending()
        XCTAssertEqual(pending.map(\.id), ["lore.reservation.seed-resy", "lore.reservation.seed-tock"], "soonest first, one each")
        XCTAssertEqual(pending.first?.fireDate, at(14, 18, 30))
        XCTAssertEqual(pending.first?.revision, 2)
        let scheduled = await fake.scheduled
        XCTAssertEqual(scheduled.count, 3, "every call is kept, in order")
    }

    func testCancellingRemovesAndIsRecorded() async throws {
        let fake = FakeReservationReminderScheduler(pending: [reminder(), reminder("seed-tock", fire: at(23, 16))])
        await fake.cancel(ids: ["lore.reservation.seed-resy", "lore.reservation.nothing"])
        let pending = await fake.pending()
        XCTAssertEqual(pending.map(\.reservationId), ["seed-tock"])
        let cancelled = await fake.cancelled
        XCTAssertEqual(cancelled, ["lore.reservation.seed-resy", "lore.reservation.nothing"])
        let calls = await fake.calls
        XCTAssertEqual(calls, [.cancel(["lore.reservation.seed-resy", "lore.reservation.nothing"])])
    }

    func testNothingIsSetUnlessNotificationsAreAllowed() async {
        for state in [ReminderAuthorization.denied, .notAsked] {
            let fake = FakeReservationReminderScheduler(authorization: state)
            do {
                try await fake.schedule(reminder())
                XCTFail("\(state): nothing may be scheduled")
            } catch {
                XCTAssertEqual(error as? ReservationReminderError, .notAllowed)
            }
            let pending = await fake.pending()
            XCTAssertEqual(pending, [])
            let scheduled = await fake.scheduled
            XCTAssertEqual(scheduled, [])
        }
    }

    /// iOS asks once. After that the answer is what it was, whatever is asked.
    func testAskingAnswersOnce() async throws {
        let fake = FakeReservationReminderScheduler(authorization: .notAsked, askAnswer: .denied)
        var state = await fake.authorization()
        XCTAssertEqual(state, .notAsked)
        state = await fake.ask()
        XCTAssertEqual(state, .denied)
        await fake.setAuthorization(.denied, askAnswer: .allowed)
        state = await fake.ask()
        XCTAssertEqual(state, .denied, "denied stays denied until Settings says otherwise")
        let calls = await fake.calls
        XCTAssertEqual(calls, [.ask, .ask])

        let willing = FakeReservationReminderScheduler(authorization: .notAsked)
        state = await willing.ask()
        XCTAssertEqual(state, .allowed)
        try await willing.schedule(reminder())
        let pending = await willing.pending()
        XCTAssertEqual(pending.count, 1)
    }

    func testTheRestOfLoresPushesAreWhatATestSays() async {
        let nudge = LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14")
        let fake = FakeReservationReminderScheduler(others: [nudge])
        var others = await fake.otherLorePushes()
        XCTAssertEqual(others, [nudge])
        await fake.setOthers([])
        others = await fake.otherLorePushes()
        XCTAssertEqual(others, [])
    }
}
