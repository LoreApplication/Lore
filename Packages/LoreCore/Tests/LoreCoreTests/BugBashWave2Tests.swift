import XCTest
@testable import LoreCore

/// Regressions for the bugs wave 2 of the December 23 bug bash fixed.
final class BugBashWave2Tests: XCTestCase {
    private let me = "77777777-7777-4777-8777-777777777777"
    private let nightId = "33333333-3333-4333-8333-333333333333"
    private let s1 = "55555555-5555-4555-8555-555555555555"
    private let s2 = "66666666-6666-4666-8666-666666666666"
    private let sam = "99999999-9999-4999-8999-999999999991"
    private let maya = "99999999-9999-4999-8999-999999999992"

    // MARK: "New group from here" on a night that hasn't saved

    private func night() -> OutboxNight {
        OutboxNight(ownerId: me,
                    evening: Evening(id: nightId, title: "Night", person: "", date: "2026-12-18", stopIds: [s1, s2]),
                    stops: [s1, s2].map { Venue(id: $0, name: "Stop", category: .drinks, eveningId: nightId, bucket: .loved) },
                    bucket: .loved, rankIndex: 0, createdAt: Date(timeIntervalSince1970: 1_000))
    }

    func testWhoWasAtEachStopIsOnDiskWithItsNight() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BugBashWave2-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        NightOutbox(root: root).save(night())
        let people = [OutboxStopPeople(stopId: s1, userIds: [sam]), OutboxStopPeople(stopId: s2, userIds: [maya])]
        NightOutbox(root: root).update(nightId, ownerId: me) { $0.setStopPeople(people) }
        XCTAssertEqual(NightOutbox(root: root).night(nightId, ownerId: me)?.stopPeople, people)
    }

    func testStopPeopleFollowTheNight() {
        var n = night()
        n.setStopPeople([OutboxStopPeople(stopId: s1, userIds: [sam, maya]), OutboxStopPeople(stopId: s2, userIds: [maya])])
        // Asked again: the newer list wins for its stop.
        n.setStopPeople([OutboxStopPeople(stopId: s2, userIds: [sam])])
        XCTAssertEqual(n.stopPeople, [OutboxStopPeople(stopId: s1, userIds: [sam, maya]),
                                      OutboxStopPeople(stopId: s2, userIds: [sam])])
        // Sam is taken off the night: no stop brings them back.
        n.takeOff([sam.uppercased()])
        XCTAssertEqual(n.stopPeople.map(\.userIds), [[maya], []])
        // An edit takes the second stop off, and the rest stays through the re-read.
        var db = emptyDatabase()
        n.insert(into: &db)
        db.evenings[nightId]?.stopIds = [s1]
        XCTAssertEqual(n.refreshed(from: db).stopPeople, [OutboxStopPeople(stopId: s1, userIds: [maya])])
    }

    func testANightWithStopPeopleLeftIsNotDone() {
        var n = night()
        n.markOnlyEditsLeft()
        XCTAssertTrue(n.isDone)
        let people = [OutboxStopPeople(stopId: s1, userIds: [sam])]
        n.setStopPeople(people)
        XCTAssertFalse(n.isDone)
        n.stopPeopleLanded(people)
        XCTAssertTrue(n.isDone)
    }

    func testAStopWithNoTimeSaysSo() {
        XCTAssertEqual(stopTimeLabel(20 * 60, hasTime: false), "No time")
        XCTAssertEqual(stopTimeLabel(20 * 60, hasTime: true), "8:00 PM")
    }
}
