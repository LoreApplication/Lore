import XCTest
@testable import LoreCore

/// Hall of Fame (Dec 19 2026): the yearly limit, who is named on a night, and the copy.
final class HallOfFameTests: XCTestCase {
    private func mark(_ id: String, _ day: String) -> HallOfFameMark { HallOfFameMark(nightId: id, day: day) }

    private var fullYear: [HallOfFameMark] {
        [mark("a", "2026-01-10"), mark("b", "2026-03-14"), mark("c", "2026-06-05"),
         mark("d", "2026-10-31"), mark("e", "2026-11-14")]
    }

    // MARK: The limit

    func testTheLimitIsAFewNightsAYear() {
        XCTAssertEqual(HallOfFame.perYearLimit, 5)
        XCTAssertGreaterThanOrEqual(HallOfFame.perYearLimit, 3, "rare, but more than a token")
        XCTAssertLessThanOrEqual(HallOfFame.perYearLimit, 6, "a few a year, never a running tally")
    }

    /// The server's tunable (`algo_params`) says the same number, so the phone and the server agree.
    func testTheMigrationSeedsTheSameLimit() throws {
        let sql = try String(contentsOf: CopyLintTests.repoRoot
            .appendingPathComponent("supabase/migrations/20261219200000_hall_of_fame_reactions.sql"), encoding: .utf8)
        XCTAssertTrue(sql.contains("('hall_of_fame_per_year', \(HallOfFame.perYearLimit), \(HallOfFame.perYearLimit),"),
                      "algo_params.hall_of_fame_per_year must equal HallOfFame.perYearLimit")
        XCTAssertTrue(sql.contains("lore_private.param('hall_of_fame_per_year', \(HallOfFame.perYearLimit))"),
                      "the guard's fallback must equal HallOfFame.perYearLimit")
    }

