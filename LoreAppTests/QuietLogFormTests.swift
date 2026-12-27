import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// A quieter New night out (the effortless-logging proposal, B2): the stops hint no longer talks
/// about a star, the optional name sits under the stops with the auto name standing in,
/// each stop has one "Photos" link (no "0/6"), and its time is a dot on the night from the start.
@MainActor
final class QuietLogFormTests: XCTestCase {

    private func stops() -> [StopDraft] {
        [StopDraft(tmpId: "t1", name: "Dante", category: .dinner, area: "West Village", timeMinutes: 19 * 60),
         StopDraft(tmpId: "t2", name: "Bar Pisellino", category: .drinks, area: "West Village", timeMinutes: 20 * 60 + 30),
         StopDraft(tmpId: "t3", name: "Employees Only", category: .drinks, area: "West Village", timeMinutes: 22 * 60)]
    }

    func testTheStopsHintNoLongerMentionsAStar() {
        XCTAssertEqual(LogNightView.stopsHint, "Add them in the order you went.")
        XCTAssertFalse(LogNightView.stopsHint.contains("Star"))
    }

    func testQuietCardsShowTheTimeAndOnePhotosLink() throws {
        let quiet = TimelineSection(stops: .constant(stops()), quiet: true).padding()
        try ScreenElements.read(quiet) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertEqual(labels.filter { $0 == "Add photos" }.count, 3, "one Photos link a stop: \(labels)")
            // No tap to get to it: the time is one adjustable element a stop, with no − or +.
            let times = elements.filter { $0.accessibilityTraits.contains(.adjustable) }.compactMap(\.accessibilityLabel)
            XCTAssertEqual(times, ["Dante time", "Bar Pisellino time", "Employees Only time"], "\(labels)")
            XCTAssertFalse(labels.contains { $0.hasPrefix("Move ") }, "\(labels)")
            XCTAssertFalse(labels.contains { $0.hasSuffix("/6") }, "no photo count: \(labels)")
        }
        // Edit night has the same time control, and keeps its photo row.
        let full = TimelineSection(stops: .constant(stops())).padding()
        try ScreenElements.read(full) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains("Dante time"), "\(labels)")
            XCTAssertTrue(labels.contains("0/6"), "\(labels)")
        }
    }

    /// The night's name is one quiet line under the stops (Dec 27; it was the headline over the map),
    /// with the auto name standing in for yours. Its suggestions show only while it's being changed.
    func testTheNameIsAQuietLineWithItsChipsWhileNaming() throws {
        var flow = FlowState()
        flow.date = "2026-12-12"
        flow.stops = stops()
        let auth = AuthModel()
        auth.currentUsername = "noah"
        let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: auth, onClose: {}))
        try ScreenElements.onScreen(view, height: 2_400) { root in
            let elements = ScreenElements.elements(in: root)
            let labels = ScreenElements.labels(elements)
            let name = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Name the night" }, "\(labels)")
            let lastStop = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").hasPrefix("Stop 3: Employees Only") },
                                         "\(labels)")
            XCTAssertGreaterThan(name.accessibilityFrame.minY, lastStop.accessibilityFrame.minY, "under the stops")
            XCTAssertFalse(labels.contains("WV Holiday Bar Crawl"), "a chip before anyone's naming: \(labels)")
            let pencil = try XCTUnwrap(ScreenElements.button("Type a name", in: elements), "the pencil: \(labels)")
            root.window?.makeKey()
            XCTAssertTrue(pencil.accessibilityActivate())
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let naming = ScreenElements.labels(ScreenElements.elements(in: root))
            XCTAssertTrue(naming.contains("WV Holiday Bar Crawl"), "a name chip: \(naming)")
        }
        // Nothing picked, the night is saved under the auto name the line shows.
        XCTAssertEqual(autoTitle(date: "2026-12-12", username: "noah"), "Noah's Saturday night")
        XCTAssertEqual(NightNameChips.suggestions(autoName: "Noah's Saturday night", date: flow.date,
                                                  areas: flow.stops.map(\.area),
                                                  categories: flow.stops.map(\.category)).first,
                       "Noah's Saturday night")
    }

    /// Noah, Dec 24: it wasn't clear a night can be named. The field and its pencil are there before
    /// the first stop too, on screen and big enough to tap.
    func testTheNameCanBeTypedBeforeAndAfterTheFirstStop() throws {
        for withStops in [false, true] {
            var flow = FlowState()
            flow.date = "2026-12-12"
            flow.stops = withStops ? stops() : []
            let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}))
            try ScreenElements.read(view) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("Name the night"), "stops: \(withStops): the field: \(labels)")
                let pencil = try XCTUnwrap(ScreenElements.button("Type a name", in: elements), "\(labels)")
                XCTAssertGreaterThanOrEqual(pencil.accessibilityFrame.height, 43.5)
                XCTAssertLessThanOrEqual(pencil.accessibilityFrame.maxX, XLLayoutProbe.phone.width,
                                         "stops: \(withStops): the pencil is off the screen")
            }
        }
    }

    /// A best guess ("Smalls?") never blocks Rank: the screen's button is on with one standing.
    func testABestGuessLeavesRankOn() throws {
        var flow = FlowState()
        flow.date = "2026-12-19"
        var smalls = StopDraft(tmpId: "g1", name: "Smalls", category: .club, timeMinutes: 80)
        smalls.bestGuess = true
        flow.stops = [StopDraft(tmpId: "g0", name: "Bar Pisellino", category: .drinks, timeMinutes: 21 * 60 + 10), smalls]
        let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: AuthModel(), onClose: {}))
        try ScreenElements.read(view) { elements in
            let rank = try XCTUnwrap(ScreenElements.button("Rank this night\u{00A0}→", in: elements),
                                     "\(ScreenElements.labels(elements))")
            XCTAssertFalse(rank.accessibilityTraits.contains(.notEnabled), "Smalls? doesn't hold up Rank")
            XCTAssertTrue(ScreenElements.labels(elements).contains { $0.contains("best guess Smalls") })
        }
    }
}
