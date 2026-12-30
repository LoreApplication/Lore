import XCTest
@testable import LoreCore

/// First run's steps 1 to 3: the username that fills itself in, the header colors, and the nights
/// found in your photos.
final class FirstRunStepsTests: XCTestCase {
    func testAUsernameComesFromAName() {
        XCTAssertEqual(FirstRunHandle.slug("Maya Chen"), "mayachen")
        XCTAssertEqual(FirstRunHandle.slug("Zoë O'Neil"), "zoeoneil")
        XCTAssertEqual(FirstRunHandle.slug("李"), "")
        XCTAssertEqual(FirstRunHandle.slug(String(repeating: "a", count: 40)).count, FirstRunHandle.maxLength)
    }

    func testEveryCandidateIsAUsernameThatFits() {
        for name in ["maya", "Al", "x", String(repeating: "b", count: 30)] {
            let all = FirstRunHandle.candidates(for: name)
            XCTAssertFalse(all.isEmpty, name)
            XCTAssertEqual(Set(all).count, all.count, name)
            for c in all {
                XCTAssertTrue((FirstRunHandle.minLength...FirstRunHandle.maxLength).contains(c.count), c)
                XCTAssertEqual(FirstRunHandle.slug(c), c)
            }
        }
        XCTAssertEqual(Array(FirstRunHandle.candidates(for: "maya").prefix(3)), ["maya", "maya.nyc", "maya_out"])
        XCTAssertEqual(FirstRunHandle.candidates(for: "!!"), [])
    }

    func testOnlyATakenOrMissingUsernameStopsYou() {
        XCTAssertTrue(FirstRunHandle.State.free(insteadOf: nil).canContinue)
        XCTAssertTrue(FirstRunHandle.State.unknown.canContinue, "sign-up asks the server again")
        for s in [FirstRunHandle.State.empty, .short, .checking, .taken] { XCTAssertFalse(s.canContinue) }
        XCTAssertTrue(FirstRunHandle.note(.free(insteadOf: "maya"), handle: "maya.nyc").contains("@maya's taken"))
    }

    /// Apple gives the name once at most: someone it gave none for was stopped until they typed one.
    func testAfterAppleANameIsOptional() {
        let free = FirstRunHandle.State.free(insteadOf: nil)
        XCTAssertTrue(FirstRunHandle.canGoOn(name: "", needsName: false, state: free))
        XCTAssertFalse(FirstRunHandle.canGoOn(name: " ", needsName: true, state: free))
        XCTAssertTrue(FirstRunHandle.canGoOn(name: "Maya", needsName: true, state: free))
        XCTAssertFalse(FirstRunHandle.canGoOn(name: "Maya", needsName: false, state: .taken), "a username never is")
        XCTAssertFalse(FirstRunHandle.canGoOn(name: "", needsName: false, state: .empty))
    }

    /// "李" or an emoji fills in no username, and Continue stayed grey with no word on why.
    func testANameWithNoLettersForAUsernameSaysWhatToDo() {
        XCTAssertEqual(FirstRunHandle.note(.empty, handle: ""), "It's how friends find you.")
        XCTAssertTrue(FirstRunHandle.note(.empty, handle: "", named: true).contains("English letters"))
    }

    func testAccents() {
        XCTAssertEqual(ProfileAccent.decode(nil), .dusk)
        XCTAssertEqual(ProfileAccent.decode("gone"), .dusk)
        XCTAssertEqual(ProfileAccent.decode("lagoon"), .lagoon)
        XCTAssertTrue(ProfileAccent.allCases.allSatisfy { $0.colors.count == 4 })
        XCTAssertNil(ProfileAccent.key(userId: " "))
        XCTAssertEqual(ProfileAccent.key(userId: "ABC"), ProfileAccent.key(userId: "abc"))
    }

    func testFoundNightsLeaveAsTheyAreRankedOrPutAway() {
        let found = FoundNights(dates: ["2026-12-05", "2026-12-12", "2026-12-05", "2026-11-21"])
        XCTAssertEqual(found.dates, ["2026-12-12", "2026-12-05", "2026-11-21"])
        XCTAssertEqual(found.waiting(logged: ["2026-12-12"], skipped: ["2026-11-21"]).dates, ["2026-12-05"])
    }

    // MARK: The found page

