import XCTest
@testable import LoreCore

/// Overlapping nights (behind `FeatureFlags.overlappingNights`): per-stop people while logging,
/// what a viewer sees of a shared night, the rank rule, "paths differ?" and the night map's lanes.
final class OverlappingNightsTests: XCTestCase {

    // MARK: Fixtures

    private let me = "u-me", sam = "u-sam", ben = "u-ben", maya = "u-maya"

    private func person(_ id: String, _ name: String, rank: Int? = nil, own: Bool = true,
                        isPrivate: Bool = false) -> SharedNightPerson {
        SharedNightPerson(id: id, name: name, isMe: id == me, isPrivateCopy: isPrivate, hasOwnNight: own,
                          rankPosition: rank)
    }

    private func stop(_ id: String, _ name: String, _ time: Int, _ people: [String], by: String? = nil,
                      privatePlace: Bool = false) -> SharedNightStop {
        SharedNightStop(id: id, name: name, category: .drinks, area: privatePlace ? "Bed-Stuy" : nil,
                        timeMinutes: time, peopleIds: people, addedBy: by ?? people.first,
                        isPrivatePlace: privatePlace)
    }

    /// You late, Ben leaves early, Sam elsewhere after, Maya joins last.
    private var diverging: SharedNight {
        SharedNight(nightId: "n1", title: "Dante, then Pacha", date: "2026-12-11", ownerId: sam,
                    people: [person(me, "Riley", rank: 2), person(sam, "Sam Kim", rank: 1),
                             person(ben, "Ben", rank: 9), person(maya, "Maya", rank: 4)],
                    stops: [stop("s1", "Dante", 20 * 60 + 30, [sam, ben], by: sam),
                            stop("s2", "Bar Pisellino", 22 * 60 + 15, [sam, ben, me], by: sam),
                            stop("s3", "Le Bain", 23 * 60 + 20, [sam, me], by: sam),
                            stop("s4", "Joe's Pizza", 50, [sam], by: sam),
                            stop("s5", "Pacha", 75, [me, maya], by: me)])
    }

    private var together: SharedNight {
        SharedNight(nightId: "n2", title: "Halloween", date: "2026-10-31", ownerId: sam,
                    people: [person(me, "Riley", rank: 1), person(sam, "Sam", rank: 1), person(ben, "Ben", rank: 3)],
                    stops: [stop("t1", "Lucien", 19 * 60 + 30, [me, sam, ben]),
                            stop("t2", "Insa", 23 * 60 + 45, [me, sam, ben])])
    }

    // MARK: Per-stop people: default carry-forward

    func testEveryStopStartsWithEveryone() {
        let plan = StopPeoplePlan(everyone: ["a", "b", "c"], stopCount: 3)
        for i in 0..<3 { XCTAssertEqual(plan.people(at: i), ["a", "b", "c"]) }
        XCTAssertTrue(plan.isEveryoneEverywhere)
    }

    func testAChangeCarriesForwardToStopsNobodyChanged() {
        var plan = StopPeoplePlan(everyone: ["sam", "ben", "maya"], stopCount: 3)
        plan.toggle("maya", at: 0)
        XCTAssertEqual(plan.people(at: 0), ["sam", "ben"])
        XCTAssertEqual(plan.people(at: 1), ["sam", "ben"], "the stop after takes the stop before's people")
        XCTAssertEqual(plan.people(at: 2), ["sam", "ben"])
        XCTAssertFalse(plan.isEveryoneEverywhere)
    }

    func testAStopChangedByHandNoLongerFollowsTheOneBefore() {
        var plan = StopPeoplePlan(everyone: ["sam", "ben"], stopCount: 3)
        plan.toggle("ben", at: 1)              // Ben not at stop 1 (or 2, carried)
        plan.toggle("sam", at: 0)              // Sam not at stop 0
        XCTAssertEqual(plan.people(at: 0), ["ben"])
        XCTAssertEqual(plan.people(at: 1), ["sam"], "stop 1 keeps its own people")
        XCTAssertEqual(plan.people(at: 2), ["sam"], "stop 2 carries stop 1 forward")
    }

