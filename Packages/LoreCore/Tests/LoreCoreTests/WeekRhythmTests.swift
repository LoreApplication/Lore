import Foundation
import XCTest
@testable import LoreCore

/// The week's rhythm (`WeekRhythm.swift`), on a fixed clock in New York: Monday Dec 14 2026 at
/// 9:41 AM, Thursday Dec 17 at 6:20 PM and Saturday Dec 19 at 3:40 PM, the mockup's three days.
/// Offline: no network, no Supabase, made-up people.
final class WeekRhythmTests: XCTestCase {

    static var ny: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    /// A fixed moment in New York.
    static func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        ny.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    static let monday = at(2026, 12, 14, 9, 41)
    static let thursday = at(2026, 12, 17, 18, 20)
    static let saturday = at(2026, 12, 19, 15, 40)

    static func night(_ id: String, _ who: String, _ title: String, _ date: String, mine: Bool = false,
                      with: [String] = [], stops: [WeekStop] = [], rank: Int? = nil, score: Double? = nil) -> WeekNight {
        WeekNight(id: id, ownerId: mine ? "me" : who.lowercased(), ownerName: mine ? "Noah" : who, isMine: mine,
                  title: title, nightDate: date, withNames: with, stops: stops, ownRank: rank, score: score)
    }

    static func stop(_ name: String, _ area: String? = nil, star: Bool = false) -> WeekStop {
        WeekStop(name: name, area: area, highlight: star)
    }

    // The mockup's weekend: your crawl (#2) and six of your friends' nights.
    static let weekend: [WeekNight] = [
        night("me", "Noah", "WV Holiday Bar Crawl", "2026-12-12", mine: true, with: ["Sam", "Ava"],
              stops: [stop("Bar Pisellino", "West Village"), stop("Employees Only", "West Village"), stop("Smalls", "West Village")], rank: 2),
        night("ava", "Ava", "Dinner at Dante", "2026-12-11", stops: [stop("Dante", "West Village")]),
        night("ben", "Ben", "Westlight till close", "2026-12-12", stops: [stop("Westlight", "Williamsburg"), stop("Union Pool", "Williamsburg")]),
        night("ben3", "Ben", "Friday at Union Pool", "2026-12-11", stops: [stop("Union Pool", "Williamsburg")]),
        night("sam", "Sam", "West Village holiday crawl", "2026-12-12", stops: [stop("Bar Pisellino", "West Village")]),
        night("sam3", "Sam", "Sunday dinner at Via Carota", "2026-12-13", stops: [stop("Via Carota", "West Village")]),
        night("jake", "Jake", "Late set at Smalls", "2026-12-13", stops: [stop("Smalls", "West Village")]),
    ]

    // MARK: - The lens, on a fixed clock

