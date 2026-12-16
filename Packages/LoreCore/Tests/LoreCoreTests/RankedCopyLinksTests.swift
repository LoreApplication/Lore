import XCTest
@testable import LoreCore

/// "Rank it too" copies come from the server (`nights.tagged_from_night_id`), with the
/// phone's cache only filling the gap while a copy is still saving.
final class RankedCopyLinksTests: XCTestCase {
    private func link(_ id: String, _ from: String?) -> RankedCopyLink {
        RankedCopyLink(nightId: id, taggedFromNightId: from)
    }

    /// Regression: a new device or a reinstall starts with an empty cache. The server's links
    /// must fill it, or "Compare with friends" and "Compare your ranks" never show.
    func testEmptyCacheIsSeededFromServer() {
        let out = refreshedRankedCopies(cached: [:], serverNights: [
            link("MINE-1", nil), link("Copy-A", "Source-A"), link("copy-b", "source-b"),
        ])
        XCTAssertEqual(out, ["source-a": "copy-a", "source-b": "copy-b"])
    }

    func testOldRowsWithNullLinkAddNothing() {
        XCTAssertEqual(refreshedRankedCopies(cached: [:], serverNights: [link("n1", nil), link("n2", "")]), [:])
    }

    func testServerWinsOverAStaleCachedCopy() {
        let out = refreshedRankedCopies(cached: ["source-a": "deleted-copy"],
                                        serverNights: [link("copy-a", "source-a")])
        XCTAssertEqual(out, ["source-a": "copy-a"])
    }

    /// A copy deleted on another device, or one that never saved, is gone from the server.
    func testCachedLinkTheServerDoesNotHaveIsDropped() {
        XCTAssertEqual(refreshedRankedCopies(cached: ["source-a": "copy-a"], serverNights: []), [:])
    }

    /// The original was deleted: the FK sets the copy's link to null, so there's nothing to compare.
    func testCopyWhoseLinkWasClearedIsDropped() {
        XCTAssertEqual(refreshedRankedCopies(cached: ["source-a": "copy-a"],
                                             serverNights: [link("copy-a", nil)]), [:])
    }

    /// A copy saved in this run may be newer than the fetch: keep its link.
    func testCopySavingInThisRunIsKept() {
        let out = refreshedRankedCopies(cached: ["Source-A": "Copy-A"], serverNights: [link("n1", nil)],
                                        keepCopies: ["copy-a"])
        XCTAssertEqual(out, ["source-a": "copy-a"])
    }

    func testDuplicateCopiesPreferTheCachedOneElseTheOldest() {
        let nights = [link("old-copy", "source-a"), link("new-copy", "source-a")]
        XCTAssertEqual(refreshedRankedCopies(cached: [:], serverNights: nights), ["source-a": "old-copy"])
        XCTAssertEqual(refreshedRankedCopies(cached: ["source-a": "new-copy"], serverNights: nights),
                       ["source-a": "new-copy"])
    }

    // MARK: Rank it too

    func testFoundCopyCompares() {
        XCTAssertEqual(rankTooAction(lookup: .found(copyId: "c"), knownCopy: nil), .compare)
    }

    func testNoCopyAnywhereRanks() {
        XCTAssertEqual(rankTooAction(lookup: .notFound, knownCopy: nil), .rank)
    }

    /// Regression: a failed compare_night used to fall through to a new ranking, which could
    /// duplicate a copy that already exists on the server.
    func testFailedLookupWithNoKnownCopyDoesNotRank() {
        XCTAssertEqual(rankTooAction(lookup: .failed, knownCopy: nil), .cantCheck)
        XCTAssertEqual(rankTooCantCheckMessage, "Couldn't check if you've ranked this yet. Try again.")
    }

    func testFailedLookupWithAKnownCopyCompares() {
        XCTAssertEqual(rankTooAction(lookup: .failed, knownCopy: "copy-a"), .compare)
    }

    /// A copy still saving isn't on the server yet; opening a new ranking would duplicate it.
    func testNotFoundButKnownLocallyCompares() {
        XCTAssertEqual(rankTooAction(lookup: .notFound, knownCopy: "copy-a"), .compare)
    }
}