    func testSomeoneAddedLaterIsAtEveryStopSomeoneRemovedAtNone() {
        var plan = StopPeoplePlan(everyone: ["sam", "ben"], stopCount: 2)
        plan.toggle("ben", at: 1)
        plan.setEveryone(["sam", "ben", "maya"])
        XCTAssertEqual(plan.people(at: 0), ["sam", "ben", "maya"])
        XCTAssertEqual(plan.people(at: 1), ["sam", "maya"])
        plan.setEveryone(["ben", "maya"])
        XCTAssertEqual(plan.people(at: 0), ["ben", "maya"])
        XCTAssertEqual(plan.people(at: 1), ["maya"])
        XCTAssertEqual(plan.everyone, ["ben", "maya"])
    }

    func testOutOfRangeStopsAreEmptyAndIgnored() {
        var plan = StopPeoplePlan(everyone: ["a"], stopCount: 1)
        plan.toggle("a", at: 5)
        plan.left("a", at: -1)
        XCTAssertEqual(plan.people(at: 0), ["a"])
        XCTAssertEqual(plan.people(at: 3), [])
        XCTAssertEqual(StopPeoplePlan(everyone: ["a"], stopCount: 0).quickActions(at: 0), [])
    }

    // MARK: Per-stop people: left / joined

    func testLeftAppliesToThisStopAndEveryLaterOneEvenHandChanged() {
        var plan = StopPeoplePlan(everyone: ["sam", "ben", "maya"], stopCount: 4)
        plan.toggle("maya", at: 3)             // stop 3 changed by hand (Maya off)
        plan.left("ben", at: 1)
        XCTAssertTrue(plan.isThere("ben", at: 0))
        XCTAssertFalse(plan.isThere("ben", at: 1))
        XCTAssertFalse(plan.isThere("ben", at: 2))
        XCTAssertFalse(plan.isThere("ben", at: 3), "a stop changed by hand still loses Ben")
        XCTAssertEqual(plan.people(at: 3), ["sam"])
    }

    func testJoinedAppliesToThisStopAndEveryLaterOne() {
        var plan = StopPeoplePlan(everyone: ["sam", "maya"], stopCount: 3)
        plan.toggle("maya", at: 0)             // carried to 1 and 2
        plan.toggle("sam", at: 2)              // stop 2 changed by hand
        plan.joined("maya", at: 1)
        XCTAssertFalse(plan.isThere("maya", at: 0))
        XCTAssertTrue(plan.isThere("maya", at: 1))
        XCTAssertTrue(plan.isThere("maya", at: 2))
        XCTAssertFalse(plan.isThere("sam", at: 2))
    }

    /// The mockup: Maya not at Bar Pisellino; Ben left before Le Bain; at Pacha Sam left and Maya joined.
    func testQuickActionsMatchTheMockup() {
        var plan = StopPeoplePlan(everyone: ["sam", "ben", "maya"], stopCount: 3)
        plan.toggle("maya", at: 0)
        plan.apply(StopPeopleQuickAction(person: "ben", kind: .left, isOn: false), at: 1)
        XCTAssertEqual(plan.quickActions(at: 1), [
            StopPeopleQuickAction(person: "sam", kind: .left, isOn: false),
            StopPeopleQuickAction(person: "ben", kind: .left, isOn: true),
            StopPeopleQuickAction(person: "maya", kind: .joined, isOn: false),
        ])
        plan.apply(StopPeopleQuickAction(person: "sam", kind: .left, isOn: false), at: 2)
        plan.apply(StopPeopleQuickAction(person: "maya", kind: .joined, isOn: false), at: 2)
        XCTAssertEqual(plan.quickActions(at: 2), [
            StopPeopleQuickAction(person: "sam", kind: .left, isOn: true),
            StopPeopleQuickAction(person: "maya", kind: .joined, isOn: true),
        ], "Ben left earlier, so no chip for him")
        XCTAssertEqual(plan.orderedPeople(at: 2), ["maya"])
        XCTAssertEqual(plan.quickActions(at: 0), [], "the first stop has no stop before it")
    }