    private let five = ["2026-12-19", "2026-12-12", "2026-12-05", "2026-11-28", "2026-11-21"]

    func testThreeNightsShowUntilSeeAll() {
        var list = FoundNightsList(found: five)
        XCTAssertEqual(list.rows, five.prefix(3).map { FoundNightsList.Row.night($0) })
        XCTAssertTrue(list.hidesSome)
        list.showAll()
        XCTAssertEqual(list.rows, five.map { FoundNightsList.Row.night($0) })
        XCTAssertFalse(list.hidesSome)
        XCTAssertFalse(FoundNightsList(found: Array(five.prefix(3))).hidesSome, "nothing more to see")
    }

    func testANightTakenOffLeavesUndoInItsPlaceAndTheNextOneMovesUp() {
        var list = FoundNightsList(found: five)
        list.remove(five[1])
        list.remove(five[1])
        list.remove("2026-01-01")
        XCTAssertEqual(list.removed, [five[1]], "once each, and only ones on the list")
        XCTAssertEqual(list.kept, [five[0], five[2], five[3], five[4]])
        XCTAssertEqual(list.rows, [.night(five[0]), .removed(five[1]), .night(five[2]), .night(five[3])])
        list.remove(five[0])
        XCTAssertEqual(list.rows.first, .removed(five[0]), "one Undo line at a time")
        XCTAssertFalse(list.rows.contains(.removed(five[1])))
        list.undo()
        list.undo()
        list.undo()
        XCTAssertEqual(list.kept, five)
        XCTAssertNil(list.undoable)
    }

    func testTheWordsFollowTheNightsLeft() {
        var list = FoundNightsList(found: Array(five.prefix(2)))
        XCTAssertEqual(FirstRunCopy.foundTitle(list), "We found 2 nights")
        XCTAssertEqual(FirstRunCopy.foundAction(list), "Add 2 nights")
        list.remove(five[0])
        XCTAssertEqual(FirstRunCopy.foundTitle(list), "1 night to add")
        XCTAssertEqual(FirstRunCopy.foundAction(list), "Add 1 night")
        list.remove(five[1])
        XCTAssertEqual(FirstRunCopy.foundTitle(list), "No nights yet")
        XCTAssertEqual(FirstRunCopy.foundAction(list), "Start fresh")
        XCTAssertEqual(FirstRunCopy.foundAction(list, fromProfile: true), "Done")
        list.markAdded()
        XCTAssertFalse(list.isAdded, "there's nothing to add")
        let none = FoundNightsList(found: [])
        XCTAssertEqual(FirstRunCopy.foundTitle(none), "No nights in your photos")
        XCTAssertEqual(FirstRunCopy.foundSubtitle(none), "Add one from memory. Any night counts.")
        XCTAssertEqual(FirstRunCopy.foundAction(none), PermissionStepsCopy.next)
        XCTAssertEqual(FirstRunCopy.foundTitle(FoundNightsList(found: [five[0]])), "We found 1 night")
    }

    func testNothingChangesOnceTheNightsAreAdded() {
        var list = FoundNightsList(found: five)
        list.remove(five[0])
        list.markAdded()
        list.remove(five[1])
        list.undo()
        XCTAssertEqual(list.kept, Array(five.dropFirst()))
        XCTAssertFalse(list.rows.contains(.removed(five[0])), "no Undo any more")
        XCTAssertEqual(FirstRunCopy.foundTitle(list), "4 nights to rank", "added isn't logged")
    }

    func testANightIsNamedByItsDay() {
        let name = FoundNightName(date: "2026-12-12")
        XCTAssertEqual(name.title, "Saturday night")
        XCTAssertEqual(name.day, "Dec 12")
        XCTAssertEqual(FirstRunCopy.removeLabel(name), "Remove Saturday night, Dec 12")
        XCTAssertEqual(FirstRunCopy.undoLabel(name), "Undo, Saturday night, Dec 12")
        XCTAssertEqual(FoundNightName(date: "2026-12-31").title, "New Year's Eve")
        XCTAssertEqual(FoundNightName(date: "soon").title, "soon")
    }

    // MARK: After "Start fresh"

