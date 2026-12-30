import XCTest
@testable import LoreCore

/// The Activity inbox: reading `my_activity`, folding rows, their words, sections, times, and
/// the bell's dot.
final class ActivityInboxTests: XCTestCase {
    private var nyc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let now = Date(timeIntervalSince1970: 1_797_300_000)   // Mon Dec 14 2026, 21:00 in New York

    private func ev(_ id: String, _ kind: ActivityEvent.Kind, ago: TimeInterval, actor: String = "sam",
                    name: String? = "Sam Okafor", night: String? = "n1", title: String? = "Karaoke for Kemi",
                    detail: String? = nil) -> ActivityEvent {
        ActivityEvent(id: id, kind: kind, createdAt: now.addingTimeInterval(-ago), actorId: actor,
                      actorUsername: actor, actorDisplayName: name, nightId: night, nightTitle: title, detail: detail)
    }

    // MARK: Decoding

    func testDecodesRowsAndSkipsUnknownKinds() throws {
        let json = #"""
        [{"id":"like:1","kind":"like","created_at":"2026-12-13T20:04:05.123456+00:00","actor_id":"u1",
          "actor_username":"niabrooks","actor_display_name":"Nia Brooks","actor_avatar_url":null,
          "night_id":"n1","night_owner_id":"U-ME","night_title":"Birthday that ended on a ferry","detail":null},
         {"id":"x:1","kind":"something_new","created_at":"2026-12-13T20:04:05+00:00","actor_id":"u2",
          "actor_username":"devp","actor_display_name":null,"actor_avatar_url":null,"night_id":null,
          "night_title":null,"detail":null},
         {"id":"follow_request:u3","kind":"follow_request","created_at":"2026-12-13 19:00:00+00","actor_id":"u3",
          "actor_username":"jordan_r","actor_display_name":"Jordan Reyes-Castillo","actor_avatar_url":"https://example.test/j.jpg",
          "night_id":null,"night_title":null,"detail":null}]
        """#
        let events = try ActivityEvent.decodeList(Data(json.utf8))
        XCTAssertEqual(events.map(\.kind), [.like, .followRequest])
        XCTAssertEqual(events[0].actorShortName, "Nia")
        XCTAssertEqual(events[0].nightTitle, "Birthday that ended on a ferry")
        XCTAssertEqual(events[0].nightOwnerId, "U-ME")
        XCTAssertNil(events[1].nightOwnerId, "older servers don't send it")
        XCTAssertEqual(events[1].actorAvatarURL, "https://example.test/j.jpg")
        XCTAssertEqual(events[0].createdAt.timeIntervalSince1970, 1_797_192_245.123, accuracy: 0.01)
        XCTAssertEqual(events[1].createdAt.timeIntervalSince1970, 1_797_188_400, accuracy: 0.01)
    }

    func testTimestampForms() {
        XCTAssertNotNil(ActivityEvent.parseTimestamp("2026-12-13T20:04:05Z"))
        XCTAssertNotNil(ActivityEvent.parseTimestamp("2026-12-13T20:04:05.1+00:00"))
        XCTAssertNotNil(ActivityEvent.parseTimestamp("2026-12-13T20:04:05.123456-05:00"))
        XCTAssertNil(ActivityEvent.parseTimestamp("yesterday"))
    }

    // MARK: Folding

    func testLikesOnOneNightFoldIntoOneRowNewestFirst() {
        let rows = ActivityInbox.rows([
            ev("like:1", .like, ago: 5 * 3600, actor: "nia", name: "Nia Brooks"),
            ev("like:2", .like, ago: 4 * 3600, actor: "jess", name: "Jess Rivera"),
            ev("like:3", .like, ago: 3 * 3600, actor: "kemi", name: "Kemi Adeyemi"),
            ev("like:4", .like, ago: 2 * 3600, actor: "dev", name: "Dev Patel"),
            ev("like:5", .like, ago: 3600, actor: "maya", night: "n2", title: "Rooftop till sunrise"),
        ])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[1].actors.map(\.actorId), ["dev", "kemi", "jess", "nia"])
        XCTAssertEqual(ActivityInbox.names(rows[1]), "Dev and 3 others")
        let t = ActivityInbox.text(rows[1])
        XCTAssertEqual(t.lead + (t.title ?? "") + t.tail, "Dev and 3 others reacted to Karaoke for Kemi")
    }

    func testLikesMoreThanADayApartAreSeparateRows() {
        let rows = ActivityInbox.rows([
            ev("like:1", .like, ago: 3 * 86_400, actor: "nia"),
            ev("like:2", .like, ago: 3600, actor: "jess"),
        ])
        XCTAssertEqual(rows.count, 2)
    }

    func testPhotosFromOnePersonAddUpAndRequestsFoldIntoOneRow() {
        let rows = ActivityInbox.rows([
            ev("photos:a", .photos, ago: 7200, actor: "kemi", name: "Kemi Adeyemi", detail: "3"),
            ev("photos:b", .photos, ago: 90_000, actor: "kemi", name: "Kemi Adeyemi", detail: "1"),
            ev("follow_request:j", .followRequest, ago: 600, actor: "jordan", name: "Jordan Reyes-Castillo", night: nil, title: nil),
            ev("follow_request:s", .followRequest, ago: 900, actor: "samira", name: "Samira Haddad", night: nil, title: nil),
            ev("follow_request:d", .followRequest, ago: 1200, actor: "dev", name: "Dev Patel", night: nil, title: nil),
        ])
        XCTAssertEqual(rows.map(\.kind), [.followRequest, .photos])
        XCTAssertEqual(ActivityInbox.requestsLine(rows[0]), "Jordan Reyes-Castillo and 2 others")
        XCTAssertEqual(ActivityInbox.text(rows[0]).lead, "Follow requests")
        XCTAssertEqual(rows[1].detail, "4")
        let t = ActivityInbox.text(rows[1])
        XCTAssertEqual(t.lead + (t.title ?? ""), "Kemi added 4 photos to Karaoke for Kemi")
    }

    func testDuplicateEventsAndRepeatActorsAreShownOnce() {
        let rows = ActivityInbox.rows([
            ev("like:1", .like, ago: 60, actor: "nia"),
            ev("like:1", .like, ago: 60, actor: "nia"),
            ev("like:2", .like, ago: 120, actor: "nia"),
        ])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].actors.count, 1)
        XCTAssertEqual(ActivityInbox.names(rows[0]), "Sam")
    }

    // MARK: Words

    func testEveryKindReadsWarmly() {
        func line(_ e: ActivityEvent) -> String {
            let t = ActivityInbox.text(ActivityInbox.rows([e])[0])
            return t.lead + (t.title ?? "") + t.tail
        }
        XCTAssertEqual(line(ev("c", .comment, ago: 60, actor: "jess", name: "Jess Rivera", title: "Birthday that ended on a ferry",
                               detail: "the ferry was the move")),
                       "Jess commented on Birthday that ended on a ferry: \u{201C}the ferry was the move\u{201D}")
        XCTAssertEqual(line(ev("t", .tag, ago: 60)), "Sam added you to Karaoke for Kemi")
        XCTAssertEqual(line(ev("p", .photos, ago: 60, detail: "1")), "Sam added a photo to Karaoke for Kemi")
        XCTAssertEqual(line(ev("l", .line, ago: 60)), "Sam added a line to Karaoke for Kemi")
        XCTAssertEqual(line(ev("s", .stop, ago: 60, detail: "Insa")), "Sam added Insa to Karaoke for Kemi")
        XCTAssertEqual(line(ev("n", .nudge, ago: 60, actor: "maya", name: "Maya Chen", title: "Rooftop till sunrise")),
                       "Maya ranked Rooftop till sunrise too. Rank yours?")
        XCTAssertEqual(line(ev("f", .follower, ago: 60, actor: "dev", name: "Dev Patel", night: nil, title: nil)),
                       "Dev started following you")
        XCTAssertEqual(line(ev("x", .like, ago: 60, title: nil)), "Sam reacted to your night")
        for kind: ActivityEvent.Kind in [.like, .comment, .tag, .photos, .line, .stop, .nudge, .follower, .followRequest] {
            let all = line(ev("k", kind, ago: 60, detail: "2")).lowercased()
            for banned in ["missed", "missing", "removed", "haven't", "likes"] {
                XCTAssertFalse(all.contains(banned), "\(banned) in \(all)")
            }
        }
    }

    // MARK: Joined from your invite, and takes (20261229140000_activity_invites.sql)

    func testJoinedAndTakeRowsDecodeAndSayWhatHappened() throws {
        let json = #"""
        [{"id":"joined:u1","kind":"joined","created_at":"2026-12-29T20:04:05.123456+00:00","actor_id":"u1",
          "actor_username":"samokafor","actor_display_name":"Sam Okafor","actor_avatar_url":null,
          "night_id":null,"night_owner_id":null,"night_title":null,"detail":null},
         {"id":"take:n1:u2","kind":"take","created_at":"2026-12-29T19:04:05+00:00","actor_id":"u2",
          "actor_username":"ava","actor_display_name":"Ava Lin","actor_avatar_url":null,
          "night_id":"n1","night_owner_id":"me","night_title":"WV Holiday Bar Crawl","detail":null}]
        """#
        let rows = ActivityInbox.rows(try ActivityEvent.decodeList(Data(json.utf8)))
        XCTAssertEqual(rows.map(\.kind), [.joined, .take])
        let joined = ActivityInbox.text(rows[0]), take = ActivityInbox.text(rows[1])
        XCTAssertEqual(joined.lead + (joined.title ?? "") + joined.tail, "Sam joined from your invite")
        XCTAssertEqual(take.lead + (take.title ?? "") + take.tail, "Ava gave their take on WV Holiday Bar Crawl")
        XCTAssertEqual(take.title, "WV Holiday Bar Crawl", "the night's name is set apart, as on the other rows")
        XCTAssertEqual(rows[0].target, .profile(userId: "u1"))
        XCTAssertEqual(rows[1].target, .night(id: "n1", isYours: true))
        XCTAssertTrue(rows[1].nightIsMine(me: "ME"))
        XCTAssertFalse(rows[0].offersFollowBack, "joined by claiming a spot: they don't follow you")
        XCTAssertFalse(rows[1].offersFollowBack)
    }

    /// A Fine or Meh is its author's alone: whatever the server sent, the row says only that there is one.
    func testATakeRowNeverSaysWhichTake() {
        for gut in ["loved", "fine", "meh", "Dante"] {
            let t = ActivityInbox.text(ActivityInbox.rows([ev("take:n1:sam", .take, ago: 60, detail: gut)])[0])
            XCTAssertEqual(t.lead + (t.title ?? "") + t.tail, "Sam gave their take on Karaoke for Kemi")
        }
        let untitled = ActivityInbox.text(ActivityInbox.rows([ev("take:n1:sam", .take, ago: 60, title: " ")])[0])
        XCTAssertEqual(untitled.lead + (untitled.title ?? ""), "Sam gave their take on your night")
    }

    /// Signing up with your link follows you too. The server sends both rows (1.0 shows the follow);
    /// this build shows one.
    func testJoiningAndFollowingIsOneRowWithFollowBack() {
        let rows = ActivityInbox.rows([
            ev("follower:SAM", .follower, ago: 30, actor: "SAM", night: nil, title: nil),
            ev("joined:sam", .joined, ago: 60, night: nil, title: nil),
            ev("follower:ava", .follower, ago: 90, actor: "ava", name: "Ava Lin", night: nil, title: nil),
            ev("joined:jo", .joined, ago: 120, actor: "jo", name: "Jo", night: nil, title: nil),
        ])
        XCTAssertEqual(rows.map(\.id), ["joined:sam", "follower:ava", "joined:jo"])
        XCTAssertEqual(ActivityInbox.text(rows[0]).lead, "Sam joined from your invite")
        XCTAssertTrue(rows[0].followsYou)
        XCTAssertTrue(rows[0].offersFollowBack)
        XCTAssertTrue(rows[1].offersFollowBack, "someone else's follow is its own row, as before")
        XCTAssertFalse(rows[2].offersFollowBack, "Jo doesn't follow you: nothing to follow back")
        XCTAssertEqual(rows[2].target, .profile(userId: "jo"))
    }

    // MARK: Someone ranked a night you ranked too (20261229170000_activity_ranked.sql)

    func testARankedRowDecodesAndSaysOnlyThatTheyRankedIt() throws {
        let json = #"""
        [{"id":"ranked:n1:u2","kind":"ranked","created_at":"2026-12-29T19:04:05+00:00","actor_id":"u2",
          "actor_username":"samokafor","actor_display_name":"Sam Okafor","actor_avatar_url":null,
          "night_id":"n1","night_owner_id":"ava","night_title":"WV Holiday Bar Crawl","detail":"loved"}]
        """#
        let row = try XCTUnwrap(ActivityInbox.rows(try ActivityEvent.decodeList(Data(json.utf8))).first)
        let t = ActivityInbox.text(row, me: "jo")
        XCTAssertEqual(t.lead + (t.title ?? "") + t.tail, "Sam ranked WV Holiday Bar Crawl too", "never where it landed, whatever was sent")
        XCTAssertEqual(t.title, "WV Holiday Bar Crawl", "the night's name is set apart, as on the other rows")
        XCTAssertEqual(row.target, .night(id: "n1", isYours: false))
        XCTAssertFalse(row.nightIsMine(me: "jo"), "opens as a friend's night")
        XCTAssertFalse(row.offersFollowBack)
    }

    func testARankedNightWithNoNameStillReads() {
        let row = ActivityInbox.rows([ActivityEvent(id: "ranked:n1:sam", kind: .ranked, createdAt: now, actorId: "sam",
                                                    actorUsername: "sam", nightId: "n1", nightOwnerId: "ava", nightTitle: " ")])[0]
        XCTAssertEqual(ActivityInbox.text(row, me: "jo").title, "a night you were on")
    }

    func testTheNewRowsKeepToTheCopyRules() {
        for kind: ActivityEvent.Kind in [.joined, .take, .ranked] {
            let t = ActivityInbox.text(ActivityInbox.rows([ev("k", kind, ago: 60)])[0])
            let all = (t.lead + (t.title ?? "") + t.tail).lowercased()
            for banned in ["crew", "!", "missed", "finally", "loved", "fine", "meh"] {
                XCTAssertFalse(all.contains(banned), "\(banned) in \(all)")
            }
            XCTAssertNil(all.rangeOfCharacter(from: .decimalDigits), "no counts")
        }
    }

    /// Added to a night by a private account you don't follow: who did it and a way off, never the night.
    func testBeingAddedToANightYouCantOpenSaysWhoAndCanBeLeft() {
        let night = "00000000-0000-4000-b000-00000000f911"
        let row = ActivityInbox.rows([ev("tag:" + night, .tag, ago: 60, night: nil, title: nil)])[0]
        XCTAssertEqual(row.unseenNightId, night)
        XCTAssertEqual(ActivityInbox.text(row).lead, "Sam added you to a night only their followers can open")
        XCTAssertNil(ActivityInbox.text(row).title)
        XCTAssertEqual(row.target, .profile(userId: row.lead.actorId))
        XCTAssertNil(ActivityInbox.rows([ev("tag:" + night, .tag, ago: 60)])[0].unseenNightId, "one you can open is left from its page")
        XCTAssertNil(ActivityInbox.rows([ev("follower:" + night, .follower, ago: 60, night: nil, title: nil)])[0].unseenNightId)
    }

    /// A reply on someone else's night (20261227210000_activity_replies.sql).
    func testACommentOnAnothersNightOpensItsCommentsAndIsNeverCalledYours() {
        func comment(owner: String, title: String?) -> ActivityRow {
            ActivityInbox.rows([ActivityEvent(id: "comment:1", kind: .comment, createdAt: now, actorId: "sam",
                                              actorUsername: "sam", nightId: "n1", nightOwnerId: owner,
                                              nightTitle: title)])[0]
        }
        let theirs = comment(owner: "maya", title: "")
        XCTAssertEqual(theirs.target, .comments(nightId: "n1"))
        XCTAssertEqual(ActivityInbox.text(theirs, me: "me").title, "a night")
        XCTAssertEqual(ActivityInbox.text(comment(owner: "ME", title: ""), me: "me").title, "your night")
        XCTAssertEqual(ActivityInbox.text(comment(owner: "maya", title: "Dante"), me: "me").title, "Dante")
    }

    func testWhatEachRowOpens() {
        XCTAssertEqual(ActivityInbox.rows([ev("a", .like, ago: 1)])[0].target, .night(id: "n1", isYours: true))
        XCTAssertEqual(ActivityInbox.rows([ev("a", .comment, ago: 1)])[0].target, .comments(nightId: "n1"))
        XCTAssertEqual(ActivityInbox.rows([ev("a", .tag, ago: 1)])[0].target, .night(id: "n1", isYours: false))
        XCTAssertEqual(ActivityInbox.rows([ev("a", .nudge, ago: 1)])[0].target, .night(id: "n1", isYours: false))
        XCTAssertEqual(ActivityInbox.rows([ev("a", .photos, ago: 1)])[0].target, .night(id: "n1", isYours: true))
        XCTAssertEqual(ActivityInbox.rows([ev("a", .follower, ago: 1, night: nil)])[0].target, .profile(userId: "sam"))
        XCTAssertEqual(ActivityInbox.rows([ev("a", .followRequest, ago: 1, night: nil)])[0].target, .followRequests)
        XCTAssertEqual(ActivityInbox.rows([ev("a", .tag, ago: 1, night: nil)])[0].target, .profile(userId: "sam"),
                       "every row opens something")
        XCTAssertTrue(ActivityInbox.rows([ev("a", .follower, ago: 1, night: nil)])[0].offersFollowBack)
        XCTAssertFalse(ActivityInbox.rows([ev("a", .like, ago: 1)])[0].offersFollowBack)
    }

    func testWhoseNightARowIsOn() {
        let mine = ActivityEvent(id: "p", kind: .photos, createdAt: now, actorId: "kemi", actorUsername: "kemi",
                                 nightId: "n1", nightOwnerId: "U-ME", nightTitle: "x", detail: "2")
        let theirs = ActivityEvent(id: "q", kind: .photos, createdAt: now, actorId: "kemi", actorUsername: "kemi",
                                   nightId: "n2", nightOwnerId: "u-sam", nightTitle: "y", detail: "1")
        XCTAssertTrue(ActivityInbox.rows([mine])[0].nightIsMine(me: "u-me"))
        XCTAssertFalse(ActivityInbox.rows([theirs])[0].nightIsMine(me: "u-me"), "photos on a night you're tagged on")
        XCTAssertTrue(ActivityInbox.rows([ev("l", .like, ago: 1)])[0].nightIsMine(me: "u-me"), "no owner id: by kind")
        XCTAssertFalse(ActivityInbox.rows([ev("t", .tag, ago: 1)])[0].nightIsMine(me: "u-me"))
    }

    // MARK: Sections and times

    func testTodayThisWeekEarlier() {
        let rows = ActivityInbox.rows([
            ev("a", .tag, ago: 3600),
            ev("b", .comment, ago: 2 * 86_400),
            ev("c", .follower, ago: 20 * 86_400, night: nil),
        ])
        let groups = ActivityInbox.grouped(rows, now: now, calendar: nyc)
        XCTAssertEqual(groups.map(\.section), [.today, .thisWeek, .earlier])
        XCTAssertEqual(groups.map { $0.rows.map(\.id) }, [["a"], ["b"], ["c"]])
        XCTAssertEqual(ActivityInbox.grouped([], now: now, calendar: nyc).count, 0)
        XCTAssertEqual(ActivityInbox.Section.allCases.map(\.rawValue), ["Today", "This week", "Earlier"])
    }

    /// At 1 AM, something from 11 PM says "2h" and sits under Today. It said "2h" under This week
    /// (Dec 19 audit of #335, issue 54).
    func testARowFromBeforeMidnightIsTodayWhileItSaysHours() {
        let oneAM = now.addingTimeInterval(4 * 3600)   // Tue Dec 15, 01:00 in New York
        let rows = ActivityInbox.rows([
            ev("late", .comment, ago: -2 * 3600),      // Mon 23:00
            ev("noon", .tag, ago: 9 * 3600),           // Mon 12:00
        ])
        XCTAssertEqual(ActivityInbox.timeLabel(now.addingTimeInterval(2 * 3600), now: oneAM, calendar: nyc), "2h")
        let groups = ActivityInbox.grouped(rows, now: oneAM, calendar: nyc)
        XCTAssertEqual(groups.map(\.section), [.today, .thisWeek])
        XCTAssertEqual(groups.map { $0.rows.map(\.id) }, [["late"], ["noon"]])
    }

    func testTimeLabels() {
        XCTAssertEqual(ActivityInbox.timeLabel(now.addingTimeInterval(-20), now: now, calendar: nyc), "now")
        XCTAssertEqual(ActivityInbox.timeLabel(now.addingTimeInterval(-300), now: now, calendar: nyc), "5m")
        XCTAssertEqual(ActivityInbox.timeLabel(now.addingTimeInterval(-2 * 3600), now: now, calendar: nyc), "2h")
        XCTAssertEqual(ActivityInbox.timeLabel(now.addingTimeInterval(-3 * 86_400), now: now, calendar: nyc), "Fri")
        XCTAssertEqual(ActivityInbox.timeLabel(now.addingTimeInterval(-10 * 86_400), now: now, calendar: nyc), "Dec 4")
    }

    func testUnreadDotAndPaging() {
        let t = now
        XCTAssertFalse(ActivityInbox.hasUnread(newest: nil, lastSeen: nil))
        XCTAssertTrue(ActivityInbox.hasUnread(newest: t, lastSeen: nil))
        XCTAssertTrue(ActivityInbox.hasUnread(newest: t, lastSeen: t.addingTimeInterval(-1)))
        XCTAssertFalse(ActivityInbox.hasUnread(newest: t, lastSeen: t))
        let page = (0..<3).map { ev("e\($0)", .like, ago: TimeInterval($0) * 60) }
        XCTAssertNil(ActivityInbox.nextCursor(after: page, pageSize: 50), "a short page is the last")
        XCTAssertEqual(ActivityInbox.nextCursor(after: page, pageSize: 3), now.addingTimeInterval(-120))
    }
}
