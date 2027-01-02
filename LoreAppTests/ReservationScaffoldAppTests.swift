import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Reservations, Part 1 (docs/universe/reservations.md): the app builds with the six stub files, every
/// switch is off, and the screenshot screens' names follow the rule later parts are held to. Offline:
/// made-up data only.
@MainActor
final class ReservationScaffoldAppTests: XCTestCase {

    /// Not for 1.1: with the flags off the app is exactly as it was.
    func testEveryReservationFlagIsOffInTheApp() {
        XCTAssertFalse(LaunchFlags.reservationImport)
        XCTAssertFalse(LaunchFlags.reservationOnPlans)
        XCTAssertFalse(LaunchFlags.reservationReminders)
        XCTAssertFalse(LaunchFlags.reservationRequests)
        XCTAssertEqual(ReservationFlags.launch, .allOff)
        XCTAssertFalse(ReservationFlags.launch.any)
    }

    /// Every name starts with `reservation-`, is there once and has its `-dark` twin. It keeps the names
    /// Parts 3, 4 and 5 added honest, and Part 6's tour, which is listed last.
    func testEveryReservationScreenIsNamedByTheRule() {
        XCTAssertEqual(ReservationShotNames.problems(in: ReservationShot.screens), [])
        XCTAssertEqual(ReservationShot.screens,
                       ReservationImportShots.names + ReservationPlanShots.names + ReservationRequestShots.names
                           + ReservationTourShots.names)
        XCTAssertEqual(Set(ReservationShot.screens).count, ReservationShot.screens.count)
        XCTAssertEqual(ReservationShot.screens.filter { $0.hasSuffix("-dark") }.count * 2, ReservationShot.screens.count)
    }

    /// The harness picks a screen by name, first match first. A reservation screen never takes another
    /// feature's name, and no older screen is a reservation screen.
    func testReservationScreensDoNotCollideWithThePlanScreens() {
        XCTAssertTrue(Set(ReservationShot.screens).isDisjoint(with: PlanShot.screens))
        XCTAssertFalse(PlanShot.screens.contains { $0.hasPrefix(ReservationShotNames.prefix) })
        XCTAssertFalse(ReservationShot.screens.contains("reservation-not-a-screen"))
    }

    /// A name no part has claimed draws nothing, in light and dark, and doesn't crash.
    func testAScreenNoPartHasClaimedDrawsNothing() {
        for name in ["reservation-not-a-screen", "reservation-not-a-screen-dark"] {
            let host = UIHostingController(rootView: ReservationShot(name: name))
            host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            host.view.layoutIfNeeded()
            let size = host.sizeThatFits(in: CGSize(width: 393, height: 852))
            XCTAssertLessThanOrEqual(size.height, 1, name)
        }
    }

    /// LoreCore's in-memory store and seed are what the app's tests, screenshots and Debug demo stand on.
    func testTheSeedStoreAnswersInsideTheApp() async throws {
        let store = ReservationSeed.store()
        let mine = try await store.reservations(for: ReservationSeed.you)
        XCTAssertEqual(mine.count, 7)
        let asMember = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.sam)
        XCTAssertEqual(asMember?.venue.name, "Carbone")
        XCTAssertNil(asMember?.confirmation.number, "a friend never gets the confirmation number")
        let asStranger = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: "nobody")
        XCTAssertNil(asStranger)
    }

    /// The fake scheduler is the only scheduler there is in Part 1: it records, and sets nothing on the phone.
    func testTheFakeSchedulerRecordsInsteadOfScheduling() async throws {
        let fake = FakeReservationReminderScheduler()
        let reminder = ReservationReminder(reservationId: "seed-resy", planId: ReservationSeed.planCarbone,
                                           fireDate: ReservationSeed.at(14, 18), title: "Table at 8 PM", body: "Carbone, for 4.",
                                           revision: 1)
        try await fake.schedule(reminder)
        let pending = await fake.pending()
        XCTAssertEqual(pending, [reminder])
        XCTAssertEqual(reminder.id, "lore.reservation.seed-resy")
        let calls = await fake.calls
        XCTAssertEqual(calls, [.schedule(reminder)])
    }
}
