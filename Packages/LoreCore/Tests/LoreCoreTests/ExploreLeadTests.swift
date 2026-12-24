import Foundation
import XCTest
@testable import LoreCore

/// The one night Explore leads with (`ExploreLead`), and the plan "Try this night" makes
/// (`NightPlan.copy`). Offline, on a fixed clock in New York.
final class ExploreLeadTests: XCTestCase {
    private let ny = WeekRhythmTests.ny
    private let wednesday = WeekRhythmTests.at(2026, 12, 16, 19)
    private let friday = WeekRhythmTests.at(2026, 12, 18, 19)

    private let dante = ExploreStop(name: "Dante", coordinate: ExploreCoordinate(latitude: 40.7296, longitude: -74.0006),
                                    category: ExplorePlaceType.cocktailBar.rawValue)
    private let smalls = ExploreStop(name: "Smalls", coordinate: ExploreCoordinate(latitude: 40.7346, longitude: -74.0027),
                                     category: ExplorePlaceType.club.rawValue)
    private let lucien = ExploreStop(name: "Lucien", coordinate: ExploreCoordinate(latitude: 40.7232, longitude: -73.9878),
                                     category: ExplorePlaceType.restaurant.rawValue)
    private let veselka = ExploreStop(name: "Veselka", coordinate: ExploreCoordinate(latitude: 40.7290, longitude: -73.9871),
                                      category: ExplorePlaceType.lateNight.rawValue)
    private let boston = ExploreStop(name: "Drink", coordinate: ExploreCoordinate(latitude: 42.3505, longitude: -71.0480))

    private func night(_ id: String, _ who: String = "Ava", date: String = "2026-12-12", rank: Int? = nil, score: Double? = 8,
                       stops: [ExploreStop]? = nil, withYou: Bool = false, kind: ExploreRouteKind = .friend) -> ExploreRoute {
        ExploreRoute(id: "friend:" + id, kind: kind, nightId: id, ownerId: who.lowercased(), ownerDisplayName: who + " Chen",
                     title: "Night " + id, score: score, nightDate: date, stops: stops ?? [dante, smalls],
                     ownerRank: rank, includesYou: withYou)
    }

    private func facts(_ now: Date, together: [String: Int] = [:], photos: Set<String> = [],
                       copies: Set<String> = []) -> ExploreLead.Facts {
        ExploreLead.Facts(now: now, calendar: ny, reach: ExploreHome.manhattan.reach, nightsTogether: together,
                          withPhotos: photos, yourCopies: copies)
    }

    private func lead(_ nights: [ExploreRoute], _ facts: ExploreLead.Facts) -> String? {
        var memory = ExploreLeadMemory()
        return ExploreLead.leads(from: nights, facts: facts, memory: &memory).best?.nightId
    }

    // MARK: Which night

    func testTheClosestPersonComesFirst() {
        let nights = [night("a", "Ben", rank: 1, score: 9.9), night("b", "Ava", score: 7.5)]
        XCTAssertEqual(lead(nights, facts(wednesday, together: ["ava": 6, "ben": 1])), "b")
        XCTAssertEqual(lead(nights, facts(wednesday, together: ["ava": 1, "ben": 6])), "a")
    }

    func testThenTheirTopNightsAndPhotos() {
        XCTAssertEqual(lead([night("a"), night("b", rank: 2)], facts(wednesday)), "b")
        XCTAssertEqual(lead([night("a"), night("b")], facts(wednesday, photos: ["b"])), "b")
        XCTAssertEqual(lead([night("a"), night("b")], facts(wednesday, photos: ["a"])), "a")
    }

    func testThursdayToSaturdayFavorsGoingOut() {
        let dinner = night("a", stops: [lucien, veselka]), out = night("b")
        let photo = facts(friday, photos: ["a"])
        XCTAssertEqual(lead([dinner, out], photo), "b", "bars and music lead on a Friday")
        XCTAssertEqual(lead([dinner, out], facts(wednesday, photos: ["a"])), "a")
        // 2 AM on Sunday is still Saturday night.
        XCTAssertTrue(facts(WeekRhythmTests.at(2026, 12, 20, 2)).isGoingOutNight)
        XCTAssertFalse(facts(WeekRhythmTests.at(2026, 12, 20, 12)).isGoingOutNight)
    }

