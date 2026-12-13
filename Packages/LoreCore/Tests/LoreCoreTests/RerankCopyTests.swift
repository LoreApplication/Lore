import XCTest
@testable import LoreCore

/// Words on the re-rank sheet (`RerankCopy`, used by RerankView). Only nights are ranked now
/// (stops get a star, not a rank), so the sheet has night wording only.
/// Before an earlier fix, an item that had never been ranked was told "Rank this … again",
/// tagged "re-rank" in the comparisons, and hinted "Close to leave it unranked."
final class RerankCopyTests: XCTestCase {

    func testNeverRankedNight() {
        let c = RerankCopy(firstRank: true, position: nil)
        XCTAssertEqual(c.title, "Rank this night")
        XCTAssertEqual(c.subtitle, "Not ranked yet")
        XCTAssertEqual(c.hint, "Pick a bucket, then compare it with the others in it.")
        XCTAssertEqual(c.newTag, "new")
    }

    func testNeverRankedCopyNeverSaysAgainOrRerankOrClose() {
        let c = RerankCopy(firstRank: true, position: nil)
        let all = [c.title, c.subtitle, c.hint, c.newTag].joined(separator: " | ")
        XCTAssertFalse(all.contains("again"), all)
        XCTAssertFalse(all.lowercased().contains("re-rank"), all)
        XCTAssertFalse(all.contains("Close"), all)
        XCTAssertFalse(all.contains("unranked"), all)
    }

    func testRankedNightShowsOnlyItsPlace() {
        let c = RerankCopy(firstRank: false, position: "#3 of 12")
        XCTAssertEqual(c.title, "Re-rank this night")
        XCTAssertEqual(c.subtitle, "Now #3 of 12")
        XCTAssertEqual(c.hint,
                       "Pick a bucket, then compare it with the others in it. Close to keep it where it is.")
        XCTAssertEqual(c.newTag, "re-rank")
    }

    /// A ranked night that is somehow missing from its list keeps the old wording.
    func testRankedNightWithNoPlaceKeepsTheOldFallback() {
        XCTAssertEqual(RerankCopy(firstRank: false, position: nil).subtitle, "Rank this night again")
    }

    /// Stops aren't ranked: no wording on the sheet mentions a stop.
    func testNoWordingMentionsAStop() {
        for firstRank in [true, false] {
            for position in [nil, "#2 of 5"] as [String?] {
                let c = RerankCopy(firstRank: firstRank, position: position)
                let all = [c.title, c.subtitle, c.hint, c.newTag].joined(separator: " | ").lowercased()
                XCTAssertFalse(all.contains("stop"), all)
            }
        }
    }
}
