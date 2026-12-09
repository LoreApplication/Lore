import XCTest
import LoreCore
@testable import LoreApp

/// When Night recap shows "Compare with friends". The local database only holds tags added on
/// this phone since launch, so a tagged night loaded from the server must use the fetched tags.
final class CompareSourceTests: XCTestCase {
    private let night = "6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b"
    private let sam = SBFriend(id: "a1b2c3d4-0000-4000-8000-000000000001", username: "sam",
                               displayName: "Sam", avatarUrl: nil)

    func testServerTagsAloneShowCompare() {
        let fetched = NightTagFetch.loaded([night: [NightTag(friend: sam, stopId: nil)]])
        XCTAssertEqual(compareSource(nightId: night, rankedFrom: nil, tagFetch: fetched, localTags: []), night)
    }

    func testLocalTagsStillShowCompareBeforeTheFetch() {
        XCTAssertEqual(compareSource(nightId: night, rankedFrom: nil, tagFetch: .idle,
                                     localTags: [NightTag(friend: sam, stopId: nil)]), night)
    }

    func testUntaggedNightHidesCompare() {
        XCTAssertNil(compareSource(nightId: night, rankedFrom: nil, tagFetch: .loaded([:]), localTags: []))
        XCTAssertNil(compareSource(nightId: night, rankedFrom: nil, tagFetch: .idle, localTags: []))
    }

    func testLocalOnlyIdHidesCompare() {
        XCTAssertNil(compareSource(nightId: "id1001", rankedFrom: nil, tagFetch: .idle,
                                   localTags: [NightTag(friend: sam, stopId: nil)]))
    }

    func testACopyComparesOnTheFriendsNight() {
        XCTAssertEqual(compareSource(nightId: night, rankedFrom: "source", tagFetch: .idle, localTags: []),
                       "source")
    }

    /// A "Rank it too" copy that didn't reach the server is forgotten, so the feed card goes back
    /// to "Rank it too" instead of opening an empty comparison for good.
    func testRankedCopiesForgetDropsOnlyTheSameCopy() {
        let source = "test-source-\(UUID().uuidString)", copy = "test-copy-\(UUID().uuidString)"
        RankedCopies.record(source: source, copy: copy)
        RankedCopies.forget(source: source, copy: "another-copy")
        XCTAssertEqual(RankedCopies.copy(of: source), copy.lowercased(), "a newer copy is kept")
        RankedCopies.forget(source: source, copy: copy.uppercased())
        XCTAssertNil(RankedCopies.copy(of: source))
        XCTAssertNil(RankedCopies.source(of: copy))
    }
}