    /// People who move together share a chip: "Mom and Dad left", "Sam and Ben joined".
    func testPeopleWhoMoveTogetherShareAChip() {
        var plan = StopPeoplePlan(everyone: ["mom", "dad", "sam", "ben"], stopCount: 3)
        plan.toggle("sam", at: 0)
        plan.toggle("ben", at: 0)               // Lucien: Mom and Dad only (carried forward)
        let chips = plan.quickActions(at: 1)
        XCTAssertEqual(chips, [
            StopPeopleQuickAction(people: ["mom", "dad"], kind: .left, isOn: false),
            StopPeopleQuickAction(people: ["sam", "ben"], kind: .joined, isOn: false),
        ])
        XCTAssertEqual(chips[0].title(names: ["Mom", "Dad"]), "Mom and Dad left")
        XCTAssertEqual(chips[1].title(names: ["Sam", "Ben"]), "Sam and Ben joined")
        plan.apply(chips[0], at: 1)
        plan.apply(chips[1], at: 1)
        XCTAssertEqual(plan.people(at: 1), ["sam", "ben"])
        XCTAssertEqual(plan.people(at: 2), ["sam", "ben"], "Joe's Pizza carries over")
        XCTAssertEqual(plan.quickActions(at: 1), [
            StopPeopleQuickAction(people: ["mom", "dad"], kind: .left, isOn: true),
            StopPeopleQuickAction(people: ["sam", "ben"], kind: .joined, isOn: true),
        ])
        // Once one of them is different, they get their own chips.
        plan.toggle("ben", at: 2)
        XCTAssertEqual(plan.quickActions(at: 2), [
            StopPeopleQuickAction(people: ["sam"], kind: .left, isOn: false),
            StopPeopleQuickAction(people: ["ben"], kind: .left, isOn: true),
        ])
    }

    func testTappingAnOnChipTakesItBack() {
        var plan = StopPeoplePlan(everyone: ["sam", "ben"], stopCount: 3)
        plan.apply(StopPeopleQuickAction(person: "ben", kind: .left, isOn: false), at: 1)
        XCTAssertFalse(plan.isThere("ben", at: 2))
        let on = plan.quickActions(at: 1).first { $0.people == ["ben"] }!
        XCTAssertTrue(on.isOn)
        plan.apply(on, at: 1)
        XCTAssertTrue(plan.isThere("ben", at: 1))
        XCTAssertTrue(plan.isThere("ben", at: 2))
        XCTAssertTrue(plan.isEveryoneEverywhere)
    }

    func testChipTitles() {
        XCTAssertEqual(StopPeopleQuickAction(person: "b", kind: .left, isOn: false).title(names: ["Ben"]), "Ben left")
        XCTAssertEqual(StopPeopleQuickAction(person: "m", kind: .joined, isOn: true).title(names: ["Maya"]), "Maya joined")
    }

    // MARK: Top-5 rank rule

    func testRankChipShowsTopFiveElseRanked() {
        XCTAssertEqual(sharedNightRankChip(position: 1), "#1")
        XCTAssertEqual(sharedNightRankChip(position: 5), "#5")
        XCTAssertEqual(sharedNightRankChip(position: 6), "Ranked")
        XCTAssertEqual(sharedNightRankChip(position: 40), "Ranked")
        XCTAssertNil(sharedNightRankChip(position: nil))
        XCTAssertNil(sharedNightRankChip(position: 0))
        XCTAssertNil(person("x", "X", rank: 1, isPrivate: true).rankChip, "a private copy never shows a rank")
        XCTAssertEqual(person(ben, "Ben", rank: 9).rankChip, "Ranked")
    }

    // MARK: Paths differ

    func testTogetherAllNightDoesNotDiffer() {
        let d = together.display(for: me)
        XCTAssertFalse(d.pathsDiffer)
        XCTAssertEqual(d.togetherLine, "All 3, every stop")
        XCTAssertEqual(d.peopleLine, "You, Sam and Ben")
    }

