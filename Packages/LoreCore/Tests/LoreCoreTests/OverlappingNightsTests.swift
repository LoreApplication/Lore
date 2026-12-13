import XCTest
@testable import LoreCore

/// Overlapping nights (behind `FeatureFlags.overlappingNights`): per-stop people while logging,
/// what a viewer sees of a shared night, the rank rule, "paths differ?" and the story between stops.
final class OverlappingNightsTests: XCTestCase {

    // MARK: Fixtures

    private let me = "u-me", sam = "u-sam", ben = "u-ben", maya = "u-maya"

    private func person(_ id: String, _ name: String, rank: Int? = nil, own: Bool = true,
                        isPrivate: Bool = false) -> OverlapPerson {
        OverlapPerson(id: id, name: name, isMe: id == me, isPrivateCopy: isPrivate, hasOwnNight: own,
                          rankPosition: rank)
    }

    private func stop(_ id: String, _ name: String, _ time: Int, _ people: [String], by: String? = nil,
                      privatePlace: Bool = false) -> OverlapStop {
        OverlapStop(id: id, name: name, category: .drinks, area: privatePlace ? "Bed-Stuy" : nil,
                        timeMinutes: time, peopleIds: people, addedBy: by ?? people.first,
                        isPrivatePlace: privatePlace)
    }

    /// You late, Ben leaves early, Sam elsewhere after, Maya joins last.
    private var diverging: OverlapNight {
        OverlapNight(nightId: "n1", title: "Dante, then Pacha", date: "2026-12-11", ownerId: sam,
                    people: [person(me, "Riley", rank: 2), person(sam, "Sam Kim", rank: 1),
                             person(ben, "Ben", rank: 9), person(maya, "Maya", rank: 4)],
                    stops: [stop("s1", "Dante", 20 * 60 + 30, [sam, ben], by: sam),
                            stop("s2", "Bar Pisellino", 22 * 60 + 15, [sam, ben, me], by: sam),
                            stop("s3", "Le Bain", 23 * 60 + 20, [sam, me], by: sam),
                            stop("s4", "Joe's Pizza", 50, [sam], by: sam),
                            stop("s5", "Pacha", 75, [me, maya], by: me)])
    }

