import XCTest
@testable import LoreCore

/// A reservation on a plan, as each person sees it (docs/universe/reservations.md, section 13): the card
/// for the booker, for a member and for someone who isn't on the plan, the change that is said once,
/// and the words that go out with "Send the details". Offline: the seed's made-up reservations.
final class ReservationGroupTests: XCTestCase {
    private let calendar = ReservationSeed.calendar
    private let now = ReservationSeed.now
    private let you = ReservationSeed.you

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { ReservationSeed.at(day, hour, minute) }

    private func card(_ reservation: Reservation, request: ReservationRequest? = nil, viewer: String, seen: Int,
                      now: Date? = nil) -> ReservationCard {
        ReservationGroup.card(reservation, request: request, viewer: viewer, seenRevision: seen, now: now ?? self.now,
                              calendar: calendar)
    }

    /// Every word a card shows or says.
    private func words(_ card: ReservationCard) -> [String] {
        [card.title, card.when, card.bookedLine, card.statusLine, card.spoken].compactMap { $0 }
    }

    // MARK: Who sees what

    func testTheBookersCard() {
        let mine = card(ReservationSeed.resy(), viewer: you, seen: 1)
        XCTAssertEqual(mine.title, "Table for 4 at Carbone")
        XCTAssertEqual(mine.when, "thu, jan 14 \u{00B7} 8 pm")
        XCTAssertEqual(mine.when, PlanInviteCopy.when(at(14, 20), calendar: calendar), "as the plan's own time line says it")
        XCTAssertEqual(mine.bookedLine, "You booked it on Resy")
        XCTAssertNil(mine.statusLine)
        XCTAssertTrue(mine.showsConfirmation)
        XCTAssertTrue(mine.canChange)
        XCTAssertFalse(mine.isNewToViewer)
        XCTAssertEqual(mine.spoken, "Table for 4 at Carbone, thu, jan 14 \u{00B7} 8 pm, You booked it on Resy")
    }

