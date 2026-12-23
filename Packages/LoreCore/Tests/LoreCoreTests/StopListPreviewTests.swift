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
    }
}
