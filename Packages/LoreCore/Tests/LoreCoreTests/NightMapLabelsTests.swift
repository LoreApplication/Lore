import XCTest
@testable import LoreCore

final class NightMapLabelsTests: XCTestCase {
    private func sides(_ pins: [(Double, Double)], _ widths: [Double]) -> [NightMapLabels.Side] {
        NightMapLabels.sides(pins: pins.map { CirclePoint(x: $0.0, y: $0.1) }, widths: widths, width: 361, height: 176)
    }

    /// Bar Pisellino, Employees Only, Smalls, at their real places: Smalls' name sat on Bar Pisellino's pin.
    func testATightCrawlMovesTheNameThatWasOnAPin() {
        let pins = NightMapLabels.points([(40.7330, -74.0033), (40.7335, -74.0061), (40.7344, -74.0027)],
                                         center: (40.7337, -74.0044), latitudeSpan: 0.006, longitudeSpan: 0.006,
                                         width: 361, height: 176)
        XCTAssertEqual(pins[2].x - pins[0].x, 13, accuracy: 1.5)
        XCTAssertEqual(pins[0].y - pins[2].y, 41, accuracy: 1.5)
        XCTAssertEqual(NightMapLabels.sides(pins: pins, widths: [86, 101, 54], width: 361, height: 176),
                       [.below, .above, .above], "below, Employees Only would be on Bar Pisellino's pin too")
    }

    func testTwoStopsAtNearlyTheSamePointTakeASideEach() {
        XCTAssertEqual(sides([(180, 88), (182, 88)], [60, 60]), [.below, .above])
    }

    func testANameWithNoRoomIsHidden() {
        XCTAssertEqual(sides([(180, 88), (182, 88), (181, 89)], [60, 60, 60]), [.below, .above, .hidden])
    }

    func testSpreadOutStopsStayAsTheyWere() {
        XCTAssertEqual(sides([(60, 50), (180, 100), (290, 70)], [70, 90, 60]), [.below, .below, .below])
        XCTAssertEqual(sides([(180, 88)], [90]), [.below], "one stop")
    }

    func testANameIsNeverCutByTheCardOrUnderTheReplayButton() {
        XCTAssertEqual(sides([(80, 150), (250, 60)], [60, 60]), [.above, .below])
        XCTAssertEqual(sides([(335, 62), (335, 107)], [50, 50]).first, .hidden,
                       "a pin under it, the button over it")
    }

    /// Whatever the night, no shown name meets another pin or another shown name.
    func testNoNameEverCoversAnotherPin() {
        var seed: UInt64 = 7
        func next(_ limit: Double) -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 33) / Double(1 << 31) * limit
        }
        for _ in 0..<400 {
            let pins: [(Double, Double)] = (0..<6).map { _ in (40.0 + next(280), 25.0 + next(125)) }
            let widths: [Double] = (0..<6).map { _ in 40.0 + next(80) }
            let found = sides(pins, widths)
            for (i, side) in found.enumerated() where side != .hidden {
                let y: Double = pins[i].1 + (side == .below ? 40.0 : -40.0)
                for (j, pin) in pins.enumerated() where j != i {
                    let clearOfPin = abs(pins[i].0 - pin.0) >= widths[i] / 2 + 17 || abs(y - pin.1) >= 10 + 17
                    XCTAssertTrue(clearOfPin)
                    guard found[j] != .hidden else { continue }
                    let other: Double = pin.1 + (found[j] == .below ? 40.0 : -40.0)
                    XCTAssertTrue(abs(pins[i].0 - pin.0) >= (widths[i] + widths[j]) / 2 - 0.001 || abs(y - other) >= 20 - 0.001)
                }
            }
        }
    }
}
