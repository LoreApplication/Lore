import XCTest
import LoreCore
@testable import LoreApp

/// `SupabaseAPI.removingBlocked`: every list of people (search, contacts, tag picker) goes
/// through it, so a blocked account never shows up as someone to find, follow or tag.
final class BlockedFilterTests: XCTestCase {

    private func friend(_ id: String, _ name: String) -> SBFriend {
        SBFriend(id: id, username: name, displayName: nil, avatarUrl: nil)
    }

    private func profile(_ id: String, _ name: String) throws -> SBProfile {
        let json = #"{"id":"\#(id)","username":"\#(name)"}"#
        return try JSONDecoder().decode(SBProfile.self, from: Data(json.utf8))
    }

    func testDropsBlockedAndKeepsOrder() {
        let people = [friend("a", "ada"), friend("b", "bo"), friend("c", "cy")]
        let kept = SupabaseAPI.removingBlocked(people, blocked: ["b"], id: { $0.id })
        XCTAssertEqual(kept.map(\.username), ["ada", "cy"])
    }

    func testMatchesIdsCaseInsensitively() {
        // blockedIds are stored lowercased; the server can return uuids in upper case.
        let upper = "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        let people = [friend(upper, "eve"), friend("x", "xan")]
        let kept = SupabaseAPI.removingBlocked(people, blocked: [upper.lowercased()], id: { $0.id })
        XCTAssertEqual(kept.map(\.username), ["xan"])
    }

    func testNothingBlockedReturnsEveryone() {
        let people = [friend("a", "ada"), friend("b", "bo")]
        XCTAssertEqual(SupabaseAPI.removingBlocked(people, blocked: [], id: { $0.id }), people)
    }

    func testEveryoneBlockedReturnsEmpty() {
        let people = [friend("a", "ada"), friend("b", "bo")]
        XCTAssertTrue(SupabaseAPI.removingBlocked(people, blocked: ["a", "b"], id: { $0.id }).isEmpty)
    }

    func testWorksOnSearchProfilesAndPlainIds() throws {
        let found = [try profile("p1", "pat"), try profile("p2", "quinn")]
        let kept = SupabaseAPI.removingBlocked(found, blocked: ["p1"], id: { $0.id })
        XCTAssertEqual(kept.map(\.username), ["quinn"])

        let ids = SupabaseAPI.removingBlocked(["p1", "p2", "p3"], blocked: ["p3"], id: { $0 })
        XCTAssertEqual(ids, ["p1", "p2"])
    }

    /// Regression: the tag picker read friends from `users`, whose RLS only returns your
    /// own row, so it always came back empty. Other people's names live in `public_profiles`.
    func testTagPickerReadsPublicProfiles() {
        XCTAssertEqual(SupabaseAPI.taggableFriendsTable, "public_profiles")
    }
}
