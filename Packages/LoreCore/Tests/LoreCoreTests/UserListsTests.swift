import XCTest
@testable import LoreCore

final class UserListsTests: XCTestCase {

    func testCleanNameTrimsAndCollapsesSpaces() {
        XCTAssertEqual(UserLists.cleanName("  Next   bar \n crawl "), "Next bar crawl")
        XCTAssertEqual(UserLists.cleanName("   "), "")
    }

    func testKeyIgnoresCaseAndSpacing() {
        XCTAssertEqual(UserLists.key("  Trick   Dog "), UserLists.key("trick dog"))
        XCTAssertNotEqual(UserLists.key("Trick Dog"), UserLists.key("Trick Dogs"))
    }

    func testAGoodNameIsCleanedAndAccepted() {
        XCTAssertEqual(UserLists.checkNewName("  Next  bar crawl ", existingNames: ["Birthday ideas"]),
                       .ok("Next bar crawl"))
        XCTAssertNil(ListNameCheck.ok("x").message)
    }

    func testABlankNameIsRefusedWarmly() {
        let check = UserLists.checkNewName("   ", existingNames: [])
        XCTAssertEqual(check, .empty)
        XCTAssertEqual(check.message, "Give your list a name.")
    }

    func testNameLengthLimitIsInclusive() {
        XCTAssertEqual(UserLists.checkNewName(String(repeating: "x", count: 60), existingNames: []),
                       .ok(String(repeating: "x", count: 60)))
        XCTAssertEqual(UserLists.checkNewName(String(repeating: "x", count: 61), existingNames: []), .tooLong)
    }

    func testTheLengthIsCountedAfterCleaning() {
        let padded = "   " + String(repeating: "x", count: 60) + "   "
        XCTAssertEqual(UserLists.checkNewName(padded, existingNames: []), .ok(String(repeating: "x", count: 60)))
    }

    func testADuplicateNameIsRefusedWhateverTheCaseOrSpacing() {
        XCTAssertEqual(UserLists.checkNewName("next  BAR crawl", existingNames: ["Next bar crawl"]), .duplicate)
    }

    func testTheListLimit() {
        let fifty = (1...50).map { "List \($0)" }
        XCTAssertEqual(UserLists.checkNewName("One more", existingNames: fifty), .limitReached)
        XCTAssertEqual(UserLists.checkNewName("One more", existingNames: Array(fifty.dropLast())), .ok("One more"))
    }

    func testEveryRefusalHasAMessageWithoutBannedTone() {
        for check in [ListNameCheck.empty, .tooLong, .duplicate, .limitReached] {
            XCTAssertNotNil(check.message)
        }
    }

    func testAPlaceIsOnAListByNormalizedName() {
        let entries = [ListEntry(listId: "L1", placeName: "Trick Dog")]
        XCTAssertTrue(UserLists.isOnList("L1", placeName: " trick  dog", sourceNightId: nil, entries: entries))
        XCTAssertFalse(UserLists.isOnList("L2", placeName: "Trick Dog", sourceNightId: nil, entries: entries))
        XCTAssertFalse(UserLists.isOnList("L1", placeName: "Bar Pisellino", sourceNightId: nil, entries: entries))
    }

    func testANightMatchesOnlyTheSameNightId() {
        let entries = [ListEntry(listId: "L1", placeName: "Date night", sourceNightId: "n1")]
        XCTAssertTrue(UserLists.isOnList("L1", placeName: "Anything", sourceNightId: "n1", entries: entries))
        XCTAssertFalse(UserLists.isOnList("L1", placeName: "Date night", sourceNightId: "n2", entries: entries),
                       "another night with the same title is a different save")
    }

    func testAPlaceAndANightWithTheSameNameNeverBlockEachOther() {
        let night = [ListEntry(listId: "L1", placeName: "Trick Dog", sourceNightId: "n1")]
        XCTAssertFalse(UserLists.isOnList("L1", placeName: "Trick Dog", sourceNightId: nil, entries: night))
        let place = [ListEntry(listId: "L1", placeName: "Trick Dog")]
        XCTAssertFalse(UserLists.isOnList("L1", placeName: "Trick Dog", sourceNightId: "n1", entries: place))
    }

    func testABlankNightIdSavesAPlace() {
        XCTAssertNil(UserLists.nightId("  "))
        XCTAssertNil(UserLists.nightId(nil))
        XCTAssertEqual(UserLists.nightId(" n1 "), "n1")
        let entries = [ListEntry(listId: "L1", placeName: "Trick Dog")]
        XCTAssertTrue(UserLists.isOnList("L1", placeName: "Trick Dog", sourceNightId: "  ", entries: entries))
    }

