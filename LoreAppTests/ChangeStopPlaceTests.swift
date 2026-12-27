import XCTest
import UIKit
import LoreCore
@testable import LoreApp

/// "Change place" while logging, and Edit night's unsaved changes.
@MainActor
final class ChangeStopPlaceTests: XCTestCase {

    private func stop(_ id: String, _ name: String, at minutes: Int) -> StopDraft {
        StopDraft(tmpId: id, name: name, category: .drinks, subtype: "Bar", area: "Bowery, NY", price: 2,
                  timeMinutes: minutes, latitude: 40.72, longitude: -73.99)
    }

    private func place(_ name: String, pending: Bool = true) -> StopDraft {
        StopDraft(tmpId: "new", name: name, category: .dinner, pending: pending, timeMinutes: 1)
    }

    func testTheStopKeepsItsTimePhotosAndTake() {
        var guess = stop("b", "Smalls", at: 22 * 60)
        guess.photos = [UIImage(), UIImage()]
        guess.photosInLibrary = 3
        guess.take = .loved
        guess.highlight = true
        guess.bestGuess = true
        guess.guessAlternatives = [DraftPlaceCandidate(name: "Mezzrow", category: .drinks, latitude: 1, longitude: 1)]
        guess.fill = LogStopFill(night: "2026-12-26")
        var stops = [stop("a", "Dante", at: 20 * 60), guess]

        XCTAssertEqual(stops.putPlace(place("Via Carota"), replacing: "b"), "b")

        XCTAssertEqual(stops.map(\.tmpId), ["a", "b"], "the same stop, not a new one")
        let s = stops[1]
        XCTAssertEqual(s.name, "Via Carota")
        XCTAssertEqual(s.category, .dinner)
        XCTAssertEqual(s.timeMinutes, 22 * 60)
        XCTAssertEqual(s.photos.count, 2)
        XCTAssertEqual(s.photosInLibrary, 3)
        XCTAssertEqual(s.take, .loved)
        XCTAssertTrue(s.highlight)
        // Nothing of the old place is left.
        XCTAssertNil(s.subtype)
        XCTAssertNil(s.area)
        XCTAssertNil(s.price)
        XCTAssertNil(s.latitude)
        XCTAssertNil(s.longitude)
        // Picked by hand: no longer a guess, or something a new date takes away.
        XCTAssertFalse(s.bestGuess)
        XCTAssertTrue(s.guessAlternatives.isEmpty)
        XCTAssertNil(s.fill)
    }

    /// Someone's place never keeps the map spot of the bar it replaces.
    func testChangingToSomeonesPlaceDropsTheMapSpot() {
        var stops = [stop("a", "Dante", at: 20 * 60)]
        var home = place("Sam's apartment", pending: false)
        home.subtype = PrivatePlace.subtype
        _ = stops.putPlace(home, replacing: "a")
        XCTAssertTrue(PrivatePlace.isPrivate(subtype: stops[0].subtype))
        XCTAssertNil(stops[0].latitude)
        XCTAssertNil(stops[0].area)
    }

    func testWithNothingToReplaceItIsANewStop() {
        var stops = [stop("a", "Dante", at: 20 * 60)]
        XCTAssertEqual(stops.putPlace(place("Smalls"), replacing: nil), "new")
        XCTAssertEqual(stops.map(\.name), ["Dante", "Smalls"])
    }

    /// The first place's details can come back after the stop was changed to another one.
    func testALateLookupDoesNotLandOnAnotherPlace() {
        var stops = [stop("a", "Dante", at: 20 * 60)]
        _ = stops.putPlace(place("Smalls"), replacing: "a")
        XCTAssertEqual(stops.lookingUp("Smalls", on: "a"), 0)
        _ = stops.putPlace(place("Mezzrow"), replacing: "a")
        XCTAssertNil(stops.lookingUp("Smalls", on: "a"))
        XCTAssertEqual(stops.lookingUp("Mezzrow", on: "a"), 0)
        stops[0].pending = false
        XCTAssertNil(stops.lookingUp("Mezzrow", on: "a"), "its details are in")
    }

    // MARK: Edit night

    func testEditNightNoticesEveryChange() {
        let stops = [stop("a", "Dante", at: 20 * 60)]
        func signature(_ stops: [StopDraft], title: String = "Friday", date: String = "2026-12-18") -> LogDraftSignature {
            EditNightView.signature(title: title, date: date, stops: stops)
        }
        let opened = signature(stops)
        XCTAssertEqual(signature(stops), opened, "nothing changed: it closes without asking")
        XCTAssertNotEqual(signature(stops, title: "Saturday"), opened)
        XCTAssertNotEqual(signature(stops, date: "2026-12-19"), opened)
        XCTAssertNotEqual(signature([]), opened, "a stop taken off")
        XCTAssertNotEqual(signature(stops + [place("Smalls")]), opened)
        var edited = stops
        edited[0].timeMinutes = 21 * 60
        XCTAssertNotEqual(signature(edited), opened)
        edited = stops
        edited[0].photos = [UIImage()]
        XCTAssertNotEqual(signature(edited), opened, "a picked photo")
    }

    func testAPlaceTypedButNotAddedIsSaid() {
        XCTAssertNil(EditNightView.notAddedLine(""))
        XCTAssertNil(EditNightView.notAddedLine("  "))
        XCTAssertEqual(EditNightView.notAddedLine("Dante "), "Tap + to add “Dante”, or clear it to save.")
    }
}
