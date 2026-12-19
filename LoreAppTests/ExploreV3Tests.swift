import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Explore v3 on the app side: the low resting sheet, the live line, the faces on the city map,
/// the glows in focus, the place-type colours, and the feed's photos leading Explore's cards.
/// Offline: no MapKit lookups (Look Around is off under tests).
@MainActor
final class ExploreV3Tests: XCTestCase {
    private func c(_ lat: Double, _ lng: Double) -> ExploreCoordinate { ExploreCoordinate(latitude: lat, longitude: lng) }

    private func night(_ id: String, owner: String?, kind: ExploreRouteKind = .friend,
                       _ stops: [(String, Double, Double)]) -> ExploreRoute {
        ExploreRoute(id: id, kind: kind, nightId: id, ownerId: owner, ownerDisplayName: owner.map { "\($0) Doe" },
                     title: "Night \(id)", nightDate: "2026-12-17",
                     stops: stops.map { ExploreStop(name: $0.0, coordinate: c($0.1, $0.2)) })
    }

    // MARK: The resting sheet

    /// Noah, Dec 18: bottom bars covered half the map. At rest the sheet takes about 30%.
    func testTheRestingSheetCoversAtMostAboutAThirdOfTheMap() {
        for total: CGFloat in [568, 710, 852, 932] {
            XCTAssertLessThanOrEqual(ExploreView.restingCap(total: total, accessibility: false, topBar: 70),
                                     total * 0.30 + 0.01)
        }
        // At the accessibility sizes the words win: it may grow as the focus card can.
        XCTAssertEqual(ExploreView.restingCap(total: 710, accessibility: true, topBar: 70),
                       ExploreView.peekCap(total: 710, accessibility: true, topBar: 70), accuracy: 0.01)
        XCTAssertLessThanOrEqual(ExploreView.restingShare, 0.3)
    }

    func testTheLiveLineRotatesThroughTheTrendsOnce() {
        XCTAssertEqual(ExploreLiveLine.lines(peek: "Your people's latest nights", trends: []),
                       ["Your people's latest nights"])
        XCTAssertEqual(ExploreLiveLine.lines(peek: "A", trends: ["Rooftops are up this week", "A", "B", "C"]),
                       ["A", "Rooftops are up this week"], "at most two trends, no repeats")
    }

    func testPopularIsNamedForTheWindow() {
        XCTAssertEqual(ExploreListOrder.popularTitle(.tonight), "Popular tonight")
        XCTAssertEqual(ExploreListOrder.popularTitle(.weekend), "Popular this weekend")
        XCTAssertEqual(ExploreListOrder.popularTitle(.month), "Popular this month")
    }

    // MARK: The city map

    func testFacesSitAtPostedNightsOnePerAreaAtMostFour() {
        let routes = [
            night("a", owner: "u1", [("Death & Co", 40.7259, -73.9846)]),
            night("b", owner: "u2", [("Veselka", 40.7290, -73.9871)]),
            night("c", owner: "u3", [("Bar Pisellino", 40.7330, -74.0034)]),
            night("p", owner: nil, kind: .pick, [("Lilia", 40.7176, -73.9524)]),
            night("m", owner: nil, kind: .mine, [("Westlight", 40.7221, -73.9573)]),
        ]
        let hs = ExploreHighlights.make(routes: routes)
        let faces = ExploreFaceSpot.make(highlights: hs, order: routes)
        XCTAssertEqual(faces.map(\.routeId), ["a", "c"], "one face per area; your own nights and Picks have none")
        XCTAssertTrue(faces[0].stacked, "two of your people posted in the East Village: a second ring, no count")
        XCTAssertFalse(faces[1].stacked)
        XCTAssertEqual(faces[0].coordinate, c(40.7259, -73.9846), "at the posted night's stop")
        XCTAssertEqual(faces[0].initial, "U")

        var many: [ExploreRoute] = []
        for (i, hood) in ExploreNeighbourhoods.newYork.prefix(8).enumerated() {
            many.append(night("n\(i)", owner: "u\(i)", [(hood.name, hood.center.latitude, hood.center.longitude)]))
        }
        XCTAssertEqual(ExploreFaceSpot.make(highlights: ExploreHighlights.make(routes: many), order: many).count, 4)
    }