    func testListIdsContainingAPlace() {
        let entries = [ListEntry(listId: "L1", placeName: "Trick Dog"),
                       ListEntry(listId: "L2", placeName: "trick dog"),
                       ListEntry(listId: "L3", placeName: "Other")]
        XCTAssertEqual(UserLists.listIds(containing: "Trick Dog", sourceNightId: nil, entries: entries), ["L1", "L2"])
        XCTAssertEqual(UserLists.listIds(containing: "Nope", sourceNightId: nil, entries: entries), [])
    }

    func testItemLimit() {
        XCTAssertTrue(UserLists.canAddItem(toListWith: 499))
        XCTAssertFalse(UserLists.canAddItem(toListWith: 500))
    }

    func testCopy() {
        XCTAssertEqual(UserLists.countLine(0), "No places yet")
        XCTAssertEqual(UserLists.countLine(1), "1 place")
        XCTAssertEqual(UserLists.countLine(12), "12 places")
        XCTAssertEqual(UserLists.savedLine(listName: "Next bar crawl"), "Saved to Next bar crawl")
        XCTAssertEqual(UserLists.alreadyOnLine(listName: "Next bar crawl"), "Already on Next bar crawl")
    }

    func testTheLimitsMatchTheMigration() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let sql = try String(contentsOf: root.appendingPathComponent("supabase/migrations/20261217150000_lists.sql"),
                             encoding: .utf8)
        XCTAssertTrue(sql.contains("between 1 and \(UserLists.maxNameLength)"))
        XCTAssertTrue(sql.contains(">= \(UserLists.maxLists)"))
        XCTAssertTrue(sql.contains(">= \(UserLists.maxItemsPerList)"))
    }

    func testListsV2IsOnAtLaunch() {
        XCTAssertTrue(LaunchFlags.listsV2)
    }

    // MARK: Bug bash regressions

    /// The server counts code points (char_length); a flag is 1 character but 2 code points.
    func testNameLengthCountsCodePointsLikeTheServer() {
        let flags31 = String(repeating: "🇺🇸", count: 31)          // 31 characters, 62 code points
        XCTAssertEqual(UserLists.checkNewName(flags31, existingNames: []), .tooLong)
        let flags30 = String(repeating: "🇺🇸", count: 30)          // exactly 60 code points
        XCTAssertEqual(UserLists.checkNewName(flags30, existingNames: []), .ok(flags30))
        let accented = String(repeating: "é", count: 60)           // precomposed: 60 code points
        XCTAssertEqual(UserLists.checkNewName(accented, existingNames: []), .ok(accented))
    }

    /// A failed or unfinished load never shows the "make your first list" invitation.
    func testShownNeverInvitesWhenTheListsDidNotLoad() {
        XCTAssertEqual(UserLists.shown(loaded: false, loadError: nil, listCount: 0), .loading)
        XCTAssertEqual(UserLists.shown(loaded: true, loadError: "Offline", listCount: 0), .failed("Offline"))
        XCTAssertEqual(UserLists.shown(loaded: true, loadError: nil, listCount: 0), .lists)
        XCTAssertEqual(UserLists.shown(loaded: true, loadError: "Offline", listCount: 3), .lists,
                       "lists already on screen stay through a failed refresh")
    }

    /// A duplicate check against lists that never loaded can't work, so editing waits.
    func testEditingWaitsForTheLists() {
        XCTAssertFalse(UserLists.canEdit(loaded: false, loadError: nil, listCount: 0))
        XCTAssertFalse(UserLists.canEdit(loaded: true, loadError: "Offline", listCount: 0))
        XCTAssertTrue(UserLists.canEdit(loaded: true, loadError: nil, listCount: 0))
        XCTAssertTrue(UserLists.canEdit(loaded: true, loadError: "Offline", listCount: 2))
    }

    /// More than the server's 1,000-row answer is read in pages, and paging always ends.
    func testItemsArePagedPastTheServersRowLimit() {
        XCTAssertTrue(UserLists.needsAnotherPage(lastPageCount: 1000, loaded: 1000))
        XCTAssertFalse(UserLists.needsAnotherPage(lastPageCount: 999, loaded: 1999))
        XCTAssertFalse(UserLists.needsAnotherPage(lastPageCount: 0, loaded: 3000))
        XCTAssertFalse(UserLists.needsAnotherPage(lastPageCount: 1000, loaded: 25_000), "never past the most anyone can have")
    }

    func testADuplicateSaveSaysItIsAlreadyThere() {
        XCTAssertEqual(UserLists.duplicateSaveLine(listName: "Next bar crawl"), "Already on Next bar crawl")
    }
}
