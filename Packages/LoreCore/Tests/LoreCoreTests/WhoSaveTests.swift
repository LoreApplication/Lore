import XCTest
@testable import LoreCore

/// "Who was there?" saved more than once on one night (launch audit #1): someone taken off after an
/// earlier save leaves the night, on the phone, in the outbox and in what is sent.
final class WhoSaveTests: XCTestCase {
    private let sam = SBFriend(id: "55555555-5555-4555-8555-5555555555A1", username: "sam.k", displayName: "Sam", avatarUrl: nil)
    private let maya = SBFriend(id: "55555555-5555-4555-8555-5555555555a2", username: "maya", displayName: "Maya", avatarUrl: nil)

    private func tag(_ f: SBFriend, _ stop: String? = nil) -> NightTag { NightTag(friend: f, stopId: stop) }

    // MARK: What a save changes

    func testSomeoneRemovedAfterAnEarlierSaveComesOff() {
        let first = WhoSave(person: "Sam", friends: [sam], tags: [], current: "", replacing: WhoSaved(person: ""))
        XCTAssertEqual(first.added, [sam])
        XCTAssertEqual(first.person, "Sam")
        XCTAssertEqual(first.saved, WhoSaved(person: "Sam", friendIds: [sam.id]))

        // The last person off: nobody is left, and the "with" text goes too.
        let second = WhoSave(person: "", friends: [], tags: [tag(sam)], current: "Sam", replacing: first.saved)
        XCTAssertEqual(second.removed, [sam.id])
        XCTAssertEqual(second.person, "")
        XCTAssertFalse(second.isEmpty)
        XCTAssertEqual(second.saved, WhoSaved(person: "", friendIds: []))
    }

    func testOneOfTwoComesOffAndTheTextFollows() {
        let before = WhoSaved(person: "Sam and Maya", friendIds: [sam.id, maya.id])
        let save = WhoSave(person: "", friends: [maya], tags: [tag(sam), tag(maya)], current: "Sam and Maya",
                           replacing: before)
        XCTAssertEqual(save.removed, [sam.id])
        XCTAssertTrue(save.added.isEmpty)
        XCTAssertEqual(save.person, "Maya")
    }

    /// Search saved Sam, then Done with Sam still there: nothing to send, and the text stays.
    func testSavingTheSamePeopleAgainChangesNothing() {
        let save = WhoSave(person: "", friends: [sam], tags: [tag(sam)], current: "Sam",
                           replacing: WhoSaved(person: "Sam", friendIds: [sam.id]))
        XCTAssertTrue(save.isEmpty)
        XCTAssertEqual(save.saved, WhoSaved(person: "Sam", friendIds: [sam.id]))
    }

    /// Only what this screen added ever comes off: a friend whose own night linked with this one stays.
    func testATagTheScreenDidntAddStays() {
        let save = WhoSave(person: "", friends: [], tags: [tag(maya), tag(sam)], current: "",
                           replacing: WhoSaved(person: "", friendIds: [sam.id]))
        XCTAssertEqual(save.removed, [sam.id])
        XCTAssertEqual(nightTagsWithout(save.removed, in: [tag(maya), tag(sam), tag(sam, "stop")]), [tag(maya)])
    }

    /// The name the night was logged with, taken off before anything else was saved.
    func testANameFromTheLogComesOff() {
        let save = WhoSave(person: "", friends: [], tags: [], current: "Maya", replacing: WhoSaved(person: "Maya"))
        XCTAssertEqual(save.person, "")
    }

    /// Without an earlier save (the Nights list's "Add people") it only adds.
    func testWithNothingToReplaceItOnlyAdds() {
        XCTAssertTrue(WhoSave(person: " ", friends: [], tags: [tag(sam)], current: "Sam", replacing: nil).isEmpty)
        let save = WhoSave(person: "", friends: [maya, maya], tags: [tag(sam)], current: "Sam", replacing: nil)
        XCTAssertNil(save.person)
        XCTAssertEqual(save.added, [maya])
        XCTAssertTrue(save.removed.isEmpty)
    }

    /// A night opened again later: its people are only on the server, or on a stop. They count as on it,
    /// so nobody is tagged twice, and whoever was taken off goes.
    func testANightOpenedAgainStartsFromEveryoneOnIt() {
        let opened = WhoSaved(person: "Sam and Maya", friendIds: [sam.id, maya.id])
        let same = WhoSave(person: "Sam and Maya", friends: [sam, maya], tags: [], current: "Sam and Maya", replacing: opened)
        XCTAssertTrue(same.isEmpty, "nothing to send")
        let without = WhoSave(person: "Maya", friends: [maya], tags: [tag(maya, "stop")], current: "Sam and Maya",
                              replacing: opened)
        XCTAssertEqual(without.removed, [sam.id])
        XCTAssertTrue(without.added.isEmpty, "Maya's tag on a stop is enough")
        XCTAssertEqual(without.person, "Maya")
    }

    // MARK: The outbox record

    private func record() throws -> OutboxNight {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Friday", person: "Sam", date: "2026-12-18", stopIds: [])
        db.eveningRank = ["n1"]
        return try XCTUnwrap(OutboxNight(nightId: "n1", in: db, ownerId: "me", createdAt: Date(timeIntervalSince1970: 0)))
    }

