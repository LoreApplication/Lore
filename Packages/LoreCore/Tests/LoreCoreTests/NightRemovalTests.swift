import XCTest
@testable import LoreCore

/// `removingNight`: what Delete night takes out of the local database.
final class NightRemovalTests: XCTestCase {

    /// Three ranked nights. `b` has a dinner and a bar stop; the others have a dinner each.
    private func database() -> AppDatabase {
        func venue(_ id: String, _ category: LoreCore.Category, on night: String) -> Venue {
            Venue(id: id, name: id, category: category, eveningId: night, bucket: .loved)
        }
        let friend = SBFriend(id: "f", username: "sam", displayName: nil, avatarUrl: nil)
        return AppDatabase(
            items: ["a1": venue("a1", .dinner, on: "a"), "b1": venue("b1", .dinner, on: "b"),
                    "b2": venue("b2", .drinks, on: "b"), "c1": venue("c1", .dinner, on: "c")],
            evenings: ["a": Evening(id: "a", title: "A", person: "", date: "2026-12-01", stopIds: ["a1"]),
                       "b": Evening(id: "b", title: "B", person: "", date: "2026-12-02", stopIds: ["b1", "b2"]),
                       "c": Evening(id: "c", title: "C", person: "", date: "2026-12-03", stopIds: ["c1"])],
            catRanks: [.dinner: ["c1", "b1", "a1"], .drinks: ["b2"]],
            highlights: ["a1", "b2"],
            eveningRank: ["b", "a", "c"],
            eveningBucket: ["a": .fine, "b": .loved, "c": .meh],
            nightTags: ["a": [NightTag(friend: friend, stopId: nil)], "b": [NightTag(friend: friend, stopId: "b1")]])
    }

    func testTheNightAndEverythingOnItGoes() {
        let next = removingNight("b", from: database())
        XCTAssertNil(next.evenings["b"])
        XCTAssertNil(next.eveningBucket["b"])
        XCTAssertNil(next.nightTags["b"])
        XCTAssertEqual(Set(next.items.keys), ["a1", "c1"])
        XCTAssertEqual(next.highlights, ["a1"])
        XCTAssertEqual(next.catRanks[.drinks] ?? [], [])
    }

    func testTheOthersKeepTheirOrder() {
        let next = removingNight("b", from: database())
        XCTAssertEqual(next.eveningRank, ["a", "c"])
        XCTAssertEqual(next.catRanks[.dinner], ["c1", "a1"])
        XCTAssertEqual(next.eveningBucket, ["a": .fine, "c": .meh])
        XCTAssertEqual(next.nightTags["a"]?.count, 1)
    }

    func testNoSuchNightChangesNothing() {
        let next = removingNight("nope", from: database())
        XCTAssertEqual(next.eveningRank, ["b", "a", "c"])
        XCTAssertEqual(next.items.count, 4)
        XCTAssertEqual(next.evenings.count, 3)
    }
}
