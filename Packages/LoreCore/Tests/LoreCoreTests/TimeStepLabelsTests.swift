import XCTest
@testable import LoreCore

/// BB-33: the timeline's time control names its stop for VoiceOver, and steps 15 minutes
/// (wrapping at midnight) for the buttons, the drag and VoiceOver's adjustable action alike.
final class TimeStepLabelsTests: XCTestCase {

    func testButtonLabelsNameTheStop() {
        XCTAssertEqual(timeStepLabel(stopName: "Westlight", earlier: true), "Move Westlight 15 minutes earlier")
        XCTAssertEqual(timeStepLabel(stopName: "Westlight", earlier: false), "Move Westlight 15 minutes later")
    }

    func testLabelsTrimTheName() {
        XCTAssertEqual(timeStepLabel(stopName: "  Le Bain \n", earlier: true), "Move Le Bain 15 minutes earlier")
    }

    func testUnnamedStopStillReadsAsASentence() {
        XCTAssertEqual(timeStepLabel(stopName: "", earlier: true), "Move this stop 15 minutes earlier")
        XCTAssertEqual(timeStepLabel(stopName: "   ", earlier: false), "Move this stop 15 minutes later")
        XCTAssertEqual(timeAdjustLabel(stopName: ""), "Stop time")
    }

    func testAdjustableLabelNamesTheStop() {
        XCTAssertEqual(timeAdjustLabel(stopName: "Westlight"), "Westlight time")
    }

    func testStepIsFifteenMinutes() {
        XCTAssertEqual(timeStepMinutes, 15)
        XCTAssertEqual(steppedTime(20 * 60, by: timeStepMinutes), 20 * 60 + 15)
        XCTAssertEqual(steppedTime(20 * 60, by: -timeStepMinutes), 19 * 60 + 45)
    }

    func testStepWrapsAtMidnight() {
        XCTAssertEqual(steppedTime(23 * 60 + 45, by: 15), 0)
        XCTAssertEqual(steppedTime(0, by: -15), 23 * 60 + 45)
        XCTAssertEqual(steppedTime(30, by: -24 * 60 - 15), 15)
        XCTAssertEqual(steppedTime(23 * 60, by: 3 * 24 * 60), 23 * 60)
    }

    func testFullClockLabel() {
        XCTAssertEqual(fullClockLabel(0), "12:00 AM")
        XCTAssertEqual(fullClockLabel(12 * 60), "12:00 PM")
        XCTAssertEqual(fullClockLabel(21 * 60 + 30), "9:30 PM")
        XCTAssertEqual(fullClockLabel(1 * 60 + 5), "1:05 AM")
        XCTAssertEqual(fullClockLabel(24 * 60 + 15), "12:15 AM")
    }
}
