import Foundation
import XCTest
@testable import LoreCore

/// Reservations, Part 6 (docs/universe/reservations.md, section 19): whole journeys in pure logic, with
/// every part's own piece in the order a person would meet them. Part 2's real parsers read the
/// synthetic mails, Part 3's link carries what they read and its plan mapping makes the night, Part 4's
/// group rules say who sees what and what a change sets off, and Part 5's request rules run the bar's
/// side. Offline: fixtures on disk, in-memory stores, and a scheduler that only records.
final class ReservationJourneyTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let you = ReservationSeed.you
    private let friend = ReservationSeed.sam
    private let juniper = ReservationSeed.juniperRoom

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    // MARK: Helpers

    /// A clock a journey moves forward as it goes.
    private final class Clock: @unchecked Sendable {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private func fixture(_ site: String, _ number: String, file: StaticString = #filePath,
                         line: UInt = #line) throws -> ReservationFixture {
        try XCTUnwrap(ReservationFixture.load(site).first { $0.number == number }, "\(site)/\(number)", file: file, line: line)
    }

    /// A mail shared to Lore from the share sheet on the day it arrived, with the flag on: the link the
    /// extension opens the app with, and what the app reads back out of that link.
    private func shared(_ mail: ReservationFixture, file: StaticString = #filePath,
                        line: UInt = #line) throws -> ParsedReservation {
        let link = try XCTUnwrap(ReservationShareLink.handOff(sharedURLs: [], texts: [mail.text], flag: true,
                                                              now: mail.received, calendar: calendar),
                                 "\(mail.path): nothing to open", file: file, line: line)
        XCTAssertEqual(link.scheme, "lore", mail.path, file: file, line: line)
        XCTAssertEqual(link.host, ReservationShareLink.host, mail.path, file: file, line: line)
        guard case .parsed(let parsed)? = ReservationShareLink.parse(link) else {
            XCTFail("\(mail.path): the link wasn't read as a reservation", file: file, line: line)
            throw ReservationStoreError.notFound
        }
        return parsed
    }

    private func day(_ text: String?, _ time: String?, file: StaticString = #filePath, line: UInt = #line) throws -> Date {
        let date = try XCTUnwrap(text, file: file, line: line)
        let clock = try XCTUnwrap(time, file: file, line: line)
        let stamp = date + "T" + clock
        let parts = stamp.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        XCTAssertEqual(parts.count, 5, stamp, file: file, line: line)
        return try XCTUnwrap(calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3],
                                                                minute: parts[4])), file: file, line: line)
    }

    /// The plan the plan maker would have saved from `draft`, as the list of plans you sent has it.
    private func sent(_ draft: PlanDraft, id: String, owner: String) -> SentPlan {
        SentPlan(id: id, ownerId: owner, title: draft.title(calendar: calendar), startsAt: draft.startsAt,
                 expiresAt: draft.startsAt.addingTimeInterval(3 * 86_400), stops: draft.stops.map(\.place.name), joiners: [],
                 shareToken: String(repeating: "0a", count: 16), places: draft.stops.map(\.place))
    }

    /// That plan as its own page has it, for its owner.
    private func invite(_ plan: SentPlan) -> PlanInvite {
        PlanInvite(id: plan.id, token: plan.shareToken, title: plan.title, startsAt: plan.startsAt, expiresAt: plan.expiresAt,
                   stops: plan.places, isMine: true)
    }

    /// What `ReservationReminderRules.reconcile` says, done on the phone: the app's model does the same.
    private func reconcile(_ reservations: [Reservation], wanted: Set<String>, on phone: FakeReservationReminderScheduler,
                           now: Date) async throws {
        let plan = ReservationReminderRules.reconcile(reservations: reservations, wanted: wanted, pending: await phone.pending(),
                                                      others: await phone.otherLorePushes(), now: now, calendar: calendar)
        if !plan.cancel.isEmpty { await phone.cancel(ids: plan.cancel) }
        for reminder in plan.schedule { try await phone.schedule(reminder) }
    }

    private func next(_ count: Int, of stream: AsyncStream<ReservationRequest>) async -> [ReservationRequest] {
        var out: [ReservationRequest] = []
        for await request in stream {
            out.append(request)
            if out.count == count { break }
        }
        return out
    }

    private func problem(_ work: () async throws -> ReservationRequest) async -> ReservationRequestProblem? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? ReservationRequestProblem
        }
    }

    // MARK: 1 and 2. A confirmation, shared, becomes a planned night

    /// What one site's journey came to, for the test that ran it to look at more closely.
    private struct Imported {
        var planName: String
        var first: Reservation
        var moved: Reservation
        var friendsCardAfterTheMove: ReservationCard
        var reminders: [ReservationReminder]
        var logged: Reservation
    }

    /// One site, start to finish: its confirmation is shared, read, kept, planned and tied to its plan;
    /// a friend on the plan sees the table and never what only the booker may have; the site's
    /// "updated" mail, shared later, moves the table, the plan's stop and the reminder; and the morning
    /// after it is what the log opens on, until the night is saved.
    private func importJourney(_ site: String, file: StaticString = #filePath, line: UInt = #line) async throws -> Imported {
        let confirmed = try fixture(site, "01", file: file, line: line)
        let updated = try fixture(site, "08", file: file, line: line)
        let provider = try XCTUnwrap(confirmed.provider, file: file, line: line)
        let clock = Clock(confirmed.received)
        let store = InMemoryReservationStore(now: { clock.now })
        let phone = FakeReservationReminderScheduler()

        // With the flag off the share sheet does for it what 1.1 does: a Maps link in the mail is a place
        // to save, and otherwise nothing is opened. It is never a reservation.
        let asShipped = ReservationShareLink.handOff(sharedURLs: [], texts: [confirmed.text], flag: false,
                                                     now: confirmed.received, calendar: calendar)
        XCTAssertEqual(asShipped, MapsLink.saveLink(sharedURLs: [], texts: [confirmed.text]), confirmed.path, file: file, line: line)
        XCTAssertNotEqual(asShipped?.host, ReservationShareLink.host, confirmed.path, file: file, line: line)

        // Shared: read in the extension, carried by the link, read again in the app.
        let read = try shared(confirmed, file: file, line: line)
        XCTAssertEqual(read.provider, provider, file: file, line: line)
        XCTAssertEqual(read.kind, .confirmed, file: file, line: line)
        XCTAssertEqual(read.venue?.name, confirmed.venue, file: file, line: line)
        XCTAssertEqual(read.partySize, confirmed.partySize, file: file, line: line)
        XCTAssertEqual(read.confirmation.number, confirmed.confirmation, file: file, line: line)
        XCTAssertEqual(read.confirmation.manageURL?.absoluteString, confirmed.manage, file: file, line: line)
        XCTAssertEqual(read.missing, [], "the review page has nothing to ask", file: file, line: line)
        let start = try day(confirmed.day, confirmed.time, file: file, line: line)

        // The review page keeps it as it was read.
        let edits = ReservationEdits(read)
        XCTAssertNil(edits.problem(now: clock.now, calendar: calendar), file: file, line: line)
        let new = try XCTUnwrap(edits.reservation(from: read, id: "journey-\(site)", bookedBy: you,
                                                  bookedByName: ReservationSeed.yourName, now: clock.now, calendar: calendar),
                                file: file, line: line)
        var kept = try await store.save(new)
        XCTAssertEqual(kept.startsAt, start, file: file, line: line)
        XCTAssertEqual(kept.revision, 1, file: file, line: line)

        // "Plan this night": the plan maker opens on one stop, the venue, at the table's time.
        XCTAssertEqual(ReservationPlan.offer(venue: kept.venue.name, startsAt: kept.startsAt, ownerId: you, plans: [], canMake: true,
                                             now: clock.now, calendar: calendar), .plan, file: file, line: line)
        let draft = ReservationPlan.draft(for: kept)
        XCTAssertEqual(draft.stops.map(\.place.name), [kept.venue.name], file: file, line: line)
        XCTAssertEqual(draft.stops.first?.at, start, file: file, line: line)
        XCTAssertEqual(draft.startsAt, start, file: file, line: line)
        let planName = draft.usualName(calendar: calendar)

        // Sent. The plan maker reports nothing, so the plan is recognised and the two are tied.
        var plan = sent(draft, id: "journey-plan-\(site)", owner: you)
        XCTAssertEqual(ReservationPlan.planId(for: kept, in: [plan]), plan.id, file: file, line: line)
        kept = try await store.attach(kept.id, toPlan: plan.id, by: you)
        XCTAssertEqual(kept.revision, 1, "going on a plan is not a change to tell anyone about", file: file, line: line)
        await store.setMembers([you, friend], onPlan: plan.id)

        // A friend on the plan sees the table. Never the number, the manage link or the name on the booking.
        let friends = try await store.reservation(onPlan: plan.id, viewer: friend)
        let theirs = try XCTUnwrap(friends, file: file, line: line)
        XCTAssertEqual(theirs.venue.name, kept.venue.name, file: file, line: line)
        XCTAssertEqual(theirs.startsAt, start, file: file, line: line)
        XCTAssertNil(theirs.confirmation.number, file: file, line: line)
        XCTAssertNil(theirs.confirmation.manageURL, file: file, line: line)
        XCTAssertNil(theirs.confirmation.nameOnBooking, file: file, line: line)
        XCTAssertFalse(theirs.confirmation.hasPrivateDetails, file: file, line: line)
        let mine = try await store.reservation(onPlan: plan.id, viewer: you)
        XCTAssertEqual(mine?.confirmation.number, confirmed.confirmation, "the booker keeps it", file: file, line: line)
        let strangers = try await store.reservation(onPlan: plan.id, viewer: "nobody")
        XCTAssertNil(strangers, "someone who isn't on the plan is handed nothing", file: file, line: line)
        let sentOut = ReservationGroup.shareText(kept, link: PlanLink(token: plan.shareToken ?? ""), calendar: calendar)
        for secret in [confirmed.confirmation, confirmed.manage, confirmed.nameOnBooking].compactMap({ $0 }) {
            XCTAssertFalse(sentOut.contains(secret), "\"Send the details\" says \(secret)", file: file, line: line)
        }
        XCTAssertTrue(sentOut.contains(ReservationCopy.table(for: kept.partySize, at: kept.venue.name)), file: file, line: line)

        // The booker asks for the one reminder: two hours before.
        try await reconcile([kept], wanted: [kept.id], on: phone, now: clock.now)

        // Later the site's "updated" mail is shared. It finds the table it is about and moves it.
        clock.now = updated.received
        let change = try shared(updated, file: file, line: line)
        XCTAssertEqual(change.kind, .changed, file: file, line: line)
        let movedTo = try day(updated.day, updated.time, file: file, line: line)
        let newParty = updated.partySize == confirmed.partySize ? nil : updated.partySize
        let keptNow = try await store.reservations(for: you)
        let step = ReservationMerge.step(for: change, in: keptNow, bookedBy: you, now: clock.now, calendar: calendar)
        XCTAssertEqual(step, .change(kept, startsAt: movedTo, partySize: newParty), file: file, line: line)
        let moved = try await store.change(kept.id, startsAt: movedTo, partySize: newParty, by: you, at: clock.now)
        XCTAssertEqual(moved.startsAt, movedTo, file: file, line: line)
        XCTAssertEqual(moved.partySize, updated.partySize, file: file, line: line)
        XCTAssertEqual(moved.revision, 2, file: file, line: line)
        XCTAssertEqual(moved.lastChange?.kind, .time, file: file, line: line)
        XCTAssertEqual(moved.confirmation.number, confirmed.confirmation, "a change keeps the booker's number", file: file, line: line)
        // Shared twice, the second time is nothing new.
        let again = try await store.reservations(for: you)
        XCTAssertEqual(ReservationMerge.step(for: change, in: again, bookedBy: you, now: clock.now, calendar: calendar),
                       .already(moved), file: file, line: line)

        // What follows, in one place: the plan's stop moves with the table, and the reminder is set again.
        let effects = ReservationGroup.effects(of: moved, plan: invite(plan), viewer: you, calendar: calendar)
        XCTAssertEqual(effects.revision, 2, file: file, line: line)
        XCTAssertEqual(effects.planStopMovesTo, movedTo, file: file, line: line)
        XCTAssertEqual(effects.reminder, .setAgain, file: file, line: line)
        XCTAssertEqual(effects.lineForOthers, ReservationCopy.moved(to: movedTo, calendar: calendar), file: file, line: line)
        let following = try XCTUnwrap(ReservationGroup.planDraft(following: moved, plan: invite(plan), now: clock.now,
                                                                 calendar: calendar), file: file, line: line)
        XCTAssertEqual(following.stops.first?.at, movedTo, file: file, line: line)
        XCTAssertEqual(following.startsAt, movedTo, file: file, line: line)
        // A friend can't move the plan, whatever their phone is handed: the line is theirs, the move is not.
        let friendsEffects = ReservationGroup.effects(of: moved, plan: invite(plan), viewer: friend, calendar: calendar)
        XCTAssertNil(friendsEffects.planStopMovesTo, file: file, line: line)
        XCTAssertEqual(friendsEffects.lineForOthers, effects.lineForOthers, file: file, line: line)
        plan = sent(following, id: plan.id, owner: you)
        XCTAssertEqual(ReservationPlan.planId(for: moved, in: [plan]), plan.id, "still its plan", file: file, line: line)
        XCTAssertNil(ReservationGroup.effects(of: moved, plan: invite(plan), viewer: you, calendar: calendar).planStopMovesTo,
                     "the plan is where the table is: nothing more to move", file: file, line: line)
        try await reconcile([moved], wanted: [moved.id], on: phone, now: clock.now)

        // The friend's page says it once, and then it is just the time. The booker's own never says it.
        let unseen = await store.seenRevision(moved.id, userId: friend)
        let movedForFriend = try await store.reservation(onPlan: plan.id, viewer: friend)
        let friendsMoved = try XCTUnwrap(movedForFriend, file: file, line: line)
        let told = ReservationGroup.card(friendsMoved, viewer: friend, seenRevision: unseen, now: clock.now, calendar: calendar)
        await store.markSeen(moved.id, revision: moved.revision, userId: friend)
        let seen = await store.seenRevision(moved.id, userId: friend)
        let after = ReservationGroup.card(friendsMoved, viewer: friend, seenRevision: seen, now: clock.now, calendar: calendar)
        XCTAssertNil(after.statusLine, "said once", file: file, line: line)
        XCTAssertFalse(after.isNewToViewer, file: file, line: line)
        let bookers = await store.seenRevision(moved.id, userId: you)
        XCTAssertNil(ReservationGroup.card(moved, viewer: you, seenRevision: bookers, now: clock.now, calendar: calendar).statusLine,
                     "what the booker did is nothing new to the booker", file: file, line: line)

        // That evening, nothing yet. The morning after, the plan and the table are what the log opens on.
        let night = WeekRhythm.dayString(movedTo, calendar: calendar)
        XCTAssertEqual(night, updated.day, file: file, line: line)
        clock.now = movedTo.addingTimeInterval(2 * 3600)
        let booked = try await store.reservations(for: you)
        XCTAssertNil(ReservationMorning.reservation(for: night, in: booked, ownerId: you, now: clock.now, calendar: calendar),
                     "the evening is still on", file: file, line: line)
        XCTAssertNil(PlanMorning.plan(for: night, in: [plan], ownerId: you, now: clock.now, calendar: calendar), file: file, line: line)
        clock.now = movedTo.addingTimeInterval(14 * 3600)
        XCTAssertTrue(moved.isOver(now: clock.now), file: file, line: line)
        let morningPlan = PlanMorning.plan(for: night, in: [plan], ownerId: you, now: clock.now, calendar: calendar)
        XCTAssertEqual(morningPlan?.id, plan.id, "on a plan, the plan fills the log", file: file, line: line)
        XCTAssertEqual(morningPlan?.places.first?.name, moved.venue.name, file: file, line: line)
        XCTAssertEqual(morningPlan?.places.first?.at, movedTo, file: file, line: line)
        XCTAssertEqual(ReservationMorning.reservation(for: night, in: booked, ownerId: you, now: clock.now, calendar: calendar)?.id,
                       moved.id, "and with no plan, the table would", file: file, line: line)
        XCTAssertNil(ReservationMorning.reservation(for: night, in: booked, ownerId: friend, now: clock.now, calendar: calendar),
                     "never someone else's log", file: file, line: line)

        // The night is saved: the table is a night now, and what only the booker had is gone.
        let saved = ReservationMorning.Night(id: "night-\(site)", date: night, stopNames: [moved.venue.name, "Somewhere after"])
        let nightId = try XCTUnwrap(ReservationMorning.loggedNight(for: moved, in: [saved], calendar: calendar), file: file, line: line)
        try await store.markLogged(moved.id, nightId: nightId)
        let everything = await store.everything()
        let logged = try XCTUnwrap(everything.first, file: file, line: line)
        XCTAssertEqual(logged.status, .logged(nightId: "night-\(site)"), file: file, line: line)
        XCTAssertFalse(logged.confirmation.hasPrivateDetails, file: file, line: line)
        XCTAssertNil(ReservationMorning.reservation(for: night, in: everything, ownerId: you, now: clock.now, calendar: calendar),
                     "a table that is a night already doesn't fill the log again", file: file, line: line)
        try await reconcile(everything, wanted: [logged.id], on: phone, now: clock.now)
        let pending = await phone.pending()
        XCTAssertEqual(pending, [], "nothing is left set once the night has been", file: file, line: line)

        let scheduled = await phone.scheduled
        return Imported(planName: planName, first: kept, moved: moved, friendsCardAfterTheMove: told, reminders: scheduled,
                        logged: logged)
    }

    /// Journey 1: a Resy confirmation for Carbone, Thursday at 8, for 4, moved to 8:30 for 6.
    func testAResyConfirmationBecomesAPlannedNightMovesAndIsLogged() async throws {
        let journey = try await importJourney("resy")
        XCTAssertEqual(journey.planName, "Thursday at Carbone")
        XCTAssertEqual(journey.first.provider, .resy)
        XCTAssertEqual(journey.first.venue.name, "Carbone")
        XCTAssertEqual(journey.first.venue.address, "181 Thompson St, New York, NY 10012")
        XCTAssertEqual(journey.first.startsAt, at(14, 20))
        XCTAssertEqual(journey.first.partySize, 4)
        XCTAssertEqual(journey.first.confirmation.number, "RESY-7H2K9Q")
        XCTAssertEqual(journey.first.confirmation.experience, "Dining Room")
        XCTAssertEqual(journey.first.bookedByName, "Ben")

        XCTAssertEqual(journey.moved.startsAt, at(14, 20, 30))
        XCTAssertEqual(journey.moved.partySize, 6)
        XCTAssertEqual(journey.moved.lastChange, ReservationChange(kind: .time, from: at(14, 20), to: at(14, 20, 30), fromParty: 4,
                                                                   toParty: 6, at: at(5, 11, 20), revision: 2))
        // What the friend read on the plan's page, once.
        XCTAssertEqual(journey.friendsCardAfterTheMove.title, "Table for 6 at Carbone")
        XCTAssertEqual(journey.friendsCardAfterTheMove.statusLine, "Moved to 8:30 PM")
        XCTAssertEqual(journey.friendsCardAfterTheMove.bookedLine, "Ben booked it on Resy")
        XCTAssertTrue(journey.friendsCardAfterTheMove.isNewToViewer)
        XCTAssertFalse(journey.friendsCardAfterTheMove.showsConfirmation)
        XCTAssertFalse(journey.friendsCardAfterTheMove.canChange)
        // The reminder followed the table: two hours before each time, with the table's own words.
        XCTAssertEqual(journey.reminders.map(\.fireDate), [at(14, 18), at(14, 18, 30)])
        XCTAssertEqual(journey.reminders.map(\.title), ["Table at 8 PM", "Table at 8:30 PM"])
        XCTAssertEqual(journey.reminders.map(\.body), ["Carbone, for 4.", "Carbone, for 6."])
        XCTAssertEqual(Set(journey.reminders.map(\.id)), ["lore.reservation.journey-resy"], "one reminder for one table")
        XCTAssertEqual(journey.reminders.last?.planId, "journey-plan-resy", "a tap on it opens the plan")
        XCTAssertEqual(journey.logged.status, .logged(nightId: "night-resy"))
        XCTAssertEqual(journey.logged.confirmation.experience, "Dining Room", "a fact about the table stays")
    }

    /// Journey 2: the same for each other site.
    func testTheSameJourneyForOpenTableSevenRoomsAndTock() async throws {
        let openTable = try await importJourney("opentable")
        XCTAssertEqual(openTable.planName, "Friday at Gramercy Tavern")
        XCTAssertEqual(openTable.first.provider, .openTable)
        XCTAssertEqual(openTable.first.startsAt, at(15, 19, 30))
        XCTAssertEqual(openTable.first.partySize, 2)
        XCTAssertEqual(openTable.first.notes, "A quiet table if there is one.")
        XCTAssertEqual(openTable.moved.startsAt, at(15, 20, 15))
        XCTAssertEqual(openTable.moved.partySize, 4)
        XCTAssertEqual(openTable.friendsCardAfterTheMove.statusLine, "Moved to 8:15 PM")
        XCTAssertEqual(openTable.friendsCardAfterTheMove.bookedLine, "Ben booked it on OpenTable")
        XCTAssertEqual(openTable.reminders.map(\.fireDate), [at(15, 17, 30), at(15, 18, 15)])

        let sevenRooms = try await importJourney("sevenrooms")
        XCTAssertEqual(sevenRooms.planName, "Saturday at Dante")
        XCTAssertEqual(sevenRooms.first.provider, .sevenRooms)
        XCTAssertEqual(sevenRooms.first.startsAt, at(16, 21, 15))
        XCTAssertEqual(sevenRooms.first.partySize, 6)
        XCTAssertEqual(sevenRooms.moved.startsAt, at(16, 21, 45))
        XCTAssertEqual(sevenRooms.moved.partySize, 8)
        XCTAssertEqual(sevenRooms.friendsCardAfterTheMove.title, "Table for 8 at Dante")
        XCTAssertEqual(sevenRooms.friendsCardAfterTheMove.statusLine, "Moved to 9:45 PM")
        XCTAssertEqual(sevenRooms.reminders.map(\.fireDate), [at(16, 19, 15), at(16, 19, 45)])

        let tock = try await importJourney("tock")
        XCTAssertEqual(tock.planName, "Saturday at Atomix")
        XCTAssertEqual(tock.first.provider, .tock)
        XCTAssertEqual(tock.first.startsAt, at(23, 18))
        XCTAssertEqual(tock.first.partySize, 2)
        XCTAssertTrue(tock.first.confirmation.isPrepaid, "a fact from the confirmation, and never an amount")
        XCTAssertEqual(tock.moved.startsAt, at(23, 20, 30))
        XCTAssertEqual(tock.moved.partySize, 2, "only the time moved")
        XCTAssertNil(tock.moved.lastChange?.toParty)
        XCTAssertEqual(tock.friendsCardAfterTheMove.title, "Table for 2 at Atomix")
        XCTAssertEqual(tock.friendsCardAfterTheMove.statusLine, "Moved to 8:30 PM")
        XCTAssertEqual(tock.reminders.map(\.body), ["Atomix, for 2.", "Atomix, for 2."])
        XCTAssertTrue(tock.logged.confirmation.isPrepaid)
    }

    /// A cancellation shared later ends the same journey early: the table is cancelled where it is, the
    /// plan is left alone, the reminder goes, and the morning after the plan still fills the log.
    func testACancellationSharedLaterLeavesThePlanAndTakesTheReminder() async throws {
        for site in ReservationFixture.sites {
            let confirmed = try fixture(site, "01"), cancelledMail = try fixture(site, "09")
            let clock = Clock(confirmed.received)
            let store = InMemoryReservationStore(now: { clock.now })
            let phone = FakeReservationReminderScheduler()
            let read = try shared(confirmed)
            let new = try XCTUnwrap(ReservationEdits(read).reservation(from: read, id: "journey-\(site)", bookedBy: you, now: clock.now,
                                                                       calendar: calendar), site)
            var kept = try await store.save(new)
            let plan = sent(ReservationPlan.draft(for: kept), id: "journey-plan-\(site)", owner: you)
            kept = try await store.attach(kept.id, toPlan: plan.id, by: you)
            await store.setMembers([you, friend], onPlan: plan.id)
            try await reconcile([kept], wanted: [kept.id], on: phone, now: clock.now)
            let set = await phone.pending()
            XCTAssertEqual(set.count, 1, site)

            clock.now = cancelledMail.received
            let cancellation = try shared(cancelledMail)
            XCTAssertEqual(cancellation.kind, .cancelled, site)
            let keptNow = try await store.reservations(for: you)
            XCTAssertEqual(ReservationMerge.step(for: cancellation, in: keptNow, bookedBy: you, now: clock.now, calendar: calendar),
                           .cancel(kept), site)
            let cancelled = try await store.cancel(kept.id, by: you, at: clock.now)
            XCTAssertTrue(cancelled.status.isCancelled, site)
            XCTAssertFalse(cancelled.confirmation.hasPrivateDetails, "\(site): the number goes with the table")
            XCTAssertEqual(cancelled.planId, plan.id, "\(site): it stays on its plan, cancelled")

            let effects = ReservationGroup.effects(of: cancelled, plan: invite(plan), viewer: you, calendar: calendar)
            XCTAssertNil(effects.planStopMovesTo, "\(site): the night can still happen")
            XCTAssertEqual(effects.reminder, .goes, site)
            XCTAssertEqual(effects.lineForOthers, "Cancelled", site)
            try await reconcile([cancelled], wanted: [cancelled.id], on: phone, now: clock.now)
            let left = await phone.pending()
            XCTAssertEqual(left, [], site)

            let friends = try await store.reservation(onPlan: plan.id, viewer: friend)
            let theirs = try XCTUnwrap(friends, site)
            let card = ReservationGroup.card(theirs, viewer: friend, seenRevision: 2, now: clock.now, calendar: calendar)
            XCTAssertEqual(card.statusLine, "Cancelled", "\(site): it stays said, seen or not")
            // A second cancellation mail has nothing left to cancel, and offers nothing to keep.
            let afterwards = try await store.reservations(for: you)
            XCTAssertEqual(ReservationMerge.step(for: cancellation, in: afterwards, bookedBy: you, now: clock.now, calendar: calendar),
                           .nothingToCancel, site)

            // The morning after: the plan is still the night. The cancelled table never is.
            clock.now = kept.startsAt.addingTimeInterval(14 * 3600)
            let night = WeekRhythm.dayString(kept.startsAt, calendar: calendar)
            XCTAssertEqual(PlanMorning.plan(for: night, in: [plan], ownerId: you, now: clock.now, calendar: calendar)?.id, plan.id, site)
            XCTAssertNil(ReservationMorning.reservation(for: night, in: afterwards, ownerId: you, now: clock.now, calendar: calendar), site)
        }
    }

    // MARK: 3. A table asked for through Lore

    /// Journey 3: the ask goes out, the bar offers another time, the guest takes it, the table is on
    /// the plan for everyone, the reminder is set, the bar has to cancel, and the reminder goes.
    func testARequestIsOfferedAnotherTimeAcceptedRemindedAndCancelledByTheBar() async throws {
        let requests = ReservationSeed.requestStore()
        let tables = InMemoryReservationStore(members: ReservationSeed.members(), now: { ReservationSeed.now })
        let phone = FakeReservationReminderScheduler()
        let heard = requests.changes()
        let asked = at(14, 22, 30), other = at(14, 22, 45)
        let jo = ReservationSeed.jo

        // Asked from the plan that stops at the bar. A whole name typed by habit goes out as a first name.
        XCTAssertEqual(ReservationRequestRules.partner(for: [ReservationSeed.juniperStop], in: ReservationSeed.partners)?.partner, juniper)
        let draft = ReservationRequestRules.draft(id: "journey-ask", partner: juniper, planId: ReservationSeed.planJuniper,
                                                  requestedBy: you, firstName: "Ben Whoever", partySize: 6, requestedFor: asked,
                                                  note: "A birthday, nothing fancy.")
        var request = try await requests.send(.request, on: nil, draft: draft, by: .guest, at: ReservationSeed.now)
        XCTAssertEqual(request.status, .requested)
        XCTAssertEqual(request.firstName, "Ben")
        XCTAssertEqual(request.expiresAt, at(13, 12), "a day to answer")
        XCTAssertNil(ReservationRequestRules.reservation(from: request, partner: juniper, bookerName: "Ben"), "asked is not booked")

        // All the bar gets: seven things, none of them who else is coming.
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk, [PartnerDeskRow(id: "journey-ask", firstName: "Ben", partySize: 6, time: asked,
                                             note: "A birthday, nothing fancy.", status: .requested)])
        let row = try XCTUnwrap(desk.first)
        XCTAssertEqual(Mirror(reflecting: row).children.compactMap(\.label),
                       ["id", "firstName", "partySize", "time", "note", "slotLabel", "status"])

        // The bar offers 10:45. Everyone on the plan reads that; only the asker can answer.
        request = try await requests.send(.offer(time: other, note: "The back booth is free then."), on: request.id, draft: nil,
                                          by: .venue, at: at(12, 12, 30))
        XCTAssertEqual(request.status, .alternateOffered)
        let josCard = try XCTUnwrap(ReservationRequestRules.card(for: request, venue: juniper.name, viewer: jo, calendar: calendar))
        XCTAssertEqual(josCard.statusLine, "Juniper Room can do 10:45 PM instead")
        XCTAssertEqual(josCard.bookedLine, "Ben asked through Lore")
        XCTAssertEqual(josCard.title, "Table for 6 at Juniper Room")
        XCTAssertFalse(josCard.canChange)
        let notTheirs = await problem { try await requests.send(.acceptOffer, on: request.id, draft: nil, by: .venue, at: self.at(12, 12, 40)) }
        XCTAssertEqual(notTheirs, .notYourStep, "the bar can't take its own offer for the guest")

        // "That works": confirmed at the offered time, and that is the table.
        request = try await requests.send(.acceptOffer, on: request.id, draft: nil, by: .guest, at: at(12, 13))
        XCTAssertEqual(request.status, .confirmed)
        XCTAssertEqual(request.requestedFor, other)
        XCTAssertEqual(request.confirmedFor, other)
        let made = try XCTUnwrap(ReservationRequestRules.reservation(from: request, partner: juniper, bookerName: "Ben"))
        XCTAssertEqual(made.id, "lore-journey-ask")
        XCTAssertEqual(made.provider, .lore)
        XCTAssertEqual(made.startsAt, other)
        XCTAssertEqual(made.partySize, 6)
        XCTAssertEqual(made.planId, ReservationSeed.planJuniper)
        XCTAssertNil(made.notes, "the note was written for the bar, not for the plan")
        XCTAssertEqual(made.confirmation, .none, "a table asked for through Lore has no number and no link")
        let table = try await tables.save(made)

        // On the plan, for everyone on it, with where the request stands.
        let forJo = try await tables.reservation(onPlan: ReservationSeed.planJuniper, viewer: jo)
        let josTable = try XCTUnwrap(forJo)
        let josTableCard = ReservationGroup.card(josTable, request: request, viewer: jo, seenRevision: 1, now: at(12, 13),
                                                 calendar: calendar)
        XCTAssertEqual(josTableCard.title, "Table for 6 at Juniper Room")
        XCTAssertEqual(josTableCard.statusLine, "Confirmed for 10:45 PM")
        XCTAssertEqual(josTableCard.bookedLine, "Ben booked it", "no site to name")
        XCTAssertFalse(josTableCard.canChange)
        let mineCard = ReservationGroup.card(table, request: request, viewer: you, seenRevision: 1, now: at(12, 13), calendar: calendar)
        XCTAssertEqual(mineCard.bookedLine, "You booked it")
        XCTAssertTrue(mineCard.canChange)
        XCTAssertFalse(mineCard.showsConfirmation)
        let forAStranger = try await tables.reservation(onPlan: ReservationSeed.planJuniper, viewer: ReservationSeed.noah)
        XCTAssertNil(forAStranger)

        // The reminder, asked for on that table: two hours before, saying when, where and for how many.
        try await reconcile([table], wanted: [table.id], on: phone, now: at(12, 13))
        var pending = await phone.pending()
        XCTAssertEqual(pending.map(\.fireDate), [at(14, 20, 45)])
        XCTAssertEqual(pending.first?.title, "Table at 10:45 PM")
        XCTAssertEqual(pending.first?.body, "Juniper Room, for 6.")
        XCTAssertEqual(pending.first?.planId, ReservationSeed.planJuniper)
        for name in [ReservationSeed.yourName, jo, ReservationSeed.leo] {
            XCTAssertFalse((pending.first?.title ?? "").contains(name) || (pending.first?.body ?? "").contains(name),
                           "a reminder never names a person")
        }

        // The bar has to cancel. The table goes with the request, and the reminder with the table.
        request = try await requests.send(.cancel(note: "A private event came in. Sorry."), on: request.id, draft: nil, by: .venue,
                                          at: at(13, 9))
        XCTAssertEqual(request.status, .cancelledByVenue)
        XCTAssertNil(ReservationRequestRules.standingTable(request)?.startsAt)
        XCTAssertNil(ReservationRequestRules.reservation(from: request, partner: juniper, bookerName: "Ben"))
        let cancelled = try await tables.cancel(table.id, by: you, at: at(13, 9))
        XCTAssertEqual(ReservationGroup.effects(of: cancelled, plan: nil, viewer: you, calendar: calendar).reminder, .goes)
        try await reconcile([cancelled], wanted: [table.id], on: phone, now: at(13, 9))
        pending = await phone.pending()
        XCTAssertEqual(pending, [], "the reminder goes")
        let gone = await phone.cancelled
        XCTAssertEqual(gone, ["lore.reservation.lore-journey-ask"])
        // Said about the bar, never aimed at the person.
        XCTAssertEqual(ReservationCopy.requestLine(request, venue: juniper.name, calendar: calendar), "Juniper Room had to cancel")
        let afterForJo = try await tables.reservation(onPlan: ReservationSeed.planJuniper, viewer: jo)
        let josCancelled = try XCTUnwrap(afterForJo)
        XCTAssertEqual(ReservationGroup.card(josCancelled, request: request, viewer: jo, seenRevision: 1, now: at(13, 9),
                                             calendar: calendar).statusLine, "Cancelled")
        // Nothing more can happen to it: a new ask is a new request, and the plan can have one again.
        let late = await problem { try await requests.send(.withdraw, on: request.id, draft: nil, by: .guest, at: self.at(13, 10)) }
        XCTAssertEqual(late, .closed)
        let anew = ReservationRequestRules.draft(id: "journey-ask-2", partner: juniper, planId: ReservationSeed.planJuniper,
                                                 requestedBy: you, firstName: "Ben", partySize: 6, requestedFor: at(14, 23))
        let second = try await requests.send(.request, on: nil, draft: anew, by: .guest, at: at(13, 10))
        XCTAssertEqual(second.status, .requested)

        // Every step reached whoever was listening, in order: that is what makes the status live.
        let steps = await next(5, of: heard)
        XCTAssertEqual(steps.map(\.status), [.requested, .alternateOffered, .confirmed, .cancelledByVenue, .requested])
        XCTAssertEqual(steps.prefix(4).map(\.revision), [1, 2, 3, 4])
        XCTAssertEqual(steps.map(\.id), ["journey-ask", "journey-ask", "journey-ask", "journey-ask", "journey-ask-2"])
    }

    // MARK: 4. A crawl's set time

    /// Journey 4: a request for a crawl's stop at a partner bar. The set time's own window and size
    /// stand in for the bar's, the bar reads the stop's label, the confirmed table is kept through a
    /// change the bar can't do, and with no plan the table itself fills the log the morning after.
    func testACrawlSlotIsRequestedConfirmedAndKeptThroughAChangeTheBarCantDo() async throws {
        let requests = ReservationSeed.requestStore()
        let slot = ReservationSeed.crawlSlot

        // The set times a bar has that evening come from the one seam the crawl feature fills.
        let slots = await SeedSlotSource().slots(partnerId: juniper.id, on: at(16, 12))
        XCTAssertEqual(slots, [slot])
        let otherDay = await SeedSlotSource().slots(partnerId: juniper.id, on: at(15, 12))
        XCTAssertEqual(otherDay, [])
        let otherBar = await SeedSlotSource().slots(partnerId: ReservationSeed.lowTide.id, on: at(16, 12))
        XCTAssertEqual(otherBar, [])

        func ask(_ id: String, party: Int, time: Date) -> ReservationRequest {
            ReservationRequestRules.draft(id: id, partner: juniper, slot: slot, requestedBy: you, firstName: "Ben", partySize: party,
                                          requestedFor: time)
        }
        // The set time takes 8, though the bar takes 10, and the time has to be inside it.
        let tooMany = await problem { try await requests.send(.request, on: nil, draft: ask("a", party: 9, time: slot.startsAt),
                                                               by: .guest, at: ReservationSeed.now) }
        XCTAssertEqual(tooMany, .partyTooLarge(largest: 8))
        let outside = await problem { try await requests.send(.request, on: nil, draft: ask("b", party: 8, time: self.at(16, 22, 30)),
                                                               by: .guest, at: ReservationSeed.now) }
        XCTAssertEqual(outside, .outsideSlot)
        let nothingKept = await requests.everything()
        XCTAssertEqual(nothingKept, [], "what can't be asked is not kept")

        var request = try await requests.send(.request, on: nil, draft: ask("journey-slot", party: 8, time: slot.startsAt),
                                              by: .guest, at: ReservationSeed.now)
        XCTAssertEqual(request.slotId, slot.id)
        XCTAssertEqual(request.requestedFor, at(16, 21, 30))
        let desk = await requests.desk(partnerId: juniper.id)
        XCTAssertEqual(desk.map(\.slotLabel), ["West Village crawl, stop 2"])
        XCTAssertEqual(desk.map(\.partySize), [8])

        request = try await requests.send(.confirm, on: request.id, draft: nil, by: .venue, at: at(12, 12, 30))
        XCTAssertEqual(request.status, .confirmed)
        let table = try XCTUnwrap(ReservationRequestRules.reservation(from: request, partner: juniper, bookerName: "Ben"))
        XCTAssertEqual(table.startsAt, at(16, 21, 30))
        XCTAssertEqual(table.partySize, 8)
        XCTAssertNil(table.planId, "asked from the bar's page, it is on no plan")

        // A quarter of an hour later is still inside the set time. The table stands while the bar answers.
        request = try await requests.send(.askToChange(time: at(16, 21, 45), partySize: nil), on: request.id, draft: nil, by: .guest,
                                          at: at(12, 13))
        XCTAssertEqual(request.status, .requested)
        XCTAssertEqual(ReservationRequestRules.standingTable(request)?.startsAt, at(16, 21, 30))
        XCTAssertEqual(ReservationRequestRules.reservation(from: request, partner: juniper, bookerName: "Ben")?.startsAt, at(16, 21, 30))
        let pastTheSlot = await problem {
            try await requests.send(.askToChange(time: self.at(16, 22, 30), partySize: nil), on: request.id, draft: nil, by: .guest,
                                    at: self.at(12, 13, 30))
        }
        XCTAssertEqual(pastTheSlot, .outsideSlot)
        request = try await requests.send(.cantDo(note: nil), on: request.id, draft: nil, by: .venue, at: at(12, 14))
        XCTAssertEqual(request.status, .confirmed, "the table that stood is the table again")
        XCTAssertEqual(request.requestedFor, at(16, 21, 30))
        XCTAssertEqual(ReservationRequestRules.unmetChange(request)?.status, .cantDo)
        XCTAssertEqual(ReservationCopy.requestKeeps(request, venue: juniper.name, calendar: calendar),
                       "Juniper Room can't do 9:45 PM. Your table is still 9:30 PM.")
        XCTAssertEqual(ReservationRequestRules.reservation(from: request, partner: juniper, bookerName: "Ben")?.startsAt, table.startsAt)

        // No plan for it: the morning after, the table is what the log opens on.
        let morning = at(17, 10)
        XCTAssertEqual(ReservationMorning.reservation(for: "2027-01-16", in: [table], ownerId: you, now: morning, calendar: calendar)?.id,
                       "lore-journey-slot")
        XCTAssertEqual(ReservationPlan.stop(for: table).category, .drinks)
        XCTAssertEqual(ReservationPlan.stop(for: table).name, "Juniper Room")
    }

    // MARK: Flags off

    /// With `reservationImport` off (every build) the app never reads a `lore://reservation` link, and
    /// nothing else in the app takes one for a link of its own: not a place to save, not a plan, not an
    /// invite, not a night. So such a link, which only the share sheet with the flag on would make,
    /// does what any unknown link does in 1.1.
    func testWithTheFlagOffAReservationLinkIsNothingElsesLink() throws {
        XCTAssertFalse(LaunchFlags.reservationImport)
        var links = 0
        for mail in try ReservationFixture.loadSites() + ReservationFixture.load("none") {
            // What the extension would make with the flag on. Off, it makes none (`ReservationHandOffTests`).
            guard let link = ReservationShareLink.link(sharedURLs: [], texts: [mail.text], now: mail.received, calendar: calendar) else {
                continue
            }
            links += 1
            XCTAssertNil(MapsLink.incoming(link), mail.path)
            XCTAssertFalse(PlanLink.isPlanLink(link), mail.path)
            XCTAssertNil(PlanLink.parse(link), mail.path)
            XCTAssertNil(PlanPageLink.planId(from: link), mail.path)
            XCTAssertNil(Invite.code(from: link), mail.path)
            XCTAssertNil(Invite.claimToken(from: link), mail.path)
            XCTAssertNil(NightLink.nightId(from: link), mail.path)
        }
        XCTAssertGreaterThanOrEqual(links, 64, "every site's fixtures were tried")
    }

    /// Every journey above runs on values handed to it, never on a flag: the flags in this build are
    /// all off, and the one value the app's entry points read is `.launch`.
    func testEveryFlagIsOffAndTheJourneysNeededNone() {
        XCTAssertEqual(ReservationFlags.launch, .allOff)
        XCTAssertFalse(ReservationFlags.launch.any)
        XCTAssertFalse(LaunchFlags.reservationImport || LaunchFlags.reservationOnPlans || LaunchFlags.reservationReminders
            || LaunchFlags.reservationRequests)
        XCTAssertEqual(ReservationReminderRules.policy, .onePushADay, "decision D1's default")
    }
}
