import XCTest
@testable import LoreCore

/// The dashed outline round someone not on Lore stays still as they orbit: whole dashes round the
/// face (no odd seam), and a face lands on whole device pixels (no sub-pixel shimmer).
final class PeopleWebOutlineTests: XCTestCase {

    func testTheDashesFillTheRingExactly() {
        for d in stride(from: 20.0, through: 56.0, by: 0.5) {
            let p = PeopleWebOutline.dashes(diameter: d)
            let circumference = 2 * Double.pi * p.radius
            XCTAssertEqual(Double(p.count) * (p.dash + p.gap), circumference, accuracy: 1e-9, "\(d) pt")
            XCTAssertEqual(p.dash, p.gap, accuracy: 1e-9, "dashes and gaps are the same length at \(d) pt")
            // Close to the 3 pt dash and gap the design draws.
            XCTAssertEqual(p.dash, PeopleWebOutline.targetDash, accuracy: 0.6, "\(d) pt")
        }
    }

    func testTheOutlineSitsInsideTheFace() {
        let p = PeopleWebOutline.dashes(diameter: 28)
        XCTAssertEqual(p.radius, (28 - 1.5) / 2, accuracy: 1e-9)
        XCTAssertEqual(p.radius + PeopleWebOutline.lineWidth / 2, 14, accuracy: 1e-9, "its outer edge is the face's edge")
    }

    func testTheNotOnLoreFaceGetsALotOfDashes() {
        // 28 pt: a 26.5 pt ring is 83 pt round, so about 14 dashes.
        XCTAssertEqual(PeopleWebOutline.dashes(diameter: PeopleWeb.notOnLoreDiameter).count, 14)
        XCTAssertGreaterThanOrEqual(PeopleWebOutline.dashes(diameter: 6).count, PeopleWebOutline.minimumDashes)
    }

    func testTheDashesDoNotDependOnWhereTheFaceIs() {
        // The pattern is a function of the face's size alone, so it can't change as the web turns.
        let first = PeopleWebOutline.dashes(diameter: 28)
        for _ in 0..<5 { XCTAssertEqual(PeopleWebOutline.dashes(diameter: 28), first) }
    }

    func testBadSizesStayValid() {
        for d in [0.0, -4, .nan, .infinity] {
            let p = PeopleWebOutline.dashes(diameter: d)
            XCTAssertGreaterThan(p.dash, 0)
            XCTAssertGreaterThan(p.gap, 0)
            XCTAssertGreaterThanOrEqual(p.count, PeopleWebOutline.minimumDashes)
        }
    }

    func testAFaceLandsOnWholeDevicePixels() {
        for scale in [1.0, 2.0, 3.0] {
            for v in stride(from: 100.0, to: 101.0, by: 0.037) {
                let s = PeopleWebOutline.snapped(v, scale: scale)
                XCTAssertEqual((s * scale).rounded(), s * scale, accuracy: 1e-9, "\(v) at \(scale)x")
                XCTAssertLessThanOrEqual(abs(s - v), 0.5 / scale + 1e-9)
            }
        }
        XCTAssertEqual(PeopleWebOutline.snapped(10.4, scale: 3), 10.333333333333334, accuracy: 1e-9)
    }

    /// The regression: round a full turn of the orbit, every frame's centre is on whole pixels, so
    /// the dashed stroke is drawn at the same sub-pixel phase each frame (it was a new one each).
    func testEveryFrameOfTheOrbitDrawsTheOutlineAtTheSamePixelPhase() {
        let people = [PeopleRow(id: "name:maya", userId: nil, name: "Maya", kind: .notOnLore, nightsTogether: 3),
                      PeopleRow(id: "name:leo", userId: nil, name: "Leo", kind: .notOnLore, nightsTogether: 1)]
        let base = PeopleWeb.layout(people: people, width: 353)
        let scale = 3.0
        var rawPhases = Set<Int>()
        for frame in 0..<600 {
            let layout = base.turned(at: Double(frame) / 30)
            for node in layout.nodes {
                let raw = node.center
                let snapped = PeopleWebOutline.snapped(raw, scale: scale)
                XCTAssertEqual((snapped.x * scale).rounded(), snapped.x * scale, accuracy: 1e-9)
                XCTAssertEqual((snapped.y * scale).rounded(), snapped.y * scale, accuracy: 1e-9)
                rawPhases.insert(Int(((raw.x * scale).truncatingRemainder(dividingBy: 1) * 100).rounded()))
            }
        }
        XCTAssertGreaterThan(rawPhases.count, 10, "unsnapped, the stroke met the pixels at many different phases")
    }
}
