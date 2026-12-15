import XCTest
@testable import LoreCore

/// Explore's auto Picks: honest suggestions from well-known spots.
final class ExplorePicksTests: XCTestCase {
    private let nyc = ExplorePicks.newYorkCenter

    func testPicksAreSuggestionsNeverPeople() {
        let picks = ExplorePicks.picks(night: "2026-12-13", window: .tonight, near: nyc)
        XCTAssertEqual(picks.count, 3)
        for p in picks {
            XCTAssertEqual(p.kind, .pick)
            XCTAssertNil(p.score, "a Pick has no score")
            XCTAssertNil(p.ownerId, "a Pick has no person")
            XCTAssertNil(p.nightDate, "a Pick isn't a night anyone logged")
            XCTAssertNotNil(p.note)
            XCTAssertGreaterThanOrEqual(p.stops.count, 2)
            let words = (p.title + " " + (p.note ?? "")).lowercased()
            for banned in ["people", "everyone", "popular", "hot", "crowd", "went"] {
                XCTAssertFalse(words.contains(banned), "\(banned) in \(words)")
            }
        }
        XCTAssertEqual(ExplorePeekCopy.pickLabel, "A pick · suggested from well-known spots")
    }

    func testEachPickStaysInOneNeighborhoodAndNoVenueRepeats() {
        for night in ["2026-12-11", "2026-12-12", "2026-12-13", "2026-12-14"] {
            for window in ExploreTimeWindow.allCases {
                let picks = ExplorePicks.picks(night: night, window: window, near: nyc)
                let names = picks.flatMap { $0.stops.map(\.name) }
                XCTAssertEqual(Set(names).count, names.count, "\(night) \(window)")
                for p in picks {
                    let hoods = Set(p.stops.compactMap { s in ExplorePicks.newYork.first { $0.name == s.name }?.neighborhood })
                    XCTAssertEqual(hoods.count, 1, p.title)
                    XCTAssertTrue(p.note?.hasSuffix(" · " + hoods.first!) ?? false, p.note ?? "")
                    // Close enough to walk: every leg under 1.5 km.
                    for (a, b) in zip(p.stops, p.stops.dropFirst()) {
                        XCTAssertLessThan(a.coordinate.distance(to: b.coordinate), 1500, p.title)
                    }
                }
                let hoodsUsed = picks.compactMap { p in ExplorePicks.newYork.first { $0.name == p.stops[0].name }?.neighborhood }
                XCTAssertEqual(Set(hoodsUsed).count, hoodsUsed.count, "one Pick per neighborhood")
            }
        }
    }

    func testPicksAreStableForANightAndChangeAcrossNights() {
        let a = ExplorePicks.picks(night: "2026-12-13", window: .tonight, near: nyc)
        XCTAssertEqual(a, ExplorePicks.picks(night: "2026-12-13", window: .tonight, near: nyc))
        let titles = Set((1...14).map { day in
            ExplorePicks.picks(night: String(format: "2026-12-%02d", day), window: .tonight, near: nyc)
                .map { $0.stops.map(\.name).joined() }.joined(separator: "|")
        })
        XCTAssertGreaterThan(titles.count, 1, "the map changes from night to night")
    }

    func testPicksStepBackWhereYourPeopleLoggedNights() {
        let all = ExplorePicks.picks(night: "2026-12-13", window: .weekend, near: nyc, limit: 10)
        XCTAssertFalse(all.isEmpty)
        let friendStop = all[0].stops[0].coordinate
        let stepped = ExplorePicks.picks(night: "2026-12-13", window: .weekend, near: nyc, avoiding: [friendStop], limit: 10)
        for p in stepped {
            for s in p.stops {
                XCTAssertGreaterThanOrEqual(s.coordinate.distance(to: friendStop), ExplorePicks.stepBackMeters, p.title)
            }
        }
    }

    func testNoPicksFarFromNewYork() {
        let london = ExploreCoordinate(latitude: 51.5072, longitude: -0.1276)
        XCTAssertTrue(ExplorePicks.picks(night: "2026-12-13", window: .tonight, near: london).isEmpty)
        XCTAssertFalse(ExplorePicks.picks(night: "2026-12-13", window: .tonight, near: nil).isEmpty,
                       "no location yet: the map opens on New York")
        XCTAssertTrue(ExplorePicks.picks(night: "2026-12-13", window: .tonight, near: nyc, limit: 0).isEmpty)
    }

    func testNoteReadsAsLooseTimes() {
        let t = PickTemplate(title: "Jazz, then a late plate", kinds: [.music, .lateFood], times: ["around 9", "after 11"])
        XCTAssertEqual(ExplorePicks.note(for: t, venues: []), "Music around 9, a late plate after 11")
    }

    func testCatalogueIsWellFormed() {
        XCTAssertEqual(Set(ExplorePicks.newYork.map(\.name)).count, ExplorePicks.newYork.count, "no duplicate venues")
        for v in ExplorePicks.newYork {
            XCTAssertTrue(v.coordinate.isValid, v.name)
            XCTAssertLessThan(v.coordinate.distance(to: ExplorePicks.newYorkCenter), 15_000, v.name)
        }
        for t in ExplorePicks.templates { XCTAssertEqual(t.kinds.count, t.times.count, t.title) }
        XCTAssertEqual(ExplorePicks.stableHash("abc"), ExplorePicks.stableHash("abc"))
    }
}
