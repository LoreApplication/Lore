import XCTest
@testable import LoreCore

final class NightOpeningTests: XCTestCase {
    private func library(ranked: Bool = false) -> AppDatabase {
        let night = Evening(id: "abc-1", title: "Dante", person: "", date: "2026-12-11", stopIds: [])
        return AppDatabase(evenings: ["abc-1": night], eveningRank: ranked ? ["abc-1"] : [],
                           eveningBucket: ranked ? ["abc-1": .loved] : [:])
    }

    func testYourOwnNightIsFoundWhateverCaseItsIdComesIn() {
        XCTAssertEqual(library().ownNightId("abc-1"), "abc-1")
        XCTAssertEqual(library().ownNightId("ABC-1"), "abc-1")
        XCTAssertNil(library().ownNightId("someone-elses"))
        XCTAssertNil(library().ownNightId(nil))
    }

    /// Adding your side made an unranked copy, and the card then said "Compare your ranks".
    func testACopyIsRankedOnlyOnceItHasARank() {
        XCTAssertFalse(YourSide.isRanked(copy: nil, in: library()))
        XCTAssertFalse(YourSide.isRanked(copy: "abc-1", in: library()))
        XCTAssertTrue(YourSide.isRanked(copy: "abc-1", in: library(ranked: true)))
        XCTAssertTrue(YourSide.isRanked(copy: "not-loaded", in: library()), "not offered again while nights load")
    }

    func testOnlyAnUnrankedCopyInYourLibraryCanBeRanked() {
        XCTAssertEqual(YourSide.toRank(copy: "ABC-1", in: library()), "abc-1")
        XCTAssertNil(YourSide.toRank(copy: "abc-1", in: library(ranked: true)))
        XCTAssertNil(YourSide.toRank(copy: "not-loaded", in: library()))
        XCTAssertNil(YourSide.toRank(copy: nil, in: library()))
    }

    func testRankItShowsUntilTheNightIsRanked() {
        // Before the server says which night: a new one, unless you have a night on that date.
        XCTAssertTrue(YourSide.offersRank(copy: nil, nightDate: "2026-12-12", in: library()))
        XCTAssertFalse(YourSide.offersRank(copy: nil, nightDate: "2026-12-11", in: library(ranked: true)))
        XCTAssertTrue(YourSide.offersRank(copy: "just-made", nightDate: "2026-12-12", in: library()))
        XCTAssertTrue(YourSide.offersRank(copy: "abc-1", nightDate: "2026-12-11", in: library()))
        XCTAssertFalse(YourSide.offersRank(copy: "abc-1", nightDate: "2026-12-11", in: library(ranked: true)))
    }
}
