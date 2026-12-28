import XCTest
@testable import LoreCore

/// What Lore keeps for opening offline: whose it is, when it goes, and that a night ranked against an
/// old copy never moves anything else in the server's order.
final class SavedCopiesTests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private let other = "88888888-8888-4888-8888-888888888888"
    private var root: URL!
    private var copies: SavedCopies!

    override func setUp() {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("SavedCopies-\(UUID().uuidString)")
        copies = SavedCopies(root: root)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // MARK: The files

    func testACopyIsReadBackAfterARelaunchByItsOwnAccountOnly() {
        copies.save(["a"], "feed", for: me)
        copies.save(["a", "b"], "feed", for: me)
        copies.flush()
        let next = SavedCopies(root: root)
        XCTAssertEqual(next.load([String].self, "feed", for: me.uppercased()), ["a", "b"])
        XCTAssertNil(next.load([String].self, "feed", for: other))
        XCTAssertNil(next.load([Int].self, "feed", for: me), "a copy that doesn't read is none")
        XCTAssertNil(next.load([String].self, "library", for: me))
    }

    func testACopyMovedIntoAnotherAccountsFolderIsNotRead() throws {
        copies.save(["a"], "feed", for: me)
        copies.flush()
        try FileManager.default.moveItem(at: root.appendingPathComponent(me), to: root.appendingPathComponent(other))
        XCTAssertNil(copies.load([String].self, "feed", for: other))
    }

    func testClearTakesEveryAccountAndWhatWasOnItsWay() {
        copies.save(["a"], "feed", for: other)
        copies.flush()
        copies.save(["b"], "feed", for: me)
        copies.clear()
        copies.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        copies.save(["c"], "feed", for: me)
        XCTAssertEqual(copies.load([String].self, "feed", for: me), ["c"], "the next sign-in keeps its own")
    }

    func testAnOldCopyIsNotShownAndAChangeKeepsItsAge() {
        let then = Date(timeIntervalSince1970: 1_000_000)
        copies.save(["sam", "ava"], "feed", for: me, now: then)
        copies.change([String].self, "feed", for: me) { $0.removeAll { $0 == "sam" } }
        let week = OfflineCopy.friendsMaxAge
        XCTAssertEqual(copies.load([String].self, "feed", for: me, maxAge: week, now: then + week - 1), ["ava"])
        XCTAssertNil(copies.load([String].self, "feed", for: me, maxAge: week, now: then + week + 1))
        XCTAssertNil(copies.load([String].self, "feed", for: me), "and it is off the phone")
    }

    // MARK: The library

    private func library(_ nights: [(String, Bucket?)], drinks: [(String, Bucket)] = []) -> AppDatabase {
        var d = emptyDatabase()
        for (id, bucket) in nights {
            d.evenings[id] = Evening(id: id, title: id, person: "", date: "2026-12-09", stopIds: [])
            d.eveningRank.append(id)
            d.eveningBucket[id] = bucket
        }
        for (id, bucket) in drinks {
            d.items[id] = Venue(id: id, name: id, category: .drinks, eveningId: nights[0].0, bucket: bucket)
        }
        d.catRanks[.drinks] = drinks.map(\.0)
        return d
    }

    func testTheLibraryComesBackAsItWas() throws {
        var d = library([("a", .loved), ("b", .fine), ("u", nil)], drinks: [("s1", .loved), ("s2", .meh)])
        d.highlights = ["s1"]
        d.evenings["b"]?.privacy = .onlyMe
        d.evenings["u"]?.serverScore = 4.2
        copies.save(SavedLibrary(d), "library", for: me)
        let back = try XCTUnwrap(copies.load(SavedLibrary.self, "library", for: me)).database
        XCTAssertEqual(back.eveningRank, d.eveningRank)
        XCTAssertEqual(back.eveningBucket, d.eveningBucket)
        XCTAssertEqual(back.catRanks, d.catRanks)
        XCTAssertEqual(back.highlights, d.highlights)
        XCTAssertEqual(back.evenings["b"]?.privacy, .onlyMe)
        XCTAssertEqual(eveningScoresFor(back), eveningScoresFor(d))
    }

    func testWhatHasNotBeenSentIsOnTopOfTheCopy() throws {
        let server = library([("a", .loved), ("b", .loved)])
        var logged = server
        logged.evenings["new"] = Evening(id: "new", title: "New", person: "", date: "2026-12-20", stopIds: ["n1"])
        logged.items["n1"] = Venue(id: "n1", name: "Smalls", category: .drinks, eveningId: "new", bucket: .loved)
        logged.catRanks[.drinks] = ["n1"]
        logged.eveningRank = ["a", "new", "b"]
        logged.eveningBucket["new"] = .loved
        let night = try XCTUnwrap(OutboxNight(nightId: "new", in: logged, ownerId: me, createdAt: Date()))

        let shown = SavedLibrary(server).database(with: [night], ranks: nil)
        XCTAssertEqual(shown.eveningRank, ["a", "new", "b"])
        XCTAssertEqual(shown.catRanks[.drinks], ["n1"])

        // The copy may have the night already: it isn't there twice.
        let again = SavedLibrary(logged).database(with: [night], ranks: nil)
        XCTAssertEqual(again.eveningRank, ["a", "new", "b"])
    }

    // MARK: A night ranked against the copy

    func testANightRankedOfflineLandsByItsNeighborsInTheServersOrder() {
        var shown = library([("a", .loved), ("b", .loved), ("c", .loved)])
        shown.evenings["new"] = Evening(id: "new", title: "New", person: "", date: "2026-12-20", stopIds: [])
        shown.eveningRank = ["a", "b", "new", "c"]
        shown.eveningBucket["new"] = .loved
        // Meanwhile, on another phone: two more nights on top, and b moved to the end.
        var server = library([("x", .loved), ("y", .loved), ("a", .loved), ("c", .loved), ("b", .loved)])
        server.evenings["new"] = shown.evenings["new"]
        server.eveningBucket["new"] = .loved
        server.eveningRank.insert("new", at: 2)
        SavedCopyRanks.place(["new"], rankedIn: shown, into: &server)
        XCTAssertEqual(server.eveningRank, ["x", "y", "a", "c", "b", "new"], "right under b, the night it lost to")
    }

    func testWithNoNightInCommonItGoesLastOfItsRatingNotFirst() {
        XCTAssertEqual(SavedCopyRanks.place(["new"], as: ["new"], into: ["new", "x", "y", "z"],
                                            bucket: { ["new": .loved, "x": .loved, "y": .loved, "z": .fine][$0] }),
                       ["x", "y", "new", "z"])
    }

    /// The one that matters: whatever changed on the server, only the waiting nights are placed.
    func testNothingElseEverMoves() {
        var random = SystemRandomNumberGenerator()
        let ratings: [Bucket] = [.loved, .fine, .meh]
        for _ in 0..<400 {
            let count = Int.random(in: 0...9, using: &random)
            let ids = (0..<count).map { "n\($0)" }
            var bucket: [String: Bucket] = [:]
            for id in ids where Int.random(in: 0..<8, using: &random) > 0 { bucket[id] = ratings.randomElement(using: &random) }
            let waiting: Set<String> = ["w1", "w2"]
            for id in waiting { bucket[id] = ratings.randomElement(using: &random) }
            var shown = ids.filter { _ in Bool.random(using: &random) }.shuffled(using: &random)
            var server = ids.shuffled(using: &random)
            for id in waiting {
                shown.insert(id, at: Int.random(in: 0...shown.count, using: &random))
                server.insert(id, at: Int.random(in: 0...server.count, using: &random))
            }
            let placed = SavedCopyRanks.place(waiting, as: shown, into: server) { bucket[$0] }
            XCTAssertEqual(placed.filter { !waiting.contains($0) }, server.filter { !waiting.contains($0) })
            XCTAssertEqual(placed.sorted(), server.sorted())
        }
    }

    // MARK: Words

    func testTheLineOnlySpeaksWhenSomethingMayBeOld() {
        func line(_ offline: Bool, _ failed: Bool, _ saved: Bool, _ waiting: Int = 0) -> String? {
            OfflineCopy.line(offline: offline, refreshFailed: failed, hasSaved: saved, nightsWaiting: waiting)
        }
        XCTAssertNil(line(false, false, true), "a refresh on its way says nothing")
        XCTAssertNil(line(false, true, false))
        XCTAssertEqual(line(true, false, true), "No connection. Showing your last update.")
        XCTAssertEqual(line(true, false, false), "No connection.")
        XCTAssertEqual(line(false, true, true), "Couldn't refresh. Showing your last update.")
        XCTAssertEqual(line(true, true, true, 1), "No connection. Your new night is saved on this phone.")
        XCTAssertEqual(line(true, true, true, 2), "No connection. Your 2 new nights are saved on this phone.")
    }

    // MARK: How long a read waits

    func testReadsGiveUpSoonerAndEverythingElseWaitsAsBefore() {
        XCTAssertEqual(ReadLimits.limit(method: "GET", path: "/rest/v1/nights"), 10)
        XCTAssertEqual(ReadLimits.limit(method: "POST", path: "/rest/v1/rpc/ranked_feed"), 10)
        XCTAssertEqual(ReadLimits.limit(method: "POST", path: "/storage/v1/object/sign/night-photos"), 10)
        for (method, path) in [("POST", "/rest/v1/nights"), ("PATCH", "/rest/v1/nights"), ("DELETE", "/rest/v1/follows"),
                               ("POST", "/rest/v1/rpc/delete_my_account"), ("POST", "/rest/v1/rpc/list_my_account_files"),
                               ("POST", "/rest/v1/rpc/add_stop_with_rank"), ("POST", "/auth/v1/token"),
                               ("GET", "/auth/v1/user"), ("POST", "/storage/v1/object/night-photos/a.jpg")] {
            XCTAssertNil(ReadLimits.limit(method: method, path: path), "\(method) \(path)")
        }
    }

    // MARK: Places

    func testPlacesOnThePhoneYoursFirstAndEachOnce() {
        let own = [PhonePlace(name: "Café Dante", category: .drinks, latitude: 40.7, longitude: -74), PhonePlace(name: "Bar Pisellino")]
        let saved = [PhonePlace(name: "Dante"), PhonePlace(name: "Danny's")]
        let friends = [PhonePlace(name: "dante"), PhonePlace(name: "Smalls")]
        XCTAssertEqual(PlacesOnPhone.matches("dan", in: [own, saved, friends]).map(\.name), ["Café Dante", "Dante", "Danny's"])
        XCTAssertEqual(PlacesOnPhone.matches("cafe d", in: [own]).map(\.name), ["Café Dante"])
        XCTAssertEqual(PlacesOnPhone.matches("dan", in: [own, saved], limit: 1).map(\.name), ["Café Dante"])
        XCTAssertTrue(PlacesOnPhone.matches("d", in: [own, saved]).isEmpty)
        XCTAssertEqual(PlacesOnPhone.named(" smalls ", in: [own, saved, friends])?.name, "Smalls")
        XCTAssertNil(PlacesOnPhone.named("small", in: [own, saved, friends]))
    }

    func testSomeonesPlaceIsNeverOffered() {
        var d = library([("a", .loved)], drinks: [("s1", .loved)])
        d.items["home"] = Venue(id: "home", name: "Sam's place", category: .other, eveningId: "a", subtype: PrivatePlace.subtype)
        XCTAssertEqual(PhonePlace.own(d).map(\.name), ["s1"])
        let night = PlaceNight(id: "f", owner: .init(id: other, name: "Sam"), title: "T", date: "2026-12-01", stops: [
            PlaceStop(stopId: "1", order: 0, name: "Sam's place", subtype: PrivatePlace.subtype),
            PlaceStop(stopId: "2", order: 1, name: "Smalls", category: "Club"),
        ])
        XCTAssertEqual(PhonePlace.friends([night]), [PhonePlace(name: "Smalls", category: .club)])
    }
}
