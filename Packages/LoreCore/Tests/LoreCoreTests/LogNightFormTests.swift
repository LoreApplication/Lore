import XCTest
@testable import LoreCore

/// Log a night's form: what a new date leaves on it, and Undo.
final class LogNightFormTests: XCTestCase {
    private let saturday = "2026-12-19"
    private let earlier = "2026-12-05"

    // MARK: Another date

    /// Regression: last night's bar stayed on the night when the date was changed to an older one.
    func testAStopFilledInForAnotherNightLeaves() {
        XCTAssertFalse(LogDateChange.stays(LogStopFill(night: saturday), on: earlier))
        XCTAssertTrue(LogDateChange.stays(LogStopFill(night: saturday), on: saturday))
    }

    func testAStopYouAddedOrChangedStays() {
        XCTAssertTrue(LogDateChange.stays(nil, on: earlier))
        XCTAssertTrue(LogDateChange.stays(LogStopFill(night: saturday, checked: true), on: earlier))
    }

    func testOnlyLoresOwnNameGoes() {
        let fill = LogNightFill(night: saturday, title: "Le Bain, then Pacha")
        XCTAssertEqual(LogDateChange.title("Le Bain, then Pacha", from: fill, on: earlier), "")
        XCTAssertEqual(LogDateChange.title("Le Bain, then Pacha", from: fill, on: saturday), "Le Bain, then Pacha")
        XCTAssertEqual(LogDateChange.title("Jazz night", from: fill, on: earlier), "Jazz night")
        XCTAssertEqual(LogDateChange.title("Le Bain, then Pacha", from: nil, on: earlier), "Le Bain, then Pacha")
    }

    func testOnlyMeGoesOnlyWhenLoreSetIt() {
        XCTAssertFalse(LogDateChange.onlyMe(true, from: LogNightFill(night: saturday, onlyMe: true), on: earlier))
        XCTAssertTrue(LogDateChange.onlyMe(true, from: LogNightFill(night: saturday, onlyMe: true), on: saturday))
        XCTAssertTrue(LogDateChange.onlyMe(true, from: LogNightFill(night: saturday), on: earlier))
        XCTAssertTrue(LogDateChange.onlyMe(true, from: nil, on: earlier))
    }

    func testBackOnADateNothingComesBackTwice() {
        func at(_ name: String, _ lat: Double) -> PhotoSuggestStop {
            PhotoSuggestStop(name: name, minutes: 60, latitude: lat, longitude: -74)
        }
        let away = [at("Smalls", 40.7344), at("Pacha", 40.7630)]
        XCTAssertEqual(LogDateChange.returning(away, onNight: []), [0, 1])
        XCTAssertEqual(LogDateChange.returning(away, onNight: [at("smalls", 40.7345)]), [1])
        XCTAssertEqual(LogDateChange.returning(away, onNight: [at("Smalls", 40.9)]), [0, 1], "another branch")
    }

    // MARK: Undo

    private struct Stop: Identifiable, Equatable { let id: String }
    private func stops(_ ids: String...) -> [Stop] { ids.map(Stop.init(id:)) }

    func testUndoPutsAStopBackWhereItWas() {
        let undo = LogStopUndo(stop: Stop(id: "b"), index: 1, night: saturday)
        XCTAssertEqual(undo.putBack(into: stops("a", "c"), on: saturday), stops("a", "b", "c"))
        XCTAssertEqual(undo.putBack(into: [], on: saturday), stops("b"), "the others went meanwhile")
        XCTAssertEqual(undo.putBack(into: stops("a", "b"), on: saturday), stops("a", "b"), "never twice")
        XCTAssertEqual(undo.putBack(into: stops("a"), on: earlier), stops("a"), "not on another date")
    }

    // MARK: The draft on disk

    func testADraftKeepsWhatLoreFilledInAndOlderOnesStillOpen() throws {
        let stop = LogDraftStop(tmpId: "t1", name: "Smalls", category: .drinks, timeMinutes: 80,
                                fill: LogStopFill(night: saturday, checked: true))
        let draft = LogDraft(ownerId: "a", title: "Smalls", date: saturday, stops: [stop],
                             savedAt: Date(timeIntervalSince1970: 1_800_000_000),
                             filled: LogNightFill(night: saturday, title: "Smalls"))
        XCTAssertEqual(try JSONDecoder().decode(LogDraft.self, from: JSONEncoder().encode(draft)), draft)

        let old = #"{"version":1,"ownerId":"a","title":"","date":"2026-12-19","savedAt":0,"stops":[{"tmpId":"t1","name":"Smalls","category":"Drinks","highlight":false,"timeMinutes":80,"photoFiles":[]}]}"#
        let opened = try JSONDecoder().decode(LogDraft.self, from: Data(old.utf8))
        XCTAssertNil(opened.filled)
        XCTAssertNil(opened.stops[0].fill)
        XCTAssertTrue(LogDateChange.stays(opened.stops[0].fill, on: earlier), "an older draft's stops are yours")
    }
}
