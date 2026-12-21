import XCTest
@testable import LoreCore

final class WantToTryPhotosTests: XCTestCase {
    func testNightIdsSkipPlacesAndRepeats() {
        XCTAssertEqual(WantToTryPhotos.nightIds(["B2", nil, "a1", "b2", ""]), ["a1", "b2"])
        XCTAssertEqual(WantToTryPhotos.nightIds([nil, nil]), [])
    }

    func testEachNightGetsItsFirstPhoto() {
        let first = WantToTryPhotos.firstPhotos([
            (nightId: "a1", url: "one.jpg"),
            (nightId: "b2", url: ""),
            (nightId: "A1", url: "two.jpg"),
            (nightId: "b2", url: "three.jpg"),
        ])
        XCTAssertEqual(first, ["a1": "one.jpg", "b2": "three.jpg"])
    }

    func testItemPhotoMatchesItsOwnNightOnly() {
        let byNight = ["a1": "one.jpg"]
        XCTAssertEqual(WantToTryPhotos.photo(forNight: "A1", in: byNight), "one.jpg")
        XCTAssertNil(WantToTryPhotos.photo(forNight: "b2", in: byNight))
        XCTAssertNil(WantToTryPhotos.photo(forNight: nil, in: byNight))
    }

    func testAccessibilityLabel() {
        XCTAssertEqual(WantToTryPhotos.accessibilityLabel(name: "Blue Room", meta: "Night · added 2h ago",
                                                          note: "try the patio"),
                       "Blue Room, Night, added 2h ago, Note: try the patio")
        XCTAssertEqual(WantToTryPhotos.accessibilityLabel(name: "Blue Room", meta: "Place", note: ""),
                       "Blue Room, Place")
    }
}
