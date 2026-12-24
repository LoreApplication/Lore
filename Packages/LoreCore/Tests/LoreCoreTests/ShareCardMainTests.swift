import XCTest
@testable import LoreCore

/// Bug 7's last gaps: the share editor keeps the night's cover as its Main photo. The cover keeps
/// slot 1 while it downloads (gap 2), an arrow into slot 1 saves the new cover (gap 4), and the
/// covers the server confirmed are kept on the phone for offline Share (gap 3).
final class ShareCardMainTests: XCTestCase {

    // MARK: Gap 2: a cover that didn't download keeps slot 1

    func testTheCoverStaysACandidateWhenItDidntDownload() {
        let urls = ["a", "b", "cover", "d"]
        XCTAssertEqual(ShareCardMain.startingCandidates(urls: urls, loaded: ["a", "b", "d"], cover: "cover"),
                       ["a", "b", "cover", "d"], "the cover is kept, so it still starts as Main")
    }

    func testOtherPhotosThatDidntDownloadStayOff() {
        let urls = ["a", "b", "cover", "d"]
        XCTAssertEqual(ShareCardMain.startingCandidates(urls: urls, loaded: ["a", "cover"], cover: "cover"),
                       ["a", "cover"])
        XCTAssertEqual(ShareCardMain.startingCandidates(urls: urls, loaded: ["a"], cover: nil), ["a"],
                       "no cover: only what downloaded, as before")
    }

    func testACoverThatIsntOneOfTheNightsPhotosIsntAdded() {
        XCTAssertEqual(ShareCardMain.startingCandidates(urls: ["a"], loaded: ["a"], cover: "gone"), ["a"])
    }

    func testShareWaitsWhileTheMainHasNoImage() {
        XCTAssertTrue(ShareCardMain.mainIsWaiting(main: "cover", loaded: ["a", "b"]))
        XCTAssertFalse(ShareCardMain.mainIsWaiting(main: "cover", loaded: ["a", "cover"]),
                       "once the cover arrives, Share is back on")
        XCTAssertFalse(ShareCardMain.mainIsWaiting(main: nil, loaded: []), "an empty card doesn't wait")
    }

    func testTheCoverIsTriedAgainSoonThenEveryTenSeconds() {
        XCTAssertEqual((0..<7).map(ShareCardMain.coverRetryDelay(attempt:)), [1, 2, 4, 8, 10, 10, 10])
        XCTAssertEqual(ShareCardMain.coverRetryDelay(attempt: -1), 10)
    }

    // MARK: Gap 4: a photo moved into slot 1 is the new Main

    func testAPhotoMovedIntoSlotOneIsTheNewMain() {
        XCTAssertEqual(ShareCardMain.newMain(before: "a", after: "b"), "b")
    }

    func testSlotOneUnchangedIsNoNewMain() {
        XCTAssertNil(ShareCardMain.newMain(before: "a", after: "a"), "a move between slots 2 to 4")
        XCTAssertNil(ShareCardMain.newMain(before: "a", after: nil), "an empty card")
    }

    func testTheFirstPhotoOnAnEmptyCardIsANewMain() {
        XCTAssertEqual(ShareCardMain.newMain(before: nil, after: "a"), "a")
    }

    // MARK: Gap 3: confirmed covers, kept across launches

    private let night = "0de00000-0000-4000-8000-0000000000a1"
    private let other = "0de00000-0000-4000-8000-0000000000a2"
    private let p1 = "0de00000-0000-4000-8000-0000000000d1"
    private let p2 = "0de00000-0000-4000-8000-0000000000d2"
    private let p3 = "0de00000-0000-4000-8000-0000000000d3"

    func testALoadedCoverIsConfirmed() {
        var choices = CoverChoices()
        choices.merge([night.uppercased(): p1.uppercased()], for: [night, other])
        XCTAssertEqual(choices.confirmed, [night: p1], "lowercased; a night with no cover has none")
    }

