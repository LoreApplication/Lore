import XCTest
@testable import LoreCore

/// Words on the re-rank sheet (`RerankCopy`, used by RerankView).
/// Before the fix, a stop that had never been ranked was told "Rank this stop again",
/// tagged "re-rank" in the comparisons, and hinted "Close to leave it unranked."
final class RerankCopyTests: XCTestCase {

    // MARK: A stop Edit Night just added (never ranked, can't be closed)

    func testAddedStopIsRankedNotReranked() {
        let c = RerankCopy(isNight: false, firstRank: true, mustRank: true,
                           position: nil, nightTitle: "Tacos night")
        XCTAssertEqual(c.title, "Rank this stop")
        XCTAssertEqual(c.subtitle, "Not ranked yet · from Tacos night")
        XCTAssertEqual(c.newTag, "new")
        XCTAssertEqual(c.hint,
                       "Pick a bucket, then compare it with the others in it. If you didn't mean to add this stop, remove it below.")
    }

    func testNeverRankedCopyNeverSaysAgainOrRerankOrClose() {
        for isNight in [false, true] {
            for mustRank in [false, true] where !(isNight && mustRank) {
                for nightTitle in ["", "Tacos night"] {
                    let c = RerankCopy(isNight: isNight, firstRank: true, mustRank: mustRank,
                                       position: nil, nightTitle: nightTitle)
                    let all = [c.title, c.subtitle, c.hint, c.newTag].joined(separator: " | ")
                    XCTAssertFalse(all.contains("again"), all)
                    XCTAssertFalse(all.lowercased().contains("re-rank"), all)
                    XCTAssertFalse(all.contains("Close"), all)
                    XCTAssertFalse(all.contains("unranked"), all)
                }
            }
        }
    }

    func testNeverRankedStopOpenedByHand() {
        let c = RerankCopy(isNight: false, firstRank: true, mustRank: false,
                           position: nil, nightTitle: "")
        XCTAssertEqual(c.title, "Rank this stop")
        XCTAssertEqual(c.subtitle, "Not ranked yet")
        XCTAssertEqual(c.hint, "Pick a bucket, then compare it with the others in it.")
        XCTAssertEqual(c.newTag, "new")
    }

    func testNeverRankedNight() {
        let c = RerankCopy(isNight: true, firstRank: true, mustRank: false,
                           position: nil, nightTitle: "Tacos night")
        XCTAssertEqual(c.title, "Rank this night")
        XCTAssertEqual(c.subtitle, "Not ranked yet")
        XCTAssertEqual(c.hint, "Pick a bucket, then compare it with the others in it.")
        XCTAssertEqual(c.newTag, "new")
    }

    // MARK: Already ranked (unchanged)

    func testRankedStop() {
        let c = RerankCopy(isNight: false, firstRank: false, mustRank: false,
                           position: "#2 of 5 in Dinner", nightTitle: "Tacos night")
        XCTAssertEqual(c.title, "Re-rank this stop")
        XCTAssertEqual(c.subtitle, "Now #2 of 5 in Dinner · from Tacos night")
        XCTAssertEqual(c.hint,
                       "Pick a bucket, then compare it with the others in it. Close to keep it where it is.")
        XCTAssertEqual(c.newTag, "re-rank")
    }

    func testRankedNightShowsOnlyItsPlace() {
        let c = RerankCopy(isNight: true, firstRank: false, mustRank: false,
                           position: "#3 of 12", nightTitle: "Tacos night")
        XCTAssertEqual(c.title, "Re-rank this night")
        XCTAssertEqual(c.subtitle, "Now #3 of 12")
        XCTAssertEqual(c.hint,
                       "Pick a bucket, then compare it with the others in it. Close to keep it where it is.")
        XCTAssertEqual(c.newTag, "re-rank")
    }

    /// A ranked item that is somehow missing from its list keeps the old wording.
    func testRankedItemWithNoPlaceKeepsTheOldFallback() {
        XCTAssertEqual(RerankCopy(isNight: true, firstRank: false, mustRank: false,
                                  position: nil, nightTitle: "").subtitle, "Rank this night again")
        XCTAssertEqual(RerankCopy(isNight: false, firstRank: false, mustRank: false,
                                  position: nil, nightTitle: "").subtitle, "Rank this stop again")
    }
}
