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

    /// The map is the screen's width, and most of it is clear of Apple's marks and the button along its foot.
    func testTheMapHasRoomForItsPinsFoldedAndOpen() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility5] {
            let folded = ListsMapStage.area(width: 402, visible: 700, isOpen: false, at: size)
            let open = ListsMapStage.area(width: 402, visible: 700, isOpen: true, at: size)
            XCTAssertEqual(folded.height, size.isAccessibilitySize ? 240 : 200, "\(size)")
            XCTAssertEqual(open.height, 490, "\(size)")
            XCTAssertEqual(folded.width, 402, "\(size)")
            XCTAssertGreaterThan(folded.height - folded.marks, 100, "\(size)")
        }
    }

    /// Open map keeps clear of Legal and of the lowest pins, at every text size, and is a tap target tall.
    func testTheMapButtonFitsTheRowKeptForIt() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility5] {
            for isOpen in [false, true] {
                let fit = XLLayoutProbe.fittingSize(ListsMapButton(isOpen: isOpen, onTap: {}), width: 300, size: size)
                XCTAssertGreaterThanOrEqual(fit.height, Theme.minTarget, "\(size)")
                XCTAssertLessThanOrEqual(fit.width, 300, "\(size)")
                XCTAssertLessThanOrEqual(fit.height - 6, ListsMapStage.buttonRow(at: size) + CGFloat(ListsMapArea.marksEdge),
                                         "\(size)")
            }
        }
    }

    /// Pins were drawn wider than the room made for them.
    func testAPinIsDrawnAsBigAsTheRoomMadeForIt() {
        for number in [1, 2, 10] {
            let size = XLLayoutProbe.fittingSize(ListsPin(number: number), width: 100, size: .large)
            XCTAssertEqual(size.width, CGFloat(ListsMap.pinSide(number)), accuracy: 0.5, "\(number)")
            XCTAssertEqual(size.height, CGFloat(ListsMap.pinSide(number)), accuracy: 0.5, "\(number)")
        }
    }

    func testTheMapIsItsOwnHeightTheStatusBarsAndTheFades() throws {
        let spot = ListShelfSpot(rank: 1, venueId: "a", name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036)
        let shelf = ListShelf(kind: .bars, spots: [spot])
        for isOpen in [false, true] {
            let area = ListsMapStage.area(width: 402, visible: 700, isOpen: isOpen, at: .large)
            let scene = try XCTUnwrap(ListsMap.scene([shelf], selected: .bars, in: area, above: 62))
            let stage = ListsMapStage(shelf: shelf, scene: scene, area: area, safeTop: 62, isOpen: isOpen,
                                      pinnedId: .constant(nil), onToggle: {})
            XCTAssertEqual(XLLayoutProbe.fittingSize(stage, width: 402, size: .large).height,
                           62 + CGFloat(area.height) + ListsMapStage.fade, accuracy: 0.5)
        }
    }

    /// Tapping a pin fills the line under the map without moving the list.
    func testTheLineUnderTheMapIsAsTallWithAPlaceAsWithout() {
        let spot = ListShelfSpot(rank: 2, venueId: "v", name: "Employees Only")
        func height(_ spot: ListShelfSpot?) -> CGFloat {
            XLLayoutProbe.fittingSize(ListsPlaceLine(spot: spot, lastLine: spot == nil ? nil : "Last there Dec 12", onOpen: { _ in }),
                                      width: 358, size: .large).height
        }
        XCTAssertEqual(height(nil), height(spot), accuracy: 0.5)
    }

    func testARowIsATapTargetTallAndItsNumberOneIsBigger() {
        func height(_ rank: Int) -> CGFloat {
            let spot = ListShelfSpot(rank: rank, venueId: "v", name: "Dante")
            return XLLayoutProbe.fittingSize(ListsMenuRow(spot: spot, scoreText: "9.4"), width: 349, size: .large).height
        }
        XCTAssertGreaterThanOrEqual(height(2), Theme.minTarget)
        XCTAssertGreaterThan(height(1), height(2))
    }

    /// Ben, Dec 27: no dots from the name to the score. The name is at the left, the score at the
    /// right, and nothing between them.
    func testNothingIsDrawnBetweenANameAndItsScore() throws {
        let spot = ListShelfSpot(rank: 2, venueId: "v", name: "Dante")
        let renderer = ImageRenderer(content: ListsMenuRow(spot: spot, scoreText: "9.4").frame(width: 349)
            .environment(\.dynamicTypeSize, .large))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        /// Whether anything is drawn in these columns, above the line under the row.
        func hasInk(_ columns: Range<Int>) -> Bool {
            (0..<(height - 4)).contains { y in columns.contains { x in pixels[(y * width + x) * 4 + 3] > 8 } }
        }
        XCTAssertEqual(width, 349)
        XCTAssertTrue(hasInk(50..<120), "the name")
        XCTAssertFalse(hasInk(140..<300), "no dots")
        XCTAssertTrue(hasInk(315..<349), "the score, at the right")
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

    /// The row's pictures lost their Look Around fallback at 44 pt, where Apple's tag didn't fit. At
    /// their size now it does, at every text size, and the row's name still has room beside three.
    func testALookAroundPictureOnTheRowHasRoomForApplesTag() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility5] {
            let side = ListsSavedCard.stacks(at: size) ? ListsSavedCard.stackedSide : ListsSavedCard.tileSide
            let tag = XLLayoutProbe.fittingSize(ExploreAppleMapsTag.Strip(), width: side, size: size)
            XCTAssertLessThanOrEqual(tag.width, side + 0.5, "\(size)")
            XCTAssertLessThan(tag.height, side / 2, "\(size): the picture still shows")
            // The tag is as wide as the picture even with its words cut off, so measure them too.
            let whole = Text("Apple Maps").scaledFont(size: 10, weight: .semibold).fixedSize()
            XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(whole, width: 500, size: size).width
                                        * ExploreAppleMapsTag.Strip.minimumScale,
                                     side - 2 * ExploreAppleMapsTag.Strip.inset, "\(size): shrunk, never cut off")
        }
        // At the standard size it isn't shrunk to fit.
        let words = Text("Apple Maps").font(.system(size: 10, weight: .semibold)).fixedSize()
        XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(words, width: 500, size: .large).width,
                                 ListsSavedCard.tileSide - 2 * ExploreAppleMapsTag.Strip.inset)

        // The narrowest phone: the card's inside, less the pictures, the two gaps and the arrow.
        let pictures = 3 * ListsSavedCard.tileSide + 2 * ListsSavedCard.tileGap
        let arrow = XLLayoutProbe.fittingSize(ListsChevron(), width: 500, size: .large).width
        let room = 375 - 2 * ListsHomeView.cardEdge - 32 - pictures - 2 * Theme.spaceMD - arrow
        let name = Text("Want to try").font(ListsType.rowTitle).fixedSize()
        XCTAssertLessThanOrEqual(XLLayoutProbe.fittingSize(name, width: 500, size: .large).width, room)
    }

    /// Small pictures are asked for big enough for Explore, which keeps the first one it's given.
    func testASmallPictureIsAskedForBig() {
        XCTAssertEqual(ExploreAppleMapsTag.requestSize(CGSize(width: 64, height: 64), isSmall: true),
                       CGSize(width: 140, height: 140))
        XCTAssertEqual(ExploreAppleMapsTag.requestSize(CGSize(width: 64, height: 64), isSmall: false),
                       CGSize(width: 64, height: 64))
        XCTAssertEqual(ExploreAppleMapsTag.requestSize(.zero, isSmall: true), .zero, "not laid out yet: nothing to ask for")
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
        // Bar Pisellino is on two of its nights.
        let index = PlaceIndex(nights: PlaceNight.own(model.db))
        let visits = index.visits(to: PlaceRef(name: "Bar Pisellino", latitude: 40.7323, longitude: -74.0036))
        XCTAssertEqual(ListPlaceHistory.make(visits)?.nights, 2)
    }

    func testTheLongMenuFixtureFillsTheTopTenAndLeavesTheOtherShelvesAlone() {
        let shelves = ListsShelves.shelves(db: ListsShots.fullDatabase, scores: [:])
        XCTAssertEqual(shelves.map(\.count), [12, 3, 2])
        XCTAssertEqual(shelves[0].topTen.count, 10)
        XCTAssertEqual(shelves[0].seeAllLabel, "See all 12")
        XCTAssertEqual(ListsMap.pins(for: shelves[0]).map(\.number), Array(1...10))
    }

    func testTheScreenshotFixtureUsesOnlyAllowedNames() {
        // Everything in `database`, and the bars added to it.
        let db = ListsShots.fullDatabase
        let words = db.items.values.map(\.name) + db.evenings.values.flatMap { [$0.title, $0.person] }
        for text in words {
            XCTAssertFalse(text.contains("Priya"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("tacos and a long walk"), text)
        }
        XCTAssertEqual(ListsShots.screens, ["lists", "lists-dark", "lists-all", "lists-empty", "lists-bars-only", "lists-ten-dark",
                                            "lists-map", "lists-map-dark", "lists-rerank-dark", "lists-rerank-pick-dark",
                                            "lists-detail-empty-dark", "lists-detail-dark",
                                            "lists-add-places-dark", "lists-want-to-try", "lists-want-to-try-dark"])
    }
    #endif

    /// Bringing places in from Maps never waits for a saved place, a list, or the lists to load.
    func testImportFromMapsIsAlwaysOnLists() throws {
        let none = UserListsModel()
        none.loaded = true
        let failed = UserListsModel()
        failed.loaded = true
        failed.loadError = "Couldn't load your lists. Try again."
        for (what, lists) in [("loading", UserListsModel()), ("none yet", none), ("failed", failed)] {
            var opened = 0
            try ScreenElements.read(UserListsRows(model: lists, onOpen: { _ in }, onNew: {}, onImport: { opened += 1 })) { elements in
                let row = try XCTUnwrap(ScreenElements.button("Import from Maps, Bring your saved places", in: elements),
                                        "\(what): \(ScreenElements.labels(elements))")
                XCTAssertGreaterThanOrEqual(row.accessibilityFrame.height, 44, what)
                _ = row.accessibilityActivate()
            }
            XCTAssertEqual(opened, 1, what)
        }
    }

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
        let host = UIHostingController(rootView: ListsMenu(shelf: shelf, model: model, histories: [:],
                                                                 onOpenSpot: { _ in }, onOpenAll: {})
            .environment(\.dynamicTypeSize, .accessibility3))
        let size = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
        XCTAssertLessThanOrEqual(size.width, width + 0.5)
        XCTAssertGreaterThan(size.height, 100, "the rows wrap instead of being cut to one line")
    }
}