    func testTheRecordDropsTheTagAndKeepsTheRemovalUntilItLands() throws {
        var n = try record()
        n.addTags([OutboxTag(taggedUserId: sam.id, stopId: nil), OutboxTag(taggedUserId: maya.id, stopId: nil)])
        n.takeOff([sam.id])
        XCTAssertEqual(n.tags, [OutboxTag(taggedUserId: maya.id, stopId: nil)])
        XCTAssertEqual(n.untags, [sam.id.lowercased()])

        // The tag's own write failed after the removal: it must not bring them back.
        n.addTags([OutboxTag(taggedUserId: sam.id, stopId: nil)])
        XCTAssertEqual(n.tags.map(\.taggedUserId), [maya.id])
        n.markNightSaved(tagsLeft: [OutboxTag(taggedUserId: sam.id, stopId: nil)])
        XCTAssertTrue(n.tags.isEmpty)
        XCTAssertEqual(n.untags, [sam.id.lowercased()], "the first save landing doesn't forget it")

        n.untagsLanded([sam.id])
        XCTAssertTrue(n.untags.isEmpty)
    }

    func testSomeoneAddedBackIsNotTakenOff() throws {
        var n = try record()
        n.takeOff([sam.id])
        n.putBack([sam.id])
        n.addTags([OutboxTag(taggedUserId: sam.id, stopId: nil)])
        XCTAssertTrue(n.untags.isEmpty)
        XCTAssertEqual(n.tags.count, 1)
    }

    /// Closed before the server heard: the removal is still there after a relaunch and an edit.
    func testTheRemovalSurvivesARelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("WhoSaveTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Friday", person: "", date: "2026-12-18", stopIds: [])
        var n = try XCTUnwrap(OutboxNight.forUntag(nightId: "n1", in: db, ownerId: "me", now: Date()))
        n.takeOff([sam.id])
        XCTAssertTrue(NightOutbox(root: root).save(n))

        let back = try XCTUnwrap(NightOutbox(root: root).night("n1", ownerId: "me"))
        XCTAssertEqual(back.untags, [sam.id.lowercased()])
        XCTAssertTrue(back.nightSaved, "on the server: never shown as saved only on this phone")
        XCTAssertTrue(back.isOnlyUntags)
        XCTAssertEqual(back.refreshed(from: db).untags, [sam.id.lowercased()])
        XCTAssertTrue(back.refreshed(from: db).isOnlyUntags)
    }

    /// A record kept to take someone off, then an edit of the same night that didn't save: taking them
    /// off doesn't finish it, or the edit would be lost with the record. And it stays an edit, so a
    /// night deleted on another phone never comes back.
    func testAnEditOnARecordKeptForARemovalOutlivesTheRemoval() throws {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Friday", person: "", date: "2026-12-18", stopIds: [])
        var n = try XCTUnwrap(OutboxNight.forUntag(nightId: "n1", in: db, ownerId: "me", now: Date()))
        n.takeOff([sam.id])
        XCTAssertTrue(n.isOnlyUntags)
        XCTAssertTrue(n.goesAsEdit, "the library's night is the newer one")
        n.editFailed()
        n.untagsLanded([sam.id])
        XCTAssertFalse(n.isOnlyUntags)
        XCTAssertFalse(n.isDone, "the edit is still to send")
        XCTAssertTrue(n.goesAsEdit)
        n.editsLanded(1)
        XCTAssertTrue(n.isDone)
    }

    /// An edit and a removal waiting in one record: the edit landing doesn't finish it, or the
    /// removal would be lost with the record.
    func testARecordWithSomeoneToTakeOffIsNotDoneWhenItsEditLands() throws {
        var db = emptyDatabase()
        db.evenings["n1"] = Evening(id: "n1", title: "Friday", person: "", date: "2026-12-18", stopIds: [])
        var n = try XCTUnwrap(OutboxNight.forEdit(nightId: "n1", in: db, ownerId: "me", now: Date()))
        n.editFailed()
        n.takeOff([sam.id])
        n.editsLanded(1)
        XCTAssertFalse(n.isDone)
        n.untagsLanded([sam.id])
        XCTAssertTrue(n.isDone)
    }

    /// A removal and who was at each stop waiting in one record: taking them off doesn't finish it, or
    /// the list would go with the record.
    func testWhoWasAtEachStopOutlivesARemovalInTheSameRecord() throws {
        var db = emptyDatabase()
        db.items["s1"] = Venue(id: "s1", name: "Dante", category: .drinks, eveningId: "n1", bucket: .loved)
        db.evenings["n1"] = Evening(id: "n1", title: "Friday", person: "", date: "2026-12-18", stopIds: ["s1"])
        var n = try XCTUnwrap(OutboxNight.forUntag(nightId: "n1", in: db, ownerId: "me", now: Date()))
        n.takeOff([sam.id])
        let people = [OutboxStopPeople(stopId: "s1", userIds: ["ava"])]
        n.setStopPeople(people)
        XCTAssertFalse(n.isOnlyUntags)
        n.untagsLanded([sam.id])
        XCTAssertFalse(n.isDone)
        n.stopPeopleLanded(people)
        XCTAssertTrue(n.isDone, "nothing is left to send")
    }

    /// A record from before this field reads as nobody taken off.
    func testAnOlderRecordHasNobodyToTakeOff() throws {
        let data = try JSONEncoder().encode(try record())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("takenOff"))
        let back = try JSONDecoder().decode(OutboxNight.self, from: data)
        XCTAssertTrue(back.untags.isEmpty)
        XCTAssertFalse(back.isOnlyUntags)
    }
}
