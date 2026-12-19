import XCTest
@testable import LoreCore

/// The Lists tab's shelves and map strip (`ListsShelves`, `ListsMap`, `ListsSaved`).
final class ListsShelvesTests: XCTestCase {

    // MARK: Helpers

    private func venue(_ id: String, _ name: String, _ category: LoreCore.Category,
                       area: String? = nil, lat: Double? = nil, lng: Double? = nil) -> Venue {
        Venue(id: id, name: name, category: category, eveningId: "n1", bucket: .loved,
              area: area, latitude: lat, longitude: lng)
    }

    private func db(_ venues: [Venue], ranks: [LoreCore.Category: [String]]) -> AppDatabase {
        var db = emptyDatabase()
        for v in venues { db.items[v.id] = v }
        for (c, ids) in ranks { db.catRanks[c] = ids }
        return db
    }

    // MARK: Category filter

    func testEachShelfReadsItsOwnRankedList() {
        XCTAssertEqual(ListShelfKind.bars.category, .drinks)
        XCTAssertEqual(ListShelfKind.restaurants.category, .dinner)
        XCTAssertEqual(ListShelfKind.clubs.category, .club)

        let d = db([venue("b1", "Bar Pisellino", .drinks), venue("r1", "Via Carota", .dinner),
                    venue("c1", "Le Bain", .club), venue("x1", "A museum", .activity)],
                   ranks: [.drinks: ["b1"], .dinner: ["r1"], .club: ["c1"], .activity: ["x1"]])
        let shelves = ListsShelves.shelves(db: d, scores: [:])
        XCTAssertEqual(shelves.map(\.kind), [.bars, .restaurants, .clubs])
        XCTAssertEqual(shelves.map { $0.spots.map(\.name) }, [["Bar Pisellino"], ["Via Carota"], ["Le Bain"]])
        XCTAssertFalse(shelves.flatMap(\.spots).contains { $0.name == "A museum" },
                       "activities aren't on any shelf")
    }