    func testAsksUntilTheYearIsFull() {
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "2026-12-18", marks: []), .ask)
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "2026-12-18", marks: Array(fullYear.prefix(4))), .ask)
        guard case .full(let year, let nights) = HallOfFame.ask(nightId: "n", day: "2026-12-18", marks: fullYear) else {
            return XCTFail("five 2026 nights fill 2026")
        }
        XCTAssertEqual(year, 2026)
        XCTAssertEqual(nights.map(\.nightId), ["e", "d", "c", "b", "a"], "newest night first, for the swap")
    }

    func testEachYearHasItsOwnLimit() {
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "2025-12-31", marks: fullYear), .ask, "2025 is empty")
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "2027-01-01", marks: fullYear), .ask, "so is 2027")
    }

    func testAMarkedNightIsMarkedEvenInAFullYear() {
        XCTAssertEqual(HallOfFame.ask(nightId: "C", day: "2026-06-05", marks: fullYear), .marked, "ids match any case")
    }

    func testANightWithoutADateCantGoIn() {
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "", marks: []), .unavailable)
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "Dec 18", marks: []), .unavailable)
        XCTAssertNil(HallOfFame.adding(mark("n", ""), to: []))
    }

    func testAddingRemovingAndSwapping() {
        XCTAssertEqual(HallOfFame.adding(mark("n", "2026-12-18"), to: [])?.map(\.nightId), ["n"])
        XCTAssertEqual(HallOfFame.adding(mark("a", "2026-01-10"), to: fullYear)?.count, 5, "adding one that's in: no change")
        XCTAssertNil(HallOfFame.adding(mark("n", "2026-12-18"), to: fullYear), "full: the caller swaps first")
        XCTAssertEqual(HallOfFame.removing("B", from: fullYear).map(\.nightId), ["a", "c", "d", "e"])

        let swapped = HallOfFame.swapping("b", for: mark("n", "2026-12-18"), in: fullYear)
        XCTAssertEqual(swapped?.map(\.nightId), ["a", "c", "d", "e", "n"])
        XCTAssertNil(HallOfFame.swapping("x", for: mark("n", "2026-12-18"), in: fullYear), "not one of that year's")
        XCTAssertNil(HallOfFame.swapping("a", for: mark("n", "2025-12-18"), in: fullYear + [mark("z", "2025-01-01")]),
                     "taking out a 2026 night doesn't make room in 2025")
    }

    func testASmallerLimitIsHonoured() {
        let two = [mark("a", "2026-01-10"), mark("b", "2026-03-14")]
        XCTAssertEqual(HallOfFame.ask(nightId: "n", day: "2026-12-18", marks: two, limit: 3), .ask)
        if case .full = HallOfFame.ask(nightId: "n", day: "2026-12-18", marks: two, limit: 2) {} else {
            XCTFail("a limit of 2 is full at two")
        }
    }

    func testTheShelfIsNewestFirstAndOnlyWhatYouCanOpen() {
        let marks = [mark("old", "2025-05-01"), mark("new", "2026-12-18"), mark("mid", "2026-06-01")]
        XCTAssertEqual(HallOfFame.shelf(marks).map(\.nightId), ["new", "mid", "old"])
        XCTAssertEqual(HallOfFame.shelf(marks, visible: ["NEW", "old"]).map(\.nightId), ["new", "old"])
        XCTAssertTrue(HallOfFame.shelf([]).isEmpty, "none: no shelf, no empty state")
    }

    // MARK: Who can see whose mark

    private let owner = "owner", me = "me"
    private func person(_ id: String, _ name: String) -> HallOfFamePerson { HallOfFamePerson(userId: id, name: name) }

    func testFriendsAreNamedButNotYouOrTheOwner() {
        let people = [person("owner", "Maya"), person("ME", "Riley"), person("ben", "Ben"), person("jake", "Jake")]
        XCTAssertEqual(HallOfFame.friendsToName(people, ownerId: owner, viewerId: me).map(\.name), ["Ben", "Jake"],
                       "the owner's mark is the orb; yours is \"Yours too\"")
        XCTAssertTrue(HallOfFame.viewerMarked(people, viewerId: "me"))
        XCTAssertFalse(HallOfFame.viewerMarked(people, viewerId: "sam"))
        XCTAssertFalse(HallOfFame.viewerMarked(people, viewerId: nil))
    }

    func testBlockedPeopleAndPeopleWithoutANameAreNeverNamed() {
        let people = [person("ben", "Ben"), person("x", "Xavier"), person("anon", "  "), person("ben", "Ben")]
        XCTAssertEqual(HallOfFame.friendsToName(people, ownerId: owner, viewerId: me, blockedIds: ["X"]).map(\.name),
                       ["Ben"], "blocked either way, no name, or twice: left out")
    }

    func testSignedOutStillLeavesOutTheOwner() {
        let people = [person("owner", "Maya"), person("ben", "Ben")]
        XCTAssertEqual(HallOfFame.friendsToName(people, ownerId: owner, viewerId: nil).map(\.name), ["Ben"])
    }

    // MARK: Copy

    func testTheFriendsLine() {
        XCTAssertNil(HallOfFame.friendsLine([]))
        XCTAssertEqual(HallOfFame.friendsLine(["Ben"]), "Ben put this in their Hall of Fame")
        XCTAssertEqual(HallOfFame.friendsLineParts(["Ben", "Jake"])?.bold, "Ben and Jake", "the names are drawn bold")
        XCTAssertEqual(HallOfFame.friendsLineParts(["Ben", "Jake"])?.rest, " put this in their Hall of Fame")
        XCTAssertEqual(HallOfFame.friendsLine(["Ben", "Jake"]), "Ben and Jake put this in their Hall of Fame")
        XCTAssertEqual(HallOfFame.friendsLine(["Ben", "Jake", "Sam"]), "Ben, Jake and Sam put this in their Hall of Fame")
        XCTAssertEqual(HallOfFame.friendsLine(["Ben", "Jake", "Sam", "Nia"]),
                       "Ben, Jake, Sam and friends put this in their Hall of Fame", "never a number")
        XCTAssertEqual(HallOfFame.friendsLine([" ", "Ben"]), "Ben put this in their Hall of Fame")
        XCTAssertEqual(HallOfFame.ownerLine("Chris"), "In Chris' Hall of Fame")
        XCTAssertEqual(HallOfFame.ownerLine("Maya"), "In Maya's Hall of Fame")
        XCTAssertEqual(HallOfFame.ownerLine(""), "In their Hall of Fame")
    }

    func testTheSendButton() {
        XCTAssertEqual(HallOfFame.sendTitle([]), "Send the card")
        XCTAssertEqual(HallOfFame.sendTitle(["Ben"]), "Send to Ben")
        XCTAssertEqual(HallOfFame.sendTitle(["Ben", "Jake"]), "Send to Ben and Jake")
        XCTAssertEqual(HallOfFame.sendTitle(["Ben", "Jake", "Sam"]), "Send to Ben, Jake and Sam")
        XCTAssertEqual(HallOfFame.sendTitle(["Ben", "Jake", "Sam", "Nia"]), "Send to Ben, Jake, Sam and friends")
        XCTAssertEqual(HallOfFame.shareText(title: "WV Holiday Bar Crawl"), "In my Hall of Fame: WV Holiday Bar Crawl")
        XCTAssertEqual(HallOfFame.shareText(title: " "), "In my Hall of Fame.")
    }

    /// The approved mockup's words, with "Core memory" renamed, and a line that says what it is.
    func testTheAskMatchesTheMockup() {
        XCTAssertEqual(HallOfFame.askTitle, "Hall of Fame?")
        XCTAssertEqual(HallOfFame.askLine, "The year's best nights, on your profile.")
        XCTAssertEqual(HallOfFame.askYes, "Yes")
        XCTAssertEqual(HallOfFame.markedTitle, "Hall of Fame")
        XCTAssertEqual(HallOfFame.markedLine, "On your profile. Tap to undo.")
        XCTAssertEqual(HallOfFame.youToo, "You did too")
        XCTAssertEqual(HallOfFame.shelfDetail, "nights you marked")
    }

    func testTheCopyIsAnHonourNotAChore() {
        XCTAssertEqual(HallOfFame.title, "Hall of Fame")
        XCTAssertEqual(HallOfFame.fullTitle(year: 2026), "Your 2026 Hall of Fame is full")
        // On the card it may only wrap around "Hall of Fame", never inside it or "is full".
        XCTAssertEqual(HallOfFame.fullTitleKeepingPhrases(year: 2026),
                       "Your 2026 Hall\u{00A0}of\u{00A0}Fame is\u{00A0}full")
        XCTAssertEqual(HallOfFame.fullLine(limit: 5), "It keeps 5 nights a year. Swap one out to make room.")
        let all = [HallOfFame.askTitle, HallOfFame.askLine, HallOfFame.askYes, HallOfFame.markedTitle,
                   HallOfFame.markedLine, HallOfFame.undo, HallOfFame.fullLine(), HallOfFame.swapAction,
                   HallOfFame.swapSheetLine(year: 2026), HallOfFame.menuAdd, HallOfFame.menuRemove, HallOfFame.youToo]
        for line in all {
            let lower = line.lowercased()
            for word in ["core memory", "sticker", "crew", "don't miss", "last chance", "hurry", "only you"] {
                XCTAssertFalse(lower.contains(word), "\"\(line)\" says \"\(word)\"")
            }
        }
        XCTAssertEqual(HallOfFame.tileAccessibilityLabel(title: "Halloween", day: "2026-10-31",
                                                         locale: Locale(identifier: "en_US")),
                       "Hall of Fame, \(formatDateLabel("2026-10-31", locale: Locale(identifier: "en_US"))): Halloween")
        XCTAssertEqual(HallOfFame.tileAccessibilityLabel(title: "Halloween", day: ""), "Hall of Fame: Halloween")
    }

    /// The gold seal drops detail as it shrinks: lettering first, then ticks and laurels.
    func testSealDetailBySize() {
        for size in [18.0, 20, 22, 24, 26] { XCTAssertEqual(HallOfFameSeal.detail(size: size), .small, "\(size)") }
        for size in [30.0, 36, 40, HallOfFameSeal.row, HallOfFameSeal.shelf, HallOfFameSeal.friends, HallOfFameSeal.photo,
                     HallOfFameSeal.slot, 72] {
            XCTAssertEqual(HallOfFameSeal.detail(size: size), .full, "\(size)")
        }
    }

    func testEmptySlotRingClearsTheWholeGhostSeal() {
        for size in [HallOfFameSeal.friends, 52, HallOfFameSeal.slot, 72] {
            let inner = HallOfFameSeal.emptyRingDiameter(size: size) - 2 * HallOfFameSeal.emptyRingWidth
            XCTAssertEqual((inner - size * HallOfFameSeal.outerEdge) / 2, HallOfFameSeal.emptyRingGap,
                           accuracy: 0.0001, "\(size)")
        }
    }

    /// The reveal's ask sat under a full-height photo, behind the pinned buttons, so nobody saw it
    /// without scrolling. The photo gives up just enough height.
    func testTheRevealPhotoMakesRoomForTheAsk() {
        // A 6.3" phone: about 613 pt above the buttons, 385 from the photo's bottom to the card's.
        let height = HallOfFameSeal.revealPhotoHeight(viewport: 613, belowPhoto: 385)
        XCTAssertLessThanOrEqual(height + 385 + HallOfFameSeal.revealCardGap, 613)
        XCTAssertEqual(height, 178)
        // Room to spare: the full photo. Not measured, or no card: the full photo.
        XCTAssertEqual(HallOfFameSeal.revealPhotoHeight(viewport: 800, belowPhoto: 385), 318)
        XCTAssertEqual(HallOfFameSeal.revealPhotoHeight(viewport: 0, belowPhoto: 385), 318)
        XCTAssertEqual(HallOfFameSeal.revealPhotoHeight(viewport: 613, belowPhoto: 0), 318)
        // A small phone: the photo stops shrinking, and the page scrolls the rest.
        XCTAssertEqual(HallOfFameSeal.revealPhotoHeight(viewport: 450, belowPhoto: 385), 120)
    }

    /// #396 audit: 8 pt under the card left the marked card's glow cut off in a flat line.
    func testTheRevealLeavesRoomForTheWholeGlow() {
        XCTAssertGreaterThanOrEqual(HallOfFameSeal.revealCardGap,
                                    HallOfFameSeal.markedGlowYDark + 2 * HallOfFameSeal.markedGlowRadiusDark)
        XCTAssertGreaterThanOrEqual(HallOfFameSeal.revealCardGap,
                                    HallOfFameSeal.markedGlowYLight + 2 * HallOfFameSeal.markedGlowRadiusLight)
    }

    /// #396 audit: the moon peeked out under the reveal's photo, like a hidden button.
    func testTheRevealMoonAndItsHaloStayBelowThePhoto() {
        // The photo's bottom is `overlap` below the sky's top.
        XCTAssertGreaterThan(RevealSky.moonTop - RevealSky.moonHalo, RevealSky.overlap)
    }
}