    func testInFocusOnlyTheOpenAreaGlowsFaintly() {
        XCTAssertEqual(ExploreMapView.glowAlpha(highlight: "hood:SoHo", focus: nil), 1)
        let focus = ExploreMapFocus(areaId: "hood:SoHo", center: c(40.7235, -74.0005), radiusMeters: 900, venues: [])
        XCTAssertEqual(ExploreMapView.glowAlpha(highlight: "hood:SoHo", focus: focus) ?? 0, 0.35, accuracy: 0.001)
        XCTAssertNil(ExploreMapView.glowAlpha(highlight: "hood:Chelsea", focus: focus))
    }

    func testEachPlaceTypeHasItsOwnColourAndAReadableGlyph() {
        let colours = ExplorePlaceType.allCases.map { ExploreInk.place($0).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)) }
        XCTAssertEqual(Set(colours.map { $0.description }).count, ExplorePlaceType.allCases.count)
        for type in ExplorePlaceType.allCases {
            XCTAssertNotNil(UIImage(systemName: type.symbolName), "\(type): \(type.symbolName)")
        }
        XCTAssertEqual(ExploreInk.placeGlyph(.coffee), ExploreInk.ink, "dark ink on yellow")
        XCTAssertEqual(ExploreInk.placeGlyph(.cocktailBar), .white)
    }

    // MARK: Photos

    func testTheFeedsPhotosLeadExploresCards() {
        let index = ExplorePhotoIndex()
        let nightId = "5f0e8c2a-3b1d-4c8e-9f7a-2d6b1e4c9a01"
        var post = FeedPost(id: nightId, who: "sam", initials: "S", when: "2h", title: "WV Holiday Bar Crawl", person: "",
                            score: 9,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false,
                                             repeatCount: 1, photoURLs: ["https://example.test/dante.jpg"])],
                            photoURLs: ["https://example.test/crowd.jpg"], rankContext: "", comments: 0)
        post.nightId = nightId
        index.record([post])
        XCTAssertEqual(index.cover(nightId: nightId.uppercased()), "https://example.test/dante.jpg")
        XCTAssertNil(index.cover(nightId: "another"))
        XCTAssertNil(index.cover(nightId: nil))

        // The night's photos were removed: Explore stops leading with them.
        post.stops[0].photoURLs = []
        post.photoURLs = []
        index.record([post])
        XCTAssertNil(index.cover(nightId: nightId))
        index.record([post])
        index.clear()
        XCTAssertTrue(index.photos.isEmpty)
    }

    func testLookAroundIsOffUnderTestsAndKeyedByPlaceAndSize() async {
        XCTAssertFalse(ExploreLookAround.isEnabled, "no Apple Maps requests from tests")
        let image = await ExploreLookAround.shared.image(c(40.7330, -74.0034), size: CGSize(width: 100, height: 100),
                                                         dark: true)
        XCTAssertNil(image)
        let a = ExploreLookAround.key(c(40.73301, -74.00341), size: CGSize(width: 104, height: 104), dark: true)
        XCTAssertEqual(a, ExploreLookAround.key(c(40.73304, -74.00339), size: CGSize(width: 104, height: 104), dark: true))
        XCTAssertNotEqual(a, ExploreLookAround.key(c(40.73301, -74.00341), size: CGSize(width: 104, height: 104), dark: false))
    }

    func testNewHereShelvesComeFromTheBundledList() {
        let model = ExploreModel()
        XCTAssertFalse(model.recommendations.all.isEmpty)
        XCTAssertFalse(ExploreShelves.make(catalog: model.recommendations, area: nil).isEmpty)
    }
}