    func testDivergingNightDiffers() {
        let d = diverging.display(for: me)
        XCTAssertTrue(d.pathsDiffer)
        XCTAssertEqual(d.togetherLine, "Not everyone at every stop")
    }

    func testOnePersonOrNoStopsNeverDiffers() {
        XCTAssertFalse(sharedNightPathsDiffer(people: [person(me, "Me")], stops: [stop("a", "A", 60, [])]))
        XCTAssertFalse(sharedNightPathsDiffer(people: [person(me, "Me"), person(sam, "Sam")], stops: []))
        XCTAssertTrue(sharedNightPathsDiffer(people: [person(me, "Me"), person(sam, "Sam")],
                                             stops: [stop("a", "A", 60, [me])]))
    }

    // MARK: Lanes

    func testLanesFollowEachPersonThroughTheNight() {
        let d = diverging.display(for: me)
        XCTAssertEqual(d.stops.map(\.name), ["Dante", "Bar Pisellino", "Le Bain", "Joe's Pizza", "Pacha"],
                       "after-midnight stops sort after the evening")
        let lanes = NightLanes(d)
        XCTAssertEqual(lanes.lanes.map(\.name), ["You", "Sam", "Ben", "Maya"])
        XCTAssertEqual(lanes.lanes[0].colorIndex, 0, "you are the first colour")
        XCTAssertEqual(lanes.lanes.map(\.rows), [[1, 2, 4], [0, 1, 2, 3], [0, 1], [4]])
        XCTAssertNil(lanes.moreLabel)
        // Dante: Sam and Ben meet; you haven't arrived.
        XCTAssertNil(lanes.point(lane: 0, row: 0))
        XCTAssertEqual(lanes.station(row: 0), -0.5...0.5)
        // Joe's Pizza: Sam's alone; you're somewhere else, beside the station.
        XCTAssertEqual(lanes.point(lane: 1, row: 3), NightLanes.Point(lane: 1, x: 0, present: true))
        XCTAssertEqual(lanes.point(lane: 0, row: 3)?.present, false)
        XCTAssertGreaterThan(lanes.point(lane: 0, row: 3)!.x, 0.5)
        // Ben went home after Bar Pisellino; Maya joins at Pacha.
        XCTAssertNil(lanes.point(lane: 2, row: 2))
        XCTAssertNil(lanes.point(lane: 3, row: 3))
        XCTAssertEqual(lanes.points[4].filter(\.present).map(\.lane), [0, 3])
        XCTAssertEqual(lanes.notes(row: 0), [])
        XCTAssertEqual(lanes.notes(row: 1), ["You joined"])
        XCTAssertEqual(lanes.notes(row: 2), ["Ben went home"])
        XCTAssertEqual(lanes.notes(row: 4), ["Sam went home", "Maya joined"])
        XCTAssertEqual(lanes.maxReach, 1.5)
    }

