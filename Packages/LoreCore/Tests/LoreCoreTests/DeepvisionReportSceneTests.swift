import XCTest
@testable import LoreCore

/// What a harness report says about the scene hint (DeepvisionReport.swift): each stop's scene,
/// whether the hint ran at all, and the switch that turns it off. Every place is made up.
final class DeepvisionReportSceneTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!
    private var cal: Calendar { storedDayCalendar(timeZone: newYork) }
    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 12, day: hour < 12 ? 6 : 5, hour: hour, minute: minute))!
    }
    private let spot = (lat: 40.7290, lon: -74.0010)
    private func stop() throws -> DeepvisionNight.Stop {
        let photos = [at(22), at(22, 20), at(22, 45)].enumerated().map { i, time in
            ImportPhoto(id: "p\(i)", takenAt: time, latitude: spot.lat, longitude: spot.lon, accuracy: 20)
        }
        return try XCTUnwrap(DeepvisionNight.stops(photos: photos, timeZone: newYork).first)
    }
    private var venues: [DeepvisionVenue] {
        [DeepvisionVenue(name: "Corner Bar", category: "Drinks", latitude: spot.lat + 10.0 / 111_320, longitude: spot.lon),
         DeepvisionVenue(name: "Restaurant A", category: "Dinner", latitude: spot.lat - 10.0 / 111_320, longitude: spot.lon)]
    }

    // MARK: The switch

    func testTheSceneHintIsOnUnlessTurnedOff() throws {
        XCTAssertTrue(try DeepvisionHarnessOptions.parse(["night"]).useScene)
        XCTAssertFalse(try DeepvisionHarnessOptions.parse(["night", "--no-scene"]).useScene)
        XCTAssertFalse(try DeepvisionHarnessOptions.parse(["--no-scenes", "night"]).useScene)
        let onlyScene = try DeepvisionHarnessOptions.parse(["night", "--no-scene"])
        XCTAssertTrue(onlyScene.useText && onlyScene.useFaces && onlyScene.useMaps, "it turns off nothing else")
        XCTAssertTrue(DeepvisionHarnessOptions.usage.contains("--no-scene"))
    }

    // MARK: A stop's scene

    func testAStopLineSaysWhatItsPhotosLookLike() throws {
        let scene = StopScene(scores: [.bar: 0.66, .dining: 0.26], photoCount: 3)
        let resolved = DeepvisionNight.resolve(try stop(), candidates: venues, scene: scene)
        XCTAssertEqual(resolved.signals.scene, scene)
        XCTAssertEqual(resolved.venue?.name, "Corner Bar")
        let report = DeepvisionReport([resolved], photoCount: 3, scene: DeepvisionReport.SceneStatus(state: "on", photos: 3))
        let line = report.stops[0]
        XCTAssertEqual(line.scene, "Bar 66%, Dining 26%")
        XCTAssertEqual(line.sceneKind, "bar")
        XCTAssertTrue(line.signals.contains("scene"))
        XCTAssertEqual(line.dwellMinutes, 45)
        XCTAssertEqual(line.dwellFrom, "photos")
        XCTAssertNil(line.transitDoubt)
        let text = report.text()
        XCTAssertTrue(text.contains("Scene: yes"), text)
        XCTAssertTrue(text.contains("   Scene: Bar 66%, Dining 26% · Stay: at least 45 min (photos)"), text)
        XCTAssertEqual(report.scene?.stopsWithScene, 1)
        XCTAssertEqual(report.scene?.stopsBacked, 1)
        XCTAssertTrue(text.contains("- Scene: on. 3 photos looked at; 1 stop had a scene to go on, and it backed the pick at 1."), text)
    }

    func testASceneThatDoesNotFitThePickIsSeenNotBacked() throws {
        // A bedroom, and the only places nearby are a bar and a restaurant.
        let room = StopScene(scores: [.hotel: 0.9])
        let resolved = DeepvisionNight.resolve(try stop(), candidates: venues, scene: room)
        let report = DeepvisionReport([resolved], photoCount: 3, scene: DeepvisionReport.SceneStatus(state: "on", photos: 3))
        XCTAssertFalse(report.stops[0].signals.contains("scene"))
        XCTAssertEqual(report.stops[0].scene, "Hotel room 90%")
        XCTAssertEqual(report.stops[0].sceneKind, "hotel")
        XCTAssertTrue(report.text().contains("Scene: seen, no match"), report.text())
        XCTAssertEqual(report.scene?.stopsWithScene, 1)
        XCTAssertEqual(report.scene?.stopsBacked, 0)

        // Looked at, and nothing in particular: no scene line, and not a kind.
        let blank = DeepvisionNight.resolve(try stop(), candidates: venues, scene: StopScene(scores: [.club: 0.05]))
        let quiet = DeepvisionReport([blank], photoCount: 3)
        XCTAssertNil(quiet.stops[0].scene)
        XCTAssertNil(quiet.stops[0].sceneKind)
        XCTAssertTrue(quiet.text().contains("Scene: no"), quiet.text())
        // Not looked at at all.
        let unseen = DeepvisionReport([DeepvisionNight.resolve(try stop(), candidates: venues)], photoCount: 3)
        XCTAssertNil(unseen.stops[0].scene)
        XCTAssertNil(unseen.scene, "a report with no word on the hint says nothing about it")
        XCTAssertFalse(unseen.text().contains("- Scene:"))
    }

    // MARK: Whether the hint ran

    func testTheStatusLine() {
        typealias Status = DeepvisionReport.SceneStatus
        XCTAssertEqual(Status().state, "off")
        XCTAssertEqual(Status().line, "Scene: off. The scene hint is absent.")
        XCTAssertEqual(Status(state: "unavailable", note: "no classifier here").line,
                       "Scene: unavailable (no classifier here). The scene hint is absent.")
        XCTAssertEqual(Status(state: "unavailable").line, "Scene: unavailable. The scene hint is absent.")
        XCTAssertEqual(Status(state: "on", photos: 9, clips: 2, frames: 6, stopsWithScene: 4, stopsBacked: 2).line,
                       "Scene: on. 9 photos and 6 frames from 2 clips looked at; 4 stops had a scene to go on, and it backed the pick at 2.")
        XCTAssertEqual(Status(state: "on", photos: 1, clips: 1, frames: 1, stopsWithScene: 1, stopsBacked: 0).line,
                       "Scene: on. 1 photo and 1 frame from 1 clip looked at; 1 stop had a scene to go on, and it backed the pick at 0.")
        XCTAssertEqual(Status(state: "on", photos: 0).line,
                       "Scene: on. 0 photos looked at; 0 stops had a scene to go on, and it backed the pick at 0.")
    }

    func testTheStatusIsInTheJSONAndReadsBack() throws {
        let scene = StopScene(scores: [.bar: 0.66], photoCount: 3)
        let resolved = DeepvisionNight.resolve(try stop(), candidates: venues, scene: scene)
        let report = DeepvisionReport([resolved], photoCount: 3,
                                      scene: DeepvisionReport.SceneStatus(state: "on", photos: 3, clips: 1, frames: 2))
        let data = try report.json()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let status = try XCTUnwrap(object["scene"] as? [String: Any])
        XCTAssertEqual(status["state"] as? String, "on")
        XCTAssertEqual(status["photos"] as? Int, 3)
        XCTAssertEqual(status["frames"] as? Int, 2)
        XCTAssertEqual(status["stopsWithScene"] as? Int, 1)
        let first = try XCTUnwrap((object["stops"] as? [[String: Any]])?.first)
        XCTAssertEqual(first["scene"] as? String, "Bar 66%")
        XCTAssertEqual(first["sceneKind"] as? String, "bar")
        XCTAssertEqual(first["dwellMinutes"] as? Int, 45)
        XCTAssertEqual(first["dwellFrom"] as? String, "photos")
        XCTAssertNil(first["transitDoubt"])

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(DeepvisionReport.self, from: data), report)
        // A report written before there was a scene hint still reads.
        let old = try DeepvisionReport([], photoCount: 1).json()
        XCTAssertNil(try decoder.decode(DeepvisionReport.self, from: old).scene)
    }
}
