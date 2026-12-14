import XCTest
@testable import LoreCore

/// One person adding many past nights at once must not fill their friends' feeds.
final class FeedPagerTests: XCTestCase {
    private struct Night: Equatable {
        let id: String
        let by: String
    }
    private struct Offline: Error {}

    /// "sam sam alex" as nights, newest first.
    private func nights(_ who: String) -> [Night] {
        who.split(separator: " ").enumerated().map { Night(id: "\($0.offset)", by: String($0.element)) }
    }
    private func many(_ n: Int, _ by: String, from start: Int = 0) -> [Night] {
        (0..<n).map { Night(id: "\(by)-\(start + $0)", by: by) }
    }
    private func spread(_ list: [Night], ended: Bool = true) -> [Night] {
        var s = FeedSpread<Night> { $0.by }
        return s.take(list, ended: ended)
    }
    private func longestRun(_ list: [Night]) -> Int {
        var longest = 0, run = 0
        var last: String?
        for n in list {
            run = n.by == last ? run + 1 : 1
            last = n.by
            longest = max(longest, run)
        }
        return longest
    }
    private func pager(size: Int = 20) -> FeedPager<Night> {
        FeedPager(pageSize: size, id: \.id, author: \.by)
    }
    /// Serves `all` in pages, counting requests.
    private final class Server {
        var all: [Night]
        var asked: [Int] = []
        var failAt: Int?
        init(_ all: [Night]) { self.all = all }
        func page(_ offset: Int) throws -> [Night] {
            asked.append(offset)
            if let failAt, asked.count > failAt { throw Offline() }
            return Array(all.dropFirst(offset).prefix(20))
        }
    }

    // MARK: The rule

    func testAThirdInARowWaitsForSomeoneElse() {
        XCTAssertEqual(spread(nights("sam sam sam alex")).map(\.by), ["sam", "sam", "alex", "sam"])
        XCTAssertEqual(spread(nights("sam sam sam alex")).map(\.id), ["0", "1", "3", "2"])
    }

    func testAMixedFeedKeepsItsOrder() {
        let list = nights("sam alex alex sam jordan sam sam alex")
        XCTAssertEqual(spread(list), list)
    }

    func testNothingIsDroppedWhenNobodyElseIsLeft() {
        let shown = spread(nights("sam sam sam sam alex sam sam"))
        XCTAssertEqual(shown.map(\.by), ["sam", "sam", "alex", "sam", "sam", "sam", "sam"])
        XCTAssertEqual(Set(shown.map(\.id)).count, 7)
    }

    func testARunCarriesOverFromThePageBefore() {
        var s = FeedSpread<Night> { $0.by }
        XCTAssertEqual(s.take(many(3, "sam"), ended: false).count, 2, "the third waits for the next page")
        let next = s.take(many(1, "alex") + many(1, "sam", from: 3), ended: true)
        XCTAssertEqual(next.map(\.id), ["alex-0", "sam-2", "sam-3"])
    }

    // MARK: Pages

    /// The case Ben asked about: 20 past nights kept in one go, at the top of a friend's feed.
    func testTwentyNightsAtOnceAreMixedWithEveryoneElses() async throws {
        let others = (0..<20).map { Night(id: "other-\($0)", by: $0 % 2 == 0 ? "alex" : "jordan") }
        let server = Server(many(20, "sam") + others)
        var p = pager()
        let first = try await p.load(server.page)
        XCTAssertEqual(server.asked, [0, 20], "reads on past a page that is all one person's")
        XCTAssertEqual(first.prefix(6).map(\.by), ["sam", "sam", "alex", "sam", "sam", "jordan"])
        XCTAssertEqual(longestRun(first), 2)
        XCTAssertTrue(p.hasMore)
        let rest = try await p.load(server.page)
        XCTAssertFalse(p.hasMore)
        XCTAssertEqual(Set((first + rest).map(\.id)).count, 40, "every night is shown once")
        XCTAssertEqual(longestRun(first + rest), 2)
    }

    func testAnOrdinaryPageIsOneRequest() async throws {
        let server = Server((0..<45).map { Night(id: "\($0)", by: "friend-\($0 % 5)") })
        var p = pager()
        let first = try await p.load(server.page)
        XCTAssertEqual(first.count, 20)
        XCTAssertEqual(server.asked, [0])
        let second = try await p.load(server.page)
        XCTAssertEqual(second.first?.id, "20")
        let third = try await p.load(server.page)
        XCTAssertEqual(third.count, 5)
        XCTAssertFalse(p.hasMore)
        let none = try await p.load(server.page)
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(server.asked, [0, 20, 40], "nothing is asked for after the end")
    }

    func testFollowingOnePersonShowsAllTheirNights() async throws {
        let server = Server(many(26, "sam"))
        var p = pager()
        let shown = try await p.load(server.page)
        XCTAssertEqual(shown.count, 26)
        XCTAssertFalse(p.hasMore)
    }

    /// Reading on stops somewhere, or one very long run would load the whole feed before showing it.
    func testReadingOnStopsAfterThreePages() async throws {
        let server = Server(many(200, "sam") + many(5, "alex"))
        var p = pager()
        let shown = try await p.load(server.page)
        XCTAssertEqual(server.asked, [0, 20, 40])
        XCTAssertEqual(shown.count, 60)
        XCTAssertTrue(p.hasMore)
    }

    func testRepeatedRowsAreDropped() async throws {
        let all = (0..<40).map { Night(id: "\($0)", by: "friend-\($0 % 4)") }
        let server = Server(all)
        var p = pager()
        _ = try await p.load(server.page)
        server.all.insert(Night(id: "new", by: "alex"), at: 0)
        let second = try await p.load(server.page)
        XCTAssertEqual(second.map(\.id), all[20..<39].map(\.id))
    }

    func testAFailedPageKeepsWhatCameAndCanBeTriedAgain() async throws {
        let server = Server(many(20, "sam") + many(5, "alex"))
        server.failAt = 1
        var p = pager()
        let first = try await p.load(server.page)
        XCTAssertEqual(first.map(\.id), ["sam-0", "sam-1"])
        XCTAssertTrue(p.hasMore)
        do {
            _ = try await p.load(server.page)
            XCTFail("nothing to show, so it should throw")
        } catch { XCTAssertTrue(error is Offline) }
        server.failAt = nil
        let rest = try await p.load(server.page)
        XCTAssertEqual(rest.count, 23)
        XCTAssertEqual(rest.first?.by, "alex")
    }
}
