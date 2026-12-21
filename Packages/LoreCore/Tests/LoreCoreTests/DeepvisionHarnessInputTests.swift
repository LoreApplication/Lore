import XCTest
@testable import LoreCore

/// The Deepvision harness's input: its command line, and what a photo file says about when and
/// where it was taken (the EXIF and GPS tables, as ImageIO hands them over).
final class DeepvisionHarnessInputTests: XCTestCase {
    // MARK: The command line

    func testJustAFolderRunsEverything() throws {
        let options = try DeepvisionHarnessOptions.parse(["~/night"])
        XCTAssertEqual(options.folder, "~/night")
        XCTAssertTrue(options.useMaps)
        XCTAssertTrue(options.useText)
        XCTAssertTrue(options.useFaces)
        XCTAssertFalse(options.help)
        XCTAssertFalse(options.makeSample)
        XCTAssertNil(options.calendar)
        XCTAssertNil(options.jsonOut)
        XCTAssertNil(options.timeZone)
    }

    func testEveryOptionIsRead() throws {
        let options = try DeepvisionHarnessOptions.parse([
            "--calendar", "c.json", "--venues", "v.json", "photos", "--crowd", "s.json", "--visits", "vi.json",
            "--motion", "m.json", "--truth", "t.json", "--json", "out.json", "--timezone", "America/New_York",
            "--no-maps", "--no-ocr", "--no-faces",
        ])
        XCTAssertEqual(options.folder, "photos")
        XCTAssertEqual(options.calendar, "c.json")
        XCTAssertEqual(options.venues, "v.json")
        XCTAssertEqual(options.crowd, "s.json")
        XCTAssertEqual(options.visits, "vi.json")
        XCTAssertEqual(options.motion, "m.json")
        XCTAssertEqual(options.truth, "t.json")
        XCTAssertEqual(options.jsonOut, "out.json")
        XCTAssertEqual(options.timeZone?.identifier, "America/New_York")
        XCTAssertFalse(options.useMaps)
        XCTAssertFalse(options.useText)
        XCTAssertFalse(options.useFaces)
    }

    func testAnOptionCanCarryItsValueAfterAnEqualsSign() throws {
        let options = try DeepvisionHarnessOptions.parse(["photos", "--json=out.json", "--truth=t.json"])
        XCTAssertEqual(options.jsonOut, "out.json")
        XCTAssertEqual(options.truth, "t.json")
    }

    func testHelpNeedsNoFolder() throws {
        XCTAssertTrue(try DeepvisionHarnessOptions.parse(["--help"]).help)
        XCTAssertTrue(try DeepvisionHarnessOptions.parse(["-h"]).help)
        XCTAssertTrue(DeepvisionHarnessOptions.usage.contains("--calendar"))
        XCTAssertTrue(DeepvisionHarnessOptions.usage.contains("--truth"))
    }

    func testTheSampleNightIsAFlag() throws {
        let options = try DeepvisionHarnessOptions.parse(["out", "--make-sample"])
        XCTAssertTrue(options.makeSample)
        XCTAssertEqual(options.folder, "out")
    }

