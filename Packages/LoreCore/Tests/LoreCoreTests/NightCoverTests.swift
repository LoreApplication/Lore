import XCTest
@testable import LoreCore

/// The night's cover photo: the chosen photo, else the starred stop's first photo, else the
/// night's first photo; only the owner can choose; a tap shows at once and is taken back if the
/// save fails.
final class NightCoverTests: XCTestCase {

    private let a = NightPhotoRef(id: "P-A", url: "a.jpg", stopId: "s1")
    private let b = NightPhotoRef(id: "p-b", url: "b.jpg", stopId: "s2")
    private let c = NightPhotoRef(id: "p-c", url: "c.jpg", stopId: "s2")
    private let d = NightPhotoRef(id: "p-d", url: "d.jpg", stopId: nil)
    private var photos: [NightPhotoRef] { [a, b, c, d] }

    // MARK: The rule

    func testNoPhotosHasNoCover() {
        XCTAssertNil(NightCover.index(in: [], chosen: "p-b", starredStopIds: ["s2"]))
        XCTAssertNil(NightCover.cover(in: [], chosen: nil, starredStopIds: []))
        XCTAssertEqual(NightCover.coverFirst([], chosen: nil, starredStopIds: []), [])
    }

    func testUnsetWithNoStarredStopIsTheFirstPhoto() {
        XCTAssertEqual(NightCover.cover(in: photos, chosen: nil, starredStopIds: []), a)
    }

    func testUnsetUsesTheStarredStopsFirstPhoto() {
        XCTAssertEqual(NightCover.cover(in: photos, chosen: nil, starredStopIds: ["s2"]), b,
                       "the first photo of the starred stop, not the night's first photo")
    }

    func testStarredStopWithoutPhotosFallsToTheNextStarredThenTheFirst() {
        XCTAssertEqual(NightCover.cover(in: photos, chosen: nil, starredStopIds: ["s9", "S2"]), b,
                       "a starred stop with no photos is skipped; ids match in any case")
        XCTAssertEqual(NightCover.cover(in: photos, chosen: nil, starredStopIds: ["s9"]), a)
    }

    func testChosenBeatsTheStarredStop() {
        XCTAssertEqual(NightCover.cover(in: photos, chosen: "p-d", starredStopIds: ["s2"]), d)
        XCTAssertEqual(NightCover.cover(in: photos, chosen: "p-a", starredStopIds: ["s2"]), a,
                       "the chosen id matches whatever its case")
    }

    func testADeletedChosenPhotoFallsBackToTheDefault() {
        let left = [a, c, d]  // b, the chosen cover, was deleted
        XCTAssertEqual(NightCover.cover(in: left, chosen: "p-b", starredStopIds: ["s2"]), c,
                       "falls back to the starred stop's first remaining photo")
        XCTAssertEqual(NightCover.cover(in: [d], chosen: "p-b", starredStopIds: ["s2"]), d,
                       "and then to the night's first photo")
    }

    func testPhotosWithoutIdsStillGetTheDefault() {
        let noIds = [NightPhotoRef(id: nil, url: "x.jpg"), NightPhotoRef(id: nil, url: "y.jpg")]
        XCTAssertEqual(NightCover.cover(in: noIds, chosen: "p-b", starredStopIds: [])?.url, "x.jpg")
        XCTAssertFalse(NightCover.isCover(nil, in: noIds, chosen: nil, starredStopIds: []),
                       "a photo with no id can't be marked as the cover")
    }

    // MARK: A cover that's shared without a look (`sharedCover`)

    func testASharedCoverIsNeverFromSomeonesPlaceWhileThereIsAnother() {
        XCTAssertEqual(NightCover.sharedCover(in: photos, chosen: nil, starredStopIds: ["s1"], privateStopIds: ["S1"]), b,
                       "the starred stop is someone's place, so the next photo leads")
        XCTAssertEqual(NightCover.sharedCover(in: [d, b], chosen: nil, starredStopIds: [], privateStopIds: ["s1"]), b,
                       "a photo tied to no stop could be from there")
    }

    func testASharedCoverKeepsTheChosenPhotoAndTheUsualDefault() {
        XCTAssertEqual(NightCover.sharedCover(in: photos, chosen: "p-a", starredStopIds: [], privateStopIds: ["s1"]), a,
                       "a photo its owner chose stays the cover")
        XCTAssertEqual(NightCover.sharedCover(in: photos, chosen: nil, starredStopIds: ["s2"], privateStopIds: []), b)
        XCTAssertEqual(NightCover.sharedCover(in: [a, d], chosen: nil, starredStopIds: [], privateStopIds: ["s1"]), a,
                       "nothing else to show")
        XCTAssertNil(NightCover.sharedCover(in: [], chosen: nil, starredStopIds: [], privateStopIds: ["s1"]))
    }

    func testCoverFirstMovesOnlyTheCover() {
        XCTAssertEqual(NightCover.coverFirst(photos, chosen: "p-c", starredStopIds: []).map(\.url),
                       ["c.jpg", "a.jpg", "b.jpg", "d.jpg"])
        XCTAssertEqual(NightCover.coverFirst(photos, chosen: nil, starredStopIds: []), photos,
                       "unset with no starred stop: today's order")
    }

