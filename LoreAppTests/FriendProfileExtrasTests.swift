import XCTest
import LoreCore
@testable import LoreApp

/// Mutuals (6A/6B) and Top % (8A/8B/8C) on a friend's profile, app side: the loaders never show
/// an error, never count you, them or a private account, and a failed Top % call looks the same
/// as "turned off". Offline: each loader is handed its fetch, nothing goes to Supabase.
@MainActor
final class FriendProfileExtrasTests: XCTestCase {
    private struct NotThere: Error {}

    private let me = "0de00000-0000-4000-8000-000000000601"
    private let ben = "0de00000-0000-4000-8000-000000000602"

    private func person(_ n: Int, _ name: String) -> MutualPerson {
        MutualPerson(userId: String(format: "0de00000-0000-4000-8000-0000000006%02d", n), username: name.lowercased(),
                     displayName: name, nightsWithYou: 2, nightsWithThem: 2)
    }

    // MARK: Mutuals

    func testMutualsLoadAndTidy() async {
        let jake = person(3, "Jake"), sam = person(4, "Sam")
        var asked: [String] = []
        let model = MutualsModel(fetch: { id in
            asked.append(id)
            let noah = MutualPerson(userId: self.me, username: "noah", nightsWithYou: 1, nightsWithThem: 1)
            return ProfileMutuals(userId: id, people: [jake, noah, sam, jake], total: 6)
        })
        await model.load(me: me, owner: ben)
        XCTAssertEqual(asked, [ben])
        XCTAssertEqual(model.people.map(\.firstName), ["Jake", "Sam"])
        // You and the repeat drop out of "total" too: 6 - 2.
        XCTAssertEqual(model.mutuals.total, 4)
        XCTAssertEqual(ProfileMutualsCopy.lineText(friendFirstName: "Ben", mutuals: model.mutuals),
                       "You and Ben both go out with Jake, Sam and 2 others")
    }

    func testMutualsFailureOrNullIsNobody() async {
        let failed = MutualsModel(fetch: { _ in throw NotThere() })
        await failed.load(me: me, owner: ben)
        XCTAssertEqual(failed.people.count, 0)
        let null = MutualsModel(fetch: { _ in nil })
        await null.load(me: me, owner: ben)
        XCTAssertEqual(null.mutuals, .empty)
    }

    func testNoMutualsOnYourOwnPageOrSignedOut() async {
        var calls = 0
        let model = MutualsModel(fetch: { id in
            calls += 1
            return ProfileMutuals(userId: id, people: [self.person(3, "Jake")], total: 1)
        })
        await model.load(me: ben.uppercased(), owner: ben)
        await model.load(me: nil, owner: ben)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.people.count, 0)
    }

    func testMutualsFixtureLoadsNothing() async {
        var calls = 0
        let model = MutualsModel(fetch: { _ in calls += 1; return nil })
        model.useFixture([person(3, "Jake"), person(4, "Sam")], owner: ben)
        await model.load(me: me, owner: ben)
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(model.people.count, 2)
    }

    /// A tap on a name opens that person's profile with the name and photo the row had.
    func testRowOpensTheirProfile() {
        let ref = FriendRef(MutualPerson(userId: "x", username: "jake", displayName: "Jake Moreno",
                                         avatarUrl: "https://example.invalid/j.jpg", nightsWithYou: 1, nightsWithThem: 1))
        XCTAssertEqual(ref.id, "x")
        XCTAssertEqual(ref.username, "jake")
        XCTAssertEqual(ref.displayName, "Jake Moreno")
        XCTAssertEqual(ref.avatarURL, "https://example.invalid/j.jpg")
    }

    // MARK: Top %

    func testTopPercentLoads() async {
        var asked: [String] = []
        let model = FriendCityRankModel(fetch: { id in asked.append(id); return .answered(.top5) })
        await model.load(userId: ben)
        XCTAssertEqual(asked, [ben])
        XCTAssertEqual(model.bucket, .top5)
    }

    /// Off, too few nights, below the top half, and a failed call all leave the line ending.
    func testEveryNoIsNothing() async {
        let off = FriendCityRankModel(fetch: { _ in .answered(nil) })
        await off.load(userId: ben)
        XCTAssertNil(off.bucket)
        let failed = FriendCityRankModel(fetch: { _ in .failed })
        await failed.load(userId: ben)
        XCTAssertNil(failed.bucket)
    }

    /// A later failure doesn't leave a stale tier from someone else's page on screen.
    func testFailureAfterATierClearsIt() async {
        var reply: CityRankFetch = .answered(.top10)
        let model = FriendCityRankModel(fetch: { _ in reply })
        await model.load(userId: ben)
        XCTAssertEqual(model.bucket, .top10)
        reply = .failed
        await model.load(userId: ben)
        XCTAssertNil(model.bucket)
    }

    func testTopPercentFixtureLoadsNothing() async {
        var calls = 0
        let model = FriendCityRankModel(fetch: { _ in calls += 1; return .answered(.top1) })
        model.useFixture(nil)
        await model.load(userId: ben)
        XCTAssertEqual(calls, 0)
        XCTAssertNil(model.bucket)
    }

    // MARK: Screenshot screens

    func testScreenshotScreensUseTheMockupsPeople() {
        XCTAssertEqual(FriendExtrasShots.fixture("friend-extras").mutuals.map(\.firstName), ["Jake", "Sam"])
        XCTAssertEqual(FriendExtrasShots.fixture("friend-extras-dark").cityRank, .top5)
        XCTAssertNil(FriendExtrasShots.fixture("friend-extras-none").cityRank)
        XCTAssertTrue(FriendExtrasShots.fixture("friend-extras-mutuals-dark").opensMutuals)
        XCTAssertTrue(FriendExtrasShots.fixture("friend-extras-top").opensRankInfo)
        XCTAssertEqual(FriendExtrasShots.benProfile.profile.bio, "Lower East Side. Late dinners, later bars.")
    }
}