    func testMistakesAreNamed() {
        typealias E = DeepvisionHarnessOptions.OptionError
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse([])) { XCTAssertEqual($0 as? E, .noFolder) }
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["--no-maps"])) { XCTAssertEqual($0 as? E, .noFolder) }
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["a", "--speed"])) { XCTAssertEqual($0 as? E, .unknown("--speed")) }
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["a", "--json"])) { XCTAssertEqual($0 as? E, .missingValue("--json")) }
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["a", "--json", "--no-ocr"])) {
            XCTAssertEqual($0 as? E, .missingValue("--json"))
        }
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["a", "--timezone", "Mars/Olympus"])) {
            XCTAssertEqual($0 as? E, .badTimeZone("Mars/Olympus"))
        }
        XCTAssertThrowsError(try DeepvisionHarnessOptions.parse(["a", "b"])) { XCTAssertEqual($0 as? E, .extra("b")) }
        XCTAssertTrue(E.unknown("--speed").description.contains("--speed"))
    }

    func testAFixtureIsTheFileGivenOrTheUsualNameInTheFolder() throws {
        let options = try DeepvisionHarnessOptions.parse(["night/"])
        let there: Set<String> = ["night/calendar.json", "night/truth.json"]
        XCTAssertEqual(options.fixture(nil, names: ["calendar.json"], exists: there.contains), "night/calendar.json")
        XCTAssertEqual(options.fixture(nil, names: DeepvisionFixtures.truthFiles, exists: there.contains), "night/truth.json")
        XCTAssertNil(options.fixture(nil, names: ["crowd.json"], exists: there.contains), "missing: that hint is absent")
        XCTAssertEqual(options.fixture("elsewhere.json", names: ["calendar.json"], exists: there.contains), "elsewhere.json",
                       "a file named on the command line wins, there or not")
    }

    // MARK: A photo file

    private let newYork = TimeZone(identifier: "America/New_York")!
    private func utc(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    private let gps: [String: Any] = [
        "Latitude": 40.7288, "LatitudeRef": "N", "Longitude": 74.0016, "LongitudeRef": "W",
        "Altitude": 12.5, "AltitudeRef": 0, "HPositioningError": 6.0,
        "DateStamp": "2026:12:06", "TimeStamp": "02:29:58",
    ]

    func testAnIPhonePhotoIsReadWhole() {
        let m = PhotoFileMetadata.parse(gps: gps, exif: ["DateTimeOriginal": "2026:12:05 21:30:00", "OffsetTimeOriginal": "-05:00"])
        XCTAssertEqual(m.latitude, 40.7288)
        XCTAssertEqual(m.longitude, -74.0016, "west is negative")
        XCTAssertEqual(m.accuracy, 6)
        XCTAssertEqual(m.altitude, PhotoAltitude(meters: 12.5, accuracy: 6))
        XCTAssertEqual(m.takenAt, utc("2026-12-06T02:30:00Z"), "the camera's clock with its own offset")
        XCTAssertEqual(m.importPhoto(id: "a"),
                       ImportPhoto(id: "a", takenAt: utc("2026-12-06T02:30:00Z"), latitude: 40.7288, longitude: -74.0016,
                                   accuracy: 6, altitude: PhotoAltitude(meters: 12.5, accuracy: 6)))
    }

    func testSouthAndBelowSeaLevelAreNegative() {
        let m = PhotoFileMetadata.parse(
            gps: ["Latitude": 33.8688, "LatitudeRef": "S", "Longitude": 151.2093, "LongitudeRef": "E", "Altitude": 4.0,
                  "AltitudeRef": 1, "HPositioningError": 5.0],
            exif: nil)
        XCTAssertEqual(m.latitude, -33.8688)
        XCTAssertEqual(m.longitude, 151.2093)
        XCTAssertEqual(m.altitude?.meters, -4)
    }

    func testAClockWithoutAnOffsetIsReadWhereThePhotoWasTaken() {
        let exif = ["DateTimeOriginal": "2026:12:05 21:30:00"]
        // In New York, by the photo's own location.
        XCTAssertEqual(PhotoFileMetadata.parse(gps: gps, exif: exif).takenAt, utc("2026-12-06T02:30:00Z"))
        // The zone given on the command line wins over the location.
        XCTAssertEqual(PhotoFileMetadata.parse(gps: gps, exif: exif, timeZone: TimeZone(identifier: "America/Los_Angeles")).takenAt,
                       utc("2026-12-06T05:30:00Z"))
        // An offset in the file wins over both.
        XCTAssertEqual(PhotoFileMetadata.parse(gps: gps, exif: ["DateTimeOriginal": "2026:12:05 21:30:00", "OffsetTimeOriginal": "+01:00"],
                                               timeZone: newYork).takenAt, utc("2026-12-05T20:30:00Z"))
    }

    func testWithNoCameraClockTheGPSTimeIsUsed() {
        XCTAssertEqual(PhotoFileMetadata.parse(gps: gps, exif: [:]).takenAt, utc("2026-12-06T02:29:58Z"))
        var fractional = gps
        fractional["TimeStamp"] = "02:29:58.25"
        XCTAssertEqual(PhotoFileMetadata.parse(gps: fractional, exif: nil).takenAt, utc("2026-12-06T02:29:58Z"))
        // An edited photo may keep only the TIFF time.
        XCTAssertEqual(PhotoFileMetadata.parse(gps: nil, exif: nil, tiff: ["DateTime": "2026:12:05 21:30:00"], timeZone: newYork).takenAt,
                       utc("2026-12-06T02:30:00Z"))
    }

    func testAPhotoWithoutAPlaceOrATimeCannotBeImported() {
        let noPlace = PhotoFileMetadata.parse(gps: nil, exif: ["DateTimeOriginal": "2026:12:05 21:30:00", "OffsetTimeOriginal": "-05:00"])
        XCTAssertNotNil(noPlace.takenAt)
        XCTAssertNil(noPlace.latitude)
        XCTAssertNil(noPlace.importPhoto(id: "a"))

        let noTime = PhotoFileMetadata.parse(gps: ["Latitude": 40.7288, "LatitudeRef": "N", "Longitude": 74.0016, "LongitudeRef": "W"],
                                             exif: nil)
        XCTAssertNil(noTime.takenAt)
        XCTAssertNil(noTime.importPhoto(id: "a"))

        let nothing = PhotoFileMetadata.parse(gps: nil, exif: nil)
        XCTAssertEqual(nothing, PhotoFileMetadata(takenAt: nil, latitude: nil, longitude: nil))
    }

    func testABrokenLocationIsNoLocation() {
        func place(_ lat: Any, _ lon: Any) -> PhotoFileMetadata {
            PhotoFileMetadata.parse(gps: ["Latitude": lat, "LatitudeRef": "N", "Longitude": lon, "LongitudeRef": "E"], exif: nil)
        }
        XCTAssertNil(place(0.0, 0.0).latitude, "a camera that never got a fix")
        XCTAssertNil(place(95.0, 10.0).latitude)
        XCTAssertNil(place(10.0, 200.0).longitude)
        XCTAssertNil(PhotoFileMetadata.parse(gps: ["Latitude": 40.7], exif: nil).latitude, "half a location is none")
        // Numbers come as whatever the file's reader made of them.
        XCTAssertEqual(place(40, "74.5").latitude, 40)
        XCTAssertEqual(place(NSNumber(value: 40.5), 74).latitude, 40.5)
    }

    func testAltitudeNeedsAnAccuracyAndIsNeverSurerThanAFewMeters() {
        var loose = gps
        loose["HPositioningError"] = nil
        let unknown = PhotoFileMetadata.parse(gps: loose, exif: nil)
        XCTAssertNil(unknown.accuracy)
        XCTAssertNil(unknown.altitude, "how high can't be trusted without knowing how good the fix was")

        var tight = gps
        tight["HPositioningError"] = 1.0
        XCTAssertEqual(PhotoFileMetadata.parse(gps: tight, exif: nil).altitude?.accuracy, PhotoFileMetadata.bestVerticalAccuracy)

        var vague = gps
        vague["HPositioningError"] = 65.0
        XCTAssertEqual(PhotoFileMetadata.parse(gps: vague, exif: nil).altitude?.accuracy, 65)

        var negative = gps
        negative["HPositioningError"] = -1.0
        XCTAssertNil(PhotoFileMetadata.parse(gps: negative, exif: nil).accuracy)
    }

    func testOffsetsAreReadInTheirUsualShapes() {
        func at(_ offset: String) -> Date? {
            PhotoFileMetadata.parse(gps: nil, exif: ["DateTimeOriginal": "2026:12:05 21:30:00", "OffsetTimeOriginal": offset],
                                    timeZone: TimeZone(identifier: "UTC")).takenAt
        }
        XCTAssertEqual(at("+05:30"), utc("2026-12-05T16:00:00Z"))
        XCTAssertEqual(at("-0800"), utc("2026-12-06T05:30:00Z"))
        XCTAssertEqual(at("Z"), utc("2026-12-05T21:30:00Z"))
        XCTAssertEqual(at("nonsense"), utc("2026-12-05T21:30:00Z"), "an unreadable offset falls back to the zone given")
    }
}