    func testAtMostFiveLanesThenMore() {
        let ids = (1...7).map { "p\($0)" }
        let people = [person(me, "Me")] + ids.map { person($0, $0.uppercased()) }
        // p7 shares 3 stops with you, p1 shares 1, the rest 2.
        let stops = [stop("a", "A", 20 * 60, [me, "p7"] + ids.dropLast()),
                     stop("b", "B", 21 * 60, [me, "p7", "p2", "p3", "p4", "p5", "p6"]),
                     stop("c", "C", 22 * 60, [me, "p7"])]
        let d = SharedNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me, people: people, stops: stops)
            .display(for: me)
        let lanes = NightLanes(d)
        XCTAssertEqual(lanes.lanes.count, 5)
        XCTAssertEqual(lanes.lanes.first?.id, me)
        XCTAssertTrue(lanes.lanes.contains { $0.id == "p7" }, "the person who shared the most stops gets a lane")
        XCTAssertFalse(lanes.lanes.contains { $0.id == "p1" })
        XCTAssertEqual(lanes.moreLabel, "+3 more")
        XCTAssertEqual(Set(lanes.hidden.map(\.id)).count, 3)
    }

    func testSomeoneOnlyTaggedHasNoLaneButShowsOnTheStop() {
        let night = SharedNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                people: [person(me, "Me"), person(maya, "Maya", own: false)],
                                stops: [stop("a", "Le Bain", 23 * 60, [me]),
                                        stop("b", "Pacha", 60, [me, maya])])
        let d = night.display(for: me)
        XCTAssertEqual(d.caption(for: d.stops[1]), "Maya and you")
        XCTAssertEqual(NightLanes(d).lanes.map(\.id), [me])
    }

    // MARK: Two groups

    /// Dinner with Mom and Dad, then Pacha and Joe's Pizza with Sam and Ben.
    private var twoGroups: SharedNight {
        let mom = "u-mom", dad = "u-dad"
        return SharedNight(nightId: "n3", title: "Dad's birthday, then Pacha", date: "2026-12-05", ownerId: me,
                           people: [person(me, "Riley"), person(mom, "Mom"), person(dad, "Dad"),
                                    person(sam, "Sam"), person(ben, "Ben")],
                           stops: [stop("g1", "Lucien", 19 * 60, [me, mom, dad], by: me),
                                   stop("g2", "Pacha", 23 * 60, [me, sam, ben], by: me),
                                   stop("g3", "Joe's Pizza", 2 * 60, [me, sam, ben], by: me)])
    }

    func testTheOwnerSeesBothGroups() {
        let d = twoGroups.display(for: me)
        XCTAssertEqual(d.people.map(\.shownName), ["You", "Mom", "Dad", "Sam", "Ben"])
        XCTAssertEqual(d.stops.map(\.name), ["Lucien", "Pacha", "Joe's Pizza"])
    }

    func testEachGroupOnlySeesWhatItShared() {
        let samView = twoGroups.display(for: sam)
        XCTAssertEqual(samView.title, "Pacha, then Joe's Pizza", "the title could name the other group")
        XCTAssertEqual(samView.stops.map(\.name), ["Pacha", "Joe's Pizza"])
        XCTAssertEqual(Set(samView.people.map(\.firstName)), ["Sam", "Riley", "Ben"])
        XCTAssertFalse(samView.pathsAccessibilityText.contains("Mom"))
        XCTAssertFalse(samView.pathsAccessibilityText.contains("Lucien"))

        let momView = twoGroups.display(for: "u-mom")
        XCTAssertEqual(momView.stops.map(\.name), ["Lucien"])
        XCTAssertEqual(momView.title, "Lucien")
        XCTAssertEqual(twoGroups.display(for: me).title, "Dad's birthday, then Pacha", "the owner keeps the title")
        XCTAssertEqual(Set(momView.people.map(\.firstName)), ["Mom", "Riley", "Dad"])
        XCTAssertFalse(momView.peopleLine.contains("Sam"))
    }

    func testAFriendGoingOnAloneStillShowsInTheirLane() {
        let d = diverging.display(for: me)
        XCTAssertTrue(d.stops.contains { $0.name == "Joe's Pizza" })
        XCTAssertEqual(d.caption(for: d.stops[3]), "Just Sam")
    }

    // MARK: Private copies and private places

    func testAPrivateCopyIsAnonymous() {
        var night = diverging
        night.people.append(person("u-secret", "Jordan Secret", rank: 1, isPrivate: true))
        night.stops[1].peopleIds.append("u-secret")
        night.stops.append(stop("s6", "Secret Bar", 22 * 60, ["u-secret"], by: "u-secret"))
        let d = night.display(for: me)
        XCTAssertEqual(d.anonymousCount, 1)
        XCTAssertFalse(d.people.contains { $0.id == "u-secret" })
        XCTAssertFalse(d.stops.contains { $0.name == "Secret Bar" }, "no stops of their own")
        XCTAssertFalse(d.stops.contains { $0.peopleIds.contains("u-secret") })
        XCTAssertFalse(d.pathsAccessibilityText.contains("Jordan"))
        XCTAssertFalse(d.peopleLine.contains("Jordan"))
        XCTAssertFalse(NightLanes(d).lanes.contains { $0.id == "u-secret" }, "no lane")
        XCTAssertEqual(d.stops.map(\.name), diverging.display(for: me).stops.map(\.name))
    }

    func testAPrivatePlaceIsOnlyForThoseTaggedThere() {
        var night = diverging
        night.stops.append(stop("p1", "Kemi's place", 21 * 60, [sam, ben], by: sam, privatePlace: true))
        XCTAssertFalse(night.display(for: me).stops.contains { $0.id == "p1" }, "you weren't tagged there")
        XCTAssertTrue(night.display(for: sam).stops.contains { $0.id == "p1" })
        night.stops[5].peopleIds.append(me)
        let mine = night.display(for: me).stops.first { $0.id == "p1" }
        XCTAssertEqual(mine?.name, "Kemi's place")
        XCTAssertEqual(mine?.area, "Bed-Stuy")
    }

    // MARK: Words

    func testPathsReadAsText() {
        let d = diverging.display(for: me)
        XCTAssertEqual(d.pathLines.first, "You: Bar Pisellino, Le Bain, Pacha")
        XCTAssertTrue(d.pathsAccessibilityText.contains("Sam: Dante, Bar Pisellino, Le Bain, Joe's Pizza."))
        XCTAssertTrue(d.pathsAccessibilityText.hasSuffix("Maya: Pacha."))
    }

    func testCaptionsAndNameLists() {
        let d = diverging.display(for: me)
        XCTAssertEqual(d.caption(for: d.stops[0]), "Sam and Ben")
        XCTAssertEqual(d.caption(for: d.stops[1]), "Sam, Ben and you")
        XCTAssertEqual(sharedNightNameList([]), "")
        XCTAssertEqual(sharedNightNameList(["A", "B", "C"]), "A, B and C")
    }

    func testAddToMyNightWords() {
        XCTAssertEqual(addToMyNightHeadline(ownerName: "Sam", mine: 2, total: 4), "You were at 2 of Sam's stops")
        XCTAssertEqual(addToMyNightHeadline(ownerName: "Sam", mine: 2, total: 2), "You were at both of these stops")
        XCTAssertEqual(addToMyNightHeadline(ownerName: "Chris", mine: 1, total: 3), "You were at one of Chris' stops")
        XCTAssertEqual(addAllTitle(mine: 1), "Add to my night")
        XCTAssertEqual(addAllTitle(mine: 3), "Add all the stops I was at")
        XCTAssertEqual(addedToNightMessage(date: "2026-12-11"), "Added to your Friday night")
        XCTAssertEqual(addedToNightMessage(date: "soon"), "Added to your night")
        XCTAssertEqual(sharedNightClock(23 * 60 + 40), "11:40 PM")
        XCTAssertEqual(sharedNightClock(22 * 60), "10 PM")
        XCTAssertEqual(sharedNightClock(15), "12:15 AM")
    }

    func testMorningSuggestionsAreFriendsStopsYouWereTaggedAtButHaveNotLogged() {
        let night = SharedNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                people: [person(me, "Me"), person(sam, "Sam Kim")],
                                stops: [stop("a", "Le Bain", 23 * 60, [me, sam], by: me),
                                        stop("b", "Pacha", 23 * 60 + 40, [sam, me], by: sam),
                                        stop("c", "Joe's Pizza", 90, [sam], by: sam)])
        let s = overlapSuggestions(night, meId: me, myStopNames: ["le bain"])
        XCTAssertEqual(s.map(\.stopId), ["b"])
        XCTAssertEqual(s.first?.text, "Sam logged Pacha at 11:40 PM. You too?")
        XCTAssertEqual(overlapSuggestions(night, meId: me, myStopNames: ["Le Bain", "PACHA"]), [])
    }

    func testTheFlagIsOff() {
        XCTAssertFalse(FeatureFlags.overlappingNights)
    }
}
