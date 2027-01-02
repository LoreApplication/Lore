import XCTest
@testable import LoreCore

/// The words for the night itself (`CrawlLiveCopy`, `CrawlLiveContent`): every line for crawls of
/// three, four and eight bars, at the first stop and the last; nothing that counts people; and
/// nothing that marks anyone late but their own note. docs/universe/bar-crawls.md, Part 4.
final class CrawlLiveCopyTests: XCTestCase {

    private typealias S = CrawlSeed

    private let tonight = CrawlSeed.Moment.atStopTwo.date

    private func snapshot(_ plan: CrawlPlan = CrawlSeed.westVillage, as person: CrawlPerson, at time: Date,
                          in world: CrawlWorld? = nil) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world ?? S.world(now: time), for: .person(person.id), now: time))
    }

    private func content(_ plan: CrawlPlan = CrawlSeed.westVillage, as person: CrawlPerson, at time: Date,
                         in world: CrawlWorld? = nil, live: Bool = true) throws -> CrawlLiveContent {
        CrawlLiveContent(try snapshot(plan, as: person, at: time, in: world), now: time, live: live)
    }

    /// Everything a person could read in one content.
    private func everyLine(_ c: CrawlLiveContent) -> [String] {
        var out = [c.card?.kicker, c.card?.title, c.card?.line, c.card?.here, c.card?.spoken, c.checkIn, c.checkInSpoken, c.whoSees,
                   c.late?.title, c.pill, c.host?.start, c.host?.move, c.host?.moveLine, c.host?.moveSent, c.host?.arrive,
                   c.host?.finish].compactMap { $0 }
        out += c.card?.late ?? []
        out += c.late?.choices.map(\.title) ?? []
        out += c.rows.flatMap { [$0.name, $0.detail, $0.mine, $0.spoken].compactMap { $0 } }
        return out
    }

    // MARK: Four bars, at stop 2 of 4

    func testTheCardAtStopTwoOfFour() throws {
        let mayas = try content(as: S.maya, at: tonight)
        let card = try XCTUnwrap(mayas.card)
        XCTAssertEqual(card.kicker, "Stop 2 of 4")
        XCTAssertEqual(card.title, "Dante")
        XCTAssertEqual(card.line, "next Employees Only, 10:30 PM \u{00B7} about 6 min walk")
        XCTAssertEqual(card.here, "Noah, Ava and others are here", "four tapped: names, and never how many")
        XCTAssertEqual(card.late, ["Sam will meet you at Employees Only."])
        XCTAssertEqual(card.spoken, "Stop 2 of 4. Dante. Next, Employees Only at 10:30 PM, about a 6 minute walk. "
                       + "Noah, Ava and others are here. Sam will meet you at Employees Only.")
        XCTAssertEqual(mayas.pill, "Stop 2 of 4 \u{00B7} Dante")
        XCTAssertEqual(mayas.moment, CrawlMoment(place: .at, stopIndex: 1, stopCount: 4))
        XCTAssertFalse(mayas.isEmpty)
    }

    func testTheOneButtonAndWhoSees() throws {
        // Maya hasn't tapped anything tonight.
        let mayas = try content(as: S.maya, at: tonight)
        XCTAssertEqual(mayas.checkIn, "I'm here")
        XCTAssertEqual(mayas.checkInStopId, "s2", "the stop the crawl is at")
        XCTAssertEqual(mayas.checkInSpoken, "I'm here, at Dante")
        XCTAssertEqual(mayas.whoSees, "People going see that you're here, while the crawl is on. It's a tap: Lore doesn't read where your phone is.")
        XCTAssertEqual(mayas.rows.map(\.canCheckIn), [false, true, false, false])

        // Ava has: it says so, and there's no button and nothing more to be told.
        let avas = try content(as: S.ava, at: tonight)
        XCTAssertNil(avas.checkIn)
        XCTAssertNil(avas.checkInStopId)
        XCTAssertNil(avas.whoSees, "said before the first tap, not after")
        XCTAssertEqual(avas.card?.here, "You, Noah and others are here")
        XCTAssertEqual(avas.rows.map(\.mine), ["You were here", "You're here", nil, nil])
        XCTAssertNil(avas.late, "someone who's here isn't running late")

        // On a bar's crawl it's friends who see.
        let night = S.at(21, 19, 30)
        let sams = try content(S.juniper, as: S.sam, at: night)
        XCTAssertEqual(sams.whoSees, "Friends who are going see that you're here, while the crawl is on. It's a tap: Lore doesn't read where your phone is.")
    }

    func testTheNightsList() throws {
        let mayas = try content(as: S.maya, at: tonight)
        XCTAssertEqual(mayas.rows.map(\.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(mayas.rows.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(mayas.rows.map(\.isLit), [false, true, false, false])
        XCTAssertEqual(mayas.rows.map(\.isDone), [true, false, false, false])
        XCTAssertEqual(mayas.rows.map(\.detail), [nil, "now", "10:30 PM", "11:45 PM"])
        XCTAssertEqual(mayas.rows.map(\.mine), [nil, nil, nil, nil], "nothing is said about a bar she didn't tap at")
        XCTAssertEqual(mayas.rows.map(\.spoken), ["Stop 1, Bar Pisellino.", "Stop 2, Dante, now.", "Stop 3, Employees Only, 10:30 PM.",
                                                  "Stop 4, Smalls, 11:45 PM."])
        XCTAssertEqual(try content(as: S.ava, at: tonight).rows[1].spoken, "Stop 2, Dante, now, You're here.")
    }

    // MARK: Running late

    func testRunningLateIsTheirOwnWordsAndTwoChoices() throws {
        let mayas = try content(as: S.maya, at: tonight)
        XCTAssertEqual(mayas.late?.title, "Running late")
        XCTAssertEqual(mayas.late?.choices.map(\.title), ["Meet you at Employees Only", "On my way"])
        XCTAssertEqual(mayas.late?.choices.map(\.meetsAtStopId), ["s3", nil])
        XCTAssertEqual(mayas.late?.choices.map(\.isPicked), [false, false])

        // Sam said it: he reads his own words back, and his button is where he said he'd be.
        let sams = try content(as: S.sam, at: tonight)
        XCTAssertEqual(sams.card?.late, ["You'll meet them at Employees Only."])
        XCTAssertEqual(sams.late?.choices.map(\.isPicked), [true, false])
        XCTAssertEqual(sams.checkInStopId, "s3")
        XCTAssertEqual(sams.checkInSpoken, "I'm here, at Employees Only")
        XCTAssertNil(sams.whoSees, "he tapped at the first bar")
        XCTAssertEqual(sams.rows.map(\.canCheckIn), [false, false, true, false])

        // "On my way", by him and by others.
        var world = S.world(now: tonight)
        world.live[S.westVillageId]?.late = [CrawlLateNote(personId: S.sam.id, meetsAtStopId: nil, at: tonight)]
        XCTAssertEqual(try content(as: S.sam, at: tonight, in: world).card?.late, ["You're on your way."])
        XCTAssertEqual(try content(as: S.sam, at: tonight, in: world).late?.choices.map(\.isPicked), [false, true])
        XCTAssertEqual(try content(as: S.sam, at: tonight, in: world).checkInStopId, "s2")
        XCTAssertEqual(try content(as: S.maya, at: tonight, in: world).card?.late, ["Sam is on the way."])

        // Several: one line per place, names and "and others", in the order they said it.
        world.live[S.westVillageId]?.checkIns = []
        world.live[S.westVillageId]?.late = [S.sam, S.ava, S.jo, S.leo].enumerated().map { i, person in
            CrawlLateNote(personId: person.id, meetsAtStopId: "s3", at: tonight.addingTimeInterval(Double(i)))
        } + [CrawlLateNote(personId: S.noah.id, meetsAtStopId: nil, at: tonight)]
        XCTAssertEqual(try content(as: S.maya, at: tonight, in: world).card?.late,
                       ["Sam, Ava and others will meet you at Employees Only.", "Noah is on the way."])
        world.live[S.westVillageId]?.late = [S.sam, S.ava].map { CrawlLateNote(personId: $0.id, meetsAtStopId: nil, at: tonight) }
        XCTAssertEqual(try content(as: S.maya, at: tonight, in: world).card?.late, ["Sam and Ava are on the way."])
        XCTAssertEqual(try content(as: S.ava, at: tonight, in: world).card?.late, ["You're on your way.", "Sam is on the way."])
    }

    func testABarTheCrawlHasLeftBehindReadsAsOnTheWay() throws {
        // Sam said he'd catch up at Employees Only. The crawl is at Smalls, and he hasn't tapped since.
        let late = S.at(16, 23, 50)
        var world = S.world(now: late)
        world.live[S.westVillageId]?.checkIns.removeAll { $0.personId == S.sam.id }
        world.live[S.westVillageId]?.late = [CrawlLateNote(personId: S.sam.id, meetsAtStopId: "s3", at: S.at(16, 21, 30))]
        XCTAssertEqual(try content(as: S.maya, at: late, in: world).card?.late, ["Sam is on the way."], "nothing is worked out about him")
        XCTAssertEqual(try content(as: S.sam, at: late, in: world).card?.late, ["You're on your way."])
        XCTAssertEqual(try content(as: S.sam, at: late, in: world).checkInStopId, "s4", "and his button is where the crawl is")
        XCTAssertEqual(try content(as: S.sam, at: late, in: world).late?.choices.map(\.title), ["On my way"], "the last stop has no next")
    }

    func testNothingMarksAnyoneLateButTheirOwnNote() throws {
        // Nobody has said anything, and Maya has been nowhere all night. At every hour of it, for
        // every viewer, there isn't a word about her or anyone else: only who did tap.
        let times = [S.at(16, 20, 30), S.at(16, 21, 8), tonight, S.at(16, 22, 40), S.at(16, 23, 50), S.at(17, 1)]
        for time in times {
            var world = S.world(now: time)
            world.live[S.westVillageId]?.late = []
            for viewer in [S.noah, S.sam, S.ava, S.maya] {
                let c = try content(as: viewer, at: time, in: world)
                XCTAssertEqual(c.card?.late, [], "\(viewer.name) at \(time)")
                let lines = everyLine(c).filter { $0 != c.late?.title }.joined(separator: " | ").lowercased()
                for word in ["late", "behind", "missing", "waiting", "not here", "isn't here", "hasn't", "still at", "catch up", "maya"] {
                    XCTAssertFalse(lines.contains(word), "\(viewer.name) at \(time): \"\(word)\" in \(lines)")
                }
            }
        }
        // The one line about running late is the button, and it's the viewer's own to tap.
        XCTAssertEqual(CrawlLiveCopy.runningLate, "Running late")
        // What's said of someone is only ever what their note says: a name, and a place they chose.
        for count in 1...6 {
            let people = Array(S.people.prefix(count))
            for line in [CrawlLiveCopy.willMeetYou(people, at: "Dante"), CrawlLiveCopy.areOnTheWay(people)] {
                XCTAssertFalse(line.lowercased().contains("late"), line)
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line)
            }
        }
    }

    // MARK: Walking, and "Time to move"

    func testWalkingToTheNextStop() throws {
        // 9:08: the host said it's time to move three minutes ago.
        let time = S.at(16, 21, 8)
        let mayas = try content(as: S.maya, at: time)
        XCTAssertEqual(mayas.card?.kicker, "Heading to stop 2 of 4")
        XCTAssertEqual(mayas.card?.title, "Dante")
        XCTAssertEqual(mayas.card?.line, "about 6 min walk \u{00B7} 9:15 PM")
        XCTAssertNil(mayas.card?.here, "nobody's there yet")
        XCTAssertEqual(mayas.card?.spoken, "Heading to stop 2 of 4. Dante. About a 6 minute walk, planned for 9:15 PM.")
        XCTAssertEqual(mayas.pill, "Walking to Dante")
        XCTAssertEqual(mayas.rows.map(\.detail), [nil, "on the way", "10:30 PM", "11:45 PM"])
        XCTAssertEqual(mayas.checkInStopId, "s2", "for whoever gets there")
        XCTAssertEqual(mayas.late?.choices.map(\.title), ["Meet you at Dante"])
        XCTAssertNil(mayas.host)
        let noahs = try content(as: S.noah, at: time)
        XCTAssertEqual(noahs.host, CrawlLiveContent.Host(moveSent: "You said it's time to move.", arrive: "We're here", arriveIndex: 1))
        XCTAssertEqual(noahs.rows.map(\.mine), ["You were here", nil, nil, nil])
    }

    func testTheMoveBanner() {
        let move = CrawlMove(toStopId: "s3", sentBy: S.noah.id, at: S.at(16, 22, 20))
        let note = CrawlMoveRules.note(for: move, plan: S.westVillage, going: [S.maya])
        XCTAssertEqual(note.map(CrawlLiveCopy.moveBanner), "Heading to Employees Only. About 6 min walk.", "an estimated walk says so")
        var mapped = S.westVillage
        mapped.legs[1].source = .maps
        XCTAssertEqual(CrawlMoveRules.note(for: move, plan: mapped, going: []).map(CrawlLiveCopy.moveBanner),
                       "Heading to Employees Only. 6 min walk.")
        mapped.legs = []
        XCTAssertEqual(CrawlMoveRules.note(for: move, plan: mapped, going: []).map(CrawlLiveCopy.moveBanner), "Heading to Employees Only.")
    }

    // MARK: The host

    func testTheHostsControlsAtEachPointOfTheNight() throws {
        // An hour before: "Start the crawl".
        let early = try content(as: S.noah, at: S.at(16, 19, 30))
        XCTAssertEqual(early.host, CrawlLiveContent.Host(start: "Start the crawl"))
        XCTAssertNil(try content(as: S.sam, at: S.at(16, 19, 30)).host, "only the host")

        // At a stop, before it's time: "Time to move" is there, unlit, with the way to say they walked on.
        let noahs = try content(as: S.noah, at: tonight)
        XCTAssertEqual(noahs.host, CrawlLiveContent.Host(move: "Time to move", arrive: "We're at Employees Only", arriveIndex: 2))
        XCTAssertNil(try content(as: S.maya, at: tonight).host)

        // 10:22: about time. The button lights, for the host alone.
        let lit = try content(as: S.noah, at: S.at(16, 22, 22))
        XCTAssertEqual(lit.host, CrawlLiveContent.Host(move: "Time to move", moveIsLit: true,
                                                       moveLine: "It's about time to head to Employees Only.",
                                                       arrive: "We're at Employees Only", arriveIndex: 2))
        let guest = try content(as: S.maya, at: S.at(16, 22, 22))
        XCTAssertNil(guest.host)
        XCTAssertFalse(everyLine(guest).contains { $0.contains("about time") }, "nobody else is told it's about time")

        // The last stop: "That's the night".
        let last = try content(as: S.noah, at: S.at(16, 23, 50))
        XCTAssertEqual(last.host, CrawlLiveContent.Host(finish: "That's the night"))
        XCTAssertEqual(last.card?.kicker, "Stop 4 of 4")
        XCTAssertEqual(last.card?.title, "Smalls")
        XCTAssertEqual(last.card?.line, "The last stop.")
        XCTAssertEqual(last.card?.here, "You, Sam and Ava are here")
        XCTAssertEqual(last.card?.spoken, "Stop 4 of 4. Smalls. The last stop. You, Sam and Ava are here.")
        XCTAssertEqual(last.rows.map(\.isDone), [true, true, true, false])

        // Whoever set up a bar's crawl runs its night.
        let bars = try content(S.juniper, as: S.noah, at: S.at(21, 19, 30))
        XCTAssertEqual(bars.host?.move, "Time to move")
        XCTAssertEqual(bars.host?.arrive, "We're at The Lantern")
    }

    // MARK: Before, after, and who it's for

    func testBeforeItStarts() throws {
        let sams = try content(as: S.sam, at: S.at(16, 19, 30))
        XCTAssertEqual(sams.card?.kicker, "Starts at 8 PM")
        XCTAssertEqual(sams.card?.title, "Bar Pisellino")
        XCTAssertEqual(sams.card?.line, "The first of 4 bars.")
        XCTAssertNil(sams.card?.here)
        XCTAssertEqual(sams.rows, [])
        XCTAssertNil(sams.checkIn, "there's nowhere to be yet")
        XCTAssertNil(sams.late)
        XCTAssertNil(sams.pill)
        XCTAssertEqual(sams.moment.place, .before)
        // More than an hour before, the page itself says when: the night has nothing to add.
        XCTAssertTrue(try content(as: S.sam, at: S.at(16, 18, 59)).isEmpty)
        XCTAssertTrue(try content(as: S.noah, at: S.Moment.weekBefore.date).isEmpty)
        // The host started it early: it's on for everyone going.
        var world = S.world(now: S.at(16, 19, 45))
        world.live[S.westVillageId] = CrawlLiveState(phase: .at(stopIndex: 0), since: S.at(16, 19, 40))
        XCTAssertEqual(try content(as: S.sam, at: S.at(16, 19, 45), in: world).card?.kicker, "Stop 1 of 4")
    }

    func testOnceItIsOverThereIsNothing() throws {
        // After the host's "That's the night", by the clock, and the morning after.
        for time in [S.at(17, 1, 11), S.at(17, 2, 45), S.Moment.morningAfter.date] {
            for viewer in [S.noah, S.sam] {
                let c = try content(as: viewer, at: time)
                XCTAssertTrue(c.isEmpty, "\(viewer.name) at \(time)")
                XCTAssertNil(c.pill)
                XCTAssertNil(c.host)
                XCTAssertEqual(c.rows, [])
            }
        }
        // With no taps at all it ends by the clock too, and doesn't come back by its own times.
        var world = S.world(now: S.at(17, 3))
        world.live = [:]
        XCTAssertTrue(try content(as: S.sam, at: S.at(17, 3), in: world).isEmpty)
        XCTAssertFalse(try content(as: S.sam, at: S.at(17, 2, 44), in: world).isEmpty)
    }

    func testTheNightIsOnlyForPeopleGoing() throws {
        XCTAssertTrue(try content(as: S.jordan, at: tonight).isEmpty, "a stranger with the link")
        XCTAssertTrue(CrawlLiveContent(try XCTUnwrap(CrawlVisibility.snapshot(of: S.westVillage, in: S.world(now: tonight),
                                                                              for: .signedOut, now: tonight)), now: tonight, live: true).isEmpty)
        // Waiting, asked, left or taken off: none of it.
        for status in [CrawlRSVPStatus.waitlisted, .asked, .turnedDown, .left, .takenOff] {
            var world = S.world(now: tonight)
            world.rosters[S.westVillageId]?.set(S.leo.id, to: status)
            XCTAssertTrue(try content(as: S.leo, at: tonight, in: world).isEmpty, "\(status)")
        }
        // A bar gets a number and a time, and never the night.
        let bar = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: S.world(now: S.at(21, 19, 30)),
                                                         for: .venue(S.juniperRoom.id), now: S.at(21, 19, 30)))
        XCTAssertTrue(CrawlLiveContent(bar, now: S.at(21, 19, 30), live: true).isEmpty)
        // The flag off: nothing, for anyone.
        XCTAssertTrue(try content(as: S.noah, at: tonight, live: false).isEmpty)
        XCTAssertNil(try content(as: S.noah, at: tonight, live: false).pill)
        // Called off.
        var world = S.world(now: tonight)
        world.plans[0].cancelledAt = S.at(16, 12)
        XCTAssertTrue(try content(world.plans[0], as: S.noah, at: tonight, in: world).isEmpty)
    }

    func testOnABarsCrawlWhosHereIsOnlyTheFriendsYouFollow() throws {
        let night = S.at(21, 19, 30)
        var world = S.world(now: night)
        world.live[S.juniperId] = CrawlLiveState(phase: .at(stopIndex: 0), since: S.at(21, 19), checkIns: [
            CrawlCheckIn(personId: S.sam.id, stopId: "s1", at: S.at(21, 19, 2)),
            CrawlCheckIn(personId: S.jordan.id, stopId: "s1", at: S.at(21, 19, 3)),
            CrawlCheckIn(personId: S.ava.id, stopId: "s1", at: S.at(21, 19, 4)),
        ], late: [CrawlLateNote(personId: S.nia.id, meetsAtStopId: "s2", at: S.at(21, 19, 10))])
        // Ava follows Noah, Sam and Jo: she reads Sam, and not Jordan.
        let avas = try content(S.juniper, as: S.ava, at: night, in: world)
        XCTAssertEqual(avas.card?.here, "You and Sam are here")
        XCTAssertEqual(avas.card?.late, [], "Nia isn't someone she follows")
        XCTAssertEqual(avas.card?.kicker, "Stop 1 of 5", "where the crawl is, is the crawl's")
        XCTAssertEqual(avas.card?.title, "Juniper Room")
        // Jordan follows Nia.
        let jordans = try content(S.juniper, as: S.jordan, at: night, in: world)
        XCTAssertEqual(jordans.card?.here, "You're here")
        XCTAssertEqual(jordans.card?.late, ["Nia will meet you at The Lantern."])
    }

    // MARK: Three bars, and eight

    func testThreeStopsFirstAndLast() throws {
        // Jo's birthday crawl, with no taps from Jo: the plan's own times.
        let first = try content(S.birthday, as: S.noah, at: S.at(29, 20, 40))
        XCTAssertEqual(first.card?.kicker, "Stop 1 of 3")
        XCTAssertEqual(first.card?.title, "Via Carota")
        XCTAssertEqual(first.card?.line, "next Dante, 9:45 PM \u{00B7} about 6 min walk")
        XCTAssertEqual(first.pill, "Stop 1 of 3 \u{00B7} Via Carota")
        XCTAssertEqual(first.rows.map(\.detail), ["now", "9:45 PM", "11 PM"])
        XCTAssertEqual(first.late?.choices.map(\.title), ["Meet you at Dante", "On my way"])
        XCTAssertNil(first.host, "Jo hosts this one")
        let last = try content(S.birthday, as: S.noah, at: S.at(29, 23, 10))
        XCTAssertEqual(last.card?.kicker, "Stop 3 of 3")
        XCTAssertEqual(last.card?.title, "Smalls")
        XCTAssertEqual(last.card?.line, "The last stop.")
        XCTAssertEqual(last.late?.choices.map(\.title), ["On my way"])
        XCTAssertEqual(try content(S.birthday, as: S.jo, at: S.at(29, 23, 10)).host, CrawlLiveContent.Host(finish: "That's the night"))
        let before = try content(S.birthday, as: S.noah, at: S.at(29, 20))
        XCTAssertEqual(before.card?.kicker, "Starts at 8:30 PM")
        XCTAssertEqual(before.card?.line, "The first of 3 bars.")
    }

    func testEightStopsFirstAndLast() throws {
        let plan = S.eightStop
        let first = try content(plan, as: S.sam, at: S.at(6, 18, 10, month: 2))
        XCTAssertEqual(first.card?.kicker, "Stop 1 of 8")
        XCTAssertEqual(first.card?.title, "Joe's Pub")
        XCTAssertEqual(first.card?.line, "next Veselka, 6:52 PM \u{00B7} about 7 min walk")
        XCTAssertEqual(first.rows.count, 8)
        XCTAssertEqual(first.rows.map(\.number), Array(1...8))
        XCTAssertEqual(first.rows.filter(\.isLit).map(\.name), ["Joe's Pub"])
        XCTAssertEqual(first.pill, "Stop 1 of 8 \u{00B7} Joe's Pub")

        let lastTime = try XCTUnwrap(plan.stops.last?.arrivesAt).addingTimeInterval(600)
        let last = try content(plan, as: S.noah, at: lastTime)
        XCTAssertEqual(last.card?.kicker, "Stop 8 of 8")
        XCTAssertEqual(last.card?.title, "Attaboy")
        XCTAssertEqual(last.card?.line, "The last stop.")
        XCTAssertEqual(last.host?.finish, "That's the night")
        XCTAssertEqual(last.rows.map(\.isDone), [true, true, true, true, true, true, true, false])

        // Every stop in between, by the plan's own times: "Stop n of 8", and the next one named.
        for (i, stop) in plan.stops.enumerated().dropLast() {
            let c = try content(plan, as: S.sam, at: stop.arrivesAt.addingTimeInterval(60))
            XCTAssertEqual(c.card?.kicker, "Stop \(i + 1) of 8")
            XCTAssertEqual(c.card?.title, stop.place.name)
            XCTAssertTrue(c.card?.line?.hasPrefix("next \(plan.stops[i + 1].place.name), ") ?? false, c.card?.line ?? "")
            XCTAssertTrue(c.card?.line?.hasSuffix(" min walk") ?? false, c.card?.line ?? "")
        }
    }

    // MARK: Nothing counts people

    func testNoLineCountsPeople() throws {
        // The only numbers on the night are the stop, how many stops, a time and a walk. Who's
        // here and who's on the way are names, however many there are.
        for count in 0...8 {
            let people = Array(S.people.prefix(count))
            for me in [nil, S.noah.id, S.ben.id] {
                guard let line = CrawlLiveCopy.whosHere(people, me: me) else {
                    XCTAssertEqual(count, 0)
                    continue
                }
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), line)
                XCTAssertFalse(line.lowercased().contains(" of "), line)
            }
        }
        XCTAssertEqual(CrawlLiveCopy.whosHere([S.sam], me: nil), "Sam is here")
        XCTAssertEqual(CrawlLiveCopy.whosHere([S.sam], me: S.sam.id), "You're here")
        XCTAssertEqual(CrawlLiveCopy.whosHere([S.sam, S.ava, S.jo], me: nil), "Sam, Ava and Jo are here", "the plan's own example")
        XCTAssertEqual(CrawlLiveCopy.whosHere([S.sam, S.ava, S.jo, S.leo], me: nil), "Sam, Ava and others are here")
        XCTAssertEqual(CrawlLiveCopy.whosHere(S.people, me: S.ben.id), "You, Noah and others are here")

        for time in [S.at(16, 20, 30), S.at(16, 21, 8), tonight, S.at(16, 22, 22), S.at(16, 23, 50)] {
            for viewer in [S.noah, S.sam, S.ava, S.maya] {
                let c = try content(as: viewer, at: time)
                for line in [c.card?.here].compactMap({ $0 }) + (c.card?.late ?? []) + [c.whoSees, c.host?.moveSent].compactMap({ $0 }) {
                    XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\(viewer.name) at \(time): \(line)")
                }
                for line in everyLine(c) {
                    for word in ["people", "going", "headcount", " are in", "everyone"] where line != c.whoSees {
                        XCTAssertFalse(line.lowercased().contains(word), "\(viewer.name) at \(time): \(line)")
                    }
                }
            }
        }
    }

    func testTheWordsAreThePlans() {
        XCTAssertEqual(CrawlLiveCopy.stop(2, of: 4), "Stop 2 of 4")
        XCTAssertEqual(CrawlLiveCopy.imHere, "I'm here")
        XCTAssertEqual(CrawlLiveCopy.youreHere, "You're here")
        XCTAssertEqual(CrawlLiveCopy.runningLate, "Running late")
        XCTAssertEqual(CrawlLiveCopy.meetYouAt("Employees Only"), "Meet you at Employees Only")
        XCTAssertEqual(CrawlLiveCopy.onMyWay, "On my way")
        XCTAssertEqual(CrawlLiveCopy.willMeetYou([S.sam], at: "Employees Only"), "Sam will meet you at Employees Only.")
        XCTAssertEqual(CrawlLiveCopy.wereHere, "We're here")
        XCTAssertEqual(CrawlLiveCopy.timeToMove, "Time to move")
        XCTAssertEqual(CrawlLiveCopy.thatsTheNight, "That's the night")
        var leg = CrawlLeg(fromStopId: "s2", toStopId: "s3", meters: 480, walkMinutes: 6, source: .maps)
        XCTAssertEqual(CrawlLiveCopy.next("Employees Only", time: "10:30 PM", walk: leg), "next Employees Only, 10:30 PM \u{00B7} 6 min walk")
        leg.source = .estimate
        XCTAssertEqual(CrawlLiveCopy.next("Employees Only", time: "10:30 PM", walk: leg), "next Employees Only, 10:30 PM \u{00B7} about 6 min walk")
        XCTAssertEqual(CrawlLiveCopy.next("Employees Only", time: "10:30 PM", walk: nil), "next Employees Only, 10:30 PM")
        XCTAssertNil(CrawlLiveCopy.pill(CrawlMoment(place: .before, stopCount: 4), name: "Dante"))
        XCTAssertNil(CrawlLiveCopy.pill(CrawlMoment(place: .over, stopCount: 4), name: "Dante"))
    }
}