    private var together: OverlapNight {
        OverlapNight(nightId: "n2", title: "Halloween", date: "2026-10-31", ownerId: sam,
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
        XCTAssertEqual(person(me, "Riley", rank: 9).rankChip, "#9", "your own place always shows")
        XCTAssertEqual(OverlapPerson(id: "x", name: "X", ranked: true).rankChip, "Ranked",
                       "the server sends no position outside the top 5")
        XCTAssertNil(OverlapPerson(id: "x", name: "X").rankChip, "not ranked yet")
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

    // MARK: The story between stops

    private func lines(_ d: SharedNightDisplay, _ i: Int) -> [String] {
        d.story(at: i).map { $0.text(names: d.names($0)) }
    }

    /// You late, Ben home early, Sam on alone to Joe's Pizza, Maya joins at Pacha.
    func testTheStoryOfADivergingNight() {
        let d = diverging.display(for: me)
        XCTAssertEqual(d.stops.map(\.name), ["Dante", "Bar Pisellino", "Le Bain", "Joe's Pizza", "Pacha"],
                       "after-midnight stops sort after the evening")
        XCTAssertEqual(lines(d, 0), ["Sam and Ben started here"])
        XCTAssertEqual(lines(d, 1), ["You got here · 10:15 PM"], "arrived late, at the stop's time")
        XCTAssertEqual(lines(d, 2), ["Ben headed home"])
        XCTAssertEqual(lines(d, 3), ["Sam kept going"])
        XCTAssertEqual(lines(d, 4), ["Maya joined"],
                       "Sam went on alone, so no 'headed home'; you were only elsewhere, so no 'got here' again")
        XCTAssertTrue(d.story(at: 0)[0].isStopCaption)
        XCTAssertTrue(d.story(at: 3)[0].isStopCaption)
        XCTAssertFalse(d.story(at: 2)[0].isStopCaption)
    }

    func testEventKindsAndPeople() {
        let d = diverging.display(for: me)
        XCTAssertEqual(d.story(at: 1), [NightStoryEvent(kind: .arrived, people: [me], timeMinutes: 22 * 60 + 15)])
        XCTAssertEqual(d.story(at: 2), [NightStoryEvent(kind: .left, people: [ben])])
        XCTAssertEqual(d.story(at: 3), [NightStoryEvent(kind: .keptGoing, people: [sam])])
        XCTAssertEqual(d.story(at: 4), [NightStoryEvent(kind: .joined, people: [maya])])
        XCTAssertEqual(d.story(at: 9), [])
    }

    func testPeopleWhoLeaveOrJoinTogetherShareALine() {
        let mom = "u-mom", dad = "u-dad"
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-05", ownerId: me,
                                 people: [person(me, "Riley"), person(mom, "Mom"), person(dad, "Dad"),
                                          person(sam, "Sam"), person(ben, "Ben")],
                                 stops: [stop("a", "Lucien", 19 * 60, [me, mom, dad]),
                                         stop("b", "Pacha", 23 * 60, [me, sam, ben])])
        let d = night.display(for: me)
        XCTAssertEqual(lines(d, 0), [], "you were at the first stop")
        XCTAssertEqual(lines(d, 1), ["Mom and Dad headed home", "Sam and Ben joined"])
    }

    func testTogetherAllNightHasNoStory() {
        let d = together.display(for: me)
        XCTAssertEqual(d.stops.indices.flatMap { d.story(at: $0) }, [])
    }

    func testEventText() {
        XCTAssertEqual(NightStoryEvent(kind: .left, people: ["b"], timeMinutes: 65).text(names: ["Ben"]),
                       "Ben headed home · 1:05 AM")
        XCTAssertEqual(NightStoryEvent(kind: .arrived, people: ["m"]).text(names: ["You"]), "You got here")
        XCTAssertEqual(NightStoryEvent(kind: .keptGoing, people: ["s"]).text(names: ["Sam"]), "Sam kept going")
    }

    func testSomeoneOnlyTaggedShowsOnTheStop() {
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                 people: [person(me, "Me"), person(maya, "Maya", own: false)],
                                 stops: [stop("a", "Le Bain", 23 * 60, [me]),
                                         stop("b", "Pacha", 60, [me, maya])])
        let d = night.display(for: me)
        XCTAssertEqual(d.caption(for: d.stops[1]), "Maya and you")
        XCTAssertEqual(lines(d, 1), ["Maya joined"])
    }

