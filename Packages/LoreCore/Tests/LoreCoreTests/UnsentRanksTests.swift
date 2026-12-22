import XCTest
@testable import LoreCore

/// A re-rank made offline, kept through a relaunch, and a friend's tag kept with its night.
final class UnsentRanksTests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private var root: URL!
    private var outbox: NightOutbox!

    override func setUp() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnsentRanksTests-\(UUID().uuidString)", isDirectory: true)
        outbox = NightOutbox(root: root)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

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

    private func kept(_ d: AppDatabase) -> UnsentRanks {
        UnsentRanks(ownerId: me, db: d, savedAt: Date(timeIntervalSince1970: 1))
    }

    /// The bug: re-rank offline, close the app, and the old order came back.
    func testAReRankSurvivesARelaunch() throws {
        var mine = library([("a", .loved), ("b", .loved), ("c", .fine)], drinks: [("s1", .loved), ("s2", .loved)])
        mine.eveningRank = ["c", "b", "a"]
        mine.eveningBucket["c"] = .loved
        mine.catRanks[.drinks] = ["s2", "s1"]
        mine.items["s1"]?.bucket = .fine
        XCTAssertTrue(outbox.saveRanks(kept(mine)))

        var loaded = library([("a", .loved), ("b", .loved), ("c", .fine)], drinks: [("s1", .loved), ("s2", .loved)])
        let ranks = try XCTUnwrap(NightOutbox(root: root).ranks(for: me.uppercased()))
        ranks.apply(to: &loaded)
        XCTAssertEqual(loaded.eveningRank, ["c", "b", "a"])
        XCTAssertEqual(loaded.eveningBucket["c"], .loved)
        XCTAssertEqual(loaded.catRanks[.drinks], ["s2", "s1"])
        XCTAssertEqual(loaded.items["s1"]?.bucket, .fine)
    }

    func testApplyingTheSameOrderChangesNothing() {
        let d = library([("a", .loved), ("b", .fine), ("u", nil)], drinks: [("s1", .loved)])
        var loaded = d
        kept(d).apply(to: &loaded)
        XCTAssertEqual(loaded.eveningRank, d.eveningRank)
        XCTAssertEqual(loaded.eveningBucket, d.eveningBucket)
        XCTAssertEqual(loaded.catRanks, d.catRanks)
    }

    /// Logged or deleted on another phone meanwhile.
    func testNightsTheOrderNeverKnewGoInAndDeletedOnesStayOut() {
        let mine = library([("b", .loved), ("a", .loved), ("gone", .fine), ("c", .meh)], drinks: [("s1", .loved), ("s9", .fine)])
        var loaded = library([("a", .loved), ("new", .loved), ("b", .loved), ("newfine", .fine), ("c", .meh), ("u", nil)],
                             drinks: [("s1", .loved), ("s2", .fine)])
        kept(mine).apply(to: &loaded)
        XCTAssertEqual(loaded.eveningRank, ["b", "new", "a", "newfine", "c", "u"])
        XCTAssertNil(loaded.eveningBucket["gone"])
        XCTAssertEqual(loaded.catRanks[.drinks], ["s1", "s2"])
        XCTAssertNil(loaded.items["s9"])
        let ratings = loaded.eveningRank.compactMap { loaded.eveningBucket[$0]?.rank }
        XCTAssertEqual(ratings, ratings.sorted(), "never a Fine above a Loved")
    }

    func testAStopWhoseCategoryChangedKeepsTheServersPlace() {
        let mine = library([("a", .loved)], drinks: [("s1", .loved), ("s2", .loved)])
        var loaded = library([("a", .loved)], drinks: [("s2", .loved)])
        loaded.items["s1"] = Venue(id: "s1", name: "s1", category: .coffee, eveningId: "a", bucket: .fine)
        loaded.catRanks[.coffee] = ["s1"]
        kept(mine).apply(to: &loaded)
        XCTAssertEqual(loaded.catRanks[.drinks], ["s2"])
        XCTAssertEqual(loaded.catRanks[.coffee], ["s1"])
        XCTAssertEqual(loaded.items["s1"]?.bucket, .fine)
    }

    func testRanksAreKeptPerAccountAndGoWithIt() {
        let other = "88888888-8888-4888-8888-888888888888"
        outbox.saveRanks(kept(library([("a", .loved)])))
        XCTAssertNil(outbox.ranks(for: other))
        outbox.removeRanks(ownerId: other)
        XCTAssertNotNil(outbox.ranks(for: me))
        outbox.removeRanks(ownerId: me)
        XCTAssertNil(outbox.ranks(for: me))
        outbox.saveRanks(kept(library([("a", .loved)])))
        outbox.removeAll(ownerId: me)
        XCTAssertNil(outbox.ranks(for: me))
    }

    /// Locked phone: the file is there but can't be read. It isn't "none", and it stays.
    func testUnreadableRanksStay() {
        outbox.saveRanks(kept(library([("a", .loved)])))
        struct Locked: Error {}
        outbox.readData = { _ in throw Locked() }
        XCTAssertNil(outbox.ranks(for: me))
        XCTAssertNotNil(NightOutbox(root: root).ranks(for: me))
    }

    // MARK: A friend's tag kept with a night saved long ago

    func testATagKeptForASavedNightNeverGoesAsANewNight() throws {
        let id = "33333333-3333-4333-8333-333333333333"
        let d = library([(id, .loved)])
        var n = try XCTUnwrap(OutboxNight.forEdit(nightId: id, in: d, ownerId: me, now: Date()))
        XCTAssertTrue(n.isDone)
        n.editFailed()
        n.addTags([OutboxTag(taggedUserId: "Theo", stopId: nil), OutboxTag(taggedUserId: "theo", stopId: "s1")])
        XCTAssertTrue(n.goesAsEdit)
        XCTAssertFalse(n.isOnlyAnEdit)
        n.editsLanded(1)
        XCTAssertFalse(n.isDone, "the tag is still to send")
        n.removeNightTag("theo")
        XCTAssertEqual(n.tags.map(\.stopId), ["s1"], "a tag on one stop is its own")
        n.tags = []
        XCTAssertTrue(n.isDone)
        n.photos = [OutboxPhoto(id: "p")]
        XCTAssertFalse(n.goesAsEdit)
        let fresh = try XCTUnwrap(OutboxNight(nightId: id, in: d, ownerId: me, createdAt: Date()))
        XCTAssertFalse(fresh.goesAsEdit, "a night the server may not have")
    }

    // MARK: Cover taps and the profile sheet

    func testOnlyTheNewestCoverTapIsWorthSending() throws {
        var c = CoverChoices()
        let first = try XCTUnwrap(c.begin(nightId: "n", photoId: "p1"))
        XCTAssertTrue(c.isLatest(first))
        let second = try XCTUnwrap(c.begin(nightId: "n", photoId: "p2"))
        XCTAssertFalse(c.isLatest(first))
        XCTAssertTrue(c.isLatest(second))
        XCTAssertFalse(c.finish(first, saved: false), "skipped: nothing goes back")
        XCTAssertEqual(c.chosen(for: "n"), "p2")
        c.finish(second, saved: true)
        XCTAssertFalse(c.isLatest(second))
    }

    func testProfileFieldsAreLockedOnlyWhileItSaves() {
        XCTAssertTrue(EditProfileStatus(savingProfile: true, uploadingHere: false, photoChangeInFlight: false).fieldsDisabled)
        XCTAssertFalse(EditProfileStatus(savingProfile: false, uploadingHere: true, photoChangeInFlight: true).fieldsDisabled)
    }
}
