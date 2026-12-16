import XCTest
@testable import LoreCore

/// The share card picks its own layout from how many photos are on it.
final class ShareCardLayoutTests: XCTestCase {

    func testNoPhotosIsStack() {
        XCTAssertEqual(CardLayout.forPhotoCount(0), .stack)
    }

    func testOnePhotoIsStack() {
        XCTAssertEqual(CardLayout.forPhotoCount(1), .stack)
    }

    func testTwoPhotosIsColumn() {
        XCTAssertEqual(CardLayout.forPhotoCount(2), .column)
    }

    func testThreePhotosIsScatter() {
        XCTAssertEqual(CardLayout.forPhotoCount(3), .scatter)
    }

    func testFourPhotosIsScatter() {
        XCTAssertEqual(CardLayout.forPhotoCount(4), .scatter)
    }

    func testMaxPhotosIsScatter() {
        XCTAssertEqual(CardLayout.maxPhotos, 4)
        XCTAssertEqual(CardLayout.forPhotoCount(CardLayout.maxPhotos), .scatter)
    }

    /// The card never draws more than `maxPhotos`, but a bigger count still gets a layout.
    func testMoreThanMaxStaysScatter() {
        XCTAssertEqual(CardLayout.forPhotoCount(CardLayout.maxPhotos + 1), .scatter)
        XCTAssertEqual(CardLayout.forPhotoCount(100), .scatter)
    }

    func testNegativeCountIsTreatedAsNone() {
        XCTAssertEqual(CardLayout.forPhotoCount(-1), .stack)
    }

    /// Every layout is still used by some photo count, so none of them is dead code.
    func testEveryLayoutIsReachable() {
        let used = Set((0...CardLayout.maxPhotos).map { CardLayout.forPhotoCount($0) })
        XCTAssertEqual(used.count, CardLayout.allCases.count)
    }
}
