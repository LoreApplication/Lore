import XCTest
@testable import LoreCore

/// A shared night shows everyone's photos: the original's and its copies' (`tagged_from_night_id`).
final class SharedNightPhotosTests: XCTestCase {
    private func night(_ id: String, from source: String? = nil, onlyMe: Bool = false, _ photos: [String] = []) -> SharedNight {
        SharedNight(id: id, sourceId: source, isPrivate: onlyMe, photos: photos)
    }

    func testACopyWithNoPhotosShowsTheOriginals() {
        let sam = night("sam", ["s1", "s2"]), ava = night("ava", from: "sam")
        XCTAssertEqual(SharedNightPhotos.others(for: [ava], known: [ava, sam]), ["ava": ["s1", "s2"]])
    }

    func testTheOriginalsPhotosThenTheOtherCopiesEachOnce() {
        let sam = night("sam", ["s1", "both"]), ava = night("ava", from: "SAM", ["a1", "both"])
        let jo = night("jo", from: "sam", ["j1", "s1"])
        let all = [ava, jo, sam]
        XCTAssertEqual(SharedNightPhotos.others(for: all, known: all),
                       ["ava": ["s1", "j1"], "jo": ["both", "a1"], "sam": ["a1", "j1"]],
                       "the original's first, and never one the night has itself")
    }

    /// The original can't be read (Only me, a private account, a block): the copy shows just its own,
    /// and nothing from other copies either.
    func testWithoutTheOriginalACopyShowsItsOwnOnly() {
        let ava = night("ava", from: "sam"), jo = night("jo", from: "sam", ["j1"])
        XCTAssertEqual(SharedNightPhotos.others(for: [ava, jo], known: [ava, jo]), [:])
    }

    /// Its owner can read their own Only me night: its photos still stay off a friend's card.
    func testAnOnlyMeNightNeverLendsItsPhotos() {
        let mine = night("mine", onlyMe: true, ["m1"]), ava = night("ava", from: "mine", ["a1"])
        XCTAssertEqual(SharedNightPhotos.others(for: [ava, mine], known: [ava, mine]), [:])
        let sam = night("sam", ["s1"]), myCopy = night("copy", from: "sam", onlyMe: true, ["c1"])
        XCTAssertEqual(SharedNightPhotos.others(for: [sam, myCopy], known: [sam, myCopy]), ["copy": ["s1"]],
                       "an Only me copy sees the others' and gives none")
    }

    func testNightsThatArentSharedAreLeftAlone() {
        let all = [night("a", ["1"]), night("b", ["2"])]
        XCTAssertEqual(SharedNightPhotos.others(for: all, known: all), [:])
        XCTAssertEqual(SharedNightPhotos.others(for: [], known: all), [:])
    }

    /// The same night known twice (on the page, and read again) counts once.
    func testANightKnownTwiceIsOneNight() {
        let sam = night("sam", ["s1"]), ava = night("ava", from: "sam")
        XCTAssertEqual(SharedNightPhotos.others(for: [ava], known: [sam, sam, ava]), ["ava": ["s1"]])
    }

    func testOnlyACopyWithNoPhotosNeedsARequest() {
        XCTAssertEqual(SharedNightPhotos.originalsToLoad(for: [night("sam"), night("ava", from: "x", ["a1"])]), [])
        XCTAssertEqual(SharedNightPhotos.originalsToLoad(for: [night("ava", from: "Sam"), night("jo", from: "sam"),
                                                               night("kai", from: "leo")]), ["sam", "leo"])
    }
}
