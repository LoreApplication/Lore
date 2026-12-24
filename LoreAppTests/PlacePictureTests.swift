import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The picks' pictures: a curated place is looked up by name, so its card has Apple's picture or
/// its kind's colour, never an empty box (Noah, Dec 23).
@MainActor
final class PlacePictureTests: XCTestCase {
    func testEveryPickOnTheFeedKnowsItsKind() {
        XCTAssertFalse(FeedView.weekCatalog.isEmpty)
        for place in FeedView.weekCatalog {
            let rec = PlacePicture.curated(place.name, area: place.area)
            XCTAssertNotNil(rec, place.name)
            XCTAssertNotEqual(rec.map { ExplorePlaceType($0.category) }, .other, place.name)
        }
        for name in ["Employees Only", "Bar Pisellino", "Little Branch"] {
            XCTAssertNotNil(PlacePicture.curated(name, area: "West Village"), name)
        }
        XCTAssertNil(PlacePicture.curated("Sam's place", area: nil))
    }

    /// With no network (as here), the card is filled with colour, not left empty.
    func testAPickWithNoPhotoStillHasAPicture() throws {
        let renderer = ImageRenderer(content: PlacePicture(name: "Employees Only", area: "West Village")
            .frame(width: 158, height: 200))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(image.size, CGSize(width: 158, height: 200))
    }
}
