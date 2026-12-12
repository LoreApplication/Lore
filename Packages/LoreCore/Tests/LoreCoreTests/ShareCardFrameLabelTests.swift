import XCTest
import LoreCore

/// The share card used to print the editing prompt "Add a stop" on photo frames past the night's
/// last stop. Those frames get no label.
final class ShareCardFrameLabelTests: XCTestCase {
    /// The stop index named on each of `frames` frames, for photos with no stop of their own.
    private func labels(frames: Int, _ names: [String]) -> [Int?] {
        (0..<frames).map { ShareCardFrameLabel.venueIndex(frame: $0, photoStop: nil, venueNames: names) }
    }

    func testFewerStopsThanFramesLeavesTheExtraFramesUnlabeled() {
        XCTAssertEqual(labels(frames: 4, ["Taco Spot", "Wine Bar"]), [0, 1, nil, nil])
    }

    func testAsManyStopsAsFramesLabelsEveryFrameInOrder() {
        XCTAssertEqual(labels(frames: 3, ["Taco Spot", "Long Walk", "Wine Bar"]), [0, 1, 2])
    }

    func testMoreStopsThanFramesLabelsEveryFrameWithTheFirstStops() {
        XCTAssertEqual(labels(frames: 2, ["Taco Spot", "Long Walk", "Wine Bar"]), [0, 1])
    }

    func testNoStopsLabelsNothing() {
        XCTAssertEqual(labels(frames: 4, []), [nil, nil, nil, nil])
        XCTAssertNil(ShareCardFrameLabel.venueIndex(frame: 0, photoStop: 0, venueNames: []))
    }

    func testBlankVenueNameIsNotLabeled() {
        XCTAssertEqual(labels(frames: 4, ["", "   ", "\n\t", "Wine Bar"]), [nil, nil, nil, 3])
    }

    func testPhotosOwnStopWinsOverTheFramesPosition() {
        let names = ["Taco Spot", "Wine Bar"]
        XCTAssertEqual(ShareCardFrameLabel.venueIndex(frame: 0, photoStop: 1, venueNames: names), 1)
        // Past the last stop, a photo that knows its stop still names it.
        XCTAssertEqual(ShareCardFrameLabel.venueIndex(frame: 3, photoStop: 0, venueNames: names), 0)
    }

    /// The photo was taken at the unnamed stop, so it doesn't borrow the name of another one.
    func testPhotoFromABlankStopIsNotLabeledWithAnotherStop() {
        XCTAssertNil(ShareCardFrameLabel.venueIndex(frame: 0, photoStop: 1, venueNames: ["Taco Spot", " "]))
    }

    func testUnknownPhotoStopFallsBackToTheFramesPosition() {
        let names = ["Taco Spot", "Wine Bar"]
        XCTAssertEqual(ShareCardFrameLabel.venueIndex(frame: 1, photoStop: 9, venueNames: names), 1)
        XCTAssertEqual(ShareCardFrameLabel.venueIndex(frame: 1, photoStop: -1, venueNames: names), 1)
        XCTAssertNil(ShareCardFrameLabel.venueIndex(frame: 2, photoStop: 9, venueNames: names))
    }
}
