import XCTest
@testable import LoreCore

/// Overlapping nights (behind `LaunchFlags.overlappingNights`): "New group from here" while
/// logging, what a viewer sees of a shared night, the rank rule and verdict, "paths differ?", the
/// story between stops and the "both at Le Bain" moment.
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
                             person(ben, "Ben", rank: 12), person(maya, "Maya", rank: 4)],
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

    // MARK: Logging: "New group from here"

    func testOneGroupAllNightSavesNothingPerStop() {
        let groups = NightGroups()
        XCTAssertFalse(groups.isSplit)
        XCTAssertEqual(groups.people(in: .first, everyone: ["sam", "ben"]), ["sam", "ben"])
        XCTAssertEqual(groups.people(in: .second, everyone: ["sam", "ben"]), [])
        XCTAssertNil(groups.peopleByStop(stopCount: 3, everyone: ["sam", "ben"]))
    }

    /// Dinner with Mom and Dad, then Pacha and Joe's Pizza with Sam and Ben.
    func testStopsBeforeTheDividerKeepTheFirstGroupAndTheRestGetTheNewOne() {
        var groups = NightGroups()
        groups.split(at: 1, everyone: ["mom", "dad"])
        XCTAssertEqual(groups.people(in: .second, everyone: ["mom", "dad"]), [], "the new group starts empty")
        groups.add("sam", to: .second)
        groups.add("ben", to: .second)
        let everyone = ["mom", "dad", "sam", "ben"]
        XCTAssertEqual(groups.people(in: .first, everyone: everyone), ["mom", "dad"])
        XCTAssertEqual(groups.people(in: .second, everyone: everyone), ["sam", "ben"])
        XCTAssertEqual(groups.peopleByStop(stopCount: 3, everyone: everyone),
                       [["mom", "dad"], ["sam", "ben"], ["sam", "ben"]])
    }

    func testSomeoneCanBeInBothGroupsAndLeavesTheNightOnlyFromBoth() {
        var groups = NightGroups()
        groups.split(at: 2, everyone: ["sam", "ben"])
        groups.add("sam", to: .second)
        groups.add("sam", to: .second)
        XCTAssertEqual(groups.people(in: .second, everyone: ["sam", "ben"]), ["sam"], "added once")
        XCTAssertFalse(groups.remove("sam", from: .first), "still in the new group")
        XCTAssertTrue(groups.remove("ben", from: .first), "in no group now: off the night")
        XCTAssertTrue(groups.remove("sam", from: .second))
        var oneGroup = NightGroups()
        XCTAssertTrue(oneGroup.remove("x", from: .first), "no split: off the night")
    }

    func testUndoIsOneGroupAgainWithEveryoneStillOnTheNight() {
        var groups = NightGroups()
        groups.split(at: 1, everyone: ["mom"])
        groups.add("sam", to: .second)
        groups.unsplit()
        XCTAssertFalse(groups.isSplit)
        XCTAssertEqual(groups.people(in: .first, everyone: ["mom", "sam"]), ["mom", "sam"])
        XCTAssertNil(groups.peopleByStop(stopCount: 2, everyone: ["mom", "sam"]))
    }

    func testTheFirstStopCantStartANewGroupAndPeopleOffTheNightDontCount() {
        var groups = NightGroups()
        groups.split(at: 0, everyone: ["a"])
        XCTAssertFalse(groups.isSplit)
        groups.add("a", to: .second)
        XCTAssertEqual(groups.people(in: .second, everyone: ["a"]), [], "nothing to add to without a split")
        groups.split(at: 1, everyone: ["a", "b"])
        XCTAssertEqual(groups.people(in: .first, everyone: ["b"]), ["b"], "someone removed from the night is gone")
        XCTAssertNil(groups.peopleByStop(stopCount: 1, everyone: ["a"]), "no stop after the divider")
    }

    func testGroupTitles() {
        XCTAssertEqual(nightGroupTitle(["Lucien"]), "At Lucien")
        XCTAssertEqual(nightGroupTitle(["Pacha", "Le Bain", "Joe's Pizza"]), "Pacha to Joe's Pizza")
        XCTAssertEqual(nightGroupTitle([]), "")
    }

    // MARK: Top-10 rank rule (Noah, Dec 19 2026; was top 5)

    func testRankChipShowsTopTenElseRanked() {
        XCTAssertEqual(sharedNightRankShowMax, 10)
        XCTAssertEqual(sharedNightRankChip(position: 1), "#1")
        XCTAssertEqual(sharedNightRankChip(position: 5), "#5")
        XCTAssertEqual(sharedNightRankChip(position: 6), "#6")
        XCTAssertEqual(sharedNightRankChip(position: 10), "#10")
        XCTAssertEqual(sharedNightRankChip(position: 11), "Ranked")
        XCTAssertEqual(sharedNightRankChip(position: 40), "Ranked")
        XCTAssertNil(sharedNightRankChip(position: nil))
        XCTAssertNil(sharedNightRankChip(position: 0))
        XCTAssertNil(person("x", "X", rank: 1, isPrivate: true).rankChip, "a private copy never shows a rank")
        XCTAssertEqual(person(ben, "Ben", rank: 14).rankChip, "Ranked")
        XCTAssertEqual(person(ben, "Ben", rank: 9).rankChip, "#9")
        XCTAssertEqual(person(me, "Riley", rank: 19).rankChip, "#19", "your own place always shows")
        XCTAssertEqual(OverlapPerson(id: "x", name: "X", ranked: true).rankChip, "Ranked",
                       "the server sends no position outside the top 10")
        XCTAssertNil(OverlapPerson(id: "x", name: "X").rankChip, "not ranked yet")
    }

    // MARK: Paths differ

    func testTogetherAllNightDoesNotDiffer() {
        let d = together.display(for: me)
        XCTAssertFalse(d.pathsDiffer)
        XCTAssertEqual(d.peopleLine, "You, Sam and Ben")
    }

    func testDivergingNightDiffers() {
        let d = diverging.display(for: me)
        XCTAssertTrue(d.pathsDiffer)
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
        XCTAssertEqual(addAllTitle(mine: 2), "Add the 2 stops I was at", "the real count")
        XCTAssertEqual(addAllTitle(mine: 1), "Add the stop I was at")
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
        XCTAssertEqual(s.first?.text, "Sam logged Pacha. You too?", "one line, no time")
        XCTAssertEqual(overlapSuggestions(night, meId: me, myStopNames: ["Le Bain", "PACHA"]), [])
    }

    /// A place several people logged is one line. The stop to copy is one a friend logged: the
    /// line's own id was refused by the server.
    func testASuggestionAddsTheStopTheServerCanCopy() {
        var pacha = stop("b", "Pacha", 23 * 60 + 40, [sam, me], by: sam)
        pacha.addStopId = "sams-copy"
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                people: [person(me, "Me"), person(sam, "Sam Kim")], stops: [pacha])
        let s = overlapSuggestions(night, meId: me, myStopNames: [])
        XCTAssertEqual(s.map(\.stopId), ["sams-copy"])
        XCTAssertEqual(s.map(\.groupId), ["b"], "\"Not me\" is still about the place")
    }

    func testWithAutoLinkOffAPlaceYouLoggedTooIsAskedAbout() {
        // Ben's pick (Dec 13): linking is automatic by default; with the setting off, the morning
        // line is the ask-first flow, so a place you logged too is asked about until it's linked.
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                people: [person(me, "Me"), person(sam, "Sam Kim")],
                                stops: [stop("b", "Pacha", 23 * 60 + 40, [sam, me], by: sam),
                                        stop("c", "Joe's Pizza", 90, [sam, me], by: sam)])
        XCTAssertEqual(overlapSuggestions(night, meId: me, myStopNames: ["pacha"]).map(\.stopId), ["c"],
                       "on: Pacha linked on its own, so only Joe's Pizza is asked about")
        XCTAssertEqual(overlapSuggestions(night, meId: me, myStopNames: ["pacha"], autoLink: false).map(\.stopId),
                       ["b", "c"], "off: Pacha is asked about too")
    }

    func testAStopAlreadyLinkedToYourNightIsNeverAskedAbout() {
        var linked = stop("b", "Pacha", 23 * 60 + 40, [sam, me], by: sam)
        linked.isOnMyNight = true
        let night = OverlapNight(nightId: "n", title: "", date: "2026-12-11", ownerId: me,
                                people: [person(me, "Me"), person(sam, "Sam Kim")], stops: [linked])
        XCTAssertEqual(overlapSuggestions(night, meId: me, myStopNames: []), [])
        XCTAssertEqual(overlapSuggestions(night, meId: me, myStopNames: [], autoLink: false), [])
    }

    func testAutoLinkCopy() {
        XCTAssertEqual(AutoLinkNightsCopy.title, "Link my nights with friends automatically")
        XCTAssertFalse(AutoLinkNightsCopy.footer.contains("5"), "no hard-coded thresholds")
        XCTAssertEqual(AutoLinkNightsCopy.leave, "Leave")
        XCTAssertEqual(AutoLinkNightsCopy.left, "You left this shared night")
    }

    // MARK: The verdict line

    private func ranked(_ mine: Int?, _ others: [(String, String, Int?)]) -> SharedNightDisplay {
        let people = [person(me, "Riley", rank: mine)] + others.map { person($0.0, $0.1, rank: $0.2) }
        return OverlapNight(nightId: "v", title: "", date: "2026-12-11", ownerId: me, people: people,
                            stops: [stop("a", "A", 20 * 60, people.map(\.id))]).display(for: me)
    }

    func testTheVerdictNamesTheBestTopTenPlaceAndYours() {
        XCTAssertEqual(diverging.display(for: me).verdict, "Sam's #1. Your #2.", "the mockup")
        XCTAssertEqual(diverging.display(for: me).verdictSpoken, "Sam's number 1. Your number 2.")
        XCTAssertEqual(ranked(1, [(sam, "Sam", 3)]).verdict, "Your #1. Sam's #3.", "lowest number first")
        XCTAssertEqual(ranked(12, [(ben, "Ben", 12)]).verdict, "Your #12.", "Ben's 12 is outside his top 10")
        XCTAssertEqual(ranked(12, [(ben, "Ben", 9)]).verdict, "Ben's #9. Your #12.", "Ben's 9 is inside his top 10")
        XCTAssertEqual(ranked(nil, [(sam, "Sam", 2)]).verdict, "Sam's #2.")
        XCTAssertEqual(ranked(nil, [(ben, "Ben", 17)]).verdict, nil, "nothing to show")
        XCTAssertEqual(ranked(4, [(maya, "Chris", 2)]).verdict, "Chris' #2. Your #4.")
    }

    func testATieIsYoursToo() {
        XCTAssertEqual(together.display(for: me).verdict, "Sam's #1. Yours too.")
    }

    func testAPrivateCopyIsNeverInTheVerdict() {
        var night = together
        night.people[1].rankPosition = nil
        night.people.append(person("u-secret", "Jordan", rank: 1, isPrivate: true))
        XCTAssertEqual(night.display(for: me).verdict, "Your #1. Ben's #3.")
    }

    func testTheFullListHasEveryoneNamed() {
        let d = twoGroups.display(for: me)
        XCTAssertEqual(d.rankList.map(\.rank), ["Not ranked yet", "Not ranked yet", "Not ranked yet",
                                                "Not ranked yet", "Not ranked yet"])
        XCTAssertEqual(diverging.display(for: me).rankList.map(\.rank), ["#2", "#1", "Ranked", "#4"])
    }

    // MARK: The moment

    func testTheMomentIsTheFirstStopYouSharedWithSomeoneWhoLoggedIt() {
        XCTAssertEqual(diverging.display(for: me).moment?.text, "You and Sam were both at Bar Pisellino",
                       "always a pair: the first friend who logged it")
        var night = diverging
        night.people[1].hasOwnNight = false
        XCTAssertEqual(night.display(for: me).moment?.text, "You and Ben were both at Bar Pisellino",
                       "Sam was only tagged: nothing of his linked")
        let alone = OverlapNight(nightId: "x", title: "", date: "2026-12-11", ownerId: me,
                                 people: [person(me, "Riley"), person(maya, "Maya", own: false)],
                                 stops: [stop("a", "A", 60, [me, maya])])
        XCTAssertNil(alone.display(for: me).moment)
    }

    func testMomentText() {
        let moment = OverlapMoment(me: person(me, "Riley"), friend: person(sam, "Sam Kim"), place: "Le Bain")
        XCTAssertEqual(moment.text, "You and Sam were both at Le Bain")
    }

    /// On for launch (Ben, Dec 16): the server functions are live.
    func testTheFlagIsOn() {
        XCTAssertTrue(LaunchFlags.overlappingNights)
    }
}
