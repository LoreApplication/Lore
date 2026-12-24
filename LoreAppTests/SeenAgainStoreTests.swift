import XCTest
import LoreCore
@testable import LoreApp

/// What the phone keeps of the nights you've seen, and the day's order of them (`SeenAgainStore`).
/// Offline: made-up nights, a fixed clock, its own defaults.
@MainActor
final class SeenAgainStoreTests: XCTestCase {

    private let friday = WeekShots.at(12, 18, 20, 0)
    private let saturday = WeekShots.at(12, 19, 15, 40)
    private let me = WeekShots.me

    private func makeStore(_ name: String = #function) -> (store: SeenAgainStore, defaults: UserDefaults) {
        let suite = "SeenAgainStoreTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (SeenAgainStore(defaults: defaults), defaults)
    }

    private func build(_ store: SeenAgainStore, _ posts: [FeedPost], now: Date) {
        store.build(seen: posts.map { $0.weekNight(me: me) }, posts: posts, mine: [], me: me, now: now, calendar: WeekShots.ny)
    }

    private func saw(_ store: SeenAgainStore, _ post: FeedPost, now: Date) {
        store.saw(post, now: now, calendar: WeekShots.ny)
    }

    private func counts(_ store: SeenAgainStore, _ posts: [FeedPost], now: Date) {
        store.received(posts, ids: Set(posts.map { $0.id.lowercased() }), now: now, calendar: WeekShots.ny)
    }

    func testANewCommentIsSaidTheNextDayAndStaysSaidOnceYouveLooked() throws {
        let (store, defaults) = makeStore()
        var post = WeekShots.history[0]
        // The card came on screen before its counts: a 0 there isn't a count.
        saw(store, post, now: friday)
        post.comments = 2
        counts(store, [post], now: friday)
        build(store, [post], now: friday)
        XCTAssertNil(store.lines[post.id])
        store.save()

        // The next day, from what the phone kept.
        let next = SeenAgainStore(defaults: defaults)
        post.comments = 3
        counts(next, [post], now: saturday)
        build(next, [post], now: saturday)
        XCTAssertEqual(next.lineup, [post.id])
        XCTAssertEqual(next.lines[post.id], "new comment since you saw it")
        saw(next, post, now: saturday)
        build(next, [post], now: saturday)
        XCTAssertEqual(next.lines[post.id], "new comment since you saw it", "it doesn't blink off as you look")
        next.save()

        // Said once: the day after, it's an ordinary night again.
        let after = SeenAgainStore(defaults: defaults)
        counts(after, [post], now: WeekShots.at(12, 20, 15, 0))
        build(after, [post], now: WeekShots.at(12, 20, 15, 0))
        XCTAssertNil(after.lines[post.id])
    }

    func testYourOwnReactionAndCommentAreNeverNews() {
        let (store, _) = makeStore()
        var post = WeekShots.history[0]
        counts(store, [post], now: friday)
        saw(store, post, now: friday)
        post.likes += 1
        post.likedByMe = true
        post.comments += 1
        saw(store, post, now: friday)   // the card's comment count changed on screen
        counts(store, [post], now: friday)
        build(store, [post], now: friday)
        XCTAssertNil(store.lines[post.id])
    }

    func testTheOrderHoldsOnARefreshAndStartsOverTomorrow() {
        let (store, _) = makeStore()
        var posts = Array(WeekShots.history.prefix(6))
        build(store, posts, now: friday)
        let first = store.lineup
        XCTAssertEqual(Set(first), Set(posts.map(\.id)))
        XCTAssertTrue(store.hasStarted(now: friday, calendar: WeekShots.ny))
        XCTAssertFalse(store.hasStarted(now: saturday, calendar: WeekShots.ny))

        posts.forEach { saw(store, $0, now: friday) }
        for i in posts.indices { posts[i].comments = 5 }
        counts(store, posts, now: friday)
        build(store, posts + [WeekShots.history[7]], now: friday)
        XCTAssertEqual(store.lineup, first + [WeekShots.history[7].id])

        // A blocked or unfollowed friend's nights leave.
        build(store, posts.filter { $0.who != "Sam" }, now: friday)
        XCTAssertFalse(store.lineup.contains { id in posts.contains { $0.id == id && $0.who == "Sam" } })

        counts(store, [], now: saturday)
        XCTAssertEqual(store.lineup, [], "a new day starts a new order")
    }

    func testNightsTogetherCountsDatesNotCopies() {
        let friend = FeedTaggedFriend(id: "SAM", username: "sam", avatarURL: nil)
        let mine = FeedTaggedFriend(id: me.uppercased(), username: "you", avatarURL: nil)
        var theirs = WeekShots.post("c01", "Sam", "Dante", "2026-12-01", stops: ["dante"], photo: "dante")
        theirs.tagged = [mine]
        var copy = WeekShots.post("c02", "you", "Dante", "2026-12-01", stops: ["dante"], photo: "dante", mine: true)
        copy.tagged = [friend]
        XCTAssertEqual(SeenAgainStore.nightsTogether([theirs, copy], me: me), ["sam": 1])
        var another = WeekShots.post("c03", "you", "Smalls", "2026-12-05", stops: ["smalls"], photo: "jazz", mine: true)
        another.tagged = [friend]
        XCTAssertEqual(SeenAgainStore.nightsTogether([theirs, copy, another], me: me), ["sam": 2])
        XCTAssertEqual(SeenAgainStore.nightsTogether([theirs], me: nil), [:])
    }

    func testClearingForgetsEverything() {
        let (store, defaults) = makeStore()
        saw(store, WeekShots.history[0], now: friday)
        build(store, [WeekShots.history[0]], now: friday)
        store.save()
        XCTAssertNotNil(defaults.data(forKey: SeenAgainStore.key))
        store.clear()
        XCTAssertNil(defaults.data(forKey: SeenAgainStore.key))
        XCTAssertTrue(store.lineup.isEmpty && store.lines.isEmpty)
    }
}
