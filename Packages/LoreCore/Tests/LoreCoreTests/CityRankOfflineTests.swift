import XCTest
@testable import LoreCore

/// Ben's review of #278: the "Top x% in NYC" row went away after a Profile visit offline,
/// because a failed `my_city_rank()` load read as "no bucket". A failed load now keeps the
/// last known rank; only the server's own answer changes it.
final class CityRankOfflineTests: XCTestCase {

    func testAFailedLoadKeepsTheLastKnownRank() {
        XCTAssertEqual(cityRankAfterLoad(.failed, current: .top5), .top5)
        for bucket in CityRankBucket.allCases {
            XCTAssertEqual(cityRankAfterLoad(.failed, current: bucket), bucket)
        }
    }

    func testAFailedLoadBeforeAnyAnswerShowsNothing() {
        XCTAssertNil(cityRankAfterLoad(.failed, current: nil))
    }

    func testTheServersAnswerReplacesTheRank() {
        XCTAssertEqual(cityRankAfterLoad(.answered(.top10), current: nil), .top10)
        XCTAssertEqual(cityRankAfterLoad(.answered(.top2), current: .top10), .top2)
    }

    /// The server saying "no bucket" (under its floor, or below the top half) still hides it.
    func testTheServerSayingNoBucketHidesTheRow() {
        XCTAssertNil(cityRankAfterLoad(.answered(nil), current: .top5))
        XCTAssertNil(cityRankAfterLoad(.answered(nil), current: nil))
    }

    /// Online, offline, offline again, then online: the row stays up while offline.
    func testASequenceOfVisits() {
        var shown: CityRankBucket? = nil
        shown = cityRankAfterLoad(.answered(.top15), current: shown)
        XCTAssertEqual(shown, .top15)
        shown = cityRankAfterLoad(.failed, current: shown)
        shown = cityRankAfterLoad(.failed, current: shown)
        XCTAssertEqual(shown, .top15)
        shown = cityRankAfterLoad(.answered(.top10), current: shown)
        XCTAssertEqual(shown, .top10)
    }

    // MARK: A reply that isn't the RPC's JSON

    func testAGarbageBodyIsAFailureNotNoBucket() {
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data("<html>Sign in to Wi-Fi</html>".utf8)), .failed)
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data()), .failed)
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data("not json".utf8)), .failed)
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data(#"[{"bucket":"five"}]"#.utf8)), .failed)
        // So a captive portal keeps the row.
        XCTAssertEqual(cityRankAfterLoad(cityRankFetch(fromRPCBody: Data("<html/>".utf8)), current: .top5), .top5)
    }

    func testRealAnswersStillDecode() {
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data(#"[{"bucket":5}]"#.utf8)), .answered(.top5))
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data(#"{"bucket":25}"#.utf8)), .answered(.top25))
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data("[]".utf8)), .answered(nil), "under the floor")
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data(#"[{"bucket":null}]"#.utf8)), .answered(nil))
        XCTAssertEqual(cityRankFetch(fromRPCBody: Data(#"[{"bucket":75}]"#.utf8)), .answered(nil), "not a bucket")
    }

    // MARK: Kept on this phone, per account

    private func freshDefaults() -> UserDefaults {
        let name = "CityRankMemoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    func testTheLastAnswerIsKeptPerAccount() {
        let defaults = freshDefaults()
        let dante = CityRankMemory(userId: "AAAA-1", defaults: defaults)
        let maya = CityRankMemory(userId: "bbbb-2", defaults: defaults)
        XCTAssertNil(dante.last)
        dante.remember(.top10)
        XCTAssertEqual(dante.last, .top10)
        XCTAssertEqual(CityRankMemory(userId: "aaaa-1", defaults: defaults).last, .top10, "a cold launch reads it back")
        XCTAssertNil(maya.last, "another account on this phone doesn't get it")
        maya.remember(.top2)
        XCTAssertEqual(maya.last, .top2)
        XCTAssertEqual(dante.last, .top10)
    }

    func testNoBucketForgetsIt() {
        let defaults = freshDefaults()
        let memory = CityRankMemory(userId: "u1", defaults: defaults)
        memory.remember(.top5)
        memory.remember(nil)
        XCTAssertNil(memory.last)
    }

    func testSignedOutKeepsNothing() {
        let defaults = freshDefaults()
        let memory = CityRankMemory(userId: nil, defaults: defaults)
        memory.remember(.top5)
        XCTAssertNil(memory.last)
        XCTAssertNil(CityRankMemory(userId: "", defaults: defaults).last)
    }

    func testLogOutRemovesEveryAccountsRank() {
        let defaults = freshDefaults()
        CityRankMemory(userId: "u1", defaults: defaults).remember(.top5)
        CityRankMemory(userId: "u2", defaults: defaults).remember(.top20)
        defaults.set("kept", forKey: "some.other.setting")
        CityRankMemory.removeAll(defaults: defaults)
        XCTAssertNil(CityRankMemory(userId: "u1", defaults: defaults).last)
        XCTAssertNil(CityRankMemory(userId: "u2", defaults: defaults).last)
        XCTAssertEqual(defaults.string(forKey: "some.other.setting"), "kept")
    }

    /// Offline cold launch: the kept rank shows, and a failed load keeps it.
    func testAColdOfflineLaunchShowsTheKeptRank() {
        let defaults = freshDefaults()
        CityRankMemory(userId: "u1", defaults: defaults).remember(.top15)
        let shown = cityRankAfterLoad(.failed, current: CityRankMemory(userId: "u1", defaults: defaults).last)
        XCTAssertEqual(shown, .top15)
    }
}
