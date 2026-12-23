import XCTest
@testable import LoreCore

/// The stops on the night face-off's cards: without them two nights can't be told apart.
final class StopListPreviewTests: XCTestCase {

    private func items(_ names: [String]) -> [String: Venue] {
        var out: [String: Venue] = [:]
        for (i, name) in names.enumerated() {
            out["s\(i)"] = Venue(id: "s\(i)", name: name, category: .drinks, eveningId: "n")
        }
        return out
    }

    func testStopsAreListedInTheNightsOrder() {
        let p = StopListPreview(stopIds: ["s2", "s0", "s1"], items: items(["Dante", "Attaboy", "Smalls"]))
        XCTAssertEqual(p.lines, ["Smalls", "Dante", "Attaboy"])
        XCTAssertNil(p.moreLine)
    }

    func testALongNightShowsThreeAndHowManyMore() {
        let p = StopListPreview(stopIds: ["s0", "s1", "s2", "s3", "s4"], items: items(["A", "B", "C", "D", "E"]))
        XCTAssertEqual(p.names, ["A", "B", "C"])
        XCTAssertEqual(p.lines, ["A", "B", "C", "+2 more"])
    }

    func testMissingAndUnnamedStopsAreSkippedAndNotCounted() {
        let p = StopListPreview(stopIds: ["gone", "s0", "s1", "s2"], items: items(["A", "  ", "C"]))
        XCTAssertEqual(p.lines, ["A", "C"])
    }

    func testANightWithNoStopsHasNothingToDraw() {
        XCTAssertEqual(StopListPreview(stopIds: [], items: [:]), .empty)
        XCTAssertTrue(StopListPreview.empty.lines.isEmpty)
        XCTAssertTrue(StopListPreview.empty.route.isEmpty)
    }

    func testOneStopIsADotWithNoLine() {
        let row = StopListPreview(names: ["Dante"], hidden: 0).route
        XCTAssertEqual(row, [.init(text: "Dante", isMore: false, lineAbove: false, lineBelow: false)])
    }

    func testTheRouteLineRunsFromTheFirstStopToTheMoreRow() {
        let route = StopListPreview(names: ["A", "B", "C"], hidden: 2).route
        XCTAssertEqual(route.map(\.text), ["A", "B", "C", "+2 more"])
        XCTAssertEqual(route.map(\.isMore), [false, false, false, true])
        XCTAssertEqual(route.map(\.lineAbove), [false, true, true, true])
        XCTAssertEqual(route.map(\.lineBelow), [true, true, true, false])
    }

    func testANightCardHasNoLineUnderItsTitle() {
        XCTAssertNil(faceOffSubtitle("Your #5 · Jun 20", isNight: true))
        XCTAssertNil(faceOffSubtitle("Tonight · 2 stops", isNight: true))
        XCTAssertEqual(faceOffSubtitle("Your #2 · Dec 6", isNight: false), "Your #2 · Dec 6")
        XCTAssertNil(faceOffSubtitle("", isNight: false))
    }

    func testANightCardReadsItsTitleAndStopsOnly() {
        let stops = StopListPreview(names: ["Dante", "Attaboy"], hidden: 1)
        let label = faceOffSpokenLabel(title: "Rooftop Fridays", sub: "Your #5 · Jun 20", isNight: true, stops: stops)
        XCTAssertEqual(label, "Rooftop Fridays, Dante, Attaboy, +1 more")
        XCTAssertFalse(label.contains("Your #"))
    }

    func testASpotCardStillReadsItsLine() {
        XCTAssertEqual(faceOffSpokenLabel(title: "Dante", sub: "Tonight · Drinks", isNight: false, stops: .empty),
                       "Dante, Tonight · Drinks")
    }
}
