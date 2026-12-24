import XCTest
import LoreCore
@testable import LoreApp

/// Nights opened on top of the feed (the recap, On this day, Last night), places saved from it, and
/// friends' nights at a place. Offline.
@MainActor
final class FeedSheetFixesTests: XCTestCase {
    private let me = "f1f1f1f1-0000-4000-8000-0000000000aa"
    private let friend = "f1f1f1f1-0000-4000-8000-0000000000bb"
    private let other = "f1f1f1f1-0000-4000-8000-0000000000cc"

    private func post(_ n: Int, owner: String, date: String = "2026-12-19", tagged: [FeedTaggedFriend] = []) -> FeedPost {
        let id = "f1f1f1f1-0000-4000-8000-00000000000\(n)"
        var p = FeedPost(id: id, who: "sam", initials: "S", when: "2h", title: "Night \(n)", person: "", score: 8,
                         stops: [], rankContext: "", comments: 0, ownerId: owner, nightId: id)
        p.nightDate = date
        p.tagged = tagged
        return p
    }

    private func friendRow(_ id: String) -> FeedTaggedFriend {
        FeedTaggedFriend(id: id, username: "x", avatarURL: nil)
    }

    // MARK: The recap's "All"

    func testAllOpensYourNightsThatAreNotInTheFeedsPages() {
        let weekend = WeekendWindow(friday: "2026-12-18", sunday: "2026-12-20", label: "")
        let inFeed = post(1, owner: friend), mineInFeed = post(2, owner: me), mineOnly = post(3, owner: me)
        let old = post(4, owner: friend, date: "2026-12-10")
        let all = LastNightRequest.weekendNights(posts: [inFeed, mineInFeed, old], mine: [mineInFeed, mineOnly],
                                                 weekend: weekend, tiles: [mineOnly.id])
        XCTAssertEqual(all.map(\.id), [inFeed.id, mineInFeed.id, mineOnly.id], "each once, and yours too")
    }

    // MARK: Blocking from an open sheet

    func testABlockedPersonsNightsAndTagsLeaveTheSheet() {
        let posts = [post(1, owner: friend.uppercased()), post(2, owner: other, tagged: [friendRow(friend), friendRow(me)])]
        let left = posts.leavingOut([friend])
        XCTAssertEqual(left.map(\.id), [posts[1].id])
        XCTAssertEqual(left.first?.tagged.map(\.id), [me])
    }

    // MARK: Counts on a night opened from the recap

    func testCountsAndReactionsLandOnTheNight() {
        var posts = [post(1, owner: me)]
        let id = posts[0].id
        let stamps = ReactionWrites.shared.stamps([id])
        posts.apply([SBNightSocial(nightId: id.uppercased(), likeCount: 3, commentCount: 2, likedByMe: true)],
                    likedBefore: [id: false], stamps: stamps)
        XCTAssertEqual(posts[0].likes, 3)
        XCTAssertEqual(posts[0].comments, 2)
        XCTAssertTrue(posts[0].likedByMe)
        posts.apply(reactions: nil, flags: [id], people: nil, asked: [id], mineBefore: [id: nil], stamps: stamps, me: me)
        XCTAssertTrue(posts[0].hallOfFame)
    }

    /// A reaction tapped while the counts were on their way is newer than they are.
    func testATapMadeMeanwhileIsKept() {
        var posts = [post(1, owner: friend)]
        let id = posts[0].id
        let stamps = ReactionWrites.shared.stamps([id])
        posts[0].likedByMe = true
        posts.apply([SBNightSocial(nightId: id, likeCount: 3, commentCount: 0, likedByMe: false)],
                    likedBefore: [id: false], stamps: stamps)
        XCTAssertTrue(posts[0].likedByMe)
        XCTAssertEqual(posts[0].likes, 4)
    }

    // MARK: Saved places

    private func saved(_ name: String, note: String? = nil, night: String? = nil) -> SBWantToTry {
        SBWantToTry(id: UUID().uuidString, userId: me, placeName: name, placeId: nil, lat: 40.7, lng: -74, note: note,
                    sourceNightId: night, createdAt: "2026-12-19T12:00:00Z", doneAt: nil)
    }

    /// The heart took a place off Want to try and the note written on it went too.
    func testTheSaveButtonNeverThrowsAwayANote() async {
        let list = WeekSavedPlaces(rows: [saved("Dante", note: "Ask for Sam"), saved("Smalls")], live: false)
        let line = await list.toggle(name: "Dante")
        XCTAssertEqual(line, PlacePage.hasNoteLine)
        XCTAssertEqual(list.rows.count, 2)
        let off = await list.toggle(name: "Smalls")
        XCTAssertEqual(off, WeekCopy.removedToast)
        XCTAssertEqual(list.rows.map(\.placeName), ["Dante"])
    }

    /// A saved night titled like a bar isn't that bar.
    func testASavedNightIsNotASavedPlace() async {
        let list = WeekSavedPlaces(rows: [saved("Dante", night: "f1f1f1f1-0000-4000-8000-000000000009")], live: false)
        XCTAssertTrue(list.keys.isEmpty)
        XCTAssertTrue(list.places.isEmpty)
        let line = await list.toggle(name: "Dante")
        XCTAssertEqual(line, WeekCopy.savedToast("Dante"))
        XCTAssertEqual(list.rows.count, 2, "the night stays")
    }

    // MARK: Friends' nights at a place

    func testAFollowReadsFriendsNightsAgain() async {
        let store = PlaceNightsStore()
        var reads = 0
        store.fetchFriends = { reads += 1; return [] }
        await store.followsChanged()
        XCTAssertEqual(reads, 0, "nothing was read yet, so nothing is stale")
        await store.refresh()
        await store.refresh()
        XCTAssertEqual(reads, 1)
        await store.followsChanged()
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(store.friendsLoad, .loaded)
    }
}