    func testStartingFreshBeforeALookOffersOne() {
        XCTAssertEqual(FoundNightsShelf().offer(logged: []), PastNightsOffer.none, "an update brings no row by itself")
        var shelf = FoundNightsShelf()
        shelf.startFresh()
        XCTAssertEqual(shelf.offer(logged: []), .notLooked)
        shelf.putAway()
        XCTAssertEqual(shelf.offer(logged: []), PastNightsOffer.none)
    }

    func testStartingFreshAfterALookKeepsTheNightsButNotTheOnesTakenOff() {
        var list = FoundNightsList(found: five)
        list.remove(five[1])
        var shelf = FoundNightsShelf()
        shelf.setAside(list)
        XCTAssertEqual(shelf.added, [], "none are added")
        XCTAssertEqual(shelf.offer(logged: [five[0]]), .waiting(FoundNights(dates: [five[2], five[3], five[4]])),
                       "nor the one logged since")
        XCTAssertEqual(shelf.offer(logged: Set(five)), PastNightsOffer.none, "every one is logged: no row")
        XCTAssertEqual(shelf.removed, [five[1]])
        shelf.putAway()
        XCTAssertEqual(shelf.offer(logged: []), PastNightsOffer.none)
    }

    func testTakingEveryNightOffOffersNothing() {
        var list = FoundNightsList(found: [five[0]])
        list.remove(five[0])
        var shelf = FoundNightsShelf(later: [five[0]])
        shelf.setAside(list)
        XCTAssertEqual(shelf.offer(logged: []), PastNightsOffer.none, "not a first look either")
        shelf.setAside(FoundNightsList(found: []))
        XCTAssertEqual(shelf.offer(logged: []), PastNightsOffer.none, "a look that found none")
    }

    func testANightIsNeverInBothRows() {
        var shelf = FoundNightsShelf()
        var list = FoundNightsList(found: five)
        shelf.setAside(list)
        list.remove(five[4])
        shelf.add(list)
        XCTAssertEqual(shelf.added, Array(five.dropLast()))
        XCTAssertEqual(shelf.offer(logged: []), PastNightsOffer.none)
        XCTAssertEqual(FoundNightsShelf(added: [five[0]], later: [five[0], five[1]]).offer(logged: []),
                       .waiting(FoundNights(dates: [five[1]])))
        // Back at sign-up, then "Start fresh": what was added waits instead.
        shelf.startFresh()
        XCTAssertEqual(shelf.added, [])
        XCTAssertEqual(shelf.offer(logged: []), .waiting(FoundNights(dates: Array(five.dropLast()))))
    }

    func testGoingBackKeepsOnlyWhatWasTakenOff() {
        var list = FoundNightsList(found: five)
        list.remove(five[1])
        var shelf = FoundNightsShelf(added: [five[0], five[1]], later: [five[2]])
        shelf.takeOff(list)
        XCTAssertEqual(shelf, FoundNightsShelf(added: [five[0]], later: [five[2]], removed: [five[1]]))
    }

    /// Found by a looser rule, and not suggested any more: they'd be "to rank" for good.
    func testANightThatIsNoLongerSuggestedIsForgotten() {
        var shelf = FoundNightsShelf(added: five, later: [five[4]], removed: ["2026-01-01"])
        shelf.forget([five[0], five[3]])
        XCTAssertEqual(shelf, FoundNightsShelf(added: [five[1], five[2], five[4]], later: [five[4]], removed: ["2026-01-01"]))
    }

    func testAddingLaterKeepsTheOnesAddedBefore() {
        var shelf = FoundNightsShelf(added: [five[4]], later: [five[0]])
        shelf.add(FoundNightsList(found: [five[0]]))
        XCTAssertEqual(shelf.added, [five[0], five[4]])
    }

    func testTheProfileRowsWords() {
        XCTAssertNil(FirstRunCopy.pastNightsRow(.none))
        XCTAssertEqual(FirstRunCopy.pastNightsRow(.notLooked)?.action, "Take a look")
        XCTAssertEqual(FirstRunCopy.pastNightsRow(.waiting(FoundNights(dates: five)))?.title, "5 nights are waiting")
        XCTAssertEqual(FirstRunCopy.pastNightsRow(.waiting(FoundNights(dates: [five[0]])))?.title, "1 night is waiting")
        XCTAssertNotEqual(FoundNightsShelf.laterKey(userId: "u1"), FoundNights.key(userId: "u1"))
        XCTAssertNil(FoundNightsShelf.laterKey(userId: " "))
    }
}
