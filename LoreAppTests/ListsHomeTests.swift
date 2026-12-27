import XCTest
import SwiftUI
import UIKit
import MapKit
import LoreCore
@testable import LoreApp

/// The Lists tab ("The Menu" in the style of "Map Room", behind `LaunchFlags.profileV2`) on the app
/// side: the layout switches at accessibility sizes, the screenshot fixture, and the menu and the
/// Want to try row laid out at XL text. The shelf logic itself is LoreCore's (ListsShelvesTests).
@MainActor
final class ListsHomeTests: XCTestCase {

    func testScoresGoUnderTheNamesAtAccessibilitySizes() {
        XCTAssertFalse(ListsMenuRow.stacks(at: .large))
        XCTAssertFalse(ListsMenuRow.stacks(at: .xxxLarge))
        XCTAssertTrue(ListsMenuRow.stacks(at: .accessibility1))
        XCTAssertTrue(ListsMenuRow.stacks(at: .accessibility5))
    }

    func testTheMapFramesThePins() throws {
        let pins = [ListsMapPin(number: 1, venueId: "a", name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036)]
        let region = ListsMapStage.camera(for: try XCTUnwrap(ListsMap.region(for: pins))).region
        XCTAssertNotNil(region)
        XCTAssertEqual(region?.center.latitude ?? 0, 40.7323, accuracy: 1e-9)
    }

    /// The panel covers the map's foot by its own corners and no more than the map keeps clear, and
    /// on the smallest phone there's still map between the status bar and Apple's marks.
    func testThePanelLeavesTheMapRoom() {
        XCTAssertGreaterThanOrEqual(ListsMapStage.overlap, ListsType.cardRadius)
        let smallest = CGFloat(ListsMap.height(screen: 568))
        XCTAssertGreaterThan(smallest - 20 - ListsMapStage.overlap - ListsMapStage.marksHeight, 120)
    }

    func testARowIsATapTargetTallAndItsNumberOneIsBigger() {
        func height(_ rank: Int) -> CGFloat {
            let spot = ListShelfSpot(rank: rank, venueId: "v", name: "Dante")
            return XLLayoutProbe.fittingSize(ListsMenuRow(spot: spot, scoreText: "9.4"), width: 349, size: .large).height
        }
        XCTAssertGreaterThanOrEqual(height(2), Theme.minTarget)
        XCTAssertGreaterThan(height(1), height(2))
    }

    func testTheWantToTryRowFitsAtEveryTextSize() {
        let tiles = ["Westlight", "Smalls", "Death & Co"].map {
            ListsSavedTile(id: $0, name: $0, isNight: false, face: PlaceFace(url: nil))
        }
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            for state in [ListsSavedState.filled(18), .failed, .loading, .empty] {
                let row = ListsSavedCard(state: state, tiles: state.count == 18 ? tiles : [], onOpen: {}, onOpenTile: { _ in })
                let fit = XLLayoutProbe.fittingSize(row, width: 363, size: size)
                XCTAssertLessThanOrEqual(fit.width, 363.5, "\(state) at \(size)")
                XCTAssertGreaterThanOrEqual(fit.height, Theme.minTarget, "\(state) at \(size)")
            }
        }
    }

    #if DEBUG
    func testTheScreenshotFixtureShowsScoresAndEveryShelf() {
        let model = AppModel()
        model.db = ListsShots.database
        XCTAssertTrue(model.stopScoresVisible, "ten ranked stops unlock stop scores")
        let shelves = ListsShelves.shelves(db: model.db, scores: model.venueScores)
        XCTAssertEqual(shelves.map(\.count), [5, 3, 2])
        XCTAssertEqual(shelves[0].topTen.map(\.name),
                       ["Bar Pisellino", "Employees Only", "Attaboy", "Dante", "Double Chicken Please"])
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

    func testTheMenuFitsTheScreenAtXLText() {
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
        let host = UIHostingController(rootView: ListsMenu(shelf: shelf, model: model, onOpenSpot: { _ in }, onOpenAll: {})
            .environment(\.dynamicTypeSize, .accessibility3))
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        XCTAssertLessThanOrEqual(size.width, width + 0.5)
        XCTAssertGreaterThan(size.height, 100, "the rows wrap instead of being cut to one line")
    }
}