    func testAMembersCardNamesTheBookerAndHasNothingPrivate() async throws {
        let store = ReservationSeed.store()
        let seenRead = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.sam)
        let seen = try XCTUnwrap(seenRead)
        XCTAssertNil(seen.confirmation.number)
        XCTAssertNil(seen.confirmation.manageURL)
        XCTAssertNil(seen.confirmation.nameOnBooking)
        let sams = card(seen, viewer: ReservationSeed.sam, seen: await store.seenRevision(seen.id, userId: ReservationSeed.sam))
        XCTAssertEqual(sams.title, "Table for 4 at Carbone")
        XCTAssertEqual(sams.bookedLine, "Ben booked it on Resy")
        XCTAssertFalse(sams.showsConfirmation, "the confirmation is the booker's alone (decision D3)")
        XCTAssertFalse(sams.canChange, "only the booker changes or cancels")
        let number = try XCTUnwrap(ReservationSeed.resy().confirmation.number)
        let link = try XCTUnwrap(ReservationSeed.resy().confirmation.manageURL?.absoluteString)
        for text in words(sams) {
            XCTAssertFalse(text.contains(number), text)
            XCTAssertFalse(text.contains(link), text)
            XCTAssertFalse(text.contains("resy.com"), text)
        }
    }

    /// Even handed the booker's own copy, a member's card never says it shows the confirmation.
    func testAMemberNeverShowsTheConfirmationEvenIfHandedTheWholeRow() {
        let whole = ReservationSeed.resy()
        XCTAssertNotNil(whole.confirmation.number)
        let sams = card(whole, viewer: ReservationSeed.sam, seen: 1)
        XCTAssertFalse(sams.showsConfirmation)
        XCTAssertFalse(sams.canChange)
        for text in words(sams) { XCTAssertFalse(text.contains(whole.confirmation.number ?? "?"), text) }
    }

    func testSomeoneNotOnThePlanGetsNothingToDraw() async throws {
        let store = ReservationSeed.store()
        let stranger = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: "stranger")
        XCTAssertNil(stranger, "no reservation is handed over, so there is no card")
        // Leo is on Sam's plan, not on yours.
        let leo = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.leo)
        XCTAssertNil(leo)
        let none = try await store.reservation(onPlan: "no-such-plan", viewer: you)
        XCTAssertNil(none)
    }

    func testWhoBookedIsSaidWithoutASiteForALoreTable() {
        let lore = card(ReservationSeed.lore(), viewer: you, seen: 1)
        XCTAssertEqual(lore.title, "Table for 6 at Juniper Room")
        XCTAssertEqual(lore.bookedLine, "You booked it")
        XCTAssertFalse(lore.showsConfirmation, "a Lore table has no confirmation number")
        let jos = card(ReservationSeed.lore(), viewer: ReservationSeed.jo, seen: 1)
        XCTAssertEqual(jos.bookedLine, "Ben booked it")
        var nameless = ReservationSeed.sevenRooms
        nameless.bookedByName = "  "
        XCTAssertEqual(card(nameless, viewer: you, seen: 1).bookedLine, "Booked on SevenRooms")
    }

    // MARK: Said once

    func testAMoveIsSaidUntilItIsSeenAndOnceOnly() async throws {
        let store = ReservationSeed.store()
        let movedRead = try await store.reservation(onPlan: ReservationSeed.planDanteMoved, viewer: you)
        let moved = try XCTUnwrap(movedRead)
        var seen = await store.seenRevision(moved.id, userId: you)
        XCTAssertEqual(seen, 1)
        let before = card(moved, viewer: you, seen: seen)
        XCTAssertEqual(before.statusLine, "Moved to 9:45 PM")
        XCTAssertTrue(before.isNewToViewer)
        XCTAssertEqual(before.bookedLine, "Noah booked it on SevenRooms")
        XCTAssertFalse(before.canChange)

        // Still said while it hasn't been seen, however often the page is drawn.
        XCTAssertEqual(card(moved, viewer: you, seen: seen).statusLine, "Moved to 9:45 PM")

        await store.markSeen(moved.id, revision: moved.revision, userId: you)
        seen = await store.seenRevision(moved.id, userId: you)
        let after = card(moved, viewer: you, seen: seen)
        XCTAssertNil(after.statusLine, "it is part of the ordinary time line now")
        XCTAssertFalse(after.isNewToViewer)
        XCTAssertEqual(after.when, "sat, jan 16 \u{00B7} 9:45 pm")

        // Jo hasn't opened it: it is still new to Jo. Nobody's card says who has seen it.
        let jos = card(moved, viewer: ReservationSeed.jo, seen: await store.seenRevision(moved.id, userId: ReservationSeed.jo))
        XCTAssertEqual(jos.statusLine, "Moved to 9:45 PM")
        // Noah moved it, so it was never new to Noah.
        XCTAssertNil(card(ReservationSeed.sevenRoomsMoved, viewer: ReservationSeed.noah, seen: 2).statusLine)
    }

    func testABookersChangeIsNewToTheOthersAndNotToTheBooker() async throws {
        let store = ReservationSeed.store()
        let kept = try await store.change("seed-resy", startsAt: at(14, 20, 30), partySize: nil, by: you, at: now)
        let mine = card(kept, viewer: you, seen: await store.seenRevision(kept.id, userId: you))
        XCTAssertNil(mine.statusLine)
        XCTAssertEqual(mine.when, "thu, jan 14 \u{00B7} 8:30 pm")
        let samSeesRead = try await store.reservation(onPlan: ReservationSeed.planCarbone, viewer: ReservationSeed.sam)
        let samSees = try XCTUnwrap(samSeesRead)
        let sams = card(samSees, viewer: ReservationSeed.sam, seen: await store.seenRevision(kept.id, userId: ReservationSeed.sam))
        XCTAssertEqual(sams.statusLine, "Moved to 8:30 PM")
        XCTAssertTrue(sams.isNewToViewer)
    }

    func testANewPartySizeIsSaidOnce() async throws {
        let store = ReservationSeed.store()
        let kept = try await store.change("seed-resy", startsAt: nil, partySize: 6, by: you, at: now)
        XCTAssertEqual(card(kept, viewer: ReservationSeed.ava, seen: 1).statusLine, "Now a table for 6")
        XCTAssertEqual(card(kept, viewer: ReservationSeed.ava, seen: 1).title, "Table for 6 at Carbone")
        XCTAssertNil(card(kept, viewer: ReservationSeed.ava, seen: kept.revision).statusLine)
    }

    // MARK: Cancelled, and over

    func testACancelledReservationsCardSaysSoAndStaysSaid() {
        let cancelled = ReservationSeed.cancelled
        for (viewer, seen) in [(you, 2), (you, 0), (ReservationSeed.leo, 0), (ReservationSeed.sam, 2)] {
            let c = card(cancelled, viewer: viewer, seen: seen)
            XCTAssertEqual(c.statusLine, "Cancelled", "\(viewer) \(seen)")
            XCTAssertFalse(c.canChange)
            XCTAssertFalse(c.showsConfirmation)
            XCTAssertEqual(c.title, "Table for 3 at Bar Pisellino")
        }
        XCTAssertEqual(card(cancelled, viewer: ReservationSeed.sam, seen: 2).bookedLine, "You booked it on Resy")
        XCTAssertEqual(card(cancelled, viewer: you, seen: 2).bookedLine, "Sam booked it on Resy")
    }

    func testABookersOwnCancellationDropsTheConfirmationFromTheCard() async throws {
        let store = ReservationSeed.store()
        let kept = try await store.cancel("seed-resy", by: you, at: now)
        let mine = card(kept, viewer: you, seen: kept.revision)
        XCTAssertEqual(mine.statusLine, "Cancelled")
        XCTAssertFalse(mine.showsConfirmation)
        XCTAssertFalse(mine.canChange)
    }

    func testATableThatHasBeenCanNoLongerBeChanged() {
        let resy = ReservationSeed.resy()
        XCTAssertTrue(card(resy, viewer: you, seen: 1, now: at(14, 23)).canChange, "still that evening")
        XCTAssertFalse(card(resy, viewer: you, seen: 1, now: at(15, 8)).canChange, "12 hours on, it is over")
        XCTAssertTrue(card(resy, viewer: you, seen: 1, now: at(15, 8)).showsConfirmation)
    }

    // MARK: A table asked for through Lore

    func testALoreRequestsStandingIsTheStatusLine() {
        let lore = ReservationSeed.lore()
        func line(_ status: ReservationRequestStatus) -> String? {
            card(lore, request: ReservationSeed.request(status), viewer: ReservationSeed.jo, seen: 1).statusLine
        }
        XCTAssertEqual(line(.requested), "Asked Juniper Room for 10:30 PM")
        XCTAssertEqual(line(.confirmed), "Confirmed for 10:30 PM")
        XCTAssertEqual(line(.alternateOffered), "Juniper Room can do 10:45 PM instead")
        XCTAssertEqual(line(.cantDo), "Juniper Room can't do 10:30 PM")
        XCTAssertEqual(line(.cancelledByVenue), "Juniper Room had to cancel")
        XCTAssertNil(line(.withdrawn))
        XCTAssertNil(line(.expired))
        // With no request, a Lore table is just a table.
        XCTAssertNil(card(lore, viewer: ReservationSeed.jo, seen: 1).statusLine)
    }

    /// The booker asked for another time: the card says what was asked and keeps the confirmed time.
    func testAnAskToChangeKeepsTheConfirmedTime() {
        var ask = ReservationSeed.request(.requested)
        ask.requestedFor = at(14, 23)
        let c = card(ReservationSeed.lore(), request: ask, viewer: you, seen: 1)
        XCTAssertEqual(c.statusLine, "Asked Juniper Room for 11 PM")
        XCTAssertEqual(c.when, "thu, jan 14 \u{00B7} 10:30 pm", "the table stays as it is until the bar answers")
    }

    func testACancellationOrAnUnseenChangeComesBeforeTheRequestsLine() throws {
        var lore = ReservationSeed.lore()
        lore = try ReservationStoreRules.changing(lore, startsAt: at(14, 22, 45), partySize: nil, by: you, at: now)
        let unseen = card(lore, request: ReservationSeed.request(.confirmed), viewer: ReservationSeed.jo, seen: 1)
        XCTAssertEqual(unseen.statusLine, "Moved to 10:45 PM")
        lore = try ReservationStoreRules.cancelling(lore, by: you, at: now)
        let gone = card(lore, request: ReservationSeed.request(.confirmed), viewer: ReservationSeed.jo, seen: lore.revision)
        XCTAssertEqual(gone.statusLine, "Cancelled")
    }

    // MARK: Never a count of people

    /// Decision D4: the only number of people a card ever holds is the booking's own size. Nothing
    /// sets it beside who is in, and nothing says who has or hasn't seen or answered.
    func testNoCardHoldsACountOfPeopleOtherThanThePartySize() {
        let viewers = [you, ReservationSeed.sam, ReservationSeed.ava, ReservationSeed.jo, ReservationSeed.leo, ReservationSeed.noah]
        let requests: [ReservationRequest?] = [nil] + ReservationRequestStatus.allCases.map { ReservationSeed.request($0) }
        var checked = 0
        for reservation in ReservationSeed.reservations() {
            for viewer in viewers {
                for seen in [0, reservation.revision] {
                    for request in (reservation.provider == .lore ? requests : [nil]) {
                        let c = card(ReservationStoreRules.asSeen(reservation, by: viewer), request: request, viewer: viewer, seen: seen)
                        checked += 1
                        let digits = { (s: String) in s.filter(\.isNumber) }
                        XCTAssertEqual(digits(c.title), "\(reservation.partySize)", c.title)
                        XCTAssertEqual(digits(c.bookedLine), "", c.bookedLine)
                        if let line = c.statusLine {
                            // A status line's only numbers are a time of day, or the table's new size.
                            let bare = line.replacingOccurrences(of: #"\d{1,2}(:\d{2})? [AP]M"#, with: "", options: .regularExpression)
                                .replacingOccurrences(of: "table for \(reservation.partySize)", with: "")
                            XCTAssertEqual(digits(bare), "", line)
                        }
                        for text in words(c) {
                            let lower = text.lowercased()
                            XCTAssertNil(lower.range(of: #"\d+\s+(of|out of|people|friends|others|more|are|going|in\b|seen|answered)"#,
                                                     options: .regularExpression), text)
                            for word in ["hasn't", "haven't", "not seen", "seen by", "waiting on", "who's in", "are in"] {
                                XCTAssertFalse(lower.contains(word), text)
                            }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThan(checked, 80)
    }

    // MARK: Send the details

    func testTheShareTextSaysWhereWhenForHowManyAndWhoBooked() throws {
        let link = try XCTUnwrap(PlanLink(token: String(repeating: "0a", count: 16)))
        let text = ReservationGroup.shareText(ReservationSeed.resy(), link: link, calendar: calendar)
        XCTAssertEqual(text, "Table for 4 at Carbone. Thu, Jan 14, 8 PM. Booked by Ben.\nJoin: " + link.urlString)
        XCTAssertEqual(ReservationGroup.shareText(ReservationSeed.resy(), calendar: calendar),
                       "Table for 4 at Carbone. Thu, Jan 14, 8 PM. Booked by Ben.")
        // A full name goes out as a first name, as an invite says it, and no name is no sentence.
        var full = ReservationSeed.tock()
        full.bookedByName = "Ben Wilson"
        XCTAssertEqual(ReservationGroup.shareText(full, calendar: calendar), "Table for 2 at Atomix. Sat, Jan 23, 6 PM. Booked by Ben.")
        full.bookedByName = nil
        XCTAssertEqual(ReservationGroup.shareText(full, calendar: calendar), "Table for 2 at Atomix. Sat, Jan 23, 6 PM.")
    }

    /// Decision D3: what goes out with "Send the details" never holds the confirmation number, the
    /// manage link or the name on the booking, for any seed reservation, with or without the plan's link.
    func testTheShareTextNeverHoldsTheConfirmationOrTheManageLink() throws {
        let link = try XCTUnwrap(PlanLink(token: String(repeating: "0a", count: 16)))
        var checked = 0
        for var reservation in ReservationSeed.reservations() {
            // A name on the booking that is nobody's first name, a note and a seating: none of it goes out.
            reservation.confirmation.nameOnBooking = "Wilson-Smythe party"
            reservation.confirmation.number = reservation.confirmation.number ?? "ZZ-PRIVATE-99"
            reservation.notes = "Allergic to shellfish."
            for plan in [link, nil] {
                let text = ReservationGroup.shareText(reservation, link: plan, calendar: calendar)
                checked += 1
                XCTAssertFalse(text.contains(reservation.confirmation.number ?? "?"), text)
                XCTAssertFalse(text.contains("Wilson-Smythe"), text)
                XCTAssertFalse(text.contains("shellfish"), text)
                if let manage = reservation.confirmation.manageURL {
                    XCTAssertFalse(text.contains(manage.absoluteString), text)
                    XCTAssertFalse(text.contains(manage.host ?? "?"), text)
                }
                for host in ReservationProvider.allCases.flatMap(\.linkHosts) { XCTAssertFalse(text.contains(host), text) }
                // The only link in it is the plan's own.
                let links = text.components(separatedBy: "http").count - 1
                XCTAssertEqual(links, plan == nil ? 0 : 1, text)
                XCTAssertFalse(text.lowercased().contains("confirmation"), text)
            }
        }
        XCTAssertEqual(checked, 14)
    }

    // MARK: Words

    func testTheFactsLineIsTheSeatingAndPrepaidOnly() {
        XCTAssertEqual(ReservationCopy.facts(ReservationSeed.tock().confirmation), "Chef's Counter \u{00B7} Prepaid")
        XCTAssertEqual(ReservationCopy.facts(ReservationSeed.resy().confirmation), "Dining Room")
        XCTAssertNil(ReservationCopy.facts(ReservationSeed.openTable().confirmation))
        XCTAssertNil(ReservationCopy.facts(ReservationConfirmation(experience: "  ")))
        XCTAssertEqual(ReservationCopy.facts(ReservationConfirmation(isPrepaid: true)), "Prepaid")
    }

    func testChangingAndCancellingSayWhatLoreCanAndCannotDo() {
        XCTAssertEqual(ReservationCopy.changeFirst(on: .resy), "Change it on Resy first, then tell Lore.")
        XCTAssertEqual(ReservationCopy.open(.openTable), "Open OpenTable")
        XCTAssertEqual(ReservationCopy.manage(on: .tock), "Manage on Tock")
        XCTAssertEqual(ReservationCopy.cancelMessage(.resy, venue: "Carbone"),
                       "The plan shows it as cancelled for everyone. Cancel it on Resy too, Lore can't.")
        XCTAssertEqual(ReservationCopy.cancelMessage(.lore, venue: "Juniper Room"),
                       "The plan shows it as cancelled for everyone. Juniper Room is told.")
        XCTAssertEqual(ReservationCopy.ask(venue: "Juniper Room"), "Ask Juniper Room")
    }
}
