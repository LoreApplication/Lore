import XCTest
@testable import LoreCore

/// The share card picks its own layout from how many photos are on it. Night mode (Dec 2026)
/// replaced the torn-paper stack / column / scatter with one layout per count: a receipt for no
/// photos, then the main photo alone, with one, two or three smaller photos around it.
final class ShareCardLayoutTests: XCTestCase {

    func testNoPhotosIsTheReceipt() {
        XCTAssertEqual(CardLayout.forPhotoCount(0), .receipt)
    }

    func testOnePhotoIsTheMainPhotoAlone() {
        XCTAssertEqual(CardLayout.forPhotoCount(1), .single)
    }

    func testTwoPhotosIsAPair() {
        XCTAssertEqual(CardLayout.forPhotoCount(2), .pair)
    }

    func testThreePhotosIsATrio() {
        XCTAssertEqual(CardLayout.forPhotoCount(3), .trio)
    }

    func testFourPhotosIsAQuad() {
        XCTAssertEqual(CardLayout.forPhotoCount(4), .quad)
    }

    func testMaxPhotosIsFour() {
        XCTAssertEqual(CardLayout.maxPhotos, 4)
        XCTAssertEqual(CardLayout.forPhotoCount(CardLayout.maxPhotos), .quad)
    }

    /// The card never draws more than `maxPhotos`, but a bigger count still gets a layout.
    func testMoreThanMaxStaysQuad() {
        XCTAssertEqual(CardLayout.forPhotoCount(CardLayout.maxPhotos + 1), .quad)
        XCTAssertEqual(CardLayout.forPhotoCount(100), .quad)
    }

    func testNegativeCountIsTreatedAsNone() {
        XCTAssertEqual(CardLayout.forPhotoCount(-1), .receipt)
    }

    /// Each layout draws exactly the photos it was picked for.
    func testEachLayoutDrawsItsOwnCount() {
        for n in 0...CardLayout.maxPhotos {
            XCTAssertEqual(CardLayout.forPhotoCount(n).photoCount, n)
        }
    }

    /// Every layout is used by some photo count, so none of them is dead code.
    func testEveryLayoutIsReachable() {
        let used = Set((0...CardLayout.maxPhotos).map { CardLayout.forPhotoCount($0) })
        XCTAssertEqual(used.count, CardLayout.allCases.count)
    }
}