    func testMondayToWednesdayLooksBackAtTheWeekend() {
        for day in 14...16 {
            XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, day, 12), calendar: Self.ny), .yourWeekend, "Dec \(day)")
        }
    }

    func testThursdayAndFridayAreSavedPlaces() {
        XCTAssertEqual(WeekRhythm.lens(at: Self.thursday, calendar: Self.ny), .savedPlaces)
        XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, 18, 21), calendar: Self.ny), .savedPlaces)
    }

    func testSaturdayAndSundayAreTonight() {
        XCTAssertEqual(WeekRhythm.lens(at: Self.saturday, calendar: Self.ny), .tonight)
        XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, 20, 13), calendar: Self.ny), .tonight)
    }

    func testTheLensSwitchesAtFiveAM() {
        // 4:59 AM Thursday is still Wednesday night; 5:00 AM is Thursday.
        XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, 17, 4, 59), calendar: Self.ny), .yourWeekend)
        XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, 17, 5, 0), calendar: Self.ny), .savedPlaces)
        // 2 AM on Monday is still Sunday night: tonight, not the recap.
        XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, 14, 2), calendar: Self.ny), .tonight)
        XCTAssertEqual(WeekRhythm.lens(at: Self.at(2026, 12, 14, 5), calendar: Self.ny), .yourWeekend)
    }

    func testTheLensFollowsLocalTimeNotUTC() {
        // 11 PM Wednesday in New York is 4 AM Thursday UTC: still Wednesday in New York.
        let wednesdayNight = Self.at(2026, 12, 16, 23)
        XCTAssertEqual(WeekRhythm.lens(at: wednesdayNight, calendar: Self.ny), .yourWeekend)
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(WeekRhythm.lens(at: wednesdayNight, calendar: tokyo), .savedPlaces)
    }

    func testEveryWeekdayHasOneLens() {
        XCTAssertEqual((1...7).map { WeekRhythm.lens(weekday: $0) },
                       [.tonight, .yourWeekend, .yourWeekend, .yourWeekend, .savedPlaces, .savedPlaces, .tonight])
    }

    func testTheKickerUnderTheWordmark() {
        XCTAssertEqual(WeekRhythm.kicker(at: Self.monday, calendar: Self.ny), "monday \u{00B7} dec 14")
        XCTAssertEqual(WeekRhythm.kicker(at: Self.thursday, calendar: Self.ny), "thursday \u{00B7} dec 17")
        XCTAssertEqual(WeekRhythm.kicker(at: Self.saturday, calendar: Self.ny), "saturday \u{00B7} dec 19")
    }

    func testLastWeekendIsTheFridayToSundayThatJustEnded() {
        let w = WeekRhythm.lastWeekend(before: Self.monday, calendar: Self.ny)
        XCTAssertEqual(w.friday, "2026-12-11")
        XCTAssertEqual(w.sunday, "2026-12-13")
        XCTAssertEqual(w.label, "fri, dec 11 \u{2013} sun, dec 13")
        XCTAssertEqual(WeekRhythm.lastWeekend(before: Self.at(2026, 12, 16, 20), calendar: Self.ny), w)
        XCTAssertTrue(w.contains(nightDate: "2026-12-11"))
        XCTAssertTrue(w.contains(nightDate: "2026-12-13T00:00:00"))
        XCTAssertFalse(w.contains(nightDate: "2026-12-10"))
        XCTAssertFalse(w.contains(nightDate: "2026-12-14"))
    }

    func testLastWeekendAcrossAMonthAndYear() {
        let w = WeekRhythm.lastWeekend(before: Self.at(2027, 1, 4, 10), calendar: Self.ny)
        XCTAssertEqual(w.friday, "2027-01-01")
        XCTAssertEqual(w.sunday, "2027-01-03")
        let dec = WeekRhythm.lastWeekend(before: Self.at(2026, 12, 29, 10), calendar: Self.ny)
        XCTAssertEqual(dec.label, "fri, dec 25 \u{2013} sun, dec 27")
    }

    // MARK: - Monday's recap

    /// One recap a week (Noah and Ben, Dec 28): Monday to Sunday, the week its sheet counts too.
    func testTheRecapsWeekIsTheOneItsSheetCounts() throws {
        for now in [Self.monday, Self.at(2026, 12, 16, 23), Self.at(2027, 1, 4, 10)] {
            let w = try XCTUnwrap(WeekRhythm.recapWeek(at: now, calendar: Self.ny))
            let counted = try XCTUnwrap(lastFullWeek(before: currentNightDate(now: now, calendar: Self.ny)))
            XCTAssertEqual(w.start, counted.start)
            XCTAssertEqual(w.end, counted.end)
        }
        let w = try XCTUnwrap(WeekRhythm.lastWeek(before: Self.monday, calendar: Self.ny))
        XCTAssertTrue(w.contains(nightDate: "2026-12-07") && w.contains(nightDate: "2026-12-13T00:00:00"))
        XCTAssertFalse(w.contains(nightDate: "2026-12-06") || w.contains(nightDate: "2026-12-14"))
    }

    func testTheRecapIsMondayToWednesdayOnceSundaysNightIsOver() {
        XCTAssertNil(WeekRhythm.recapWeek(at: Self.at(2026, 12, 14, 6, 59), calendar: Self.ny), "Sunday's night is still going")
        XCTAssertEqual(WeekRhythm.recapWeek(at: Self.at(2026, 12, 14, 7), calendar: Self.ny)?.end, "2026-12-13")
        XCTAssertEqual(WeekRhythm.recapWeek(at: Self.at(2026, 12, 17, 4), calendar: Self.ny)?.end, "2026-12-13")
        XCTAssertNil(WeekRhythm.recapWeek(at: Self.thursday, calendar: Self.ny))
        XCTAssertNil(WeekRhythm.recapWeek(at: Self.saturday, calendar: Self.ny))
    }

    func testAWednesdayNightCountsAndAClosedRecapGivesItsNightsBack() throws {
        let nights = [Self.night("wed", "Sam", "Midweek at Dante", "2026-12-09"), Self.night("sat", "Ava", "Smalls", "2026-12-12")]
        func plan(closed: Bool) -> WeekFeedPlan {
            WeekFeedPlan.make(nights: nights, mine: [], saved: [], seen: ["wed", "sat"], publicNights: [], catalog: [], trend: nil,
                              recapClosed: closed, finished: true, now: Self.monday, calendar: Self.ny)
        }
        XCTAssertEqual(try XCTUnwrap(plan(closed: false).recap).tiles.map(\.id), ["wed", "sat"])
        XCTAssertFalse(plan(closed: false).items.contains(.night(id: "sat", band: .recent)))
        XCTAssertNil(plan(closed: true).recap)
        XCTAssertTrue(plan(closed: true).items.contains(.night(id: "sat", band: .recent)))
    }

    func testTheRecapLeadsWithYourNightBesideYourFriends() throws {
        let w = try XCTUnwrap(WeekRhythm.lastWeek(before: Self.monday, calendar: Self.ny))
        let r = try XCTUnwrap(WeekRecap.make(nights: Self.weekend, window: w))
        XCTAssertTrue(r.hasYourNight)
        XCTAssertFalse(r.showsAddRow)
        XCTAssertEqual(r.title, "Your week")
        XCTAssertEqual(r.dates, "mon, dec 7 \u{2013} sun, dec 13")
        XCTAssertEqual(r.line, "Your crawl with Sam and Ava made #2 of your nights. Your friends posted six more.")
        XCTAssertEqual(r.tiles.map(\.id), ["me", "ava", "ben"])
        XCTAssertEqual(r.footLead, "Jake's")
        XCTAssertEqual(r.footRest, " Sunday and 3 more")
        XCTAssertEqual(r.allLabel, "All 7")
        XCTAssertEqual(r.faces, ["Ava", "Ben", "Sam", "Jake"])
        XCTAssertEqual(WeekRecap.tileMeta(r.tiles[0]), "you \u{00B7} Sat")
        XCTAssertEqual(WeekRecap.tileMeta(r.tiles[1]), "Ava \u{00B7} Fri")
        XCTAssertEqual(WeekRecap.tileLabel(r.tiles[0]), "Your night, WV Holiday Bar Crawl, Saturday, with Sam and Ava")
    }

    func testNothingLoggedGetsOneWarmRowAndTheFriendsWeekend() throws {
        let w = try XCTUnwrap(WeekRhythm.lastWeek(before: Self.monday, calendar: Self.ny))
        let friends = Self.weekend.filter { !$0.isMine }
        let r = try XCTUnwrap(WeekRecap.make(nights: friends, window: w))
        XCTAssertFalse(r.hasYourNight)
        XCTAssertTrue(r.showsAddRow)
        XCTAssertEqual(r.title, "Last week")
        XCTAssertEqual(r.line, "Ava, Ben, Sam and Jake posted six nights, most of them in the West Village.")
        XCTAssertEqual(r.tiles.count, 3)
        XCTAssertEqual(r.footLead, "3 more")
        XCTAssertEqual(r.allLabel, "All 6")
        XCTAssertEqual(WeekCopy.addRowTitle, "Out last week?")
        XCTAssertEqual(WeekCopy.addRowButton, "Add it")
    }

    func testALowRankIsNeverSaid() throws {
        let w = try XCTUnwrap(WeekRhythm.lastWeek(before: Self.monday, calendar: Self.ny))
        let mine = Self.night("m", "Noah", "Tuesday-ish", "2026-12-12", mine: true, rank: 14)
        let r = try XCTUnwrap(WeekRecap.make(nights: [mine], window: w))
        XCTAssertFalse(r.line.contains("#"))
        XCTAssertEqual(r.line, "Your night, on Saturday.")
    }

    func testAnEmptyWeekHasNoRecap() throws {
        let w = try XCTUnwrap(WeekRhythm.lastWeek(before: Self.monday, calendar: Self.ny))
        XCTAssertNil(WeekRecap.make(nights: [], window: w))
        XCTAssertNil(WeekRecap.make(nights: [Self.night("x", "Sam", "Old", "2026-12-01")], window: w))
    }

    func testTheAreaClauseNeedsMostOfTheNights() throws {
        let w = try XCTUnwrap(WeekRhythm.lastWeek(before: Self.monday, calendar: Self.ny))
        let split = [Self.night("a", "Sam", "A", "2026-12-11", stops: [Self.stop("X", "Williamsburg")]),
                     Self.night("b", "Ava", "B", "2026-12-12", stops: [Self.stop("Y", "West Village")])]
        XCTAssertEqual(try XCTUnwrap(WeekRecap.make(nights: split, window: w)).line, "Sam and Ava posted two nights.")
        XCTAssertEqual(WeekRhythm.inArea("Williamsburg"), "in Williamsburg")
        XCTAssertEqual(WeekRhythm.inArea("Lower East Side"), "in the Lower East Side")
    }

    // MARK: - The feed below the lead

    func testMondaysBandsSkipTheRecapTilesAndKeepOnlyUnseenOlderNights() {
        let w = WeekRhythm.lastWeekend(before: Self.monday, calendar: Self.ny)
        let older = [Self.night("o1", "Ava", "Late one", "2026-12-09"), Self.night("o2", "Jake", "Thursday", "2026-12-10")]
        let b = WeekFeed.bands(Self.weekend.filter { !$0.isMine } + older, lens: .yourWeekend, now: Self.monday,
                               calendar: Self.ny, weekend: w, tileIds: ["me", "ava", "ben"], seen: ["o2"])
        XCTAssertEqual(b.recent.map(\.id), ["ben3", "sam", "sam3", "jake"])
        XCTAssertEqual(b.unseen.map(\.id), ["o1"])
    }

    func testARecapTileThatNeedsYourTakeStaysInTheFeed() {
        let w = WeekRhythm.lastWeekend(before: Self.monday, calendar: Self.ny)
        var tagged = Self.night("sam3", "Sam", "Sunday dinner at Via Carota", "2026-12-13")
        tagged.needsMyTake = true
        let plain = Self.night("jake", "Jake", "Late set at Smalls", "2026-12-13")
        let b = WeekFeed.bands([tagged, plain], lens: .yourWeekend, now: Self.monday, calendar: Self.ny,
                               weekend: w, tileIds: ["sam3", "jake"], seen: [])
        XCTAssertEqual(b.recent.map(\.id), ["sam3"])
        XCTAssertEqual(b.unseen.map(\.id), [])

        // Through the whole plan: it's a tile and a card.
        let plan = WeekFeedPlan.make(nights: [tagged], mine: [], saved: [], seen: [], publicNights: [], catalog: [],
                                     trend: nil, finished: true, now: Self.monday, calendar: Self.ny)
        XCTAssertEqual(plan.recap?.tiles.map(\.id), ["sam3"])
        XCTAssertTrue(plan.items.contains(.night(id: "sam3", band: .recent)))
    }

    func testRecentIsSinceTheLensBegan() {
        let nights = [Self.night("fri", "Sam", "Friday", "2026-12-18"), Self.night("thu", "Ben", "Thursday", "2026-12-17"),
                      Self.night("t", "Jake", "Tuesday", "2026-12-15"), Self.night("s", "Sam", "Sunday", "2026-12-13"),
                      Self.night("old", "Ben", "Old", "2026-12-10")]
        // Thursday: since Monday.
        let thu = WeekFeed.bands(Array(nights.dropFirst(2)), lens: .savedPlaces, now: Self.thursday, calendar: Self.ny,
                                 weekend: nil, tileIds: [], seen: [])
        XCTAssertEqual(thu.recent.map(\.id), ["t"])
        XCTAssertEqual(thu.unseen.map(\.id), ["s", "old"])
        // Saturday and Sunday: since Thursday.
        let sat = WeekFeed.bands(nights, lens: .tonight, now: Self.saturday, calendar: Self.ny, weekend: nil, tileIds: [], seen: [])
        XCTAssertEqual(sat.recent.map(\.id), ["fri", "thu"])
        let sun = WeekFeed.bands(nights, lens: .tonight, now: Self.at(2026, 12, 20, 14), calendar: Self.ny, weekend: nil,
                                 tileIds: [], seen: [])
        XCTAssertEqual(sun.recent.map(\.id), ["fri", "thu"])
        // Friday: since Monday too.
        let fri = WeekFeed.bands(nights, lens: .savedPlaces, now: Self.at(2026, 12, 18, 19), calendar: Self.ny, weekend: nil,
                                 tileIds: [], seen: [])
        XCTAssertEqual(fri.recent.map(\.id), ["fri", "thu", "t"])
    }

    func testTheFeedsOrderLabelsAndTheDayRowAfterTheSixthPost() {
        let items = WeekFeed.items(recent: ["a", "b", "c"], unseen: ["d", "e"], publicNights: ["p1", "p2"], lens: .yourWeekend,
                                   hasDayRow: true, hasOnThisDay: true, hasPicks: true, finished: true)
        XCTAssertEqual(items, [
            .label("latest"), .night(id: "a", band: .recent), .night(id: "b", band: .recent), .night(id: "c", band: .recent),
            .label("earlier \u{00B7} you haven't seen these"), .night(id: "d", band: .unseen), .night(id: "e", band: .unseen),
            .label("from public nights near your places"), .night(id: "p1", band: .publicNights), .dayRow,
            .night(id: "p2", band: .publicNights), .onThisDay, .picks, .caughtUp,
        ])
        let thursday = WeekFeed.items(recent: ["a"], unseen: [], publicNights: [], lens: .savedPlaces,
                                      hasDayRow: false, hasOnThisDay: false, hasPicks: false, finished: false)
        XCTAssertEqual(thursday, [.label("latest"), .night(id: "a", band: .recent)])
    }

    func testAnEmptyBandHasNoLabelAndAShortFeedStillEndsWarmly() {
        let items = WeekFeed.items(recent: [], unseen: ["d"], publicNights: [], lens: .tonight,
                                   hasDayRow: true, hasOnThisDay: false, hasPicks: true, finished: true)
        XCTAssertEqual(items, [.label("earlier \u{00B7} you haven't seen these"), .night(id: "d", band: .unseen), .dayRow, .picks, .caughtUp])
        // Nothing at all: never a dead end, and the day row never sits right under the lead.
        let none = WeekFeed.items(recent: [], unseen: [], publicNights: [], lens: .tonight,
                                  hasDayRow: true, hasOnThisDay: false, hasPicks: false, finished: true)
        XCTAssertEqual(none, [.caughtUp])
    }

    func testTheDayRowIsNeverTwoInARow() {
        let ids = (1...20).map { "n\($0)" }
        let items = WeekFeed.items(recent: ids, unseen: [], publicNights: [], lens: .tonight,
                                   hasDayRow: true, hasOnThisDay: false, hasPicks: false, finished: true)
        XCTAssertEqual(items.filter { $0 == .dayRow }.count, 1)
        XCTAssertEqual(items.firstIndex(of: .dayRow), 7)   // the label, six posts, then the row
    }

    // MARK: - The feed never runs out

    /// Pages through every source the way the app does, with fake sources that run dry, and
    /// checks it always ends on "You're all caught up".
    private func runFeed(friendPages: [Int], publicPages: [Int], publicFails: Bool, extrasFail: Bool) -> (loads: [WeekFeedPaging.Source], end: [WeekFeedItem]) {
        var paging = WeekFeedPaging()
        var friends = friendPages, pub = publicPages
        var recent: [String] = [], publicIds: [String] = []
        var loads: [WeekFeedPaging.Source] = []
        var guardCount = 0
        while let source = paging.next, guardCount < 100 {
            guardCount += 1
            loads.append(source)
            switch source {
            case .friends:
                let n = friends.isEmpty ? 0 : friends.removeFirst()
                let base = recent.count
                recent += (0..<n).map { "f\(base + $0)" }
                paging.received(from: .friends, hasMore: !friends.isEmpty)
            case .publicNights:
                if publicFails { paging.failed(from: .publicNights); continue }
                let n = pub.isEmpty ? 0 : pub.removeFirst()
                let base = publicIds.count
                publicIds += (0..<n).map { "p\(base + $0)" }
                paging.received(from: .publicNights, hasMore: !pub.isEmpty)
            case .extras:
                if extrasFail { paging.failed(from: .extras) } else { paging.received(from: .extras, hasMore: false) }
            }
        }
        XCTAssertLessThan(guardCount, 100, "the feed never ended")
        let items = WeekFeed.items(recent: recent, unseen: [], publicNights: publicIds, lens: .tonight, hasDayRow: true,
                                   hasOnThisDay: !extrasFail, hasPicks: !extrasFail, finished: paging.finished)
        return (loads, items)
    }

    func testDeepScrollingKeepsGoingThroughEverySourceToTheEnd() {
        let run = runFeed(friendPages: [20, 20, 5], publicPages: [10, 3], publicFails: false, extrasFail: false)
        XCTAssertEqual(run.loads, [.friends, .friends, .friends, .publicNights, .publicNights, .extras])
        XCTAssertEqual(run.end.suffix(3), [.onThisDay, .picks, .caughtUp])
        XCTAssertEqual(run.end.filter { if case .night = $0 { return true }; return false }.count, 58)
    }

    func testAMissingServerReadNeverBlocksTheEnd() {
        let run = runFeed(friendPages: [3], publicPages: [], publicFails: true, extrasFail: true)
        XCTAssertEqual(run.loads, [.friends, .publicNights, .extras])
        XCTAssertEqual(run.end.last, .caughtUp)
    }

    func testFollowingNobodyStillReachesPlacesAndTheEnd() {
        let run = runFeed(friendPages: [], publicPages: [], publicFails: false, extrasFail: false)
        XCTAssertEqual(run.loads, [.friends, .publicNights, .extras])
        XCTAssertEqual(run.end, [.onThisDay, .picks, .caughtUp])
    }

    func testAFailedFriendsPageWaitsForARetry() {
        var p = WeekFeedPaging()
        p.failed(from: .friends)
        XCTAssertEqual(p.next, .friends)
        p.received(from: .publicNights, hasMore: false)   // a stale answer from another source
        XCTAssertEqual(p.next, .friends)
        p.received(from: .friends, hasMore: false)
        XCTAssertEqual(p.next, .publicNights)
    }

    func testPublicNightsArePublicOldEnoughAndNotFriends() {
        let now = Self.saturday
        func row(_ id: String, _ owner: String, isPublic: Bool = true, account: Bool = true, hoursAgo: Double = 24) -> (night: WeekPublicNight, isPublic: Bool, accountPublic: Bool, postedAt: Date) {
            (WeekPublicNight(night: Self.night(id, owner, "T", "2026-12-18"), source: WeekPublicNight.viaPlace("Smalls")),
             isPublic, account, now.addingTimeInterval(-hoursAgo * 3600))
        }
        let rows = [row("ok", "Leo"), row("private", "Mara", isPublic: false), row("acct", "Nico", account: false),
                    row("fresh", "Leo", hoursAgo: 1), row("friend", "Sam"), row("ok", "Leo")]
        let kept = WeekPublicNight.eligible(rows, friendIds: ["sam"], myId: "me", now: now)
        XCTAssertEqual(kept.map(\.night.id), ["ok"])
        XCTAssertEqual(kept.first?.source, "from people who go to Smalls")
        XCTAssertEqual(WeekPublicNight.viaFriend("Ava"), "a friend of Ava's")
    }

    func testOnThisDayIsYourOwnNightFromAnEarlierYear() throws {
        let mine = [Self.night("y1", "Noah", "Late one at Smalls", "2025-12-14", mine: true, rank: 4),
                    Self.night("y0", "Noah", "Older", "2024-12-14", mine: true, rank: 30),
                    Self.night("today", "Noah", "Today", "2026-12-14", mine: true)]
        let n = try XCTUnwrap(WeekFeed.onThisDay(mine, now: Self.monday, calendar: Self.ny))
        XCTAssertEqual(n.id, "y1")
        XCTAssertEqual(WeekFeed.onThisDayKicker(n), "on this day \u{00B7} 2025")
        XCTAssertEqual(WeekFeed.onThisDayRank(n), "#4 of your nights")
        XCTAssertNil(WeekFeed.onThisDayRank(mine[1]), "a low rank never shows")
        XCTAssertNil(WeekFeed.onThisDay([Self.night("x", "Sam", "Not yours", "2025-12-14")], now: Self.monday, calendar: Self.ny))
    }

    // MARK: - Places and the plan

    static let routes: [WeekNight] = [
        night("r1", "Sam", "A", "2026-12-05", stops: [stop("Bar Pisellino"), stop("Employees Only", star: true), stop("Smalls")]),
        night("r2", "Ava", "B", "2026-12-06", stops: [stop("Bar Pisellino"), stop("Employees Only"), stop("Smalls", star: true)]),
        night("r3", "Jake", "C", "2026-12-06", stops: [stop("Bar Pisellino"), stop("Dante")]),
        night("r4", "Sam", "D", "2026-12-07", stops: [stop("Bar Pisellino"), stop("Employees Only")]),
        night("r5", "Ben", "E", "2026-12-07", stops: [stop("Joe's Pub"), stop("Amor y Amargo", star: true)]),
        night("r6", "Jake", "F", "2026-12-08", stops: [stop("Joe\u{2019}s Pub"), stop("Amor y Amargo", star: true)]),
    ]

    func testOftenNextNeedsDifferentPeople() {
        let t = WeekPlaces.nextTable(Self.routes)
        XCTAssertEqual(t["bar pisellino"], ["employees only"], "Sam twice counts once; Dante had one person")
        XCTAssertEqual(t["employees only"], ["smalls"])
        XCTAssertEqual(t["joe's pub"], ["amor y amargo"], "curly and straight apostrophes are one place")
        XCTAssertNil(t["dante"])
        XCTAssertEqual(WeekPlaces.nextTable(Self.routes, minPeople: 1)["bar pisellino"], ["employees only", "dante"])
    }

    func testFriendsFavoritesAreNamesNeverScores() {
        let f = WeekPlaces.favorites(Self.routes + [Self.night("r7", "Jake", "G", "2026-12-09", stops: [Self.stop("Amor y Amargo")], score: 9)])
        XCTAssertEqual(f["employees only"], "Sam")
        XCTAssertEqual(f["smalls"], "Ava")
        XCTAssertEqual(f["amor y amargo"], "Jake")
        XCTAssertEqual(WeekPlaces.why("Smalls", favorites: f, saved: [], crowd: "good on Thursdays"), "Ava's favorite")
        XCTAssertEqual(WeekPlaces.why("Dante", favorites: f, saved: ["dante"], crowd: "x"), "saved")
        XCTAssertEqual(WeekPlaces.why("Attaboy", favorites: f, saved: [], crowd: "loved on Saturdays"), "loved on Saturdays")
    }

    func testSaturdaysPlanFromASavedPlace() throws {
        let places = ["employees only": WeekPlace(name: "Employees Only", area: "West Village"),
                      "smalls": WeekPlace(name: "Smalls", area: "West Village")]
        let start = WeekPlace(name: "Bar Pisellino", area: "West Village", kind: "wine bar")
        let plan = try XCTUnwrap(NightPlan.make(start: start, next: WeekPlaces.nextTable(Self.routes), places: places))
        XCTAssertEqual(plan.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls"])
        XCTAssertEqual(plan.ideaLine, "Bar Pisellino, then Employees Only and Smalls")
        let fav = ["employees only": "Sam", "smalls": "Ava"]
        XCTAssertEqual(plan.draftMeta(1, favorites: fav), "Sam's favorite")
        XCTAssertEqual(plan.draftMeta(2, favorites: [:]), "then")
        XCTAssertEqual(plan.listMeta(0, favorites: fav), "saved \u{00B7} wine bar")
        XCTAssertEqual(plan.listMeta(1, favorites: fav), "often next \u{00B7} Sam's favorite")
        XCTAssertEqual(plan.listMeta(2, favorites: [:]), "then")
        XCTAssertEqual(plan.title(weekday: "Saturday"), "Saturday in the West Village")
        XCTAssertEqual(plan.subtitle(dateLabel: "Sat, Dec 19", hour: 21), "Sat, Dec 19 \u{00B7} starts around 9 PM at Bar Pisellino")
        XCTAssertEqual(NightPlan.cardKicker(dateLabel: "Sat, Dec 19", hour: 21), "sat, dec 19 \u{00B7} from 9 pm")
        XCTAssertEqual(NightPlan.startHour(weekday: 7), 21)
        XCTAssertEqual(NightPlan.startHour(weekday: 5), 20)
    }

    /// Explore's "Build your night": only from saved places that lead somewhere, each once.
    func testSavedPlacesThatLeadSomewhereMakePlans() throws {
        let saved = [WeekPlace(name: "Somewhere Nobody Went"), WeekPlace(name: "Bar Pisellino", kind: "wine bar"),
                     WeekPlace(name: "bar pisellino")]
        let made = SavedPlacePlans.make(saved: saved, nights: Self.routes, places: [])
        XCTAssertEqual(made.starts.map(\.name), ["Bar Pisellino"])
        XCTAssertEqual(made.plan(from: nil)?.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls"])
        XCTAssertEqual(made.plan(from: "gone since")?.start.name, "Bar Pisellino", "the start you'd picked isn't saved any more")
        XCTAssertNil(SavedPlacePlans.make(saved: saved, nights: [], places: []).plan(from: nil))
        XCTAssertEqual(SavedPlacePlans.make(saved: [], nights: Self.routes, places: []), SavedPlacePlans())
    }

    func testThursdaysBuildLineNamesTheFriendsFavorite() throws {
        let start = WeekPlace(name: "Joe's Pub", area: "East Village")
        let plan = try XCTUnwrap(NightPlan.make(start: start, next: WeekPlaces.nextTable(Self.routes),
                                                places: ["amor y amargo": WeekPlace(name: "Amor y Amargo")]))
        XCTAssertEqual(plan.buildLine(favorites: ["amor y amargo": "Jake"]), "Joe's Pub, then Jake's favorite, Amor y Amargo")
        XCTAssertEqual(plan.title(weekday: "Thursday"), "Thursday in the East Village")
        XCTAssertEqual(WeekDayRow.orStart(plan, favorites: ["amor y amargo": "Jake"]),
                       WeekDayRow(kicker: "from your saved places", title: "Or start at Joe's Pub", line: "then Jake's favorite, Amor y Amargo"))
    }

    func testNoPlanWithNowhereToGoNext() {
        XCTAssertNil(NightPlan.make(start: WeekPlace(name: "Nowhere"), next: [:], places: [:]))
    }

    func testTheShareTextNamesPlacesNotPeople() {
        let plan = NightPlan(start: WeekPlace(name: "Bar Pisellino"), next: [WeekPlace(name: "Employees Only"), WeekPlace(name: "Smalls")])
        let text = plan.shareText(title: "Saturday in the West Village", dateLabel: "Sat, Dec 19", hour: 21, link: nil)
        XCTAssertEqual(text, "Saturday in the West Village\nSat, Dec 19, from 9 PM\n1. Bar Pisellino\n2. Employees Only\n3. Smalls")
        XCTAssertTrue(plan.shareText(title: "T", dateLabel: "D", hour: 20, link: "https://x/p").hasSuffix("Join on Lore: https://x/p"))
        XCTAssertEqual(plan.cardLabel(title: "Saturday in the West Village", dateLabel: "Sat, Dec 19", hour: 21),
                       "Plan card: Saturday in the West Village, Sat, Dec 19 from 9 PM: Bar Pisellino, then Employees Only, then Smalls.")
    }

    // MARK: - Plan joins: nobody adds themselves

    func testOnlyFriendsTheOwnerFollowsCanJoinBeforeItExpires() {
        let now = Self.saturday, later = now.addingTimeInterval(PlanJoinRules.lifetime)
        XCTAssertTrue(PlanJoinRules.canJoin(joinerId: "sam", ownerId: "me", ownerFollowsJoiner: true, blockedEitherWay: false, expiresAt: later, now: now))
        XCTAssertFalse(PlanJoinRules.canJoin(joinerId: "leo", ownerId: "me", ownerFollowsJoiner: false, blockedEitherWay: false, expiresAt: later, now: now))
        XCTAssertFalse(PlanJoinRules.canJoin(joinerId: "ME", ownerId: "me", ownerFollowsJoiner: true, blockedEitherWay: false, expiresAt: later, now: now))
        XCTAssertFalse(PlanJoinRules.canJoin(joinerId: "sam", ownerId: "me", ownerFollowsJoiner: true, blockedEitherWay: true, expiresAt: later, now: now))
        XCTAssertFalse(PlanJoinRules.canJoin(joinerId: "sam", ownerId: "me", ownerFollowsJoiner: true, blockedEitherWay: false, expiresAt: now, now: now))
    }

    func testAJoinIsOnlyAPrePickOnWhoWasThere() {
        XCTAssertEqual(PlanJoinRules.preselected(joinedIds: ["sam", "ava", "SAM", "ben", "leo"], followedIds: ["Sam", "ava", "ben"], alreadyTagged: ["Ben"]), ["sam", "ava"])
        XCTAssertTrue(PlanJoinRules.isToken("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(PlanJoinRules.isToken("0123456789ABCDEF0123456789abcdef"))
        XCTAssertFalse(PlanJoinRules.isToken("short"))
    }

    // MARK: - The plan link

    private static let token = "0123456789abcdef0123456789abcdef"
    private static let planPage = "https://loreapplication.github.io/Lore/plan.html"

    private func planToken(_ s: String, file: StaticString = #filePath, line: UInt = #line) throws -> String? {
        PlanLink.parse(try XCTUnwrap(URL(string: s), s, file: file, line: line))?.token
    }

    func testTheWeeksRhythmIsOn() {
        XCTAssertTrue(LaunchFlags.weekRhythm)
    }

    func testThePlanPageAndTheAppSchemeAreBothPlanLinks() throws {
        let t = Self.token
        for s in ["\(Self.planPage)?t=\(t)",
                  "https://loreapplication.github.io/Lore/plan?t=\(t)",
                  "https://loreapplication.github.io/Lore/plan/?t=\(t)",
                  "HTTPS://LoreApplication.github.io/Lore/plan.html?t=\(t)",
                  "\(Self.planPage)?utm=x&T=\(t)&t=second#top",
                  "lore://plan?t=\(t)", "lore://plan/?t=\(t)", "LORE://PLAN?t=\(t)"] {
            XCTAssertEqual(try planToken(s), t, s)
        }
    }

    func testAPlanTokenIsTrimmedAndLowercased() throws {
        let t = Self.token
        XCTAssertEqual(try planToken("\(Self.planPage)?t=\(t.uppercased())"), t)
        XCTAssertEqual(try planToken("lore://plan?t=%20\(t.uppercased())%0A"), t)
        XCTAssertEqual(PlanLink(token: " \(t.uppercased())\n"), PlanLink(token: t))
    }

    func testAPlanLinkNeedsAWholeToken() throws {
        let bad = ["", String(Self.token.dropLast()), Self.token + "0", "g" + Self.token.dropFirst(),
                   "01234567-89ab-cdef-0123-456789abcdef"]
        for t in bad {
            XCTAssertNil(PlanLink(token: t), t)
            XCTAssertNil(try planToken("\(Self.planPage)?t=\(t)"), t)
            XCTAssertNil(try planToken("lore://plan?t=\(t)"), t)
        }
        XCTAssertNil(try planToken(Self.planPage))
        XCTAssertNil(try planToken("\(Self.planPage)?t"))
        XCTAssertNil(try planToken("\(Self.planPage)?code=\(Self.token)"))
    }

    func testOnlyLoresOwnPlanPageIsAPlanLink() throws {
        let q = "?t=\(Self.token)"
        for s in ["https://example.com/Lore/plan.html", "https://loreapplication.github.io.example.com/Lore/plan.html",
                  "https://loreapplication.github.io/Lore/invite.html", "https://loreapplication.github.io/plan.html",
                  "https://loreapplication.github.io/Lore/plan.html/more", "https://loreapplication.github.io/lore/plan.html",
                  "http://loreapplication.github.io/Lore/plan.html", "ftp://loreapplication.github.io/Lore/plan.html",
                  "https://loreapplication.github.io:443/Lore/plan.html", "https://me@loreapplication.github.io/Lore/plan.html",
                  "https://me:pw@loreapplication.github.io/Lore/plan.html",
                  "lore://invite", "lore://plan/more", "lore://plan:80", "lore://me@plan",
                  "lore://loreapplication.github.io/Lore/plan.html", "https://plan"] {
            XCTAssertNil(try planToken(s + q), s)
        }
        // And a plan link is never read as an invite.
        XCTAssertNil(InviteLink.parse(try XCTUnwrap(URL(string: Self.planPage + q))))
    }

    func testAPlanLinkCutShortIsStillAPlanLink() throws {
        for s in [Self.planPage, "\(Self.planPage)?t=0123", "lore://plan", "lore://plan?t="] {
            let url = try XCTUnwrap(URL(string: s))
            XCTAssertTrue(PlanLink.isPlanLink(url), s)
            XCTAssertNil(PlanLink.parse(url), s)
        }
        XCTAssertFalse(PlanLink.isPlanLink(try XCTUnwrap(URL(string: "lore://invite/ABC123"))))
        XCTAssertFalse(PlanLink.isPlanLink(try XCTUnwrap(URL(string: "https://example.com/Lore/plan.html"))))
    }

    func testARefusalWithThePlanUnreadIsAFailureNotAnAnswer() {
        XCTAssertEqual(PlanJoinNotice.answer(status: "unavailable", planRead: false, planTitle: nil, ownerName: nil), .failed)
        XCTAssertEqual(PlanJoinNotice.answer(status: "joined", planRead: false, planTitle: nil, ownerName: nil).title,
                       "You're on the plan")
        XCTAssertEqual(PlanJoinNotice.answer(status: "unavailable", planRead: true, planTitle: "T", ownerName: nil).title,
                       "This is your plan")
    }

    func testAPlansTitleAndStopsFitTheServersLimits() {
        XCTAssertEqual(PlanJoinRules.title("  Saturday at Dante\n"), "Saturday at Dante")
        XCTAssertEqual(PlanJoinRules.title(" \n"), "A plan")
        XCTAssertEqual(PlanJoinRules.title(String(repeating: "a", count: 90)).count, 80)
        // One family emoji is 1 character on screen and 7 code points to Postgres.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        let title = PlanJoinRules.title(String(repeating: family, count: 40))
        XCTAssertEqual(title, String(repeating: family, count: 11), "whole characters only")
        XCTAssertLessThanOrEqual(title.unicodeScalars.count, 80)
        XCTAssertEqual(PlanJoinRules.stopNames([" Dante ", " ", "Smalls"]), ["Dante", "Smalls"])
        XCTAssertEqual(PlanJoinRules.stopNames(Array(repeating: "X", count: 20)).count, 12)
    }

    func testThePlansWebAddressCarriesOnlyTheToken() throws {
        let link = try XCTUnwrap(PlanLink.parse(try XCTUnwrap(URL(string: "lore://plan?t=\(Self.token.uppercased())&title=x"))))
        XCTAssertEqual(link.urlString, "\(Self.planPage)?t=\(Self.token)")
        XCTAssertEqual(link.webURL.absoluteString, link.urlString)
        XCTAssertEqual(PlanLink.parse(link.webURL), link)
    }

    func testTheShareTextEndsWithThePlanLink() throws {
        let plan = NightPlan(start: WeekPlace(name: "Bar Pisellino"), next: [WeekPlace(name: "Smalls")])
        let link = try XCTUnwrap(PlanLink(token: Self.token)).webURL.absoluteString
        XCTAssertEqual(plan.shareText(title: "Saturday in the West Village", dateLabel: "Sat, Dec 19", hour: 21, link: link), """
            Saturday in the West Village
            Sat, Dec 19, from 9 PM
            1. Bar Pisellino
            2. Smalls
            Join on Lore: https://loreapplication.github.io/Lore/plan.html?t=\(Self.token)
            """)
    }

    func testOpeningAPlanLinkSaysWhatHappened() {
        let joined = PlanJoinNotice(status: "joined", planTitle: "Saturday in the West Village", ownerName: "Sam")
        XCTAssertEqual(joined.title, "You're on the plan")
        XCTAssertEqual(joined.message, "Saturday in the West Village, from Sam. Whoever sent it confirms who came when they log the night.")
        XCTAssertEqual(PlanJoinNotice(status: "joined", planTitle: nil, ownerName: nil).message,
                       "Whoever sent it confirms who came when they log the night.")
        XCTAssertEqual(PlanJoinNotice(status: "already", planTitle: "T", ownerName: nil).title, "You're already on this plan")
        // The server shows a plan it won't let you join only to its owner.
        XCTAssertEqual(PlanJoinNotice(status: "unavailable", planTitle: "T", ownerName: "Noah").title, "This is your plan")
        XCTAssertEqual(PlanJoinNotice(status: "unavailable", planTitle: nil, ownerName: nil).title, "This plan isn't open to join")
        // Leave plan is offered only when you're on it.
        XCTAssertTrue(joined.canLeave)
        XCTAssertTrue(PlanJoinNotice(status: "already", planTitle: "T", ownerName: nil).canLeave)
        XCTAssertFalse(PlanJoinNotice(status: "unavailable", planTitle: "T", ownerName: "Noah").canLeave)
        XCTAssertFalse(PlanJoinNotice.failed.canLeave)
    }

    /// The share extension links LoreCore, which uses UserDefaults, so it declares it as the app does.
    func testTheShareExtensionHasAPrivacyManifest() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let share = root.appendingPathComponent("LoreShare")
        guard FileManager.default.fileExists(atPath: share.path) else { throw XCTSkip("LoreShare not reachable from this test run") }
        let data = try Data(contentsOf: share.appendingPathComponent("PrivacyInfo.xcprivacy"))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let apis = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        XCTAssertEqual(apis.compactMap { $0["NSPrivacyAccessedAPIType"] as? String }, ["NSPrivacyAccessedAPICategoryUserDefaults"])
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
    }

    // MARK: - Explore

    func testTrendingSaysOneQuietBucketAtMost() {
        let t = WeekTrendRow(area: "Lower East Side", places: ["Attaboy", "Double Chicken Please"], bucket: WeekTrendRow.bucket("10+"))
        XCTAssertEqual(t.line, "Up this weekend \u{00B7} Attaboy, Double Chicken Please")
        XCTAssertEqual(t.bucket, "10+")
        XCTAssertNil(WeekTrendRow.bucket("12"))
        XCTAssertEqual(WeekDayRow.highlight(t).title, "The Lower East Side was up")
    }

    func testSavedPlaceDots() {
        let dots = SavedPlaceDot.dots([
            (name: "Joe's Pub", latitude: 40.729, longitude: -73.9919, done: false),
            (name: "joe\u{2019}s  pub", latitude: 40.72901, longitude: -73.99191, done: false),
            (name: "Done", latitude: 40.7, longitude: -73.9, done: true),
            (name: "No place", latitude: nil, longitude: nil, done: false),
            (name: "Null island", latitude: 0, longitude: 0, done: false),
            (name: "Dante", latitude: 40.729, longitude: -74.0006, done: false),
        ])
        XCTAssertEqual(dots.map(\.name), ["Joe's Pub", "Dante"])
        let many = (0..<100).map { (name: "P\($0)", latitude: Optional(40.7 + Double($0) * 0.001), longitude: Optional(-73.99), done: false) }
        XCTAssertEqual(SavedPlaceDot.dots(many).count, SavedPlaceDot.limit)
    }

    // MARK: - The whole feed, by day

    static let catalog = [WeekPlace(name: "Dante", area: "West Village"), WeekPlace(name: "Via Carota", area: "West Village"),
                          WeekPlace(name: "Lucien", area: "East Village"), WeekPlace(name: "Baby's All Right", area: "Williamsburg"),
                          WeekPlace(name: "Rao's", area: "East Harlem")]

    func testMondaysFeedLeadsWithTheWeekendAndOffersYourCrawlAsACard() {
        let mine = WeekFeedPlan.ranked(Self.weekend.filter(\.isMine) + [Self.night("y1", "Noah", "Late one at Smalls", "2025-12-14", mine: true,
                                                                                 stops: [Self.stop("Smalls", "West Village")], score: 7)])
        let feed = Self.weekend.filter { !$0.isMine } + [Self.night("o1", "Ava", "Late one at Double Chicken", "2026-12-09")]
        let plan = WeekFeedPlan.make(nights: feed, mine: mine, saved: [], seen: [], publicNights: [], catalog: Self.catalog,
                                     trend: nil, finished: true, now: Self.monday, calendar: Self.ny)
        XCTAssertEqual(plan.lens, .yourWeekend)
        XCTAssertEqual(plan.recap?.title, "Your week")
        XCTAssertNil(plan.lead)
        XCTAssertEqual(plan.dayRow?.title, "Your crawl, as a card")
        XCTAssertEqual(plan.dayRow?.photosAreNights, true)
        XCTAssertEqual(plan.items.first, .label("latest"))
        XCTAssertFalse(plan.items.contains(.night(id: "ava", band: .recent)), "the recap's tiles aren't repeated")
        XCTAssertTrue(plan.items.contains(.night(id: "o1", band: .unseen)), "last week's, and not a tile")
        XCTAssertEqual(plan.onThisDay?.id, "y1")
        XCTAssertEqual(plan.items.suffix(3), [.onThisDay, .picks, .caughtUp])
        XCTAssertEqual(plan.picks.map(\.name), ["Dante", "Via Carota"], "picks in the neighbourhoods you go to")
        XCTAssertEqual(plan.pickWhy["dante"], "Lore pick")
    }

    // MARK: Made once (`WeekFeedInputs`)

    private static func inputs(now: Date = thursday, calendar: Calendar = ny) -> WeekFeedInputs {
        WeekFeedInputs(nights: routes + [night("j", "Jake", "G", "2026-12-16", stops: [stop("Amor y Amargo")], score: 9)],
                       mine: [night("m", "Noah", "Mine", "2026-12-12", mine: true, stops: [stop("Smalls", "West Village")], score: 7)],
                       saved: [WeekPlace(name: "Joe's Pub"), WeekPlace(name: "Bar Pisellino")], index: routes, seen: ["r1"],
                       catalog: catalog, seenAgain: ["r1"], seenLines: ["r1": "1 new comment"],
                       mix: FeedMix(people: ["p"]), finished: true, now: now, calendar: calendar)
    }

    func testTheFeedsPlanIsMadeOnceForTheSameFeed() {
        let kept = LastAnswer<WeekFeedInputs, WeekFeedPlan>()
        let first = Self.inputs()
        _ = kept.value(for: first) { first.plan() }
        // Redrawn a few hours later, still Thursday (a day of the feed ends at 5 in the morning).
        for hours in [0.0, 1, 5, 10] {
            let again = Self.inputs(now: Self.thursday.addingTimeInterval(hours * 3600))
            XCTAssertEqual(kept.value(for: again) { again.plan() }, again.plan())
        }
        XCTAssertEqual(kept.builds, 1)
    }

    /// A stale feed is worse than a slow one: every part of the key, changed on its own.
    func testAnythingDifferentMakesThePlanAgain() {
        let start = Self.inputs()
        func changed(_ change: (inout WeekFeedInputs) -> Void) -> WeekFeedInputs {
            var next = Self.inputs()
            change(&next)
            return next
        }
        func swapped(_ n: WeekNight, title: String? = nil, date: String? = nil, owner: String? = nil) -> WeekNight {
            WeekNight(id: n.id, ownerId: n.ownerId, ownerName: owner ?? n.ownerName, isMine: n.isMine, title: title ?? n.title,
                      nightDate: date ?? n.nightDate, withNames: n.withNames, stops: n.stops, ownRank: n.ownRank, score: n.score)
        }
        var paris = Self.ny
        paris.timeZone = TimeZone(identifier: "Europe/Paris")!
        let cases: [(String, WeekFeedInputs)] = [
            ("a night gone", changed { $0.nights.removeLast() }),
            ("a night added", changed { $0.nights.insert(Self.night("n", "Ava", "New", "2026-12-17"), at: 0) }),
            ("another order", changed { $0.nights.reverse() }),
            ("a night renamed", changed { $0.nights[0] = swapped($0.nights[0], title: "Other") }),
            ("a night on another day", changed { $0.nights[0] = swapped($0.nights[0], date: "2026-12-01") }),
            ("a person renamed", changed { $0.nights[0] = swapped($0.nights[0], owner: "Jo") }),
            ("a score", changed { $0.nights[0].score = 1.5 }),
            ("a stop", changed { $0.nights[0].stops.append(Self.stop("Dante")) }),
            ("a stop made private", changed { $0.nights[0].stops[0].isPrivate.toggle() }),
            ("someone taken off", changed { $0.nights[0].withNames.append("Jo") }),
            ("waiting for your take", changed { $0.nights[0].needsMyTake = true }),
            ("your night's score", changed { $0.mine[0].score = 2 }),
            ("your night deleted", changed { $0.mine = [] }),
            ("a place saved", changed { $0.saved.append(WeekPlace(name: "Dante")) }),
            ("a place's area known", changed { $0.index = [] }),
            ("nights seen", changed { $0.seen = [] }),
            ("the catalog", changed { $0.catalog.removeLast() }),
            ("the day's seen order", changed { $0.seenAgain = [] }),
            ("what's new on one", changed { $0.seenLines = [:] }),
            ("people in the mix", changed { $0.mix.people = [] }),
            ("the popular night", changed { $0.mix.popular = "j" }),
            ("the pick", changed { $0.mix.extra = .pick(Self.catalog[0]) }),
            ("the end of the pages", changed { $0.finished = false }),
            ("the next day", Self.inputs(now: Self.thursday.addingTimeInterval(11 * 3600))),
            ("another time zone", Self.inputs(calendar: paris)),
        ]
        for (name, next) in cases {
            XCTAssertNotEqual(start, next, name)
            let kept = LastAnswer<WeekFeedInputs, WeekFeedPlan>()
            _ = kept.value(for: start) { start.plan() }
            XCTAssertEqual(kept.value(for: next) { next.plan() }, next.plan(), name)
            XCTAssertEqual(kept.builds, 2, name)
        }
    }

    func testAQuietMondayOffersTheTrendInstead() {
        let plan = WeekFeedPlan.make(nights: Self.weekend.filter { !$0.isMine }, mine: [], saved: [], seen: [], publicNights: [],
                                     catalog: [], trend: WeekTrendRow(area: "Lower East Side", places: ["Attaboy", "Double Chicken Please"]),
                                     finished: false, now: Self.monday, calendar: Self.ny)
        XCTAssertEqual(plan.recap?.showsAddRow, true)
        XCTAssertEqual(plan.dayRow?.title, "The Lower East Side was up")
        XCTAssertNotEqual(plan.items.last, .caughtUp, "not finished yet: the feed keeps loading")
    }

    func testThursdayLeadsWithBuildYourNightFromASavedPlace() {
        let saved = [WeekPlace(name: "Joe's Pub"), WeekPlace(name: "Bar Pisellino")]
        let jake = Self.night("r7", "Jake", "G", "2026-12-09", stops: [Self.stop("Amor y Amargo")], score: 9)
        let plan = WeekFeedPlan.make(nights: Self.routes + [jake], mine: [], saved: saved, seen: [], publicNights: [], catalog: Self.catalog,
                                     trend: nil, finished: true, now: Self.thursday, calendar: Self.ny)
        XCTAssertEqual(plan.lens, .savedPlaces)
        XCTAssertNil(plan.recap)
        XCTAssertEqual(plan.lead?.title, "Build your night")
        XCTAssertEqual(plan.lead?.kicker, "from your saved places")
        XCTAssertEqual(plan.lead?.line, "Joe's Pub, then Jake's favorite, Amor y Amargo")
        XCTAssertEqual(plan.dayRow?.title, "Or start at Bar Pisellino")
        XCTAssertEqual(plan.items.first, .label("earlier \u{00B7} you haven't seen these"))
        XCTAssertEqual(plan.items.last, .caughtUp)
    }

    func testSaturdayLeadsWithAnIdeaForTonightAndPublicNightsAreLabelled() {
        let saved = [WeekPlace(name: "Bar Pisellino")]
        let pub = WeekPublicNight(night: Self.night("p1", "Leo", "Smalls, then a slice", "2026-12-12"),
                                  source: WeekPublicNight.viaPlace("Smalls"))
        let recent = [Self.night("b2", "Ben", "Joe's Pub, then Amor", "2026-12-17")]
        let plan = WeekFeedPlan.make(nights: recent + Self.routes, mine: [], saved: saved, seen: ["r1", "r2"], publicNights: [pub],
                                     catalog: [], trend: nil, finished: true, now: Self.saturday, calendar: Self.ny)
        XCTAssertEqual(plan.lead?.title, "An idea for tonight")
        XCTAssertEqual(plan.lead?.line, "Bar Pisellino, then Employees Only and Smalls")
        XCTAssertNil(plan.dayRow, "one saved place: no second plan")
        XCTAssertEqual(plan.items.prefix(2), [.label("latest"), .night(id: "b2", band: .recent)])
        XCTAssertFalse(plan.items.contains(.night(id: "r1", band: .unseen)), "older nights already seen leave the feed")
        XCTAssertTrue(plan.items.contains(.label("from public nights near your places")))
        XCTAssertEqual(plan.sources["p1"], "from people who go to Smalls")
        XCTAssertEqual(plan.items.last, .caughtUp)
    }

    /// Noah, Dec 24: the row at the top only ever showed with saved places people often go on from.
    func testThursdayToSundayAlwaysOpensOnSomewhereToGo() {
        func night(_ who: String, _ date: String, _ stops: [WeekStop]) -> WeekNight {
            WeekNight(id: who + date, ownerId: who, ownerName: who, isMine: false, title: "T", nightDate: date, stops: stops)
        }
        let catalog = [WeekPlace(name: "Dante", area: "West Village"), WeekPlace(name: "Attaboy", area: "Lower East Side")]
        func lead(_ nights: [WeekNight], saved: [WeekPlace] = [], mine: [WeekNight] = [], at now: Date = Self.thursday) -> WeekLead? {
            WeekFeedPlan.make(nights: nights, mine: mine, saved: saved, seen: [], publicNights: [], catalog: catalog, trend: nil,
                              finished: true, now: now, calendar: Self.ny).lead
        }
        let home = WeekStop(name: "Sam's place", area: "West Village", isPrivate: true)
        let smalls = WeekStop(name: "Smalls", area: "West Village"), dante = WeekStop(name: "Dante", area: "West Village")
        // A friend's latest night, past someone's place.
        let ava = night("Ava", "2026-12-12", [home, dante, smalls])
        XCTAssertEqual(lead([ava])?.kicker, "from Ava\u{2019}s night")
        XCTAssertEqual(lead([ava])?.title, "An idea for this weekend")
        XCTAssertEqual(lead([ava])?.line, "Dante, then Smalls")
        XCTAssertEqual(lead([ava], at: Self.saturday)?.title, "An idea for tonight")
        // Never far away, never an old one, never only someone's place: Lore's pick instead.
        for other in [night("Ben", "2026-12-12", [WeekStop(name: "Drink", area: "Fort Point")]),
                      night("Ben", "2026-10-01", [dante]), night("Ben", "2026-12-12", [home])] {
            XCTAssertEqual(lead([other])?.kicker, "Lore pick")
        }
        // A place you saved comes first.
        XCTAssertEqual(lead([ava], saved: [WeekPlace(name: "Attaboy")])?.line, "Attaboy, Lower East Side")
        // Monday is still about last weekend.
        XCTAssertNil(lead([ava], at: Self.monday))
        // Somewhere you haven't been.
        let mine = [WeekNight(id: "m", ownerId: "me", ownerName: "me", isMine: true, title: "M", nightDate: "2026-12-01", stops: [dante])]
        XCTAssertEqual(lead([], mine: mine)?.plan?.start.name, "Attaboy")
    }

    func testRankingYourNightsByScore() {
        let r = WeekFeedPlan.ranked([Self.night("a", "Noah", "A", "2026-01-01", mine: true, score: 6),
                                     Self.night("b", "Noah", "B", "2026-01-02", mine: true, score: 9),
                                     Self.night("c", "Noah", "C", "2026-01-03", mine: true)])
        XCTAssertEqual(r.map(\.ownRank), [2, 1, nil])
    }

    // MARK: - The copy and the guardrails

    /// Every literal in WeekRhythm.swift and the app's WeekRhythm*.swift files: no banned group word, no
    /// emoji, no pressure (CopyLintTests covers the shared banned list too), and no new push.
    func testTheWeeksCopyHasNoPressureNoCrewNoEmojiAndNoPush() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let paths = ["Packages/LoreCore/Sources/LoreCore/WeekRhythm.swift",
                     "LoreApp/Views/WeekRhythmViews.swift", "LoreApp/Views/WeekRhythmExplore.swift",
                     "LoreApp/Views/WeekRhythmShots.swift"]
        var checked = 0
        for p in paths {
            guard let text = try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) else { continue }
            checked += 1
            let lower = text.lowercased()
            // Built from parts, so this file never spells the word itself.
            for banned in ["cr" + "ew", "sticker", "disco", "don't miss", "don\u{2019}t miss", "last chance", "hurry", "right now",
                           "out now", "everyone's going", "you missed", "fomo", "before it's gone"] {
                XCTAssertFalse(lower.contains(banned), "\(p) says \"\(banned)\"")
            }
            for push in ["UNNotificationRequest", "UNUserNotificationCenter", "UNCalendarNotificationTrigger",
                         "UNTimeIntervalNotificationTrigger", "scheduleNotification", "registerForRemoteNotifications"] {
                XCTAssertFalse(text.contains(push), "\(p) adds a push (\(push)): the day's one push stays the morning prompt")
            }
            let emoji = text.unicodeScalars.filter { $0.properties.isEmojiPresentation || (0x1F300...0x1FAFF).contains($0.value) }
            XCTAssertTrue(emoji.isEmpty, "\(p) has emoji: \(emoji.map { String($0) })")
        }
        if checked == 0 { throw XCTSkip("source files not reachable from this test run") }
    }

    func testTheCopyIsWarm() {
        let lines = [WeekCopy.caughtUpTitle, WeekCopy.caughtUpLine, WeekCopy.browseExplore, WeekCopy.addRowTitle,
                     WeekCopy.addRowLine, WeekCopy.sendTitle, WeekCopy.sendLine, WeekCopy.sendFine, WeekCopy.ideaTitle,
                     WeekCopy.buildTitle]
        XCTAssertEqual(WeekCopy.caughtUpTitle, "You're all caught up")
        XCTAssertEqual(WeekCopy.sendTitle, "Send the plan")
        for l in lines {
            XCTAssertFalse(l.lowercased().contains("miss"), l)
            XCTAssertFalse(l.contains("!"), l)
        }
    }
}