    func testASavedTapIsConfirmedAndAFailedOneIsNot() {
        var choices = CoverChoices()
        choices.merge([night: p1], for: [night])

        let failed = choices.begin(nightId: night, photoId: p2)!
        XCTAssertEqual(choices.confirmed[night], p1, "a tap in flight isn't confirmed")
        choices.finish(failed, saved: false)
        XCTAssertEqual(choices.chosen(for: night), p1)
        XCTAssertEqual(choices.confirmed[night], p1, "a rolled-back tap is never kept")

        let saved = choices.begin(nightId: night, photoId: p3)!
        choices.finish(saved, saved: true)
        XCTAssertEqual(choices.confirmed[night], p3)
    }

    func testAnOlderSaveAnsweredLateDoesntReplaceANewerOne() {
        var choices = CoverChoices()
        let first = choices.begin(nightId: night, photoId: p1)!
        let second = choices.begin(nightId: night, photoId: p2)!
        choices.finish(second, saved: true)
        choices.finish(first, saved: true)
        XCTAssertEqual(choices.confirmed[night], p2)
        XCTAssertEqual(choices.chosen(for: night), p2)
    }

    func testATapThatSavesAfterALoadStillCounts() {
        var choices = CoverChoices()
        let tap = choices.begin(nightId: night, photoId: p2)!
        // A load that started before the tap answers first, without it.
        choices.merge([night: p1], for: [night])
        XCTAssertEqual(choices.chosen(for: night), p2, "the tap keeps showing")
        choices.finish(tap, saved: true)
        XCTAssertEqual(choices.confirmed[night], p2)
    }

    func testATapOnAnotherNightDoesntBlockThisOne() {
        var choices = CoverChoices()
        let mine = choices.begin(nightId: night, photoId: p2)!
        _ = choices.begin(nightId: other, photoId: p3)
        choices.merge([:], for: [night])
        choices.finish(mine, saved: true)
        XCTAssertEqual(choices.confirmed[night], p2)
    }

    func testKeptCoversShowAgainAfterARelaunch() {
        let restored = CoverChoices(saved: [night.uppercased(): p2.uppercased(), "": p1])
        XCTAssertEqual(restored.chosen(for: night), p2)
        XCTAssertEqual(restored.confirmed, [night: p2], "blank ids are dropped")
    }

    func testSavedCoversRoundTripForTheSameUserOnly() throws {
        let saved = SavedCovers(userId: "User-1", covers: [night: p2])
        let decoded = try XCTUnwrap(SavedCovers.decode(saved.encoded()))
        XCTAssertEqual(decoded, saved)
        XCTAssertEqual(decoded.covers(for: "user-1"), [night: p2], "ids compare without case")
        XCTAssertEqual(decoded.covers(for: "user-2"), [:], "another account sees none")
        XCTAssertEqual(decoded.covers(for: nil), [:], "signed out sees none")
    }

    func testUnreadableSavedCoversAreIgnored() {
        XCTAssertNil(SavedCovers.decode(nil))
        XCTAssertNil(SavedCovers.decode(Data("not json".utf8)))
    }

    /// Share used to work while the photos were still coming, and sent the card with none.
    func testShareWaitsForTheCardsPhotoWhilePhotosLoad() {
        func waits(_ loading: Bool, off: Bool = false, main: String?, loaded: Set<String> = []) -> Bool {
            ShareCardMain.photosAreComing(loading: loading, leftOff: off, main: main, loaded: loaded)
        }
        XCTAssertTrue(waits(true, main: nil))
        XCTAssertTrue(waits(true, main: "cover", loaded: ["other"]))
        XCTAssertFalse(waits(true, main: "cover", loaded: ["cover"]), "the prints aren't waited for")
        XCTAssertFalse(waits(true, off: true, main: nil), "taken off: the card has no photo on purpose")
        XCTAssertFalse(waits(false, main: nil))
    }

    func testTheWayOutIsOneThatWorks() {
        XCTAssertEqual(ShareCardMain.wayOut(hasOthers: true), "Or tap another photo to use that one.")
        XCTAssertEqual(ShareCardMain.wayOut(hasOthers: false), "Or tap the photo below to share without it.")
    }
}