    func testIdsWithNoStopAreSkipped() {
        let d = db([venue("b1", "Attaboy", .drinks)], ranks: [.drinks: ["gone", "b1"]])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: [:])
        XCTAssertEqual(shelf.spots.map(\.name), ["Attaboy"])
        XCTAssertEqual(shelf.spots.first?.rank, 1)
    }

    // MARK: Order, ties, top 10

    func testOrderIsTheRankingAndEqualScoresKeepIt() {
        let d = db([venue("a", "Employees Only", .drinks), venue("b", "Bar Pisellino", .drinks),
                    venue("c", "Attaboy", .drinks)],
                   ranks: [.drinks: ["b", "a", "c"]])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: ["a": 9.1, "b": 9.1, "c": 8.8])
        XCTAssertEqual(shelf.spots.map(\.name), ["Bar Pisellino", "Employees Only", "Attaboy"])
        XCTAssertEqual(shelf.spots.map(\.rank), [1, 2, 3], "a tie still counts 1, 2, 3")
        XCTAssertEqual(shelf.spots.map(\.score), [9.1, 9.1, 8.8])
    }

    func testAPlaceVisitedTwiceShowsOnceAtItsBestVisit() {
        let d = db([venue("b1", "Bar Pisellino", .drinks), venue("e1", "Employees Only", .drinks),
                    venue("b2", "bar  pisellino ", .drinks)],
                   ranks: [.drinks: ["b1", "e1", "b2"]])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: ["b1": 9.5, "e1": 9.0, "b2": 8.0])
        XCTAssertEqual(shelf.spots.map(\.venueId), ["b1", "e1"])
        XCTAssertEqual(shelf.spots.map(\.rank), [1, 2])
        XCTAssertEqual(shelf.count, 2)
    }

    func testPreviewIsTheTopThreeAndTopTenStopsAtTen() {
        let ids = (1...12).map { "v\($0)" }
        let d = db(ids.map { venue($0, "Place \($0)", .drinks) }, ranks: [.drinks: ids])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: [:])
        XCTAssertEqual(shelf.preview.map(\.rank), [1, 2, 3])
        XCTAssertEqual(shelf.topTen.count, 10)
        XCTAssertEqual(shelf.topTen.last?.rank, 10)
        XCTAssertEqual(shelf.countBadge, "12")
        XCTAssertEqual(shelf.seeAllLabel, "See all 12", "See all opens the whole list")
    }

    // MARK: Card copy

    func testCardCopy() {
        let d = db([venue("c1", "Le Bain", .club)], ranks: [.club: ["c1"]])
        let clubs = ListsShelves.shelf(.clubs, db: d, scores: [:])
        XCTAssertEqual(clubs.kind.title, "Top clubs")
        XCTAssertEqual(clubs.countSpoken, "1 club")
        XCTAssertEqual(clubs.seeAllLabel, "See all 1")
        let spot = try? XCTUnwrap(clubs.spots.first)
        XCTAssertEqual(spot.map { ListsShelves.spokenRow($0, scoreText: "8.9") }, "1, Le Bain, 8.9")
        XCTAssertEqual(spot.map { ListsShelves.spokenRow($0, scoreText: nil) }, "1, Le Bain")
    }

    func testEmptyShelvesInviteAndShowNoCount() {
        let shelves = ListsShelves.shelves(db: emptyDatabase(), scores: [:])
        XCTAssertTrue(ListsShelves.allEmpty(shelves))
        for shelf in shelves {
            XCTAssertNil(shelf.countBadge)
            XCTAssertNil(shelf.seeAllLabel)
        }
        XCTAssertEqual(ListShelfKind.bars.emptyLine, "Rank a few bars and your top 10 shows up here.")
        for kind in ListShelfKind.allCases {
            let line = kind.emptyLine.lowercased()
            for word in ["no ", "yet", "nothing", "haven't", "missing"] {
                XCTAssertFalse(line.contains(word), "\(kind): no failure tone (\(word))")
            }
        }
    }

    /// A shelf shows once it has 1 ranked place; the empty ones fold into one line. With nothing
    /// ranked, one card invites (and "Log last night →" sits under it).
    func testOnlyShelvesWithAPlaceShowAndTheRestFoldIntoOneLine() {
        let barsOnly = ListsShelves.shelves(db: db([venue("b1", "Bar Pisellino", .drinks)], ranks: [.drinks: ["b1"]]),
                                            scores: [:])
        XCTAssertEqual(ListsShelves.shown(barsOnly).map(\.kind), [.bars])
        XCTAssertEqual(ListsShelves.foldedLine(barsOnly), "No restaurants or clubs yet")

        let noClubs = ListsShelves.shelves(db: db([venue("b1", "Bar Pisellino", .drinks), venue("r1", "Dante", .dinner)],
                                                  ranks: [.drinks: ["b1"], .dinner: ["r1"]]), scores: [:])
        XCTAssertEqual(ListsShelves.shown(noClubs).map(\.kind), [.bars, .restaurants])
        XCTAssertEqual(ListsShelves.foldedLine(noClubs), "No clubs yet")

        let clubsOnly = ListsShelves.shelves(db: db([venue("c1", "Le Bain", .club)], ranks: [.club: ["c1"]]), scores: [:])
        XCTAssertEqual(ListsShelves.shown(clubsOnly).map(\.kind), [.clubs])
        XCTAssertEqual(ListsShelves.foldedLine(clubsOnly), "No bars or restaurants yet")

        let all = ListsShelves.shelves(db: db([venue("b1", "Bar Pisellino", .drinks), venue("r1", "Dante", .dinner),
                                               venue("c1", "Le Bain", .club)],
                                              ranks: [.drinks: ["b1"], .dinner: ["r1"], .club: ["c1"]]), scores: [:])
        XCTAssertEqual(ListsShelves.shown(all).count, 3)
        XCTAssertNil(ListsShelves.foldedLine(all))

        let none = ListsShelves.shelves(db: emptyDatabase(), scores: [:])
        XCTAssertEqual(ListsShelves.shown(none).map(\.kind), [.bars], "one inviting card, not three empty ones")
        XCTAssertNil(ListsShelves.foldedLine(none))
    }

    // MARK: Map pins

    func testPinsAreNumberedByShelfRankAndSkipUnlocatedSpots() {
        let d = db([venue("b1", "Bar Pisellino", .drinks, lat: 40.7323, lng: -74.0036),
                    venue("b2", "Employees Only", .drinks),
                    venue("b3", "Attaboy", .drinks, lat: 40.7193, lng: -73.9897),
                    venue("b4", "Dante", .drinks, lat: 0, lng: 0)],
                   ranks: [.drinks: ["b1", "b2", "b3", "b4"]])
        let pins = ListsMap.pins(for: ListsShelves.shelf(.bars, db: d, scores: [:]))
        XCTAssertEqual(pins.map(\.number), [1, 3], "a pin's number is its row's rank")
        XCTAssertEqual(pins.map(\.accessibilityLabel), ["1, Bar Pisellino", "3, Attaboy"])
    }

    func testOnlyTheTopTenArePinned() {
        let ids = (1...14).map { "v\($0)" }
        let venues = ids.enumerated().map { i, id in
            venue(id, "Place \(i)", .dinner, lat: 40.70 + Double(i) * 0.001, lng: -74.0)
        }
        let pins = ListsMap.pins(for: ListsShelves.shelf(.restaurants, db: db(venues, ranks: [.dinner: ids]), scores: [:]))
        XCTAssertEqual(pins.map(\.number), Array(1...10))
    }

    func testUsableCoordinates() {
        XCTAssertTrue(ListsMap.isUsable(latitude: 40.73, longitude: -74.0))
        XCTAssertFalse(ListsMap.isUsable(latitude: 0, longitude: 0))
        XCTAssertFalse(ListsMap.isUsable(latitude: 91, longitude: 0))
        XCTAssertFalse(ListsMap.isUsable(latitude: .nan, longitude: 0))
    }

    func testTheStripShowsTheShelfInViewElseTheFirstWithPins() {
        let d = db([venue("b1", "Bar Pisellino", .drinks, lat: 40.7323, lng: -74.0036),
                    venue("r1", "Via Carota", .dinner),
                    venue("c1", "Le Bain", .club, lat: 40.7408, lng: -74.0078)],
                   ranks: [.drinks: ["b1"], .dinner: ["r1"], .club: ["c1"]])
        let shelves = ListsShelves.shelves(db: d, scores: [:])
        XCTAssertEqual(ListsMap.shelfForMap(shelves, preferred: .clubs)?.kind, .clubs)
        XCTAssertEqual(ListsMap.shelfForMap(shelves, preferred: .restaurants)?.kind, .bars,
                       "a shelf with no locations falls back to one that has some")
        XCTAssertEqual(ListsMap.shelfForMap(shelves, preferred: nil)?.kind, .bars)

        let none = ListsShelves.shelves(db: db([venue("r1", "Lilia", .dinner)], ranks: [.dinner: ["r1"]]), scores: [:])
        XCTAssertNil(ListsMap.shelfForMap(none, preferred: nil), "no located spots: the strip hides")
    }

    func testRegionFitsEveryPinWithRoom() throws {
        let pins = [ListsMapPin(number: 1, venueId: "a", name: "A", latitude: 40.70, longitude: -74.02),
                    ListsMapPin(number: 2, venueId: "b", name: "B", latitude: 40.74, longitude: -73.98)]
        let r = try XCTUnwrap(ListsMap.region(for: pins))
        XCTAssertEqual(r.centerLatitude, 40.72, accuracy: 1e-9)
        XCTAssertEqual(r.centerLongitude, -74.00, accuracy: 1e-9)
        for p in pins {
            XCTAssertLessThan(abs(p.latitude - r.centerLatitude), r.latitudeDelta / 2)
            XCTAssertLessThan(abs(p.longitude - r.centerLongitude), r.longitudeDelta / 2)
        }
        XCTAssertGreaterThan(r.latitudeDelta, 0.04, "room around the outermost pins")
    }

    func testOnePinIsNotZoomedToStreetLevel() throws {
        let r = try XCTUnwrap(ListsMap.region(for: [ListsMapPin(number: 1, venueId: "a", name: "A",
                                                               latitude: 40.73, longitude: -74.0)]))
        XCTAssertEqual(r.latitudeDelta, ListsMap.minimumSpan)
        XCTAssertEqual(r.longitudeDelta, ListsMap.minimumSpan)
        XCTAssertNil(ListsMap.region(for: []))
    }

    func testStripCopy() {
        let d = db([venue("b1", "Bar Pisellino", .drinks, lat: 40.7323, lng: -74.0036)], ranks: [.drinks: ["b1"]])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: [:])
        XCTAssertEqual(ListsMap.chipTitle(shelf), "Top bars")
        XCTAssertEqual(ListsMap.accessibilitySummary(shelf), "Map of your top bars, 1 pinned")
    }

    // MARK: Saved

    func testWantToTryRowNeverShowsAZero() {
        XCTAssertEqual(ListsSaved.wantToTryCount(18), "18")
        XCTAssertNil(ListsSaved.wantToTryCount(0))
        XCTAssertNil(ListsSaved.wantToTryCount(nil))
        XCTAssertEqual(ListsSaved.wantToTrySubtitle(18), "Places you saved")
        XCTAssertEqual(ListsSaved.wantToTrySubtitle(0), "Save places for a night out")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(1), "Want to try, 1 place")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(18), "Want to try, 18 places")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(nil), "Want to try")
    }
}
