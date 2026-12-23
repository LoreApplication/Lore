import XCTest
import SwiftUI
import UIKit
import MapKit
import LoreCore
@testable import LoreApp

/// The Lists tab (layout A, behind `LaunchFlags.profileV2`) on the app side: the layout switches
/// at accessibility sizes, the screenshot fixture, and a card laid out at XL text. The shelf
/// logic itself is LoreCore's (ListsShelvesTests).
@MainActor
final class ListsHomeTests: XCTestCase {

    func testShelvesStackAtAccessibilitySizes() {
        XCTAssertFalse(ListsHomeView.shelvesStack(at: .large))
        XCTAssertFalse(ListsHomeView.shelvesStack(at: .xxxLarge))
        XCTAssertTrue(ListsHomeView.shelvesStack(at: .accessibility1))
        XCTAssertTrue(ListsHomeView.shelvesStack(at: .accessibility5))
    }

    func testTheMapStripGrowsAtAccessibilitySizes() {
        XCTAssertEqual(ListsMapStrip.height(at: .large), 132)
        XCTAssertGreaterThan(ListsMapStrip.height(at: .accessibility3), ListsMapStrip.height(at: .large))
    }

    func testTheMapFramesThePins() {
        let pins = [ListsMapPin(number: 1, venueId: "a", name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036)]
        let region = ListsMapStrip.camera(for: pins).region
        XCTAssertNotNil(region)
        XCTAssertEqual(region?.center.latitude ?? 0, 40.7323, accuracy: 1e-9)
        XCTAssertNil(ListsMapStrip.camera(for: []).region, "no pins: no region (the strip is hidden anyway)")
    }

    #if DEBUG
    func testTheScreenshotFixtureShowsScoresAndEveryShelf() {
        let model = AppModel()
        model.db = ListsShots.database
        XCTAssertTrue(model.stopScoresVisible, "ten ranked stops unlock stop scores")
        let shelves = ListsShelves.shelves(db: model.db, scores: model.venueScores)
        XCTAssertEqual(shelves.map(\.count), [5, 3, 2])
        XCTAssertEqual(shelves[0].preview.map(\.name), ["Bar Pisellino", "Employees Only", "Attaboy"])
        XCTAssertTrue(shelves.flatMap(\.spots).allSatisfy { $0.score != nil })
        XCTAssertEqual(ListsMap.pins(for: shelves[0]).map(\.number), [1, 2, 3, 4, 5])
    }

    func testTheScreenshotFixtureUsesOnlyAllowedNames() {
        let db = ListsShots.database
        let words = db.items.values.map(\.name) + db.evenings.values.flatMap { [$0.title, $0.person] }
        for text in words {
            XCTAssertFalse(text.contains("Priya"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("tacos and a long walk"), text)
        }
        XCTAssertEqual(ListsShots.screens, ["lists", "lists-dark", "lists-all", "lists-empty", "lists-bars-only",
                                            "lists-detail-empty-dark", "lists-detail-dark",
                                            "lists-add-places-dark", "lists-want-to-try", "lists-want-to-try-dark"])
    }
    #endif

    func testACardFitsTheScreenAtXLText() {
        let model = AppModel()
        var db = emptyDatabase()
        let names = ["Double Chicken Please", "Employees Only", "Bar Pisellino"]
        for (i, name) in names.enumerated() {
            let id = "v\(i)"
            db.items[id] = Venue(id: id, name: name, category: .drinks, eveningId: "n", bucket: .loved)
            db.catRanks[.drinks, default: []].append(id)
        }
        model.db = db
        let shelf = ListsShelves.shelf(.bars, db: db, scores: model.venueScores)
        let width: CGFloat = 342
        let host = UIHostingController(rootView: ListShelfCard(shelf: shelf, model: model, onOpen: {})
            .environment(\.dynamicTypeSize, .accessibility3))
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        XCTAssertLessThanOrEqual(size.width, width + 0.5)
        XCTAssertGreaterThan(size.height, 100, "the rows wrap instead of being cut to one line")
    }
}
