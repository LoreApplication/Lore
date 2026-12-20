import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression tests for the Explore findings in the #335 screenshot audit (Dec 19).
@MainActor
final class Audit335ExploreTests: XCTestCase {
    private func night(_ id: String, owner: String, _ stops: [(String, Double, Double)]) -> ExploreRoute {
        ExploreRoute(id: id, kind: .friend, nightId: id, ownerId: owner, ownerDisplayName: "\(owner) Doe",
                     title: "Night \(id)", nightDate: "2026-12-17",
                     stops: stops.map {
                         ExploreStop(name: $0.0, coordinate: ExploreCoordinate(latitude: $0.1, longitude: $0.2))
                     })
    }

    private func hex(_ ui: UIColor) -> UInt32 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(ui.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// 184: the raised sheet covered the search bar at large text (it always stopped 72 pt down).
    func testTheRaisedSheetStopsUnderTheSearchBar() {
        XCTAssertEqual(ExploreView.fullHeight(total: 700, topBar: 110), 590, accuracy: 0.01)
        XCTAssertEqual(ExploreView.fullHeight(total: 700, topBar: 0), 628, accuracy: 0.01, "before it's measured")
    }

    /// 192: at large text the half sheet showed no more than the peek did.
    func testHalfIsNeverShorterThanThePeek() {
        for total: CGFloat in [568, 680, 760] {
            let cap = ExploreView.peekCap(total: total, accessibility: true, topBar: 90)
            for fit: CGFloat in [200, 400, 900] {
                let half = ExploreView.halfHeight(total: total, fit: fit, peekCap: cap, accessibility: true)
                XCTAssertGreaterThanOrEqual(half, min(fit, cap))
                XCTAssertLessThanOrEqual(half, ExploreView.fullHeight(total: total, topBar: 90))
            }
        }
        XCTAssertEqual(ExploreView.halfHeight(total: 700, fit: 200, peekCap: 434, accessibility: false), 350,
                       accuracy: 0.01, "half the screen at the standard sizes")
    }

    /// 17 and 185: pins sat behind the status bar and the search bar when the sheet left no map.
    func testPinsShowOnlyWhenTheOpenMapHasRoomForThem() {
        let resting = ExploreView.restingCap(total: 700, accessibility: false, topBar: 70)
        XCTAssertTrue(ExploreView.showsPins(total: 700, sheet: resting, topBar: 70))
        let openNight = ExploreView.peekCap(total: 700, accessibility: false, topBar: 70)
        XCTAssertTrue(ExploreView.showsPins(total: 700, sheet: openNight, topBar: 70))
        let full = ExploreView.fullHeight(total: 700, topBar: 70)
        XCTAssertFalse(ExploreView.showsPins(total: 700, sheet: full, topBar: 70))
    }

    /// The camera follows the sheet's measured height only just after it was sent somewhere, so it
    /// never undoes your own pan.
    func testTheCameraReframesOnlyRightAfterItMoved() {
        XCTAssertTrue(ExploreMapView.reframes(sinceCamera: 0.1))
        XCTAssertFalse(ExploreMapView.reframes(sinceCamera: 5))
        XCTAssertFalse(ExploreMapView.reframes(sinceCamera: Date().timeIntervalSince(.distantPast)))
    }

    /// 182: one night across two areas drew the same face twice, side by side.
    func testANightAcrossTwoAreasHasOneFace() {
        let routes = [night("a", owner: "u1", [("Bar Pisellino", 40.7330, -74.0034), ("Veselka", 40.7290, -73.9871)])]
        let areas = ExploreHighlights.make(routes: routes)
        let faces = ExploreFaceSpot.make(highlights: areas, order: routes)
        XCTAssertEqual(faces.map(\.routeId), ["a"])
    }

    /// 17: an area's name is clear of the face below it, and a light never hides either.
    func testAnAreasNameClearsItsFace() {
        let bottom = ExploreHoodLabelView.offset(aboveFace: true) + ExploreHoodLabelView.height(aboveFace: true) / 2
        XCTAssertLessThanOrEqual(bottom, -ExploreFaceView.diameter / 2)
        XCTAssertEqual(ExploreHoodLabelView.offset(aboveFace: false), 0)
    }

    /// 81: the number on a stop is readable on its circle in both modes.
    func testStopNumbersContrastWithTheirCircles() {
        for dark in [true, false] {
            let ratio = ColorMath.contrastRatio(hex(ExploreStopNumber.textInk(dark)), hex(ExploreInk.route(dark)))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "dark: \(dark)")
        }
    }
}
