import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// A stop's time is a dot dragged along the night (`TimeStepper`, `LogNightRibbon`).
@MainActor
final class NightTrackAppTests: XCTestCase {
    private func stop(_ id: String, _ name: String, _ minutes: Int) -> StopDraft {
        StopDraft(tmpId: id, name: name, category: .drinks, timeMinutes: minutes)
    }

    private final class Box {
        var minutes: Int
        var stops: [StopDraft] = []
        init(_ minutes: Int) { self.minutes = minutes }
    }

    /// A drag up or down the page scrolls it, and one along the night moves the dot.
    func testOnlyASidewaysDragIsTheTracks() {
        XCTAssertTrue(NightTrackTouch.isSideways(CGPoint(x: 11, y: 4)))
        XCTAssertTrue(NightTrackTouch.isSideways(CGPoint(x: -11, y: 4)))
        XCTAssertFalse(NightTrackTouch.isSideways(CGPoint(x: 4, y: -11)))
        XCTAssertFalse(NightTrackTouch.isSideways(CGPoint(x: 8, y: 8)))
    }

    func testVoiceOverMovesTheTimeAQuarterHour() throws {
        let box = Box(23 * 60 + 50)
        let view = TimeStepper(minutes: Binding(get: { box.minutes }, set: { box.minutes = $0 }), stopName: "Smalls",
                               others: [21 * 60])
        try ScreenElements.read(view) { elements in
            XCTAssertEqual(ScreenElements.labels(elements), ["Smalls time"], "one element, not a dot and a bubble")
            let time = try XCTUnwrap(elements.first)
            XCTAssertEqual(time.accessibilityValue, "11:50 PM")
            time.accessibilityIncrement()
        }
        XCTAssertEqual(box.minutes, 5, "past midnight")
    }

    func testAStopWithNoTimeSaysSo() throws {
        let view = TimeStepper(minutes: .constant(20 * 60), stopName: "Dante", hasTime: false)
        try ScreenElements.read(view) { elements in
            XCTAssertEqual(elements.first?.accessibilityValue, "No time")
        }
    }

    /// Mid-drag, a stop's own time waits for the finger to lift: the list under it doesn't reorder.
    func testAStopsTimeWaitsForTheFingerToLift() throws {
        let box = Box(21 * 60)
        let view = TimeStepper(minutes: Binding(get: { box.minutes }, set: { box.minutes = $0 }), stopName: "Dante")
            .environment(\.nightTrackHold, NightTrackHold(from: 0.09, to: 0.6))
        try ScreenElements.read(view) { _ in XCTAssertEqual(box.minutes, 21 * 60) }
    }

    /// On the ribbon the stops trade places as one is dragged past another.
    func testTheRibbonReordersWhenAStopIsDraggedPastAnother() throws {
        let box = Box(0)
        box.stops = [stop("a", "Bar Pisellino", 21 * 60 + 10), stop("b", "Employees Only", 23 * 60 + 5), stop("c", "Smalls", 80)]
        let stops = Binding(get: { box.stops }, set: { box.stops = $0 })
        try ScreenElements.read(LogNightRibbon(stops: stops)
            .environment(\.nightTrackHold, NightTrackHold(from: 0.88, to: 0.28))) { _ in }
        let order = box.stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }.map(\.name)
        XCTAssertEqual(order, ["Bar Pisellino", "Smalls", "Employees Only"])
    }

    /// Dragged without passing another stop, the night isn't touched until it's let go.
    func testTheRibbonLeavesTheNightAloneUntilThen() throws {
        let box = Box(0)
        box.stops = [stop("a", "Bar Pisellino", 21 * 60 + 10), stop("b", "Smalls", 80)]
        let stops = Binding(get: { box.stops }, set: { box.stops = $0 })
        try ScreenElements.read(LogNightRibbon(stops: stops)
            .environment(\.nightTrackHold, NightTrackHold(from: 0.88, to: 0.5))) { _ in }
        XCTAssertEqual(box.stops.map(\.timeMinutes), [21 * 60 + 10, 80])
    }

    /// Held at an end, the night slides by, one quarter hour after another, until the finger leaves.
    func testHoldingAtAnEndGoesOnIntoTheNight() async throws {
        let driver = NightTrackDriver()
        let layout = NightRibbonLayout.evening(keys: [25 * 60])
        var told: [Int] = []
        driver.begin(NightTrackDrag(key: 25 * 60, layout: layout, touch: layout.position(key: 25 * 60)), at: 1) {
            told.append($0)
        }
        XCTAssertEqual(driver.drag?.minutes, 2 * 60)
        await Until.eventually { (driver.drag?.key ?? 0) > 26 * 60 }
        XCTAssertGreaterThan(try XCTUnwrap(driver.drag).key, 26 * 60)
        driver.move(to: 0.5)
        let there = driver.drag
        try await Task.sleep(for: .seconds(0.5))
        XCTAssertEqual(driver.drag, there, "it stops when the finger leaves the end")
        XCTAssertEqual(driver.end(), there)
        XCTAssertNil(driver.drag)
        XCTAssertEqual(told.last, there?.minutes)
    }

    func testThePickersClock() {
        for minutes in [0, 80, 7 * 60, 21 * 60 + 10, 23 * 60 + 59] {
            XCTAssertEqual(NightTrackClock.minutes(NightTrackClock.date(minutes)), minutes)
        }
    }

    func testTheTrackFitsAtEveryTextSize() {
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility5] {
            let view = TimeStepper(minutes: .constant(21 * 60), stopName: "Smalls").environment(\.dynamicTypeSize, size)
            let fit = UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 240, height: 2_000))
            XCTAssertLessThanOrEqual(fit.width, 240, "\(size)")
        }
    }
}
