import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Reservations, Part 4 (docs/universe/reservations.md, section 13), in the app: the reservation on a
/// plan as each person on it sees it, the booker's change reaching everyone else, the one reminder a
/// person can ask for, change and cancel, and the flags. Offline: made-up reservations
/// (`ReservationSeed`) in an in-memory store, a scheduler that only records
/// (`FakeReservationReminderScheduler`), defaults of the test's own, and plans that never ask a server
/// anything. Nothing is scheduled with iOS.
@MainActor
final class ReservationPlanAppTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let you = ReservationSeed.you
    private let suite = "ReservationPlanAppTests"
    private var defaults: UserDefaults!
    private struct Offline: Error {}

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        ReservationImportRouter.shared.request = nil
        super.tearDown()
    }

    // MARK: Helpers

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    private var wishes: ReservationReminderWishes { ReservationReminderWishes(defaults: defaults) }

    private func model(_ store: any ReservationStore, as viewer: String? = ReservationSeed.you,
                       requests: (any ReservationRequestStore)? = nil,
                       reminders: any ReservationReminderScheduling = FakeReservationReminderScheduler(),
                       flags: ReservationFlags = .allOn, now: Date = ReservationSeed.now) -> Reservations {
        Reservations(store: store, requests: requests, reminders: reminders, wishes: wishes, flags: flags,
                     me: { viewer }, myName: { ReservationSeed.yourName }, now: { now }, calendar: calendar)
    }

    private func height<V: View>(_ view: V) -> CGFloat {
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: 393, height: 852)).height
    }

    /// What a plan's save was asked to keep.
    private final class Saves {
        var drafts: [PlanDraft] = []
        var planIds: [String?] = []
    }

    private func plans(_ saves: Saves, fails: Bool = false) -> WeekPlans {
        WeekPlans(source: WeekPlansSource(sent: { [] }, joined: { [] }, remove: { _, _ in }, leave: { _ in }, cancel: { _ in },
                                          isLive: { true },
                                          save: { draft, planId in
                                              saves.drafts.append(draft)
                                              saves.planIds.append(planId)
                                              if fails { throw Offline() }
                                              return ReservationPlanShots.invite(planId ?? ReservationSeed.planCarbone)
                                          }))
    }

    /// Waits for something another task does (the store's events reaching a listening model).
    private func wait(for what: String, _ done: () async -> Bool) async {
        for _ in 0..<300 {
            if await done() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("never happened: " + what)
    }

    /// The reservation on a plan as `model`'s person sees it. Fails the test when there is none.
    private func reads(_ model: Reservations, _ planId: String, file: StaticString = #filePath,
                      line: UInt = #line) async throws -> ReservationSight {
        let sight = await model.sight(onPlan: planId)
        return try XCTUnwrap(sight, planId, file: file, line: line)
    }

    private func didChange(_ model: Reservations, _ reservation: Reservation, startsAt: Date?, partySize: Int?,
                         plan: PlanInvite? = nil, plans: WeekPlans? = nil, file: StaticString = #filePath,
                         line: UInt = #line) async throws -> Reservations.ChangeOutcome {
        let outcome = await model.change(reservation, startsAt: startsAt, partySize: partySize, plan: plan, plans: plans)
        return try XCTUnwrap(outcome, file: file, line: line)
    }

    private func didCancel(_ model: Reservations, _ reservation: Reservation, file: StaticString = #filePath,
                           line: UInt = #line) async throws -> Reservation {
        let kept = await model.cancel(reservation)
        return try XCTUnwrap(kept, file: file, line: line)
    }

    // MARK: The flags

    func testReservationsOnPlansAndRemindersAreOffInEveryBuild() {
        XCTAssertFalse(LaunchFlags.reservationOnPlans)
        XCTAssertFalse(LaunchFlags.reservationReminders)
        XCTAssertEqual(ReservationFlags.launch, .allOff)
        // The strip reads its flags from the environment, and what it is given by default is the launch flags.
        XCTAssertEqual(EnvironmentValues().reservationPlanSetting.flags, .launch)
        XCTAssertNil(EnvironmentValues().reservationPlanSetting.model)
    }

    /// With the flags off the strip draws nothing, the model asks its store nothing, and nothing is
    /// ever asked of the phone's notifications.
    func testWithTheFlagsOffNothingIsDrawnReadOrScheduled() async {
        let store = CountedStore(ReservationSeed.store())
        let phone = FakeReservationReminderScheduler()
        let off = model(store, reminders: phone, flags: .allOff)
        let plan = ReservationPlanShots.invite(ReservationSeed.planCarbone)

        // As it is in every build: no setting given, so the launch flags.
        XCTAssertLessThanOrEqual(height(ReservationPlanStrip(plan: plan)), 1)
        let strip = ReservationPlanStrip(plan: plan, now: { ReservationSeed.now }, calendar: calendar)
            .environment(\.reservationPlanSetting,
                         ReservationPlanSetting(flags: .allOff, model: off, plans: plans(Saves()),
                                                known: ReservationPlanShots.sight(ReservationSeed.resy())))
        XCTAssertLessThanOrEqual(height(strip), 1, "even handed a reservation, it draws nothing")

        off.listen()
        let sight = await off.sight(onPlan: ReservationSeed.planCarbone)
        XCTAssertNil(sight)
        await off.markSeen(ReservationSeed.sevenRoomsMoved)
        let changed = await off.change(ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: nil)
        XCTAssertNil(changed)
        let cancelled = await off.cancel(ReservationSeed.resy())
        XCTAssertNil(cancelled)
        let taken = await off.takeOff(ReservationSeed.resy())
        XCTAssertFalse(taken)
        let asked = await off.askToChange(ReservationSeed.lore(), startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertFalse(asked)
        let standing = await off.reminderStanding(for: ReservationSeed.resy())
        XCTAssertNil(standing)
        let set = await off.setReminder(true, for: ReservationSeed.resy())
        XCTAssertNil(set)
        await off.reconcileReminders()
        await off.clear().value

        let calls = await store.calls
        XCTAssertEqual(calls, 0, "the store was never asked anything")
        let phoneCalls = await phone.calls
        XCTAssertEqual(phoneCalls, [], "and neither was the phone")
        XCTAssertEqual(wishes.all, [])
        XCTAssertEqual(off.changes, 0)
    }

    /// Each flag is its own: plans without reminders shows the card and no switch, and reminders
    /// without plans schedules nothing from a plan's page because there is no page.
    func testEachFlagIsItsOwn() async {
        let phone = FakeReservationReminderScheduler()
        let onlyPlans = model(ReservationSeed.store(), reminders: phone,
                              flags: ReservationFlags(importing: false, onPlans: true, reminders: false, requests: false))
        let sight = await onlyPlans.sight(onPlan: ReservationSeed.planCarbone)
        XCTAssertNotNil(sight)
        let standing = await onlyPlans.reminderStanding(for: ReservationSeed.resy())
        XCTAssertNil(standing, "no row for the switch")
        let set = await onlyPlans.setReminder(true, for: ReservationSeed.resy())
        XCTAssertNil(set)
        let moved = await onlyPlans.change(ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: nil)
        XCTAssertEqual(moved?.reservation.startsAt, at(14, 20, 30))
        let asked = await onlyPlans.askToChange(ReservationSeed.lore(), startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertFalse(asked, "requests are their own flag")
        let phoneCalls = await phone.calls
        XCTAssertEqual(phoneCalls, [])
        XCTAssertEqual(wishes.all, [])

        let onlyReminders = model(ReservationSeed.store(), reminders: phone,
                                  flags: ReservationFlags(importing: false, onPlans: false, reminders: true, requests: false))
        let none = await onlyReminders.sight(onPlan: ReservationSeed.planCarbone)
        XCTAssertNil(none)
        let notChanged = await onlyReminders.change(ReservationSeed.resy(), startsAt: at(14, 21), partySize: nil)
        XCTAssertNil(notChanged)
    }

    // MARK: Who sees what

    /// One reservation, one store, three people: its booker, a friend on the plan, and someone who
    /// isn't on it.
    func testTheBookerAFriendOnThePlanAndAStrangerEachSeeWhatTheyMay() async throws {
        let store = ReservationSeed.store()
        let booker = await model(store).sight(onPlan: ReservationSeed.planCarbone)
        let friend = await model(store, as: ReservationSeed.sam).sight(onPlan: ReservationSeed.planCarbone)
        let stranger = await model(store, as: ReservationSeed.leo).sight(onPlan: ReservationSeed.planCarbone)
        let nobody = await model(store, as: nil).sight(onPlan: ReservationSeed.planCarbone)

        let mine = try XCTUnwrap(booker)
        XCTAssertTrue(mine.isBooker)
        XCTAssertEqual(mine.reservation.confirmation.number, "RESY-7H2K9Q")
        XCTAssertNotNil(mine.reservation.confirmation.manageURL)
        XCTAssertEqual(mine.card.title, "Table for 4 at Carbone")
        XCTAssertEqual(mine.card.bookedLine, "You booked it on Resy")
        XCTAssertTrue(mine.card.showsConfirmation)
        XCTAssertTrue(mine.card.canChange)
        XCTAssertNil(mine.card.statusLine)

        let theirs = try XCTUnwrap(friend)
        XCTAssertFalse(theirs.isBooker)
        XCTAssertEqual(theirs.card.title, mine.card.title)
        XCTAssertEqual(theirs.card.when, mine.card.when)
        XCTAssertEqual(theirs.card.bookedLine, "Ben booked it on Resy")
        XCTAssertFalse(theirs.card.showsConfirmation)
        XCTAssertFalse(theirs.card.canChange)
        XCTAssertNil(theirs.reservation.confirmation.number)
        XCTAssertNil(theirs.reservation.confirmation.manageURL)
        XCTAssertNil(theirs.reservation.confirmation.nameOnBooking)
        XCTAssertEqual(theirs.reservation.confirmation.experience, "Dining Room", "what is no secret is still there")

        XCTAssertNil(stranger, "not on the plan: nothing")
        XCTAssertNil(nobody, "signed out: nothing")
        let none = await model(store).sight(onPlan: "a-plan-with-no-table")
        XCTAssertNil(none)
    }

    /// Nobody but the booker ever holds the confirmation number, the manage link or the name on the
    /// booking, on any plan, whoever is looking. So nothing a friend's page draws could show them.
    func testAFriendNeverHoldsTheConfirmationNumberOrTheManageLink() async throws {
        let store = ReservationSeed.store()
        var looked = 0
        for (planId, people) in ReservationSeed.members() {
            for person in people {
                guard let sight = await model(store, as: person).sight(onPlan: planId) else {
                    XCTFail("\(person) is on \(planId) and sees nothing")
                    continue
                }
                guard !sight.isBooker else { continue }
                looked += 1
                XCTAssertFalse(sight.reservation.confirmation.hasPrivateDetails, "\(person) on \(planId)")
                XCTAssertFalse(sight.card.showsConfirmation, "\(person) on \(planId)")
                XCTAssertFalse(sight.card.canChange, "\(person) on \(planId)")
                XCTAssertNil(ReservationRules.manageURL(sight.reservation.confirmation.manageURL, for: sight.reservation.provider))
                let said = [sight.card.title, sight.card.when, sight.card.bookedLine, sight.card.statusLine ?? "", sight.card.spoken,
                            ReservationGroup.shareText(sight.reservation, link: nil, calendar: calendar)].joined(separator: "\n")
                for secret in ["RESY-7H2K9Q", "SR-48213", "TK-318842", "2110045873", "http"] {
                    XCTAssertFalse(said.contains(secret), "\(person) on \(planId): \(said)")
                }
                // And the pages draw for them.
                XCTAssertGreaterThan(height(ReservationDetailSheet(sight: sight, now: ReservationSeed.now, calendar: calendar,
                                                                   act: { _ in })), 100)
            }
        }
        XCTAssertGreaterThanOrEqual(looked, 8, "every friend on every seeded plan was checked")
        // The same on the phone's own store, which keeps the number in the Keychain.
        let seen = ReservationStoreRules.asSeen(ReservationSeed.resy(), by: ReservationSeed.ava)
        let sight = ReservationSight(reservation: seen, seenRevision: 1, viewer: ReservationSeed.ava, now: ReservationSeed.now,
                                     calendar: calendar)
        XCTAssertFalse(sight.card.showsConfirmation)
        XCTAssertFalse(sight.isBooker)
    }

    /// The card never counts people: not who is in, not who has seen it, not the table against either.
    func testTheCardSaysNothingAboutWhoIsInOrWhoHasSeenIt() async throws {
        let store = ReservationSeed.store()
        for planId in ReservationSeed.members().keys {
            let sight = try await reads(model(store), planId)
            let said = [sight.card.title, sight.card.when, sight.card.bookedLine, sight.card.statusLine ?? "", sight.card.spoken]
                .joined(separator: "\n").lowercased()
            XCTAssertNil(said.range(of: #"[0-9]+ (of|in|going|seen|left|more)\b"#, options: .regularExpression), "\(planId): \(said)")
            for word in ["seen", "going", "waiting on", "hasn't", "haven't", "spots", "seats"] {
                XCTAssertFalse(said.contains(word), "\(planId): \"\(word)\" in \(said)")
            }
        }
    }

    // MARK: A change reaches everyone

    func testTheBookersChangeReachesAFriendsPageAndIsSaidOnce() async throws {
        let store = ReservationSeed.store()
        let booker = model(store)
        let friend = model(store, as: ReservationSeed.sam)
        friend.listen()
        friend.listen() // twice is once
        let before = try await reads(friend, ReservationSeed.planCarbone)
        await friend.markSeen(before.reservation)
        XCTAssertEqual(friend.changes, 0)

        let outcome = try await didChange(booker, ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: nil)
        XCTAssertEqual(outcome.reservation.revision, 2)
        XCTAssertEqual(outcome.effects.revision, 2)
        XCTAssertEqual(outcome.effects.lineForOthers, "Moved to 8:30 PM")
        XCTAssertEqual(outcome.effects.reminder, .setAgain)

        // The friend's model hears of it through the store's events, with nobody telling it.
        await wait(for: "the friend's model hearing of the change") { friend.changes > 0 }
        XCTAssertEqual(friend.mine.first { $0.id == "seed-resy" }?.startsAt, at(14, 20, 30))
        let after = try await reads(friend, ReservationSeed.planCarbone)
        XCTAssertEqual(after.card.statusLine, "Moved to 8:30 PM")
        XCTAssertTrue(after.card.isNewToViewer)
        XCTAssertTrue(after.card.when.contains("8:30"), after.card.when)
        XCTAssertNil(after.reservation.confirmation.number, "still none of the booker's details")

        // What the booker did is nothing new to the booker.
        let own = try await reads(booker, ReservationSeed.planCarbone)
        XCTAssertNil(own.card.statusLine)
        XCTAssertFalse(own.card.isNewToViewer)
        XCTAssertTrue(own.card.showsConfirmation)

        // Opening it is seeing it: the line has been said, and the card is just the time again.
        await friend.markSeen(after.reservation)
        let seen = try await reads(friend, ReservationSeed.planCarbone)
        XCTAssertNil(seen.card.statusLine)
        XCTAssertFalse(seen.card.isNewToViewer)
        XCTAssertTrue(seen.card.when.contains("8:30"), seen.card.when)
        // Someone else on the plan still has it to see.
        let other = try await reads(model(store, as: ReservationSeed.ava), ReservationSeed.planCarbone)
        XCTAssertEqual(other.card.statusLine, "Moved to 8:30 PM")

        // A new party size is said the same way.
        _ = try await didChange(booker, outcome.reservation, startsAt: nil, partySize: 5)
        await wait(for: "the friend's model hearing of the party size") { friend.changes > 1 }
        let resized = try await reads(friend, ReservationSeed.planCarbone)
        XCTAssertEqual(resized.card.statusLine, "Now a table for 5")
        XCTAssertEqual(resized.card.title, "Table for 5 at Carbone")
    }

    func testOnlyTheBookerCanChangeOrCancel() async throws {
        let store = ReservationSeed.store()
        let friend = model(store, as: ReservationSeed.sam)
        let theirs = try await reads(friend, ReservationSeed.planCarbone).reservation
        let changed = await friend.change(theirs, startsAt: at(14, 21), partySize: nil)
        XCTAssertNil(changed)
        let cancelled = await friend.cancel(theirs)
        XCTAssertNil(cancelled)
        let taken = await friend.takeOff(theirs)
        XCTAssertFalse(taken)
        // And you can't change Noah's table on his plan.
        let noahs = await model(store).change(ReservationSeed.sevenRooms, startsAt: at(16, 21, 45), partySize: nil)
        XCTAssertNil(noahs)
        let still = try await reads(model(store), ReservationSeed.planCarbone)
        XCTAssertEqual(still.reservation.startsAt, at(14, 20))
        XCTAssertEqual(still.reservation.revision, 1)
        XCTAssertTrue(still.reservation.status.isBooked)
    }

    // MARK: The plan's first stop follows the table

    func testThePlansFirstStopFollowsTheTableWhenThePlanIsYours() async throws {
        let saves = Saves()
        let mine = model(ReservationSeed.store())
        let plan = ReservationPlanShots.invite(ReservationSeed.planCarbone)
        XCTAssertTrue(plan.isMine)

        let outcome = try await didChange(mine, ReservationSeed.resy(), startsAt: at(14, 20, 30), partySize: nil,
                                                      plan: plan, plans: plans(saves))
        XCTAssertEqual(outcome.effects.planStopMovesTo, at(14, 20, 30))
        XCTAssertEqual(saves.planIds, [ReservationSeed.planCarbone], "saved over the plan, not as a new one")
        XCTAssertEqual(saves.drafts.first?.stops.first?.at, at(14, 20, 30))
        XCTAssertEqual(saves.drafts.first?.stops.first?.place.name, "Carbone")
        XCTAssertEqual(saves.drafts.first?.stops.count, 1)
        XCTAssertNotNil(outcome.savedPlan)
        XCTAssertFalse(outcome.planNotMoved)
    }

    func testAPartySizeOrNothingNewLeavesThePlanAlone() async throws {
        let saves = Saves()
        let mine = model(ReservationSeed.store())
        let plan = ReservationPlanShots.invite(ReservationSeed.planCarbone)

        let resized = try await didChange(mine, ReservationSeed.resy(), startsAt: nil, partySize: 6, plan: plan, plans: plans(saves))
        XCTAssertEqual(resized.reservation.partySize, 6)
        XCTAssertNil(resized.effects.planStopMovesTo)
        XCTAssertEqual(resized.effects.lineForOthers, "Now a table for 6")

        let same = try await didChange(mine, resized.reservation, startsAt: at(14, 20), partySize: 6, plan: plan, plans: plans(saves))
        XCTAssertEqual(same.reservation.revision, resized.reservation.revision, "nothing new is no change")
        XCTAssertNil(same.savedPlan)
        XCTAssertFalse(same.planNotMoved)
        XCTAssertEqual(saves.drafts.count, 0, "the plan was never saved")
    }

    /// The table is what matters: it is updated even when the plan can't be saved, and the page is told
    /// so it can say it plainly.
    func testAPlanThatCannotBeSavedLeavesTheTableUpdated() async throws {
        let saves = Saves()
        let store = ReservationSeed.store()
        let mine = model(store)
        let outcome = try await didChange(mine, ReservationSeed.resy(), startsAt: at(14, 21), partySize: nil,
                                                      plan: ReservationPlanShots.invite(ReservationSeed.planCarbone),
                                                      plans: plans(saves, fails: true))
        XCTAssertEqual(saves.drafts.count, 1)
        XCTAssertTrue(outcome.planNotMoved)
        XCTAssertNil(outcome.savedPlan)
        XCTAssertEqual(outcome.reservation.startsAt, at(14, 21))
        let kept = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: you)
        XCTAssertEqual(kept?.startsAt, at(14, 21))
        XCTAssertEqual(ReservationCopy.planNotMoved, "The table is updated. The plan's time couldn't be: change it on the plan.")
    }

    /// Without the plan's page (a change shared later, say) there is no plan to save, and nothing is.
    func testAChangeWithNoPlanInHandSavesNoPlan() async throws {
        let mine = model(ReservationSeed.store())
        let outcome = try await didChange(mine, ReservationSeed.resy(), startsAt: at(14, 21), partySize: nil)
        XCTAssertNil(outcome.effects.planStopMovesTo)
        XCTAssertNil(outcome.savedPlan)
        XCTAssertFalse(outcome.planNotMoved)
    }

    // MARK: Cancel

    func testACancelledTableStaysOnThePlanSaidAsCancelledForEveryone() async throws {
        let store = ReservationSeed.store()
        let booker = model(store)
        let friend = model(store, as: ReservationSeed.ava)
        friend.listen()

        let kept = try await didCancel(booker, ReservationSeed.resy())
        XCTAssertTrue(kept.status.isCancelled)
        XCTAssertFalse(kept.confirmation.hasPrivateDetails, "the number and the manage link go with it")

        let mine = try await reads(booker, ReservationSeed.planCarbone)
        XCTAssertEqual(mine.card.statusLine, "Cancelled")
        XCTAssertFalse(mine.card.showsConfirmation)
        XCTAssertFalse(mine.card.canChange)
        XCTAssertNil(mine.reservation.confirmation.number)

        await wait(for: "the friend's model hearing of the cancellation") { friend.changes > 0 }
        let theirs = try await reads(friend, ReservationSeed.planCarbone)
        XCTAssertEqual(theirs.card.statusLine, "Cancelled")
        await friend.markSeen(theirs.reservation)
        let later = try await reads(friend, ReservationSeed.planCarbone)
        XCTAssertEqual(later.card.statusLine, "Cancelled", "cancelled stays said")

        // It can't be changed or cancelled again.
        let again = await booker.cancel(kept)
        XCTAssertNil(again)
        let moved = await booker.change(kept, startsAt: at(14, 21), partySize: nil)
        XCTAssertNil(moved)

        // Only the booker can take it off the plan. Then the plan has no card.
        let notTheirs = await friend.takeOff(theirs.reservation)
        XCTAssertFalse(notTheirs)
        let taken = await booker.takeOff(kept)
        XCTAssertTrue(taken)
        let gone = await booker.sight(onPlan: ReservationSeed.planCarbone)
        XCTAssertNil(gone)
        let goneForThem = await friend.sight(onPlan: ReservationSeed.planCarbone)
        XCTAssertNil(goneForThem)
    }

    /// The words the cancel question asks with: Lore can't cancel a booking made on a site, and says so.
    func testTheCancelQuestionSaysWhatLoreCanAndCannotDo() {
        XCTAssertEqual(ReservationCopy.cancelMessage(.resy, venue: "Carbone"),
                       "The plan shows it as cancelled for everyone. Cancel it on Resy too, Lore can't.")
        XCTAssertEqual(ReservationCopy.cancelMessage(.lore, venue: "Juniper Room"),
                       "The plan shows it as cancelled for everyone. Juniper Room is told.")
    }

    // MARK: A table asked for through Lore

    func testChangingALoreTableIsANewAskToTheBar() async throws {
        let store = ReservationSeed.store()
        let desk = FakeRequests(ReservationSeed.request(.confirmed))
        let mine = model(store, requests: desk)

        let sight = try await reads(mine, ReservationSeed.planJuniper)
        XCTAssertEqual(sight.request?.id, "seed-request-juniper")
        XCTAssertEqual(sight.card.statusLine, "Confirmed for 10:30 PM")
        XCTAssertEqual(sight.card.bookedLine, "You booked it")

        let asked = await mine.askToChange(sight.reservation, startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertTrue(asked)
        let sent = await desk.sent
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.action, .askToChange(time: at(14, 22, 45), partySize: nil))
        XCTAssertEqual(sent.first?.requestId, "seed-request-juniper")
        XCTAssertEqual(sent.first?.side, .guest)
        XCTAssertEqual(mine.changes, 1, "the page reads it again")
        // The confirmed table stays as it is until the bar answers.
        let kept = try await store.reservation(onPlan: ReservationSeed.planJuniper, viewer: you)
        XCTAssertEqual(kept?.startsAt, at(14, 22, 30))
        XCTAssertEqual(kept?.revision, 1)
    }

    func testAskingToChangeIsAQuietNoWhenThereIsNothingToAskOn() async throws {
        let store = ReservationSeed.store()
        let desk = FakeRequests(ReservationSeed.request(.confirmed))
        // No request store (every build until Part 5).
        let none = await model(store).askToChange(ReservationSeed.lore(), startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertFalse(none)
        // Not a Lore table.
        let site = await model(store, requests: desk).askToChange(ReservationSeed.resy(), startsAt: at(14, 21), partySize: nil)
        XCTAssertFalse(site)
        // Not yours.
        let friend = model(store, as: ReservationSeed.jo, requests: desk)
        let theirs = try await reads(friend, ReservationSeed.planJuniper).reservation
        let notYours = await friend.askToChange(theirs, startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertFalse(notYours)
        // The requests flag off.
        let flagged = model(store, requests: desk, flags: ReservationFlags(importing: true, onPlans: true, reminders: true, requests: false))
        let off = await flagged.askToChange(ReservationSeed.lore(), startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertFalse(off)
        // The bar's side can't be reached.
        let down = FakeRequests(ReservationSeed.request(.confirmed), fails: true)
        let failed = await model(store, requests: down).askToChange(ReservationSeed.lore(), startsAt: at(14, 22, 45), partySize: nil)
        XCTAssertFalse(failed)
        let sent = await desk.sent
        XCTAssertEqual(sent.count, 0)
        XCTAssertEqual(ReservationCopy.askFailed, "Couldn't ask just now. Try again.")
    }

    // MARK: The reminder

    func testTheSwitchSetsOneReminderAndAChangeMovesIt() async throws {
        let store = ReservationSeed.store()
        let phone = FakeReservationReminderScheduler()
        let mine = model(store, reminders: phone)
        let table = ReservationSeed.resy()

        let before = await mine.reminderStanding(for: table)
        XCTAssertEqual(before, .off, "a reminder never comes unasked")
        let none = await phone.calls
        XCTAssertEqual(none, [])

        let on = await mine.setReminder(true, for: table)
        XCTAssertEqual(on, .set(at(14, 18)), "two hours before the 8 PM table")
        XCTAssertEqual(wishes.all, ["seed-resy"])
        var scheduled = await phone.scheduled
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled.first?.id, "lore.reservation.seed-resy")
        XCTAssertEqual(scheduled.first?.title, "Table at 8 PM")
        XCTAssertEqual(scheduled.first?.body, "Carbone, for 4.")
        XCTAssertEqual(scheduled.first?.planId, ReservationSeed.planCarbone)

        // On again, and looked at again: still one, set once.
        _ = await mine.setReminder(true, for: table)
        await mine.reconcileReminders()
        await mine.refresh()
        scheduled = await phone.scheduled
        XCTAssertEqual(scheduled.count, 1)

        // The booker moves the table: the reminder moves with it.
        let moved = try await didChange(mine, table, startsAt: at(14, 20, 30), partySize: nil).reservation
        scheduled = await phone.scheduled
        XCTAssertEqual(scheduled.count, 2)
        XCTAssertEqual(scheduled.last?.fireDate, at(14, 18, 30))
        XCTAssertEqual(scheduled.last?.title, "Table at 8:30 PM")
        XCTAssertEqual(scheduled.last?.revision, 2)
        var pending = await phone.pending()
        XCTAssertEqual(pending.map(\.fireDate), [at(14, 18, 30)], "one reminder, not two")
        let standing = await mine.reminderStanding(for: moved)
        XCTAssertEqual(standing, .set(at(14, 18, 30)))

        // A new party size changes its words.
        let resized = try await didChange(mine, moved, startsAt: nil, partySize: 5).reservation
        pending = await phone.pending()
        XCTAssertEqual(pending.map(\.body), ["Carbone, for 5."])

        // Off: it goes, and so does the wish.
        let off = await mine.setReminder(false, for: resized)
        XCTAssertEqual(off, .off)
        pending = await phone.pending()
        XCTAssertEqual(pending, [])
        XCTAssertEqual(wishes.all, [])
        let cancelled = await phone.cancelled
        XCTAssertEqual(cancelled, ["lore.reservation.seed-resy"])
    }

    /// A friend's reminder is their own, on their own phone, and it follows the booker's change when
    /// their model hears of it.
    func testAFriendsReminderFollowsTheBookersChange() async throws {
        let store = ReservationSeed.store()
        let phone = FakeReservationReminderScheduler()
        let friend = model(store, as: ReservationSeed.sam, reminders: phone)
        friend.listen()
        let theirs = try await reads(friend, ReservationSeed.planCarbone).reservation
        let on = await friend.setReminder(true, for: theirs)
        XCTAssertEqual(on, .set(at(14, 18)))

        // The booker's own model, with its own (untouched) phone.
        let bookersPhone = FakeReservationReminderScheduler()
        let suiteName = suite + "-booker"
        UserDefaults().removePersistentDomain(forName: suiteName)
        defer { UserDefaults().removePersistentDomain(forName: suiteName) }
        let booker = Reservations(store: store, reminders: bookersPhone,
                                  wishes: ReservationReminderWishes(defaults: try XCTUnwrap(UserDefaults(suiteName: suiteName))),
                                  flags: .allOn, me: { ReservationSeed.you }, now: { ReservationSeed.now }, calendar: calendar)
        _ = try await didChange(booker, ReservationSeed.resy(), startsAt: at(14, 21), partySize: nil)
        await wait(for: "the friend's reminder moving") { await phone.pending().map(\.fireDate) == [self.at(14, 19)] }
        let bookers = await bookersPhone.calls
        XCTAssertEqual(bookers, [], "the booker asked for none, and got none")

        // The booker cancels: the friend's reminder goes, and so does their wish.
        _ = try await didCancel(booker, try await reads(booker, ReservationSeed.planCarbone).reservation)
        await wait(for: "the friend's reminder going") { await phone.pending().isEmpty }
        XCTAssertEqual(wishes.all, [])
    }

    func testCancellingAndTakingOffRemoveTheReminder() async throws {
        let store = ReservationSeed.store()
        let phone = FakeReservationReminderScheduler()
        let mine = model(store, reminders: phone)
        _ = await mine.setReminder(true, for: ReservationSeed.resy())
        _ = await mine.setReminder(true, for: ReservationSeed.tock())
        var pending = await phone.pending()
        XCTAssertEqual(pending.map(\.reservationId), ["seed-resy", "seed-tock"])

        let kept = try await didCancel(mine, ReservationSeed.resy())
        pending = await phone.pending()
        XCTAssertEqual(pending.map(\.reservationId), ["seed-tock"], "the cancelled table's reminder is gone, the other stays")
        XCTAssertEqual(wishes.all, ["seed-tock"])
        let standing = await mine.reminderStanding(for: kept)
        XCTAssertNil(standing, "a cancelled table has no switch")
        let again = await mine.setReminder(true, for: kept)
        XCTAssertNil(again)

        // A reservation taken off the phone takes its reminder with it (Part 3's remove).
        let removed = await mine.remove(ReservationSeed.tock())
        XCTAssertTrue(removed)
        pending = await phone.pending()
        XCTAssertEqual(pending, [])
        XCTAssertEqual(wishes.all, [])
    }

    func testLoggingOutRemovesEveryReminderAndEveryWish() async {
        let phone = FakeReservationReminderScheduler()
        let mine = model(ReservationSeed.store(), reminders: phone)
        await mine.refresh()
        _ = await mine.setReminder(true, for: ReservationSeed.resy())
        _ = await mine.setReminder(true, for: ReservationSeed.tock())
        var pending = await phone.pending()
        XCTAssertEqual(pending.count, 2)

        await mine.clear().value
        pending = await phone.pending()
        XCTAssertEqual(pending, [], "nothing of the last account's is left set")
        XCTAssertEqual(wishes.all, [])
        XCTAssertEqual(mine.mine, [])
        let cancelled = await phone.cancelled
        XCTAssertEqual(Set(cancelled), ["lore.reservation.seed-resy", "lore.reservation.seed-tock"])

        // With nothing ever asked for, logging out asks the phone nothing.
        let quiet = FakeReservationReminderScheduler()
        await model(ReservationSeed.store(), reminders: quiet).clear().value
        let calls = await quiet.calls
        XCTAssertEqual(calls, [])
    }

    func testWithNotificationsOffTheSwitchSaysSoAndSetsNothing() async {
        let phone = FakeReservationReminderScheduler(authorization: .denied)
        let mine = model(ReservationSeed.store(), reminders: phone)
        let on = await mine.setReminder(true, for: ReservationSeed.resy())
        XCTAssertEqual(on, .notAllowed)
        XCTAssertEqual(ReservationReminderRules.line(for: .notAllowed, now: ReservationSeed.now, calendar: calendar),
                       ReservationCopy.reminderNotAllowed)
        XCTAssertEqual(wishes.all, [], "nothing is kept as asked for")
        let calls = await phone.calls
        XCTAssertEqual(calls, [], "iOS isn't asked again, and nothing is scheduled")
        let standing = await mine.reminderStanding(for: ReservationSeed.resy())
        XCTAssertEqual(standing, .off)
    }

    func testTurningItOnBringsIOSsOwnPromptOnlyThen() async {
        // Allowed at the prompt: asked once, then set.
        let yes = FakeReservationReminderScheduler(authorization: .notAsked, askAnswer: .allowed)
        let mine = model(ReservationSeed.store(), reminders: yes)
        let looked = await mine.reminderStanding(for: ReservationSeed.resy())
        XCTAssertEqual(looked, .off)
        var calls = await yes.calls
        XCTAssertEqual(calls, [], "looking at the page asks nothing")
        let on = await mine.setReminder(true, for: ReservationSeed.resy())
        XCTAssertEqual(on, .set(at(14, 18)))
        calls = await yes.calls
        XCTAssertEqual(calls.first, .ask)
        XCTAssertEqual(calls.count, 2)
        _ = await mine.setReminder(false, for: ReservationSeed.resy())

        // Not allowed at the prompt: nothing is set, and the wish isn't kept.
        let no = FakeReservationReminderScheduler(authorization: .notAsked, askAnswer: .denied)
        let other = model(ReservationSeed.store(), reminders: no)
        let refused = await other.setReminder(true, for: ReservationSeed.resy())
        XCTAssertEqual(refused, .notAllowed)
        calls = await no.calls
        XCTAssertEqual(calls, [.ask])
        XCTAssertEqual(wishes.all, [])
    }

    /// Decision D1's default: a day that already has a Lore notification gets no reminder. The ask
    /// stands, the row says plainly that nothing is set, and it is set once the day is free.
    func testOnADayWithAnotherLoreNotificationTheReminderIsNotSet() async {
        XCTAssertEqual(ReservationReminderRules.policy, .onePushADay)
        let nudge = LorePush(kind: .eveningNudge, fireDate: at(14, 21), nightDate: "2027-01-14")
        let phone = FakeReservationReminderScheduler(others: [nudge])
        let mine = model(ReservationSeed.store(), reminders: phone)
        let on = await mine.setReminder(true, for: ReservationSeed.resy())
        XCTAssertEqual(on, .notThatDay)
        XCTAssertEqual(ReservationReminderRules.line(for: .notThatDay, now: ReservationSeed.now, calendar: calendar),
                       "Lore sends one notification a day, and that day has one already. This reminder isn't set.")
        var scheduled = await phone.scheduled
        XCTAssertEqual(scheduled, [])
        XCTAssertEqual(wishes.all, ["seed-resy"], "the ask stands")

        // Another day's table is untouched by it.
        let tock = await mine.setReminder(true, for: ReservationSeed.tock())
        XCTAssertEqual(tock, .set(at(23, 16)))

        // The day frees up: the reminder is set.
        await phone.setOthers([])
        await mine.reconcileReminders()
        scheduled = await phone.scheduled
        XCTAssertEqual(scheduled.map(\.reservationId), ["seed-tock", "seed-resy"])
        let standing = await mine.reminderStanding(for: ReservationSeed.resy())
        XCTAssertEqual(standing, .set(at(14, 18)))

        // And a notification that lands on the day takes the reminder away again.
        await phone.setOthers([LorePush(kind: .server, fireDate: at(14, 9))])
        await mine.reconcileReminders()
        let pending = await phone.pending()
        XCTAssertEqual(pending.map(\.reservationId), ["seed-tock"])
        let after = await mine.reminderStanding(for: ReservationSeed.resy())
        XCTAssertEqual(after, .notThatDay)
    }

    func testInsideTwoHoursThereIsNothingToSet() async {
        let phone = FakeReservationReminderScheduler()
        let late = model(ReservationSeed.store(), reminders: phone, now: at(14, 18, 30))
        let standing = await late.reminderStanding(for: ReservationSeed.resy())
        XCTAssertEqual(standing, .tooClose)
        let on = await late.setReminder(true, for: ReservationSeed.resy())
        XCTAssertEqual(on, .tooClose)
        XCTAssertEqual(wishes.all, [])
        let calls = await phone.calls
        XCTAssertEqual(calls, [])
        XCTAssertEqual(ReservationReminderRules.line(for: .tooClose, now: at(14, 18, 30), calendar: calendar),
                       ReservationCopy.reminderTooClose)
        // Once the table has been, there is no switch at all.
        let over = model(ReservationSeed.store(), reminders: phone, now: at(15, 12))
        let none = await over.reminderStanding(for: ReservationSeed.resy())
        XCTAssertNil(none)
    }

    // MARK: Links

    func testWhereTheDetailPagesLinksGo() throws {
        let resy = ReservationSeed.resy()
        XCTAssertEqual(ReservationPlanLinks.siteURL(for: resy), resy.confirmation.manageURL)
        XCTAssertEqual(ReservationPlanLinks.siteURL(for: resy)?.host, "resy.com")
        // Without a manage link, or with one that isn't the site's own: the site's front page.
        var bare = resy
        bare.confirmation.manageURL = nil
        XCTAssertEqual(ReservationPlanLinks.siteURL(for: bare)?.absoluteString, "https://resy.com")
        var odd = resy
        odd.confirmation.manageURL = URL(string: "https://resy.com.example.net/account")
        XCTAssertEqual(ReservationPlanLinks.siteURL(for: odd)?.absoluteString, "https://resy.com")
        odd.confirmation.manageURL = URL(string: "http://resy.com/account")
        XCTAssertEqual(ReservationPlanLinks.siteURL(for: odd)?.absoluteString, "https://resy.com")
        XCTAssertNil(ReservationPlanLinks.siteURL(for: ReservationSeed.lore()), "a Lore table has no site to open")
        for provider in ReservationProvider.allCases where provider != .lore {
            var table = bare
            table.provider = provider
            let url = try XCTUnwrap(ReservationPlanLinks.siteURL(for: table), provider.rawValue)
            XCTAssertEqual(url.scheme, "https")
            XCTAssertTrue(provider.owns(host: url.host), provider.rawValue)
        }

        let maps = try XCTUnwrap(ReservationPlanLinks.mapsURL(for: ReservationSeed.carbone))
        XCTAssertEqual(maps.host, "maps.apple.com")
        XCTAssertTrue(maps.absoluteString.contains("Carbone"))
        XCTAssertNotNil(ReservationPlanLinks.mapsURL(for: ReservationSeed.juniperRoomVenue), "an area is enough to search with")
    }

    // MARK: The change page's arithmetic

    func testMovingADayKeepsTheTimeAndMovingATimeKeepsTheDay() {
        let table = at(14, 20)
        XCTAssertEqual(ReservationChangeSheet.moving(table, toDayOf: at(16, 9, 12), calendar: calendar), at(16, 20))
        XCTAssertEqual(ReservationChangeSheet.moving(table, toDayOf: at(14, 23, 59), calendar: calendar), table)
        XCTAssertEqual(ReservationChangeSheet.moving(table, toTimeOf: at(2, 21, 45), calendar: calendar), at(14, 21, 45))
        XCTAssertEqual(ReservationChangeSheet.moving(table, toTimeOf: at(20, 20), calendar: calendar), table)
        XCTAssertEqual(ReservationChangeSheet.moving(at(16, 21, 15), toDayOf: at(17, 0), calendar: calendar), at(17, 21, 15))
    }

    // MARK: Screens

    func testEveryPartFourScreenIsListedAndDraws() {
        XCTAssertEqual(ReservationPlanShots.names.count, 22)
        XCTAssertEqual(ReservationShotNames.problems(in: ReservationPlanShots.names), [])
        XCTAssertTrue(ReservationPlanShots.names.allSatisfy(ReservationShot.screens.contains))
        XCTAssertEqual(Set(ReservationShot.screens).count, ReservationShot.screens.count, "no name twice")
        for name in ["reservation-plan-booker", "reservation-plan-member", "reservation-plan-moved", "reservation-plan-cancelled",
                     "reservation-detail-booker", "reservation-detail-member", "reservation-change", "reservation-change-lore",
                     "reservation-cancel-ask", "reservation-reminder-on", "reservation-reminder-off-today"] {
            XCTAssertTrue(ReservationPlanShots.names.contains(name), name)
            XCTAssertTrue(ReservationPlanShots.names.contains(name + "-dark"), name)
        }
        for name in ReservationPlanShots.names {
            XCTAssertGreaterThan(height(ReservationShot(name: name)), 100, name)
        }
    }

    /// What the screenshots stand on is what the store and the rules really say.
    func testTheScreenshotDataIsWhatThePagesWouldRead() async throws {
        let model = ReservationPlanShots.model()
        for (planId, reservation) in [(ReservationSeed.planCarbone, ReservationSeed.resy()),
                                      (ReservationSeed.planDante, ReservationSeed.sevenRooms),
                                      (ReservationSeed.planDanteMoved, ReservationSeed.sevenRoomsMoved),
                                      (ReservationSeed.planPisellino, ReservationSeed.cancelled)] {
            let read = await model.sight(onPlan: planId, calendar: calendar)
            XCTAssertEqual(read, ReservationPlanShots.sight(reservation), planId)
            let invite = ReservationPlanShots.invite(planId)
            XCTAssertEqual(invite.id, planId)
            XCTAssertEqual(invite.stops.first?.name, reservation.venue.name)
        }
        XCTAssertTrue(ReservationPlanShots.sight(ReservationSeed.resy()).card.showsConfirmation)
        XCTAssertFalse(ReservationPlanShots.sight(ReservationSeed.sevenRooms).card.showsConfirmation)
        XCTAssertNil(ReservationPlanShots.sight(ReservationSeed.sevenRooms).reservation.confirmation.number)
        XCTAssertEqual(ReservationPlanShots.sight(ReservationSeed.sevenRoomsMoved).card.statusLine, "Moved to 9:45 PM")
        XCTAssertEqual(ReservationPlanShots.sight(ReservationSeed.cancelled).card.statusLine, "Cancelled")
        // The reminder rows say what the rules would.
        XCTAssertEqual(ReservationReminderRules.fireDate(for: ReservationSeed.sevenRooms, now: ReservationSeed.now), at(16, 19, 15))
        XCTAssertEqual(ReservationReminderRules.line(for: .set(at(16, 19, 15)), now: ReservationSeed.now, calendar: calendar),
                       "Set for Sat, Jan 16 \u{00B7} 7:15 PM")
        // The seed's own plan page is yours to change, and Noah's isn't.
        XCTAssertTrue(ReservationPlanShots.invite(ReservationSeed.planCarbone).isMine)
        XCTAssertFalse(ReservationPlanShots.invite(ReservationSeed.planDante).isMine)
        // Nothing the screens draw touched the test's own wishes.
        XCTAssertEqual(wishes.all, [])
    }
}

/// A store that counts every call it gets, to show that nothing asks it anything with the flags off.
private actor CountedStore: ReservationStore {
    private let inner: InMemoryReservationStore
    private(set) var calls = 0

    init(_ inner: InMemoryReservationStore) { self.inner = inner }

    func reservations(for userId: String) async throws -> [Reservation] {
        calls += 1
        return try await inner.reservations(for: userId)
    }

    func reservation(onPlan planId: String, viewer: String) async throws -> Reservation? {
        calls += 1
        return try await inner.reservation(onPlan: planId, viewer: viewer)
    }

    func save(_ reservation: Reservation) async throws -> Reservation {
        calls += 1
        return try await inner.save(reservation)
    }

    func attach(_ id: String, toPlan planId: String, by userId: String) async throws -> Reservation {
        calls += 1
        return try await inner.attach(id, toPlan: planId, by: userId)
    }

    func change(_ id: String, startsAt: Date?, partySize: Int?, by userId: String, at: Date) async throws -> Reservation {
        calls += 1
        return try await inner.change(id, startsAt: startsAt, partySize: partySize, by: userId, at: at)
    }

    func cancel(_ id: String, by userId: String, at: Date) async throws -> Reservation {
        calls += 1
        return try await inner.cancel(id, by: userId, at: at)
    }

    func markLogged(_ id: String, nightId: String) async throws {
        calls += 1
        try await inner.markLogged(id, nightId: nightId)
    }

    func remove(_ id: String, by userId: String) async throws {
        calls += 1
        try await inner.remove(id, by: userId)
    }

    func seenRevision(_ id: String, userId: String) async -> Int {
        calls += 1
        return await inner.seenRevision(id, userId: userId)
    }

    func markSeen(_ id: String, revision: Int, userId: String) async {
        calls += 1
        await inner.markSeen(id, revision: revision, userId: userId)
    }

    nonisolated func events() -> AsyncStream<ReservationEvent> {
        AsyncStream { $0.finish() }
    }
}

/// A made-up request store, holding the one request a Lore table came from and recording what it is
/// sent. Part 5 builds the real rules: here only what the plan's page hands over is checked.
private actor FakeRequests: ReservationRequestStore {
    struct Sent: Equatable {
        var action: ReservationRequestAction
        var requestId: String?
        var side: ReservationRequestRules.Side
    }

    private let held: ReservationRequest
    private let fails: Bool
    private(set) var sent: [Sent] = []
    private struct Down: Error {}

    init(_ held: ReservationRequest, fails: Bool = false) {
        self.held = held
        self.fails = fails
    }

    func partners() async -> [ReservablePartner] { ReservationSeed.partners }

    func requests(for userId: String) async throws -> [ReservationRequest] { held.requestedBy == userId ? [held] : [] }

    func request(onPlan planId: String) async throws -> ReservationRequest? { held.planId == planId ? held : nil }

    func send(_ action: ReservationRequestAction, on requestId: String?, draft: ReservationRequest?,
              by side: ReservationRequestRules.Side, at now: Date) async throws -> ReservationRequest {
        if fails { throw Down() }
        sent.append(Sent(action: action, requestId: requestId, side: side))
        return held
    }

    func desk(partnerId: String) async -> [PartnerDeskRow] { [] }

    nonisolated func changes() -> AsyncStream<ReservationRequest> { AsyncStream { $0.finish() } }
}