    func testFacesStackShowsFourThenMore() {
        let ids = (1...6).map { "p\($0)" }
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                 people: [person(me, "Me")] + ids.map { person($0, $0.uppercased()) },
                                 stops: [stop("a", "A", 20 * 60, [me] + ids)])
        let d = night.display(for: me)
        let faces = d.faces(at: d.stops[0])
        XCTAssertEqual(faces.shown.count, 4)
        XCTAssertEqual(faces.shown.first?.isMe, true)
        XCTAssertEqual(faces.more, 3)
    }

    // MARK: Two groups

    /// Dinner with Mom and Dad, then Pacha and Joe's Pizza with Sam and Ben.
    private var twoGroups: OverlapNight {
        let mom = "u-mom", dad = "u-dad"
        return OverlapNight(nightId: "n3", title: "Dad's birthday, then Pacha", date: "2026-12-05", ownerId: me,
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
        XCTAssertFalse(samView.stops.map { samView.accessibilityLabel(for: $0) }.joined().contains("Mom"))
        XCTAssertFalse(samView.peopleLine.contains("Mom"))

        let momView = twoGroups.display(for: "u-mom")
        XCTAssertEqual(momView.stops.map(\.name), ["Lucien"])
        XCTAssertEqual(momView.title, "Lucien")
        XCTAssertEqual(twoGroups.display(for: me).title, "Dad's birthday, then Pacha", "the owner keeps the title")
        XCTAssertEqual(Set(momView.people.map(\.firstName)), ["Mom", "Riley", "Dad"])
        XCTAssertFalse(momView.peopleLine.contains("Sam"))
    }

    func testAFriendGoingOnAloneStillShows() {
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
        XCTAssertFalse(d.stops.map { d.accessibilityLabel(for: $0) }.joined().contains("Jordan"))
        XCTAssertFalse(d.peopleLine.contains("Jordan"))
        XCTAssertFalse(d.stops.indices.flatMap { d.story(at: $0) }.contains { $0.people.contains("u-secret") },
                       "never in the story")
        XCTAssertEqual(d.stops.map(\.name), diverging.display(for: me).stops.map(\.name))
    }

    func testAPrivatePlaceIsNamedOnlyForThoseTaggedThere() {
        var night = diverging
        night.stops.append(stop("p1", "Kemi's place", 21 * 60, [sam, ben], by: sam, privatePlace: true))
        let masked = night.display(for: me).stops.first { $0.id == "p1" }
        XCTAssertEqual(masked?.name, "A private place in Bed-Stuy", "you weren't tagged there")
        XCTAssertNil(masked?.area)
        XCTAssertEqual(masked?.peopleIds, [], "nor who was there")
        XCTAssertEqual(night.display(for: sam).stops.first { $0.id == "p1" }?.name, "Kemi's place")
        night.stops[5].peopleIds.append(me)
        let mine = night.display(for: me).stops.first { $0.id == "p1" }
        XCTAssertEqual(mine?.name, "Kemi's place")
        XCTAssertEqual(mine?.area, "Bed-Stuy")
    }

    // MARK: From the server's payload

    func testPayloadBecomesTheScreensModel() {
        let payload = SharedNightPayload(
            nightId: "n1", date: "2026-12-12", ownerId: sam, title: "Pacha, then Joe's Pizza", partial: true,
            people: [SharedNightPayloadPerson(userId: me, name: "Riley", isMe: true, hasOwnNight: true,
                                              rankPosition: 9, ranked: true, rankedCount: 24),
                     SharedNightPayloadPerson(userId: sam, name: "Sam", hasOwnNight: true, ranked: true),
                     SharedNightPayloadPerson(userId: nil, isPrivate: true)],
            stops: [SharedNightPayloadStop(id: "g1", stopId: "s1", name: "Pacha", category: "Club",
                                           timeMinutes: 23 * 60, people: [sam], mine: true, addedBy: sam),
                    SharedNightPayloadStop(id: "g2", stopId: "s2", name: nil, area: "Bed-Stuy", placeKind: "private",
                                           people: [sam], addSourceStopId: nil, addedBy: sam),
                    SharedNightPayloadStop(id: "g3", stopId: "s3", name: "Joe's Pizza", category: "Dinner",
                                           timeMinutes: 90, people: [sam, me], addSourceStopId: "s3", addedBy: sam)],
            lanes: [])
        let night = OverlapNight(payload: payload, me: me)
        XCTAssertEqual(night.title, "Pacha, then Joe's Pizza")
        XCTAssertEqual(night.people.map(\.rankChip), ["#9", "Ranked", nil])
        XCTAssertTrue(night.people[2].isPrivateCopy)
        XCTAssertEqual(night.stops[0].peopleIds, [sam, me], "your own stop counts you there")
        XCTAssertTrue(night.stops[0].isOnMyNight)
        XCTAssertEqual(night.stops[0].category, .club)
        XCTAssertEqual(night.stops[1].name, "A private place in Bed-Stuy")
        XCTAssertEqual(night.stops[2].addStopId, "s3")
        let d = night.display(for: me)
        XCTAssertEqual(d.anonymousCount, 1)
        XCTAssertEqual(d.stops.map(\.name), ["A private place in Bed-Stuy", "Pacha", "Joe's Pizza"],
                       "a stop with no time sorts as 8 PM")
        XCTAssertNil(d.stops[0].area, "the label already says where")
        XCTAssertEqual(d.stops[0].peopleIds, [])
    }

    // MARK: Words

    func testEachStopReadsAsText() {
        let d = diverging.display(for: me)
        XCTAssertEqual(d.accessibilityLabel(for: d.stops[4]), "Pacha, 1:15 AM, with Maya")
        XCTAssertEqual(d.accessibilityLabel(for: d.stops[1]), "Bar Pisellino, 10:15 PM, with Sam and Ben")
        XCTAssertEqual(d.accessibilityLabel(for: d.stops[3]), "Joe's Pizza, 12:50 AM, with Sam")
        XCTAssertTrue(d.isMine(d.stops[1]))
        XCTAssertFalse(d.isMine(d.stops[3]))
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
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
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
