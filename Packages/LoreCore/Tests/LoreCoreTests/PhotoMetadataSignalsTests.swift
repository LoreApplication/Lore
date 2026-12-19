import XCTest
@testable import LoreCore

/// The sharpest photos decide where a stop was, and reliable heights tell a rooftop from the bar
/// downstairs (PhotoMetadataSignals.swift).
final class PhotoMetadataSignalsTests: XCTestCase {
    private let cal: Calendar = storedDayCalendar(timeZone: TimeZone(identifier: "America/New_York")!)
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: hour, minute: minute))!
    }
    private let door = (lat: 40.7447, lon: -73.9885)
    private func north(_ meters: Double) -> Double { door.lat + meters / 111_320 }
    private func fix(_ meters: Double, _ accuracy: Double?) -> LocationFix {
        LocationFix(latitude: north(meters), longitude: door.lon, accuracy: accuracy)
    }
    private func off(_ c: StopFix?) -> Double {
        c.map { distanceMeters($0.latitude, $0.longitude, door.lat, door.lon) } ?? .infinity
    }

    // MARK: How good the location was

    func testTheSharpestPhotoDecidesTheMiddle() throws {
        // One at the door with 6 m, and four from inside with 40 m that landed 60 m north.
        let c = PlaceGuess.center([fix(0, 6)] + Array(repeating: fix(60, 40), count: 4))
        XCTAssertLessThan(off(c), 6, "a plain average lands 48 m away")
    }

    func testPhotosWithNoValidAccuracySitOutWhenASharpOneIsThere() {
        for invalid in [nil, 0, -1, Double.nan] as [Double?] {
            let c = PlaceGuess.center([fix(0, 10)] + Array(repeating: fix(90, invalid), count: 20))
            XCTAssertLessThan(off(c), 0.01, "\(String(describing: invalid)) doesn't move it")
            XCTAssertEqual(c?.accuracy, 10)
        }
    }

    func testWithNoSharpPhotoTheyAllCountAsBefore() {
        XCTAssertEqual(off(PlaceGuess.center([fix(0, nil), fix(40, -1)])), 20, accuracy: 0.1, "a plain average")
        let vague = PlaceGuess.center([fix(0, nil), fix(80, 150)])
        XCTAssertLessThan(off(vague), 20, "150 m says less than a phone that didn't say")
        XCTAssertEqual(PhotoMetadataSignals.trusted([]), [])
    }

    // MARK: How high up it was

    private func photo(_ id: String, _ meters: Double, accuracy: Double = 3, north n: Double = 0, hour: Int = 22) -> LocatedAltitude? {
        LocatedAltitude(photoId: id, takenAt: at(hour), latitude: north(n), longitude: door.lon,
                        altitude: PhotoAltitude(meters: meters, accuracy: accuracy))
    }
    private func level(_ ids: [String], _ photos: [LocatedAltitude?]) -> StopLevel? {
        PhotoMetadataSignals.level(photoIds: ids, latitude: door.lat, longitude: door.lon, among: photos.compactMap { $0 })
    }

    func testReliableHeightsTellTheRoofFromTheStreetAndTheBasement() {
        XCTAssertEqual(level(["a", "b", "c"], [photo("a", 12), photo("b", 71), photo("c", 72)]), .above,
                       "one from the way in, then 20 floors up")
        XCTAssertEqual(level(["a"], [photo("a", 70), photo("s", 12, north: 60)]), .above, "compared to a stop nearby")
        XCTAssertEqual(level(["a"], [photo("a", 13), photo("s", 12, north: 60)]), .street)
        XCTAssertEqual(level(["a"], [photo("a", 4, accuracy: 2), photo("s", 12, accuracy: 2, north: 60)]), .below)
    }

    func testHeightsThatCannotSayAreNoHint() {
        XCTAssertNil(level(["a"], []))
        XCTAssertNil(level(["a", "b"], [photo("a", 70), photo("b", 71)]), "up high, or just a high street? Nothing to compare to")
        XCTAssertNil(level(["a"], [photo("a", 70, accuracy: 25), photo("s", 12)]), "too vague")
        XCTAssertNil(level(["a"], [photo("a", 70, accuracy: -1), photo("s", 12)]), "not a valid height")
        XCTAssertNil(level(["a"], [photo("a", 25, accuracy: 8), photo("s", 12, accuracy: 8)]), "13 m apart, give or take 11")
        XCTAssertNil(level(["a"], [photo("a", 70), photo("s", 12, north: 400)]), "down the hill")
        XCTAssertNil(LocatedAltitude(DraftPhoto(id: "x", takenAt: at(22))), "no location")
        XCTAssertNil(LocatedAltitude(ImportPhoto(id: "x", takenAt: at(22), latitude: door.lat, longitude: door.lon)), "no height")
    }

    func testTheHeightPicksBetweenTwoBarsInOneBuilding() {
        let roof = ImportPlace(name: "Skyline Rooftop", category: .drinks, latitude: north(8), longitude: door.lon)
        let ground = ImportPlace(name: "Lobby Bar", category: .drinks, latitude: north(0), longitude: door.lon)
        let cellar = ImportPlace(name: "The Cellar", category: .drinks, latitude: north(8), longitude: door.lon)
        func order(_ level: StopLevel?) -> [String] {
            return PlaceGuess.rank([roof, ground, cellar], at: StopFix(latitude: door.lat, longitude: door.lon, accuracy: 10), hour: 22,
                                   clues: StopClues(level: level), radius: 120, allowsOther: false).map(\.place.name)
        }
        XCTAssertEqual(order(nil).first, "Lobby Bar")
        XCTAssertEqual(order(.above), ["Skyline Rooftop", "Lobby Bar", "The Cellar"])
        XCTAssertEqual(order(.below), ["The Cellar", "Lobby Bar", "Skyline Rooftop"])
        XCTAssertEqual(order(.street), ["Lobby Bar", "The Cellar", "Skyline Rooftop"], "less likely, never ruled out")
    }

    func testOnlyNamesThatSayHaveALevel() {
        XCTAssertEqual(PhotoMetadataSignals.level(ofPlaceNamed: "Harriet's Rooftop"), .above)
        XCTAssertEqual(PhotoMetadataSignals.level(ofPlaceNamed: "Comedy Cellar"), .below)
        XCTAssertNil(PhotoMetadataSignals.level(ofPlaceNamed: "Rooftops"), "whole words")
        XCTAssertNil(PhotoMetadataSignals.level(ofPlaceNamed: "Dante"))
        XCTAssertEqual(PhotoMetadataSignals.boost(name: "Dante", at: .above), 0)
    }
}