    func testLeadingMovesTheCoverToTheFrontOfAStrip() {
        XCTAssertEqual(NightCover.leading("c.jpg", in: ["b.jpg", "c.jpg"]), ["c.jpg", "b.jpg"])
        XCTAssertEqual(NightCover.leading("a.jpg", in: ["b.jpg", "c.jpg"]), ["b.jpg", "c.jpg"],
                       "a strip without the cover is left alone")
        XCTAssertEqual(NightCover.leading(nil, in: ["b.jpg"]), ["b.jpg"])
    }

    func testIsCoverFollowsTheDefaultAndTheChoice() {
        XCTAssertTrue(NightCover.isCover("p-b", in: photos, chosen: nil, starredStopIds: ["s2"]))
        XCTAssertFalse(NightCover.isCover("p-a", in: photos, chosen: nil, starredStopIds: ["s2"]))
        XCTAssertTrue(NightCover.isCover("P-D", in: photos, chosen: "p-d", starredStopIds: ["s2"]))
    }

    // MARK: Who can set it

    func testOnlyTheOwnerCanSetTheCover() {
        XCTAssertTrue(NightCover.canSetCover(viewerId: "ABC", ownerId: "abc"))
        XCTAssertFalse(NightCover.canSetCover(viewerId: "abc", ownerId: "def"), "not your night")
        XCTAssertFalse(NightCover.canSetCover(viewerId: nil, ownerId: "abc"), "signed out")
        XCTAssertFalse(NightCover.canSetCover(viewerId: "abc", ownerId: nil), "owner unknown")
        XCTAssertFalse(NightCover.canSetCover(viewerId: " ", ownerId: " "), "blank ids are not a match")
    }

    // MARK: Choosing (optimistic)

    func testATapShowsAtOnceAndStaysWhenSaved() throws {
        var choices = CoverChoices()
        let edit = try XCTUnwrap(choices.begin(nightId: "N1", photoId: "p-c"))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-c")
        XCTAssertTrue(choices.isSaving("n1"))
        XCTAssertFalse(choices.finish(edit, saved: true))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-c")
        XCTAssertFalse(choices.isSaving("n1"))
    }

    func testAFailedSaveRollsBack() throws {
        var choices = CoverChoices()
        choices.merge(["n1": "p-a"], for: ["n1"])
        let edit = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        XCTAssertTrue(choices.finish(edit, saved: false))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-a", "back to the cover it had")

        let unset = try XCTUnwrap(choices.begin(nightId: "n2", photoId: "p-b"))
        XCTAssertTrue(choices.finish(unset, saved: false))
        XCTAssertNil(choices.chosen(for: "n2"), "back to the default rule")
    }

    func testAnOlderFailureDoesNotUndoANewerTap() throws {
        var choices = CoverChoices()
        let first = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-b"))
        let second = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        XCTAssertFalse(choices.finish(first, saved: false))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-c")
        XCTAssertFalse(choices.finish(second, saved: true))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-c")
    }

    /// Two quick taps, both lost: the first one's cover never saved either, so it can't come back.
    func testTwoFailedTapsGoBackToTheSavedCover() throws {
        var choices = CoverChoices(saved: ["n1": "p-a"])
        let first = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-b"))
        let second = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        XCTAssertFalse(choices.finish(first, saved: false))
        XCTAssertTrue(choices.finish(second, saved: false))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-a")
    }

    /// The newer tap failed first, then the older one's save came back: that is the cover now.
    func testAnOlderSaveAnsweredAfterTheNewerTapFailedShows() throws {
        var choices = CoverChoices(saved: ["n1": "p-a"])
        let first = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-b"))
        let second = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        XCTAssertTrue(choices.finish(second, saved: false))
        XCTAssertFalse(choices.finish(first, saved: true))
        XCTAssertEqual(choices.chosen(for: "n1"), "p-b")
        XCTAssertEqual(choices.confirmed["n1"], "p-b")
    }

    func testALoadDoesNotOverwriteATapInFlight() throws {
        var choices = CoverChoices()
        let edit = try XCTUnwrap(choices.begin(nightId: "n1", photoId: "p-c"))
        choices.merge(["n1": "p-a", "n2": "P-B"], for: ["n1", "n2"])
        XCTAssertEqual(choices.chosen(for: "n1"), "p-c")
        XCTAssertEqual(choices.chosen(for: "n2"), "p-b")
        choices.finish(edit, saved: true)
        choices.merge([:], for: ["n2"])
        XCTAssertNil(choices.chosen(for: "n2"), "a night the server has no cover for is unset")
        XCTAssertEqual(choices.chosen(for: "n1"), "p-c", "nights outside the load are untouched")
    }

    func testBlankIdsAreNotATap() {
        var choices = CoverChoices()
        XCTAssertNil(choices.begin(nightId: "", photoId: "p-a"))
        XCTAssertNil(choices.begin(nightId: "n1", photoId: " "))
        XCTAssertEqual(choices, CoverChoices())
    }
}
