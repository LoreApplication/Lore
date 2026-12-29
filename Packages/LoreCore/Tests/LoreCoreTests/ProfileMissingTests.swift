import XCTest
@testable import LoreCore

final class ProfileMissingTests: XCTestCase {
    func testItAsksOnlyForWhatIsMissing() {
        XCTAssertNil(ProfileMissing(displayName: "Sam Lee", hasPhoto: true))
        XCTAssertEqual(ProfileMissing(displayName: "Sam Lee", hasPhoto: false)?.title, "Add a photo")
        XCTAssertEqual(ProfileMissing(displayName: "Sam", hasPhoto: true)?.title, "Add your last name")
        for name in ["", "Sam", " Sam  "] {
            XCTAssertEqual(ProfileMissing(displayName: name, hasPhoto: false)?.title, "Add a photo and your last name")
        }
    }
}
