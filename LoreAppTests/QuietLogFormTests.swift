import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// A quieter New night out (the effortless-logging proposal, B2): the stops hint no longer talks
/// about a star, the optional name sits under the stops with the auto name as its placeholder,
/// each stop has one "Photos" link (no "0/6"), and its time is a pill that opens the stepper.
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

    func testQuietCardsShowATimePillAndOnePhotosLink() throws {
        let quiet = TimelineSection(stops: .constant(stops()), quiet: true).padding()
        try ScreenElements.read(quiet) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertEqual(labels.filter { $0 == "Add photos" }.count, 3, "one Photos link a stop: \(labels)")
            XCTAssertNotNil(ScreenElements.button("Dante time", in: elements), "the time is a button: \(labels)")
            XCTAssertFalse(labels.contains { $0.hasPrefix("Move ") }, "the stepper waits for a tap: \(labels)")
            XCTAssertFalse(labels.contains { $0.hasSuffix("/6") }, "no photo count: \(labels)")
        }
        // Edit night keeps the stepper and the photo row as they were.
        let full = TimelineSection(stops: .constant(stops())).padding()
        try ScreenElements.read(full) { elements in
            let labels = ScreenElements.labels(elements)
            XCTAssertTrue(labels.contains(timeStepLabel(stopName: "Dante", earlier: true)), "\(labels)")
            XCTAssertTrue(labels.contains("0/6"), "\(labels)")
        }
    }

    func testTheNameFieldSitsUnderTheStops() throws {
        var flow = FlowState()
        flow.date = "2026-12-12"
        flow.stops = stops()
        let auth = AuthModel()
        auth.currentUsername = "noah"
        let view = XLLayoutProbe.flowPage(LogNightView(flow: .constant(flow), auth: auth, onClose: {}))
        try ScreenElements.read(view, height: 2_400) { elements in
            let name = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Name the night" },
                                     "\(ScreenElements.labels(elements))")
            let lastStop = try XCTUnwrap(ScreenElements.button("Remove Employees Only", in: elements))
            XCTAssertGreaterThan(name.accessibilityFrame.minY, lastStop.accessibilityFrame.maxY,
                                 "the optional name comes after the stops")
        }
        // Left empty, the night is saved under the name the field shows.
        XCTAssertEqual(autoTitle(date: "2026-12-12", username: "noah"), "Noah's Saturday night")
    }
}
