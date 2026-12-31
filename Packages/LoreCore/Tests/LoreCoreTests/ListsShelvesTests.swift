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

    /// The folded map on an iPhone 16 Pro: edge to edge, with Apple's marks and Open map along its foot.
    private let area = ListsMapArea(width: 402, height: 200, marks: 68)

    private func pin(_ n: Int, _ lat: Double, _ lng: Double) -> ListsMapPin {
        ListsMapPin(number: n, venueId: "v\(n)", name: "Place \(n)", latitude: lat, longitude: lng)
    }

    private func shelf(_ pins: [ListsMapPin]) -> ListShelf {
        ListShelf(kind: .bars, spots: pins.map {
            ListShelfSpot(rank: $0.number, venueId: $0.venueId, name: $0.name,
                          latitude: $0.latitude, longitude: $0.longitude)
        })
    }

    /// Where the pins are drawn, from what the app gives MapKit: the region and the nudges.
    private func drawn(_ pins: [ListsMapPin], in area: ListsMapArea) throws -> [(x: Double, y: Double)] {
        let r = try XCTUnwrap(ListsMap.scene([shelf(pins)], selected: .bars, in: area)).region
        let nudges = ListsMap.nudges(for: pins, in: area)
        func mercator(_ lat: Double) -> Double { asinh(tan(lat * .pi / 180)) }
        let north = mercator(r.centerLatitude + r.latitudeDelta / 2)
        let south = mercator(r.centerLatitude - r.latitudeDelta / 2)
        return pins.map { p in
            let n = nudges[p.venueId]
            return (x: ((p.longitude - r.centerLongitude) / r.longitudeDelta + 0.5) * area.width + (n?.dx ?? 0),
                    y: (north - mercator(p.latitude)) / (north - south) * area.height + (n?.dy ?? 0))
        }
    }

    /// The least map between two pins' edges. Below zero, they overlap.
    private func leastSpace(_ pins: [ListsMapPin], in area: ListsMapArea) throws -> Double {
        let spots = try drawn(pins, in: area)
        var least = Double.infinity
        for i in spots.indices {
            for j in spots.indices where j > i {
                let dx = spots[i].x - spots[j].x, dy = spots[i].y - spots[j].y
                let sides = ListsMap.pinSide(pins[i].number) + ListsMap.pinSide(pins[j].number)
                least = min(least, (dx * dx + dy * dy).squareRoot() - sides / 2)
            }
        }
        return least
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

    /// Re-rank from Lists uses the visit the shelf shows, and only while re-rank is on.
    func testRerankFromListsUsesTheVisitTheShelfShows() {
        let d = db([venue("b1", "Bar Pisellino", .drinks), venue("e1", "Employees Only", .drinks),
                    venue("b2", "bar  pisellino ", .drinks)],
                   ranks: [.drinks: ["b1", "e1", "b2"]])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: [:])
        let pisellino = shelf.spots[0]
        XCTAssertEqual(ListsShelves.rerankStopId(for: pisellino, db: d, rerankEnabled: true), "b1",
                       "the best-ranked visit, not the later one")
        XCTAssertNil(ListsShelves.rerankStopId(for: pisellino, db: d, rerankEnabled: false),
                     "re-rank off: no stop to open")
        let gone = ListShelfSpot(rank: 1, venueId: "missing", name: "Gone")
        XCTAssertNil(ListsShelves.rerankStopId(for: gone, db: d, rerankEnabled: true))
        XCTAssertTrue(ListsShelves.offersRerank(on: shelf, db: d, rerankEnabled: true))
        XCTAssertFalse(ListsShelves.offersRerank(on: shelf, db: d, rerankEnabled: false),
                       "re-rank off: Lists hides the option")
        XCTAssertFalse(ListsShelves.offersRerank(on: ListShelf(kind: .bars, spots: []), db: d, rerankEnabled: true),
                       "an empty shelf has nothing to re-rank")
    }

    func testTheMenuIsTheTopTenInOrder() {
        let ids = (1...12).map { "v\($0)" }
        let d = db(ids.map { venue($0, "Place \($0)", .drinks) }, ranks: [.drinks: ids])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: [:])
        XCTAssertEqual(shelf.topTen.map(\.rank), Array(1...10))
        XCTAssertEqual(shelf.topTen.map(\.venueId), Array(ids.prefix(10)))
        XCTAssertEqual(shelf.countBadge, "12")
        XCTAssertEqual(shelf.seeAllLabel, "See all 12", "See all opens the whole list")
    }

    /// "See all 3" under all three places promised more than there was. The menu shows ten.
    func testSeeAllOnlyWhenTheMenuLeavesSomeOut() {
        func label(_ count: Int) -> String? {
            let ids = (1...count).map { "v\($0)" }
            return ListsShelves.shelf(.bars, db: db(ids.map { venue($0, "Place \($0)", .drinks) }, ranks: [.drinks: ids]),
                                      scores: [:]).seeAllLabel
        }
        XCTAssertEqual(label(3), "See list")
        XCTAssertEqual(label(10), "See list")
        XCTAssertEqual(label(11), "See all 11")
    }

    // MARK: The category on screen

    func testTheCategoryOnScreenIsTheOnePickedElseTheFirst() {
        let d = db([venue("b1", "Attaboy", .drinks), venue("c1", "Le Bain", .club)],
                   ranks: [.drinks: ["b1"], .club: ["c1"]])
        let shown = ListsShelves.shown(ListsShelves.shelves(db: d, scores: [:]))
        XCTAssertEqual(ListsShelves.selected(shown, picked: nil)?.kind, .bars)
        XCTAssertEqual(ListsShelves.selected(shown, picked: .clubs)?.kind, .clubs)
        XCTAssertEqual(ListsShelves.selected(shown, picked: .restaurants)?.kind, .bars,
                       "a category whose last place went falls back to one that shows")
        XCTAssertNil(ListsShelves.selected([], picked: .bars))

        let none = ListsShelves.shown(ListsShelves.shelves(db: emptyDatabase(), scores: [:]))
        XCTAssertEqual(ListsShelves.selected(none, picked: nil)?.kind, .bars, "the invitation")
    }

    // MARK: Card copy

    func testCardCopy() {
        let d = db([venue("c1", "Le Bain", .club)], ranks: [.club: ["c1"]])
        let clubs = ListsShelves.shelf(.clubs, db: d, scores: [:])
        XCTAssertEqual(clubs.kind.title, "Top clubs")
        XCTAssertEqual(clubs.countSpoken, "1 club")
        XCTAssertEqual(clubs.seeAllLabel, "See list", "its one place is already on the card")
        let spot = try? XCTUnwrap(clubs.spots.first)
        XCTAssertEqual(spot.map { ListsShelves.spokenRow($0, scoreText: "8.9") }, "1, Le Bain, 8.9")
        XCTAssertEqual(spot.map { ListsShelves.spokenRow($0, scoreText: nil) }, "1, Le Bain")
        let placed = ListShelfSpot(rank: 2, venueId: "v", name: "Employees Only", area: "West Village")
        XCTAssertEqual(ListsShelves.spokenRow(placed, scoreText: "8.9"), "2, Employees Only, West Village, 8.9",
                       "everything the row shows")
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
    /// ranked, one card invites (and "Log a night" sits under it).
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
        XCTAssertNil(ListsMap.shelfForMap(none, preferred: nil), "no located spots: the map hides")
        XCTAssertNil(ListsMap.scene(none, selected: .restaurants, in: area))
        XCTAssertNil(ListsMap.scene([], selected: nil, in: area))
    }

    /// The pins are numbered like the rows under them, so they're never another category's.
    func testTheMapPinsOnlyTheCategoryOnScreen() throws {
        let d = db([venue("b1", "Bar Pisellino", .drinks, lat: 40.7323, lng: -74.0036),
                    venue("r1", "Via Carota", .dinner),
                    venue("c1", "Le Bain", .club, lat: 40.7408, lng: -74.0078)],
                   ranks: [.drinks: ["b1"], .dinner: ["r1"], .club: ["c1"]])
        let shelves = ListsShelves.shelves(db: d, scores: [:])
        let bars = try XCTUnwrap(ListsMap.scene(shelves, selected: .bars, in: area))
        XCTAssertEqual(bars.pins.map(\.name), ["Bar Pisellino"])
        let clubs = try XCTUnwrap(ListsMap.scene(shelves, selected: .clubs, in: area))
        XCTAssertEqual(clubs.pins.map(\.name), ["Le Bain"])
        XCTAssertNotEqual(clubs.region, bars.region, "the map moves to the category's places")

        let restaurants = try XCTUnwrap(ListsMap.scene(shelves, selected: .restaurants, in: area))
        XCTAssertEqual(restaurants.pins, [], "no locations: no pins, not the bars'")
        XCTAssertEqual(restaurants.region, bars.region, "the map stays where there are places")
        XCTAssertEqual(ListsMap.accessibilitySummary(shelves[1]), "Map of your top restaurants, none pinned")
    }

    /// The map felt hidden behind the list (Noah, Dec 27): it's a taller strip, and folds out over most of the
    /// page with the list's start still under it.
    func testTheMapFoldsOut() {
        XCTAssertEqual(ListsMap.stripHeight(accessibilityText: false), 200)
        XCTAssertEqual(ListsMap.stripHeight(accessibilityText: true), 240)
        XCTAssertLessThan(ListsMap.stripHeight(accessibilityText: false) / 667, 0.31, "the list has most of the smallest phone")
        for visible in [560.0, 700, 760] {
            let open = ListsMap.openHeight(visible: visible, accessibilityText: false)
            XCTAssertEqual(open, visible * 0.7, accuracy: 0.5)
            XCTAssertGreaterThan(visible - open - 32 - 56, 70, "the chips are still on screen at \(visible)")
        }
        XCTAssertEqual(ListsMap.openHeight(visible: 0, accessibilityText: false), 200, "never shorter than folded")
        XCTAssertEqual(ListsMap.openHeight(visible: .nan, accessibilityText: true), 240)
    }

    /// The map goes on behind the status bar: more of it to the north, at the same scale, so no pin moves.
    func testTheMapBehindTheStatusBarIsMoreMapNotAnotherScale() throws {
        let one = shelf([pin(1, 40.7323, -74.0036), pin(2, 40.7193, -73.9897)])
        let plain = try XCTUnwrap(ListsMap.scene([one], selected: .bars, in: area)).region
        let tall = try XCTUnwrap(ListsMap.scene([one], selected: .bars, in: area, above: 60)).region
        XCTAssertEqual(tall.longitudeDelta, plain.longitudeDelta, accuracy: 1e-9)
        XCTAssertEqual(tall.centerLongitude, plain.centerLongitude, accuracy: 1e-9)
        XCTAssertEqual(tall.centerLatitude - tall.latitudeDelta / 2, plain.centerLatitude - plain.latitudeDelta / 2, accuracy: 1e-9)
        XCTAssertEqual(tall.latitudeDelta / plain.latitudeDelta, 260.0 / 200, accuracy: 1e-3)
    }

    /// Where a pin is drawn is a place on the map, so it can be tapped there and stays with the map as it moves.
    func testPinsAreDrawnApartHoweverTheMapIsZoomed() throws {
        let pins = [pin(1, 40.7323, -74.0036), pin(2, 40.7193, -73.9897), pin(3, 40.7197, -73.9888), pin(4, 40.7197, -73.9888)]
        let framed = try XCTUnwrap(ListsMap.scene([shelf(pins)], selected: .bars, in: area)).region
        func least(_ drawn: [ListsMapPin], _ r: ListsMapRegion) -> Double {
            let scale = area.width / r.longitudeDelta
            func y(_ lat: Double) -> Double { asinh(tan(lat * .pi / 180)) * 180 / .pi * scale }
            var least = Double.infinity
            for a in drawn { for b in drawn where b.number > a.number {
                let dx = (a.longitude - b.longitude) * scale, dy = y(a.latitude) - y(b.latitude)
                least = min(least, (dx * dx + dy * dy).squareRoot() - ListsMap.pinGap(a.number, b.number))
            } }
            return least
        }
        XCTAssertGreaterThan(least(ListsMap.drawnPins(pins, in: area), framed), -0.5)
        var moved: [Double] = []
        for zoom in [0.5, 1, 4, 20] {
            let r = ListsMapRegion(centerLatitude: 40.72, centerLongitude: -73.99,
                                   latitudeDelta: framed.latitudeDelta / zoom, longitudeDelta: framed.longitudeDelta / zoom)
            let drawn = ListsMap.drawnPins(pins, in: area, shown: r)
            XCTAssertEqual(drawn.map(\.number), pins.map(\.number))
            XCTAssertGreaterThan(least(drawn, r), -0.5, "\(zoom)")
            moved.append(abs(drawn[1].longitude - pins[1].longitude) + abs(drawn[1].latitude - pins[1].latitude))
        }
        XCTAssertLessThan(moved[3], moved[0], "closer in, closer to where it is")
        XCTAssertEqual(ListsMap.drawnPins([pins[0]], in: area), [pins[0]])
        XCTAssertEqual(ListsMap.drawnPins([], in: area), [])
        let broken = ListsMapRegion(centerLatitude: 0, centerLongitude: 0, latitudeDelta: 0, longitudeDelta: 0)
        XCTAssertEqual(ListsMap.drawnPins(pins, in: area, shown: broken), pins)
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

    /// Attaboy and Double Chicken Please are a block apart: #5's number was hidden behind #3.
    func testPinsABlockApartAreNudgedSoBothNumbersShow() throws {
        let pins = [pin(1, 40.7323, -74.0036), pin(2, 40.7337, -74.0060), pin(3, 40.7193, -73.9897),
                    pin(4, 40.7305, -74.0021), pin(5, 40.7197, -73.9888)]
        for map in [area, ListsMapArea(width: 345, height: 132, marks: 0)] {
            XCTAssertGreaterThan(try leastSpace(pins, in: map), 1)
            for n in ListsMap.nudges(for: pins, in: map).values {
                XCTAssertLessThan(abs(n.dx) + abs(n.dy), 30, "still about where the place is")
            }
        }
    }

    /// Ben, Dec 27: ten bars around downtown Manhattan (`lists-ten-dark`) piled on top of each other,
    /// since 21 pt between centers was less than a pin's own width.
    func testTenPinsDowntownDontOverlap() throws {
        let pins = [pin(1, 40.7323, -74.0036), pin(2, 40.7337, -74.0060), pin(3, 40.7193, -73.9897),
                    pin(4, 40.7305, -74.0021), pin(5, 40.7197, -73.9888), pin(6, 40.7259, -73.9846),
                    pin(7, 40.7271, -73.9837), pin(8, 40.7326, -73.9985), pin(9, 40.7033, -74.0110),
                    pin(10, 40.7255, -73.9846)]
        for (height, marks) in [(200.0, 68.0), (240, 82), (500, 68)] {
            let map = ListsMapArea(width: 402, height: height, marks: marks)
            XCTAssertGreaterThan(try leastSpace(pins, in: map), 1, "map shows between every two pins")
            for n in ListsMap.nudges(for: pins, in: map).values {
                XCTAssertLessThan((n.dx * n.dx + n.dy * n.dy).squareRoot(), 40, "still about where the place is")
            }
        }
    }

    func testPinsAreAPinsWidthApartAndTheRoomClearsTheBiggest() {
        for (a, b) in [(1, 2), (2, 1), (9, 10)] {
            XCTAssertGreaterThan(ListsMap.pinGap(a, b), (ListsMap.pinSide(a) + ListsMap.pinSide(b)) / 2)
        }
        XCTAssertGreaterThan(ListsMapArea.edge, ListsMap.pinSide(1) / 2)
        XCTAssertGreaterThan(ListsMapArea.marksEdge, ListsMap.pinSide(1) / 2)
    }

    func testPinsWithRoomStayPutAndTheSameSpotTwiceSplits() {
        let map = ListsMapArea(width: 345, height: 132, marks: 0)
        XCTAssertEqual(ListsMap.nudges(for: [pin(1, 40.70, -74.02), pin(2, 40.74, -73.98)], in: map), [:])
        XCTAssertEqual(ListsMap.nudges(for: [], in: map), [:])
        let split = ListsMap.nudges(for: [pin(1, 40.70, -74.02), pin(2, 40.70, -74.02)], in: map)
        XCTAssertEqual((split["v2"]?.dx ?? 0) - (split["v1"]?.dx ?? 0), ListsMap.pinGap(1, 2), accuracy: 0.1)
    }

    /// On the smallest phones a pin sat 22 pt above the panel, by Apple's logo and Legal link, and
    /// one pushed off another could land on them.
    func testEveryPinKeepsClearOfApplesMarksOnEveryPhone() throws {
        // SE and 13 mini, 16, 16 Pro, 16 Plus, 16 Pro Max, at both the folded map's heights and the open one's.
        let phones: [(width: Double, height: Double, marks: Double)] = [375.0, 393, 402, 430, 440].flatMap { width in
            [(width: width, height: ListsMap.stripHeight(accessibilityText: false), marks: 68.0),
             (width: width, height: ListsMap.stripHeight(accessibilityText: true), marks: 82),
             (width: width, height: ListsMap.openHeight(visible: 700, accessibilityText: false), marks: 68)]
        }
        let layouts: [(name: String, pins: [ListsMapPin])] = [
            ("one", [pin(1, 40.73, -74.0)]),
            ("a pile at the south end", [pin(1, 40.75, -74.0)] + (2...10).map { pin($0, 40.70, -74.0 + Double($0) * 1e-5) }),
            ("a pile in the marks' corner", [pin(1, 40.75, -73.95)] + (2...10).map { pin($0, 40.70, -74.02) }),
            ("up an avenue", (1...10).map { pin($0, 40.70 + Double($0) * 0.004, -74.0) }),
            ("along a street", (1...10).map { pin($0, 40.70, -74.0 + Double($0) * 0.004) }),
            ("all one place", (1...10).map { pin($0, 40.70, -74.0) }),
            ("New York and London", [pin(1, 40.73, -74.0), pin(2, 51.51, -0.13), pin(3, 51.51, -0.131)]),
        ]
        for phone in phones {
            let map = ListsMapArea(width: phone.width, height: phone.height, marks: phone.marks)
            for (name, pins) in layouts {
                let spots = try drawn(pins, in: map)
                for (pin, spot) in zip(pins, spots) {
                    let half = ListsMap.pinSide(pin.number) / 2
                    XCTAssertLessThan(spot.y + half, map.height - map.marks, "\(name), \(phone)")
                    XCTAssertGreaterThan(spot.y - half, 0, "\(name), \(phone)")
                    XCTAssertGreaterThan(spot.x - half, 0, "\(name), \(phone)")
                    XCTAssertLessThan(spot.x + half, map.width, "\(name), \(phone)")
                }
                XCTAssertGreaterThan(try leastSpace(pins, in: map), 1, "\(name), \(phone): every number shows")
            }
        }
    }

    func testTheMapNeverZoomsToStreetLevelAndHasAFrameBeforeTheFirstLayout() throws {
        let one = shelf([pin(1, 40.73, -74.0)])
        let r = try XCTUnwrap(ListsMap.scene([one], selected: .bars, in: area)).region
        XCTAssertEqual(r.latitudeDelta, ListsMap.minimumSpan, accuracy: 1e-4)

        for map in [ListsMapArea(width: 0, height: 0, marks: 30), ListsMapArea(width: .nan, height: -80, marks: 30)] {
            let r = try XCTUnwrap(ListsMap.scene([one], selected: .bars, in: map)).region
            for value in [r.centerLatitude, r.centerLongitude, r.latitudeDelta, r.longitudeDelta] {
                XCTAssertTrue(value.isFinite)
            }
            XCTAssertGreaterThan(r.latitudeDelta, 0)
        }
    }

    // MARK: The page as it scrolls

    /// Rows scrolled under the clock showed through its scrim.
    func testTheStatusBarIsSolidOnceThePageScrolls() {
        XCTAssertEqual(ListsPage.statusBarBacking(offset: 0), 0, "at rest nothing is behind it")
        XCTAssertEqual(ListsPage.statusBarBacking(offset: -80), 0, "pulled down")
        XCTAssertEqual(ListsPage.statusBarBacking(offset: 6), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ListsPage.statusBarBacking(offset: 12), 1)
        XCTAssertEqual(ListsPage.statusBarBacking(offset: 900), 1)
        XCTAssertEqual(ListsPage.statusBarBacking(offset: .nan), 0)
        XCTAssertLessThanOrEqual(ListsPage.backingDistance, 12, "solid before the first chip is there")
        XCTAssertEqual(ListsPage.statusBarBacking(offset: 20, overMap: true), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ListsPage.statusBarBacking(offset: 40, overMap: true), 1)
        XCTAssertLessThan(ListsPage.mapBackingDistance, ListsMap.stripHeight(accessibilityText: false), "solid before the list is there")
    }

    /// Going from ten bars to two clubs, far down, pulled the page out from under the finger.
    func testSwitchingToAShorterMenuGoesToItsStartOnlyWhenItHasTo() {
        func after(_ offset: Double, old: Double, new: Double) -> Double? {
            ListsPage.offsetAfterSwitch(offset: offset, visibleHeight: 800, menuTop: 240, oldFoot: old, newFoot: new)
        }
        XCTAssertNil(after(0, old: 1000, new: 500), "at the top")
        XCTAssertNil(after(240, old: 1000, new: 500), "the chips are in view")
        XCTAssertEqual(after(600, old: 1000, new: 500), 240, "it would end above the screen")
        XCTAssertEqual(after(300, old: 1000, new: 900), 240, "it would end partway up")
        XCTAssertNil(after(500, old: 500, new: 1000), "longer")
        XCTAssertNil(after(500, old: 1000, new: 1000), "as long")
        XCTAssertNil(after(300, old: 2000, new: 1500), "both run past the screen, at large text")
    }

    func testThePageIsTallEnoughForTheChipsToStayPut() {
        // With 800 pt showing, the page scrolls as far as its height less that.
        XCTAssertEqual(ListsPage.minimumHeight(menuTop: 240, visibleHeight: 800, categories: 3) - 800, 240)
        XCTAssertEqual(ListsPage.minimumHeight(menuTop: 240, visibleHeight: 800, categories: 1), 0, "nothing to switch to")
    }

    // MARK: Your nights at a place

    private func visit(_ id: String, _ date: String, title: String = "WV Holiday Bar Crawl", friend: Bool = false) -> PlaceVisit {
        PlaceVisit(night: PlaceNight(id: id, owner: friend ? .init(id: "u-sam", name: "Sam") : nil, title: title, date: date,
                                     stops: []), stops: [])
    }

    func testARowSaysYourNightsThereAndNeverAFriends() throws {
        var nyc = Calendar(identifier: .gregorian)
        nyc.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(nyc.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 20)))
        let three = try XCTUnwrap(ListPlaceHistory.make([visit("sam", "2026-12-24", friend: true), visit("a", "2026-12-18"),
                                                         visit("b", "2026-11-02"), visit("c", "2025-07-04")]))
        XCTAssertEqual(three.nights, 3)
        XCTAssertEqual(three.line(now: now, calendar: nyc), "3 nights, last Dec 18")
        XCTAssertEqual(three.lastLine(now: now, calendar: nyc), "Last there Dec 18 \u{00B7} WV Holiday Bar Crawl")
        let old = try XCTUnwrap(ListPlaceHistory.make([visit("c", "2025-07-04", title: " ")]))
        XCTAssertEqual(old.line(now: now, calendar: nyc), "1 night, Jul 4, 2025", "another year says so")
        XCTAssertEqual(old.lastLine(now: now, calendar: nyc), "Last there Jul 4, 2025")
        let undated = try XCTUnwrap(ListPlaceHistory.make([visit("d", "")]))
        XCTAssertEqual(undated.line(now: now, calendar: nyc), "1 night")
        XCTAssertEqual(undated.lastLine(now: now, calendar: nyc), "WV Holiday Bar Crawl")
        XCTAssertNil(ListPlaceHistory.make([visit("sam", "2026-12-24", friend: true)]))
        XCTAssertNil(ListPlaceHistory.make([]))
        let spot = ListShelfSpot(rank: 2, venueId: "v", name: "Dante", area: "Greenwich Village")
        XCTAssertEqual(ListsShelves.spokenRow(spot, history: "3 nights, last Dec 18", scoreText: "9.1"),
                       "2, Dante, Greenwich Village, 3 nights, last Dec 18, 9.1")
    }

    func testMapCopy() {
        let d = db([venue("b1", "Bar Pisellino", .drinks, lat: 40.7323, lng: -74.0036)], ranks: [.drinks: ["b1"]])
        let shelf = ListsShelves.shelf(.bars, db: d, scores: [:])
        XCTAssertEqual(ListsMap.accessibilitySummary(shelf), "Map of your top bars, 1 pinned")
    }

    // MARK: Saved

    func testWantToTryRowNeverShowsAZero() {
        XCTAssertEqual(ListsSaved.wantToTryCount(18), "18")
        XCTAssertNil(ListsSaved.wantToTryCount(0))
        XCTAssertNil(ListsSaved.wantToTryCount(nil))
        XCTAssertEqual(ListsSaved.wantToTrySubtitle(18), "Places you saved")
        XCTAssertEqual(ListsSaved.wantToTrySubtitle(0), "Places you want to go")
        XCTAssertFalse(ListsSaved.isShown(rows: 0, failed: false, inReview: 0), "nobody is offered an empty one")
        XCTAssertTrue(ListsSaved.isShown(rows: 1, failed: false, inReview: 0))
        XCTAssertTrue(ListsSaved.isShown(rows: 0, failed: true, inReview: 0), "they may have some")
        XCTAssertTrue(ListsSaved.isShown(rows: 0, failed: false, inReview: 2), "imported, and still to match")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(1), "Want to try, 1 place")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(18), "Want to try, 18 places")
        XCTAssertEqual(ListsSaved.wantToTrySpoken(nil), "Want to try")
    }

    func testWantToTryLineIsTheCountOnceThereIsOne() {
        XCTAssertEqual(ListsSavedState.filled(18).rowLine, "18 saved")
        for state in [ListsSavedState.loading, .failed, .empty] {
            XCTAssertEqual(state.rowLine, state.subtitle, "\(state)")
            XCTAssertFalse(state.rowLine.contains("0"), "\(state)")
        }
    }
}
