import XCTest
@testable import LoreCore

/// BB-40 on the night page: its share card gets each photo's stop, so the card spreads its first
/// picks across the stops and captions them, like the Nights tab and the reveal.
final class SharePhotoStopsTests: XCTestCase {
    private let venueForStop = ["aaaa-s1": "v-dante", "aaaa-s2": "v-tacos"]

    func testPhotosMapToTheirStopsPlaceOnTheCard() {
        let refs = [NightPhotoRef(id: "p1", url: "u1", stopId: "AAAA-S2"),
                    NightPhotoRef(id: "p2", url: "u2", stopId: "aaaa-s1"),
                    NightPhotoRef(id: "p3", url: "u3", stopId: "aaaa-s1")]
        let stops = sharePhotoStops(refs: refs, venueForStop: venueForStop, stopOrder: ["v-tacos", "v-dante"])
        XCTAssertEqual(stops, ["u1": 0, "u2": 1, "u3": 1])
    }

    func testNightPhotosAndUnknownStopsGetNoStop() {
        let refs = [NightPhotoRef(id: "p1", url: "u1"),
                    NightPhotoRef(id: "p2", url: "u2", stopId: "zzzz-s9"),
                    NightPhotoRef(id: "p3", url: "u3", stopId: "aaaa-s1")]
        let stops = sharePhotoStops(refs: refs, venueForStop: venueForStop, stopOrder: ["v-dante"])
        XCTAssertEqual(stops, ["u3": 0])
    }

    func testAStopIdThatIsAlreadyAVenueIdIsUsedAsIs() {
        // Screenshot fixtures tag photos with the venue ids directly.
        let refs = [NightPhotoRef(id: nil, url: "u1", stopId: "v-tacos")]
        XCTAssertEqual(sharePhotoStops(refs: refs, venueForStop: [:], stopOrder: ["v-dante", "v-tacos"]), ["u1": 1])
    }

    func testARepeatedUrlKeepsItsFirstStop() {
        let refs = [NightPhotoRef(id: "p1", url: "u1", stopId: "aaaa-s1"),
                    NightPhotoRef(id: "p2", url: "u1", stopId: "aaaa-s2")]
        let stops = sharePhotoStops(refs: refs, venueForStop: venueForStop, stopOrder: ["v-dante", "v-tacos"])
        XCTAssertEqual(stops, ["u1": 0])
    }

    func testNoPhotosGiveNoStops() {
        XCTAssertEqual(sharePhotoStops(refs: [], venueForStop: venueForStop, stopOrder: ["v-dante"]), [:])
    }
}