    func testNightsThatNeverLead() {
        let wed = facts(wednesday, copies: ["copied"])
        XCTAssertNil(lead([night("one", stops: [dante])], wed), "one stop isn't a night to copy")
        XCTAssertNil(lead([night("far", stops: [boston, boston])], wed))
        XCTAssertNil(lead([night("partly", stops: [dante, boston])], wed), "nothing takes the map out of your area")
        XCTAssertNil(lead([night("withYou", withYou: true)], wed))
        XCTAssertNil(lead([night("copied")], wed), "you have your own copy of it")
        XCTAssertNil(lead([night("meh", rank: 4, score: 5.1)], wed), "they didn't love it")
        XCTAssertNil(lead([night("mine", kind: .mine)], wed))
        XCTAssertEqual(lead([night("unscored", score: nil)], wed), "unscored")
    }

    // MARK: Which day

    func testTheSameNightAllDayAndAnotherTomorrow() {
        let nights = [night("a", rank: 1), night("b", rank: 5), night("c")]
        var memory = ExploreLeadMemory()
        func best(_ now: Date) -> String? {
            ExploreLead.leads(from: nights, facts: facts(now), memory: &memory).best?.nightId
        }
        XCTAssertEqual(best(wednesday), "a")
        memory.open("A", on: "2026-12-16")
        XCTAssertEqual(best(WeekRhythmTests.at(2026, 12, 16, 23)), "a", "opening it doesn't swap it")
        XCTAssertEqual(best(WeekRhythmTests.at(2026, 12, 17, 2)), "a", "2 AM is still Wednesday")
        XCTAssertEqual(best(WeekRhythmTests.at(2026, 12, 17, 19)), "b")
        XCTAssertEqual(best(friday), "c")
        XCTAssertNotEqual(best(WeekRhythmTests.at(2026, 12, 19, 19)), "a", "opened this week")
        XCTAssertEqual(best(WeekRhythmTests.at(2026, 12, 31, 19)), "a", "two weeks on it can lead again")
    }

    func testANewBetterNightWaitsForTomorrow() {
        var memory = ExploreLeadMemory()
        _ = ExploreLead.leads(from: [night("b")], facts: facts(wednesday), memory: &memory)
        let later = ExploreLead.leads(from: [night("a", rank: 1), night("b")], facts: facts(wednesday), memory: &memory)
        XCTAssertEqual(later.best?.nightId, "b")
        // Blocked or deleted: it leaves at once.
        let gone = ExploreLead.leads(from: [night("a", rank: 1)], facts: facts(wednesday), memory: &memory)
        XCTAssertEqual(gone.best?.nightId, "a")
    }

