import XCTest
@testable import LoreCore

/// The places offered for a stop: each choice listed once, also after switching between a top-three
/// pick, a house party and a searched place. Made-up places.
final class PlaceChoicesTests: XCTestCase {
    private func place(_ name: String, east: Double = 0, subtype: String? = nil) -> ImportPlace {
        // 0.001 degrees of longitude is about 84 m here.
        ImportPlace(name: name, category: .drinks, subtype: subtype, latitude: 40.7331, longitude: -74.0037 + east)
    }

    private func stop(_ guess: ImportPlace, _ others: [ImportPlace]) -> MatchedStop {
        MatchedStop(id: "1", place: guess, alternatives: others, arrivedAt: Date(timeIntervalSince1970: 1_797_000_000),
                    photoCount: 3, eventTitle: nil, timeZone: TimeZone(identifier: "America/New_York"))
    }

    func testOneNameCloseTogetherIsOneChoice() {
        let bar = place("Corner Bar")
        XCTAssertTrue(PlaceChoices.isSame(bar, place("corner bar", east: 0.001)))
        XCTAssertFalse(PlaceChoices.isSame(bar, place("Corner Bar", east: 0.1)), "another branch, across town")
        XCTAssertFalse(PlaceChoices.isSame(bar, place("Side Street Bar")))
        XCTAssertEqual(PlaceChoices.distinct([bar, place("Late Room"), place("Late Room", east: 0.001), place("Side Street Bar")],
                                             besides: place("Corner Bar", east: 0.0005)).map(\.name),
                       ["Late Room", "Side Street Bar"])
    }

    func testSomeonesPlaceIsTheSameByNameWhereverItIs() {
        let here = DeepvisionHouseParty.place(latitude: 40.7331, longitude: -74.0037)
        XCTAssertTrue(PlaceChoices.isSame(here, DeepvisionHouseParty.place()))
        XCTAssertFalse(PlaceChoices.isSame(here, place(PrivatePlace.defaultName)), "a bar with that name is a bar")
        XCTAssertFalse(PlaceChoices.isSame(here, place("Sam's place", subtype: PrivatePlace.subtype)))
    }

    func testSwitchingBetweenAPickAHousePartyAndASearchNeverListsAChoiceTwice() {
        let guess = place("Corner Bar"), second = place("Side Street Bar"), found = place("Delta Hall", east: 0.1)
        var s = stop(guess, [second])
        s.choose(DeepvisionHouseParty.place(latitude: 40.7331, longitude: -74.0037))
        XCTAssertEqual(s.alternatives.map(\.name), ["Corner Bar", "Side Street Bar"])
        s.choose(found)
        s.choose(DeepvisionHouseParty.place(latitude: found.latitude, longitude: found.longitude))
        XCTAssertTrue(PrivatePlace.isPrivate(subtype: s.place.subtype))
        XCTAssertEqual(s.alternatives.map(\.name).sorted(), ["Corner Bar", "Delta Hall", "Side Street Bar"])
        s.choose(second)
        XCTAssertEqual(s.place, second)
        XCTAssertEqual(s.alternatives.map(\.name).sorted(), ["Corner Bar", "Delta Hall", PrivatePlace.defaultName].sorted())
    }

    func testAPlaceSearchFindsAgainReplacesItsOwnListing() {
        var s = stop(place("Corner Bar"), [place("Late Room")])
        s.choose(place("Late Room", east: 0.0002))
        XCTAssertEqual(s.alternatives.map(\.name), ["Corner Bar"])
        s.choose(place("Late Room", east: 0.0004))
        XCTAssertEqual(s.alternatives.map(\.name), ["Corner Bar"], "not offered beside itself")
    }

    // MARK: The calendar copy

    /// A night starts at 2 PM, so the permission text says afternoon plans are read too. Both build
    /// configurations carry their own copy of it.
    func testTheCalendarTextSaysAfternoonAndEvening() throws {
        var root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath()
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let project = try String(contentsOf: root.appendingPathComponent("LoreApp.xcodeproj/project.pbxproj"), encoding: .utf8)
        let lines = project.components(separatedBy: "\n").filter { $0.contains("NSCalendarsFullAccessUsageDescription") }
        XCTAssertEqual(lines.count, 2, "Debug and Release")
        XCTAssertEqual(Set(lines).count, 1, "the same in both")
        XCTAssertTrue(lines.allSatisfy { $0.contains("past afternoon and evening plans") }, "\(lines)")
        let policy = try String(contentsOf: root.appendingPathComponent("docs/privacy-policy.md"), encoding: .utf8)
        XCTAssertTrue(policy.contains("your calendar for afternoon and evening plans"))
        XCTAssertEqual(NightImportConfig.standard.eveningStartHour, 14, "changed the hours? Change the text")
    }
}
