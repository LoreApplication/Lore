import XCTest
import UserNotifications
import LoreCore
@testable import LoreApp

/// A reservation reminder's notification (`ReservationReminderScheduler`, docs/universe/reservations.md,
/// section 13), in the style of `EveningNudgeSchedulerTests`. Only requests and stored values are
/// checked here: nothing is scheduled with iOS and the phone's notification center is never asked
/// anything. The rules (two hours before, one push a day) are tested in LoreCore
/// (`ReservationReminderTests`).
final class ReservationReminderSchedulerTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let suite = "ReservationReminderSchedulerTests"
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    /// The seed's Carbone table, on "Thursday at Carbone": 8 PM, so its reminder is for 6 PM.
    private func seedReminder(_ reservation: Reservation? = nil) throws -> ReservationReminder {
        try XCTUnwrap(ReservationReminderRules.reminder(for: reservation ?? ReservationSeed.resy(), now: ReservationSeed.now,
                                                        calendar: calendar))
    }

    private func seedRequest(_ reservation: Reservation? = nil) throws -> UNNotificationRequest {
        ReservationReminderScheduler.makeRequest(try seedReminder(reservation), calendar: calendar)
    }

    // MARK: The flag

    func testReservationRemindersAreOffInEveryBuild() {
        XCTAssertFalse(LaunchFlags.reservationReminders)
        XCTAssertFalse(ReservationFlags.launch.reminders)
    }

    // MARK: The request

    func testTheRequestSaysWhenWhereAndForHowMany() throws {
        let request = try seedRequest()
        XCTAssertEqual(request.identifier, "lore.reservation.seed-resy")
        XCTAssertEqual(request.content.title, "Table at 8 PM")
        XCTAssertEqual(request.content.body, "Carbone, for 4.")
        XCTAssertEqual(request.content.categoryIdentifier, ReservationReminderScheduler.categoryId)
        XCTAssertEqual(request.content.categoryIdentifier, "lore.reservation")
        XCTAssertNotNil(request.content.sound)
        XCTAssertEqual(request.content.userInfo["type"] as? String, "reservation_reminder")
        XCTAssertEqual(request.content.userInfo["reservation_id"] as? String, "seed-resy")
        XCTAssertEqual(request.content.userInfo["plan_id"] as? String, ReservationSeed.planCarbone)
        XCTAssertEqual(request.content.userInfo["revision"] as? Int, 1)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.year, 2027)
        XCTAssertEqual(trigger.dateComponents.month, 1)
        XCTAssertEqual(trigger.dateComponents.day, 14)
        XCTAssertEqual(trigger.dateComponents.hour, 18, "two hours before the 8 PM table")
        XCTAssertEqual(trigger.dateComponents.minute, 0)
        XCTAssertEqual(trigger.dateComponents.second, 0)
    }

    /// The notification carries no confirmation details, and nobody's name: the payload is exactly the
    /// keys a tap needs, and nothing in the request holds the number, the manage link or a person.
    func testThePayloadCarriesNoConfirmationDetailsAndNobodysName() throws {
        for reservation in [ReservationSeed.resy(), ReservationSeed.openTable(), ReservationSeed.tock(), ReservationSeed.sevenRooms] {
            let request = try seedRequest(reservation)
            let keys = Set(request.content.userInfo.keys.compactMap { $0 as? String })
            XCTAssertTrue(keys.isSubset(of: ["type", "reservation_id", "plan_id", "revision", "fire"]), "\(keys)")
            let everything = ([request.identifier, request.content.title, request.content.body, request.content.subtitle]
                + request.content.userInfo.values.map { "\($0)" }).joined(separator: "\n")
            let number = try XCTUnwrap(reservation.confirmation.number)
            XCTAssertFalse(everything.contains(number), everything)
            XCTAssertFalse(everything.contains("http"), everything)
            if let name = reservation.confirmation.nameOnBooking {
                XCTAssertNil(everything.range(of: #"\b"# + name + #"\b"#, options: .regularExpression), everything)
            }
            for name in [ReservationSeed.sam, ReservationSeed.ava, ReservationSeed.jo, ReservationSeed.leo, ReservationSeed.noah] {
                XCTAssertNil(everything.range(of: #"\b"# + name + #"\b"#, options: .regularExpression), everything)
            }
            if let notes = reservation.notes { XCTAssertFalse(everything.contains(notes)) }
        }
    }

    func testAReservationOnNoPlanHasNoPlanInItsPayload() throws {
        let request = try seedRequest(ReservationSeed.openTable())
        XCTAssertNil(request.content.userInfo["plan_id"])
        XCTAssertNil(ReservationReminderScheduler.planId(in: request.content.userInfo))
        XCTAssertEqual(ReservationReminderScheduler.reservationId(in: request.content.userInfo), "seed-opentable")
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual([trigger.dateComponents.day, trigger.dateComponents.hour, trigger.dateComponents.minute], [15, 17, 30])
    }

    /// The trigger is read in the calendar it is handed: the wall clock two real hours before, across
    /// the spring change too (a 3:30 AM table on March 14 2027 is reminded of at 12:30 AM).
    func testTheTriggerIsRightAcrossADaylightSavingChange() throws {
        var table = ReservationSeed.resy()
        table.startsAt = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 3, minute: 30)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 3, day: 13, hour: 12)))
        let reminder = try XCTUnwrap(ReservationReminderRules.reminder(for: table, now: now, calendar: calendar))
        let request = ReservationReminderScheduler.makeRequest(reminder, calendar: calendar)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertEqual([trigger.dateComponents.month, trigger.dateComponents.day, trigger.dateComponents.hour,
                        trigger.dateComponents.minute], [3, 14, 0, 30])
        XCTAssertEqual(request.content.title, "Table at 3:30 AM")
    }

    func testAPendingRequestReadsBackAsTheReminderItWasMadeFrom() throws {
        for reservation in [ReservationSeed.resy(), ReservationSeed.openTable(), ReservationSeed.sevenRoomsMoved] {
            let made = try seedReminder(reservation)
            let request = ReservationReminderScheduler.makeRequest(made, calendar: calendar)
            XCTAssertEqual(ReservationReminderScheduler.reminder(from: request), made, reservation.id)
        }
        // So what is set is recognised as already right, and nothing is set twice.
        let set = try XCTUnwrap(ReservationReminderScheduler.reminder(from: try seedRequest()))
        let again = ReservationReminderRules.reconcile(reservations: [ReservationSeed.resy()], wanted: ["seed-resy"], pending: [set],
                                                       others: [], now: ReservationSeed.now, calendar: calendar)
        XCTAssertEqual(again.schedule, [])
        XCTAssertEqual(again.cancel, [])
    }

    func testOtherNotificationsAreNotReservationReminders() {
        let nudge = EveningNudgeScheduler.makeRequest(trigger: .usualNight, fireDate: at(14, 21), nightDate: "2027-01-14", calendar: calendar)
        XCTAssertNil(ReservationReminderScheduler.reminder(from: nudge))
        XCTAssertNil(ReservationReminderScheduler.reservationId(in: nudge.content.userInfo))
        XCTAssertNil(ReservationReminderScheduler.planId(in: nudge.content.userInfo))
        XCTAssertNil(ReservationReminderScheduler.planId(in: ["type": "friend_night", "plan_id": "abc"]), "only a reminder's own payload")
        XCTAssertNil(ReservationReminderScheduler.reservationId(in: ["type": "reservation_reminder", "reservation_id": "  "]))
        XCTAssertNil(ReservationReminderScheduler.reservationId(in: [:]))
        // The right identifier with someone else's payload isn't one either.
        let content = UNMutableNotificationContent()
        content.userInfo = ["type": "night_tag", "night_id": UUID().uuidString]
        let odd = UNNotificationRequest(identifier: "lore.reservation.seed-resy", content: content, trigger: nil)
        XCTAssertNil(ReservationReminderScheduler.reminder(from: odd))
    }

    // MARK: The action on the notification

    func testTurnOffThisReminderIsOnTheNotificationAndOpensNothing() throws {
        let category = ReservationReminderScheduler.category
        XCTAssertEqual(category.identifier, "lore.reservation")
        XCTAssertEqual(category.actions.count, 1)
        let action = try XCTUnwrap(category.actions.first)
        XCTAssertEqual(action.identifier, ReservationReminderScheduler.turnOffActionId)
        XCTAssertEqual(action.title, "Turn off this reminder")
        XCTAssertFalse(action.options.contains(.foreground), "it runs in the background")
        // Its own category: not the photo nudge's, whose action turns off something else.
        XCTAssertNotEqual(category.identifier, EveningNudgeScheduler.categoryId)
        XCTAssertNotEqual(ReservationReminderScheduler.turnOffActionId, EveningNudgeScheduler.turnOffActionId)
        XCTAssertNotEqual(category.identifier, OnThisDayScheduler.category.identifier)
    }

    // MARK: A tap

    func testATapOpensThePlanAndTurnOffTurnsThatReminderOff() throws {
        let request = try seedRequest()
        func tap(_ action: String) -> ReservationReminderScheduler.Tap? {
            ReservationReminderScheduler.tap(actionIdentifier: action, identifier: request.identifier, userInfo: request.content.userInfo)
        }
        XCTAssertEqual(tap(UNNotificationDefaultActionIdentifier), .open(planId: ReservationSeed.planCarbone))
        XCTAssertEqual(tap(ReservationReminderScheduler.turnOffActionId), .turnOff(reservationId: "seed-resy"))
        XCTAssertEqual(tap(UNNotificationDismissActionIdentifier), .nothing, "swiped away: nothing opens")
        XCTAssertEqual(tap("some.other.action"), .nothing)

        // On no plan, a tap just opens Lore.
        let alone = try seedRequest(ReservationSeed.openTable())
        XCTAssertEqual(ReservationReminderScheduler.tap(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                        identifier: alone.identifier, userInfo: alone.content.userInfo),
                       .open(planId: nil))
    }

    /// `PlanPageRouter` is handed the id lowercased, which is how `WeekPlans.open` looks a plan up.
    func testThePlanIdIsHandedOverLowercased() {
        let info: [AnyHashable: Any] = ["type": "reservation_reminder", "reservation_id": "r1",
                                        "plan_id": "0A1B2C3D-0000-4000-A000-00000000ABCD"]
        XCTAssertEqual(ReservationReminderScheduler.planId(in: info), "0a1b2c3d-0000-4000-a000-00000000abcd")
        XCTAssertEqual(ReservationReminderScheduler.tap(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                        identifier: "lore.reservation.r1", userInfo: info),
                       .open(planId: "0a1b2c3d-0000-4000-a000-00000000abcd"))
        XCTAssertNil(ReservationReminderScheduler.planId(in: ["type": "reservation_reminder", "reservation_id": "r1",
                                                              "plan_id": String(repeating: "a", count: 500)]))
    }

    func testEveryOtherNotificationIsLeftToTheRestOfTheApp() throws {
        let nudge = EveningNudgeScheduler.makeRequest(trigger: .usualNight, fireDate: at(14, 21), nightDate: "2027-01-14", calendar: calendar)
        XCTAssertNil(ReservationReminderScheduler.tap(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                      identifier: nudge.identifier, userInfo: nudge.content.userInfo))
        XCTAssertNil(ReservationReminderScheduler.tap(actionIdentifier: EveningNudgeScheduler.turnOffActionId,
                                                      identifier: nudge.identifier, userInfo: nudge.content.userInfo))
        XCTAssertNil(ReservationReminderScheduler.tap(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                      identifier: "some-apns-id",
                                                      userInfo: ["type": "friend_night", "night_id": UUID().uuidString]))
        // A server push that only borrows the type, or only the identifier, is not one.
        let ours = try seedRequest()
        XCTAssertNil(ReservationReminderScheduler.tap(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                      identifier: "some-apns-id", userInfo: ours.content.userInfo))
        XCTAssertNil(ReservationReminderScheduler.tap(actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                      identifier: ours.identifier, userInfo: ["type": "friend_night"]))
        // And a reminder's payload is no route of the app's own: only the hook above opens its plan.
        XCTAssertNil(PushRoute(userInfo: ours.content.userInfo))
    }

    // MARK: One push a day

    /// `EveningNudgeScheduler.lorePush` reads an identifier it doesn't know as a push on its day, so the
    /// photo nudge steps aside for a reservation reminder with no code of its own.
    func testThePhotoNudgeStepsAsideForAReminderOnItsDay() throws {
        let request = try seedRequest()
        let fire = at(14, 18)
        let push = EveningNudgeScheduler.lorePush(identifier: request.identifier, userInfo: request.content.userInfo, date: fire)
        XCTAssertEqual(push, LorePush(kind: .server, fireDate: fire, nightDate: nil), "counted as a push that day")
        let nudge = LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14")
        XCTAssertFalse(OnePushADay.allows(nudge, alongside: [push], calendar: calendar))
        XCTAssertTrue(OnePushADay.allows(LorePush(kind: .eveningNudge, fireDate: at(15, 21), nightDate: "2027-01-15"),
                                         alongside: [push], calendar: calendar), "the next evening is its own day")
        // The nudge's own rule, with the reminder among the day's other pushes: no nudge that night.
        let state = EveningNudgeState(enabled: true, now: at(14, 12),
                                      candidates: [EveningNudgeCandidate(trigger: .usualNight, fireDate: at(14, 21))],
                                      otherPushes: [push])
        XCTAssertEqual(eveningNudgeDecision(state, calendar: calendar), .none)
        let without = EveningNudgeState(enabled: true, now: at(14, 12),
                                        candidates: [EveningNudgeCandidate(trigger: .usualNight, fireDate: at(14, 21))])
        XCTAssertNotEqual(eveningNudgeDecision(without, calendar: calendar), .none, "with no reminder, the nudge is set")
        // And the nudge's scheduler does count a pending reminder among the others.
        let others = EveningNudgeScheduler.otherPushes(pending: [request], delivered: [], now: at(14, 12))
        XCTAssertEqual(others.map(\.kind), [.server])
    }

    /// What a reminder is weighed against: every other Lore notification that is set or went off. A
    /// pending reservation reminder is never "another" one. One that already went off is.
    func testWhatCountsAsAnotherLorePush() throws {
        let mine = try seedRequest()
        let tock = try seedRequest(ReservationSeed.tock())
        let nudge = EveningNudgeScheduler.makeRequest(trigger: .usualNight, fireDate: at(14, 21), nightDate: "2027-01-14", calendar: calendar)
        let now = at(14, 12)
        let delivered = [LorePush(kind: .server, fireDate: at(14, 9)),
                         EveningNudgeScheduler.lorePush(identifier: "lore.reservation.seed-lore", userInfo: [:], date: at(14, 10))]
        let logged = [LorePush(kind: .lastNightReminder, fireDate: at(14, 11), nightDate: "2027-01-13")]
        let others = ReservationReminderScheduler.otherPushes(pending: [mine, nudge, tock], delivered: delivered, logged: logged, now: now)
        XCTAssertEqual(others.map(\.kind), [.eveningNudge, .server, .server, .lastNightReminder])
        XCTAssertEqual(others.first?.nightDate, "2027-01-14")
        XCTAssertEqual(ReservationReminderScheduler.otherPushes(pending: [mine, tock], delivered: [], logged: [], now: now), [])
        // With the photo nudge set for that evening, the reminder is not set (decision D1's default).
        let out = ReservationReminderRules.reconcile(reservations: [ReservationSeed.resy()], wanted: ["seed-resy"], pending: [],
                                                     others: [LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14")],
                                                     now: ReservationSeed.now, calendar: calendar)
        XCTAssertEqual(out.schedule, [])
    }

    // MARK: Permission

    func testThePhonesAnswerIsReadAsTheReminderNeedsIt() {
        XCTAssertEqual(ReservationReminderScheduler.authorization(for: .authorized), .allowed)
        XCTAssertEqual(ReservationReminderScheduler.authorization(for: .provisional), .allowed)
        XCTAssertEqual(ReservationReminderScheduler.authorization(for: .ephemeral), .allowed)
        XCTAssertEqual(ReservationReminderScheduler.authorization(for: .denied), .denied)
        XCTAssertEqual(ReservationReminderScheduler.authorization(for: .notDetermined), .notAsked)
    }

    // MARK: What was asked for

    func testWishesStartEmptyAndAreKeptPerReservation() {
        let wishes = ReservationReminderWishes(defaults: defaults)
        XCTAssertEqual(wishes.all, [], "a reminder never comes unasked")
        wishes.set("seed-resy", wanted: true)
        wishes.set("seed-tock", wanted: true)
        wishes.set("seed-resy", wanted: true)
        XCTAssertEqual(wishes.all, ["seed-resy", "seed-tock"])
        XCTAssertTrue(wishes.contains("seed-resy"))
        XCTAssertFalse(wishes.contains("seed-opentable"))
        // Another view of the same defaults reads the same wishes.
        XCTAssertEqual(ReservationReminderWishes(defaults: defaults).all, ["seed-resy", "seed-tock"])
        wishes.set("seed-resy", wanted: false)
        XCTAssertEqual(wishes.all, ["seed-tock"])
        wishes.keep(only: ["seed-resy", "seed-opentable"])
        XCTAssertEqual(wishes.all, [])
        XCTAssertNil(defaults.object(forKey: ReservationReminderWishes.key), "nothing is left behind once nothing is wanted")
        wishes.set("seed-tock", wanted: true)
        wishes.clear()
        XCTAssertEqual(wishes.all, [])
    }
}