    func testWhatItRemembersSurvivesTheAppClosing() throws {
        var memory = ExploreLeadMemory()
        _ = ExploreLead.leads(from: [night("a"), night("b")], facts: facts(wednesday), memory: &memory)
        memory.open("c", on: "2026-12-16")
        let back = try JSONDecoder().decode(ExploreLeadMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(back, memory)
        for i in 0..<(ExploreLeadMemory.limit + 5) { memory.open("n\(i)", on: "2026-12-17") }
        XCTAssertEqual(memory.opened.count, ExploreLeadMemory.limit)
        XCTAssertNil(memory.opened["c"], "the oldest goes first")
    }

    // MARK: The row

    func testEachTabLeadsWithItsOwnNight() {
        var memory = ExploreLeadMemory()
        // Tuesday the 15th's is in Tonight; the 12th's is last weekend's; the 2nd's only this month's.
        let nights = [night("tonight", date: "2026-12-15"), night("month", rank: 1, score: 9.8, stops: [dante, smalls])]
        let old = ExploreRoute(id: "friend:old", kind: .friend, nightId: "old", ownerId: "ava", title: "Old",
                               nightDate: "2026-12-02", stops: [dante, smalls])
        let chosen = ExploreLead.leads(from: nights + [old], facts: facts(wednesday), memory: &memory)
        XCTAssertEqual(chosen.best?.nightId, "month")
        XCTAssertEqual(chosen.byWindow, [.tonight: "friend:tonight", .weekend: "friend:month", .month: "friend:month"])
    }

    private func lists(_ friends: [ExploreRoute], picks: [ExploreRoute] = [], crowd: [ExploreServerModules.CrowdRoute] = [],
                       near: ExploreCoordinate? = nil, leads: Bool = true, leadId: String? = nil) -> ExploreRouteLists {
        ExploreRouteLists(allFriends: friends, own: [], picks: picks, modules: ExploreServerModules(crowdRoutes: crowd),
                          layersAnswerWindow: true, window: .month, now: wednesday, near: near, leads: leads,
                          leadId: leadId, calendar: ny)
    }

    func testTheLeadIsTheFirstCardAndTheRestKeepTheirOrder() {
        let nights = [night("a", date: "2026-12-14"), night("b", date: "2026-12-13"), night("c", date: "2026-12-12")]
        let led = lists(nights, leadId: "friend:c")
        XCTAssertEqual(led.lead?.nightId, "c")
        XCTAssertEqual(led.browse.map(\.id), ["friend:c", "friend:a", "friend:b"], "nothing added, nothing twice")
        XCTAssertNil(lists(nights, near: dante.coordinate, leadId: "friend:c").lead, "Near me is nearest first")
        XCTAssertNil(lists(nights, leads: false, leadId: "friend:c").lead, "not while the first load is out")
        XCTAssertNil(lists(nights, leadId: "friend:gone").lead)
    }

    func testWithNoFriendsNightsALorePickLeadsUnderItsOwnLabel() {
        let pick = ExploreRoute(id: "pick", kind: .pick, title: "Jazz, then a late plate", stops: [smalls, veselka])
        let new = lists([], picks: [pick])
        XCTAssertEqual(new.lead?.id, "pick")
        XCTAssertNil(ExploreLead.reason(pick, now: wednesday, calendar: ny), "a pick has no person and no rank")
        XCTAssertEqual(ExploreLead.stopsLine(pick), "Smalls, then Veselka")
        let crowd = ExploreServerModules.CrowdRoute(stops: [dante, smalls], bucket: "3+", title: "Drinks, then music")
        XCTAssertEqual(lists([], crowd: [crowd]).lead?.kind, .crowd)
        XCTAssertNil(lists([]).lead)
    }

    // MARK: The reason

    func testTheReasonSaysWhoseItIsAndNeverARankTheFeedWouldHide() {
        func reason(_ rank: Int?) -> String? { ExploreLead.reason(night("a", rank: rank), now: wednesday, calendar: ny) }
        XCTAssertEqual(reason(2), "Ava's #2 night")
        XCTAssertEqual(reason(10), "Ava's #10 night")
        XCTAssertEqual(reason(11), "Ava · Sat")
        XCTAssertEqual(reason(nil), "Ava · Sat")
        let nobody = ExploreRoute(id: "x", kind: .friend, nightId: "x", title: "T", nightDate: "2026-12-12", stops: [dante],
                                  ownerRank: 1)
        XCTAssertEqual(ExploreLead.reason(nobody, now: wednesday, calendar: ny), "Sat", "no name, so no one's rank")
        XCTAssertEqual(ExploreLead.stopsLine(night("a", stops: [dante, smalls, veselka])), "Dante, then Smalls")
    }

    // MARK: Try this night

    func testACopiedPlanKeepsTheOrderAndLeavesHomesOut() throws {
        let plan = try XCTUnwrap(NightPlan.copy(of: [
            (WeekPlace(name: "Ava's place", area: "SoHo"), true),
            (WeekPlace(name: "Dante", area: "West Village"), false),
            (WeekPlace(name: "dante "), false),
            (WeekPlace(name: "  "), false),
            (WeekPlace(name: "Smalls"), false),
            (WeekPlace(name: "Dante"), false),
        ]))
        XCTAssertEqual(plan.stops.map(\.name), ["Dante", "Smalls", "Dante"])
        XCTAssertEqual(plan.title(weekday: "Saturday"), "Saturday in the West Village")
        XCTAssertTrue(plan.isCopy)
        XCTAssertEqual((0..<3).map { plan.draftMeta($0, favorites: ["smalls": "Sam"]) }, ["West Village", "", ""],
                       "never \"saved\" or \"often next\": it's someone's night")
        XCTAssertNil(NightPlan.copy(of: [(WeekPlace(name: "Ava's place"), true)]), "only a home: nothing to copy")
        let long = (0..<20).map { (place: WeekPlace(name: "Stop \($0)"), isPrivate: false) }
        XCTAssertEqual(NightPlan.copy(of: long)?.stops.count, PlanJoinRules.maxStops)
        XCTAssertFalse(NightPlan(start: WeekPlace(name: "Dante"), next: []).isCopy)
    }

    func testTheRouteInAppleMaps() throws {
        let url = try XCTUnwrap(AppleMapsLink.directions(through: [dante.coordinate, veselka.coordinate, smalls.coordinate]))
        XCTAssertEqual(url.absoluteString, "https://maps.apple.com/directions?source=40.729600,-74.000600"
                       + "&waypoint=40.729000,-73.987100&destination=40.734600,-74.002700")
        XCTAssertNil(AppleMapsLink.directions(through: [dante.coordinate]))
    }
}
