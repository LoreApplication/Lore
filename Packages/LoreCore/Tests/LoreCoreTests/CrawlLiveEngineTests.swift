import XCTest
@testable import LoreCore

/// The night itself: where the crawl is, "I'm here", "Time to move", "Running late".
/// One group of tests per rule in CrawlLiveEngine.swift (docs/universe/bar-crawls.md, section 5.7).
/// The crawl is the seed's first: four bars at 8:00, 9:15, 10:30 and 11:45 PM on Sat Jan 16 2027,
/// walks of 6, 6 and 8 minutes, Noah hosting, and Sam, Ava, Jo, Leo and Maya going.
final class CrawlLiveEngineTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Engine = CrawlLiveEngine

    private let plan = CrawlSeed.westVillage
    private var roster: CrawlRoster { S.world(at: .weekBefore).roster(of: S.westVillageId) }
    private var fresh: CrawlLiveState { Engine.untouched(plan) }
    private let host = CrawlSeed.noah.id

    /// One tap after another, each at its own time. Fails when one is dropped.
    private func played(_ taps: [(Date, CrawlLiveAction)], from state: CrawlLiveState? = nil, plan: CrawlPlan? = nil,
                        file: StaticString = #filePath, line: UInt = #line) -> CrawlLiveState {
        var state = state ?? fresh
        for (time, action) in taps {
            let result = Engine.apply(action, to: state, plan: plan ?? self.plan, roster: roster, now: time)
            XCTAssertFalse(result.events.isEmpty, "\(action) was dropped", file: file, line: line)
            state = result.state
        }
        return state
    }

    private func dropped(_ action: CrawlLiveAction, on state: CrawlLiveState, at time: Date, roster: CrawlRoster? = nil,
                         plan: CrawlPlan? = nil, _ why: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let result = Engine.apply(action, to: state, plan: plan ?? self.plan, roster: roster ?? self.roster, now: time)
        XCTAssertEqual(result.events, [], why, file: file, line: line)
        XCTAssertEqual(result.state, state, why, file: file, line: line)
    }

    private func at(_ index: Int, since: Date) -> CrawlLiveState { CrawlLiveState(phase: .at(stopIndex: index), since: since) }

    private func place(_ state: CrawlLiveState, _ time: Date) -> CrawlMoment { Engine.moment(state, plan: plan, now: time) }

    // MARK: 1. Where the crawl is: by the plan's own times alone

    func testWithNoTapsThePlansOwnTimesDecide() {
        XCTAssertEqual(place(fresh, S.at(16, 19, 59)), CrawlMoment(place: .before, stopCount: 4))
        XCTAssertEqual(place(fresh, S.at(16, 20)), CrawlMoment(place: .at, stopIndex: 0, stopCount: 4, byThePlan: true))
        XCTAssertEqual(place(fresh, S.at(16, 21, 14)).stopIndex, 0)
        XCTAssertEqual(place(fresh, S.at(16, 21, 15)).stopIndex, 1, "Dante's time has come")
        XCTAssertEqual(place(fresh, S.at(16, 22, 30)).stopIndex, 2)
        XCTAssertEqual(place(fresh, S.at(16, 23, 45)).stopIndex, 3)
        XCTAssertTrue(place(fresh, S.at(17, 1)).isLastStop)
        // The plan's times never say "walking": that's the host's word.
        for minute in stride(from: 0, to: 6 * 60, by: 7) {
            let moment = place(fresh, S.at(16, 20).addingTimeInterval(Double(minute) * 60))
            XCTAssertEqual(moment.place, .at, "\(minute) minutes in")
            XCTAssertTrue(moment.byThePlan)
        }
    }

    func testTheMomentSaysWhichStopOfHowMany() {
        let moment = place(at(1, since: S.at(16, 21, 13)), S.at(16, 21, 40))
        XCTAssertEqual(moment, CrawlMoment(place: .at, stopIndex: 1, stopCount: 4))
        XCTAssertEqual(moment.stopNumber, 2, "Stop 2 of 4")
        XCTAssertEqual(moment.nextIndex, 2)
        XCTAssertFalse(moment.isLastStop)
        XCTAssertTrue(moment.isOn)
        XCTAssertFalse(moment.byThePlan, "the host said so")
        let last = place(at(3, since: S.at(16, 23, 44)), S.at(16, 23, 50))
        XCTAssertTrue(last.isLastStop)
        XCTAssertNil(last.nextIndex)
        XCTAssertNil(last.meetIndex)
        let walking = place(CrawlLiveState(phase: .walking(toStopIndex: 2), since: S.at(16, 22, 20)), S.at(16, 22, 22))
        XCTAssertEqual(walking.place, .walking)
        XCTAssertEqual(walking.stopIndex, 2)
        XCTAssertNil(walking.nextIndex, "the next stop is the one it's walking to")
        XCTAssertEqual(walking.meetIndex, 2)
        XCTAssertFalse(place(fresh, S.at(16, 19)).isOn)
    }

    // MARK: 1. Where the crawl is: by the host's taps

    func testTheHostsTapsDecideWhereItIs() {
        // Running behind: still at Dante ten minutes past Employees Only's time, because the host says so.
        let atDante = at(1, since: S.at(16, 21, 13))
        XCTAssertEqual(place(atDante, S.at(16, 22, 40)), CrawlMoment(place: .at, stopIndex: 1, stopCount: 4))
        // Running ahead: at Employees Only before its time.
        XCTAssertEqual(place(at(2, since: S.at(16, 22, 5)), S.at(16, 22, 6)).stopIndex, 2)
        // Started early.
        XCTAssertEqual(place(at(0, since: S.at(16, 19, 40)), S.at(16, 19, 45)), CrawlMoment(place: .at, stopIndex: 0, stopCount: 4))
        // Walking until the host says they're there, though the stop's time has come.
        let walking = CrawlLiveState(phase: .walking(toStopIndex: 1), since: S.at(16, 21, 5))
        XCTAssertEqual(place(walking, S.at(16, 21, 20)), CrawlMoment(place: .walking, stopIndex: 1, stopCount: 4))
    }

    func testAHostWhoStoppedTappingIsCaughtUpByThePlan() {
        // The host started it and put the phone away. A whole stop behind the plan, the plan takes over.
        let atFirst = at(0, since: S.at(16, 20))
        XCTAssertEqual(place(atFirst, S.at(16, 22, 29)).stopIndex, 0, "one stop behind is still the host's word")
        XCTAssertFalse(place(atFirst, S.at(16, 22, 29)).byThePlan)
        XCTAssertEqual(place(atFirst, S.at(16, 22, 30)), CrawlMoment(place: .at, stopIndex: 2, stopCount: 4, byThePlan: true))
        XCTAssertEqual(place(atFirst, S.at(16, 23, 50)).stopIndex, 3)
        // Left walking: once the stop after the one they were walking to has come.
        let walking = CrawlLiveState(phase: .walking(toStopIndex: 1), since: S.at(16, 21, 5))
        XCTAssertEqual(place(walking, S.at(16, 22, 29)).place, .walking)
        XCTAssertEqual(place(walking, S.at(16, 22, 30)), CrawlMoment(place: .at, stopIndex: 2, stopCount: 4, byThePlan: true))
        // Whoever's at the second to last bar is never more than one behind: the host's word stands.
        XCTAssertEqual(place(at(2, since: S.at(16, 22, 28)), S.at(17, 1)), CrawlMoment(place: .at, stopIndex: 2, stopCount: 4))
        // A tap after the plan took over carries on from where the plan has it.
        let moved = played([(S.at(16, 22, 50), .move(by: host))], from: atFirst)
        XCTAssertEqual(moved.phase, .walking(toStopIndex: 3))
        XCTAssertEqual(moved.moves.map(\.toStopId), ["s4"])
    }

    func testAPhaseOutsideTheRouteIsReadInsideIt() {
        XCTAssertEqual(place(at(9, since: S.at(16, 21)), S.at(16, 21, 5)).stopIndex, 3)
        XCTAssertEqual(place(at(-2, since: S.at(16, 20)), S.at(16, 20, 5)).stopIndex, 0)
    }

    // MARK: 2. Starting

    func testOnlyTheHostStartsItAndNotADayEarly() {
        dropped(.start(by: S.sam.id), on: fresh, at: S.at(16, 19, 50), "someone going isn't the host")
        dropped(.start(by: host), on: fresh, at: S.at(15, 20), "a day early")
        dropped(.start(by: host), on: fresh, at: S.at(16, 18, 59), "more than an hour early")
        XCTAssertFalse(Engine.canStart(fresh, plan: plan, now: S.at(16, 18, 59)))
        XCTAssertTrue(Engine.canStart(fresh, plan: plan, now: S.at(16, 19)))

        let early = Engine.apply(.start(by: host), to: fresh, plan: plan, roster: roster, now: S.at(16, 19, 40))
        XCTAssertEqual(early.state, at(0, since: S.at(16, 19, 40)))
        XCTAssertEqual(early.events, [.started(stopIndex: 0)])
        XCTAssertFalse(Engine.canStart(early.state, plan: plan, now: S.at(16, 19, 41)), "it's started")
        dropped(.start(by: host), on: early.state, at: S.at(16, 19, 45), "twice")

        // Already under way by its own times: the host takes over where the plan has it.
        XCTAssertFalse(Engine.canStart(fresh, plan: plan, now: S.at(16, 21, 20)), "there's nothing to start")
        let late = Engine.apply(.start(by: host), to: fresh, plan: plan, roster: roster, now: S.at(16, 21, 20))
        XCTAssertEqual(late.state, at(1, since: S.at(16, 21, 20)))
        XCTAssertEqual(late.events, [.started(stopIndex: 1)])
    }

    func testTheHostArrivesOnlyForwards() {
        let atDante = at(1, since: S.at(16, 21, 13))
        let time = S.at(16, 22, 28)
        dropped(.arrive(stopIndex: 2, by: S.sam.id), on: atDante, at: time, "only the host")
        dropped(.arrive(stopIndex: 1, by: host), on: atDante, at: time, "already there")
        dropped(.arrive(stopIndex: 0, by: host), on: atDante, at: time, "not backwards")
        dropped(.arrive(stopIndex: 4, by: host), on: atDante, at: time, "not off the route")
        dropped(.arrive(stopIndex: 0, by: host), on: fresh, at: S.at(16, 19, 30), "not before it starts")

        // Straight to the next bar, with no "Time to move" said.
        let next = Engine.apply(.arrive(stopIndex: 2, by: host), to: atDante, plan: plan, roster: roster, now: time)
        XCTAssertEqual(next.state, at(2, since: time))
        XCTAssertEqual(next.events, [.arrived(stopIndex: 2)])
        // After one, to the stop it's walking to.
        let walking = played([(S.at(16, 22, 20), .move(by: host))], from: atDante)
        let there = Engine.apply(.arrive(stopIndex: 2, by: host), to: walking, plan: plan, roster: roster, now: time)
        XCTAssertEqual(there.state.phase, .at(stopIndex: 2))
        XCTAssertEqual(there.state.since, time)
        XCTAssertEqual(there.state.moves, walking.moves, "the move stays on the night's record")
        dropped(.arrive(stopIndex: 1, by: host), on: walking, at: time, "not back to the bar it left")
        // A bar can be skipped.
        XCTAssertEqual(Engine.apply(.arrive(stopIndex: 3, by: host), to: atDante, plan: plan, roster: roster, now: time).state.phase,
                       .at(stopIndex: 3))
    }

    // MARK: 3. "I'm here"

    func testOnlySomeoneGoingChecksIn() {
        let state = at(1, since: S.at(16, 21, 13)), time = S.at(16, 21, 20)
        let sam = Engine.apply(.checkIn(personId: S.sam.id, stopId: "s2"), to: state, plan: plan, roster: roster, now: time)
        let tap = CrawlCheckIn(personId: S.sam.id, stopId: "s2", at: time)
        XCTAssertEqual(sam.state.checkIns, [tap])
        XCTAssertEqual(sam.events, [.checkedIn(tap)])
        XCTAssertEqual(sam.state.phase, state.phase, "a check-in never moves the crawl")
        XCTAssertEqual(sam.state.since, state.since)

        dropped(.checkIn(personId: S.jordan.id, stopId: "s2"), on: state, at: time, "a stranger with the link")
        for status in [CrawlRSVPStatus.waitlisted, .asked, .turnedDown, .left, .takenOff] {
            var list = roster
            list.set(S.sam.id, to: status)
            dropped(.checkIn(personId: S.sam.id, stopId: "s2"), on: state, at: time, roster: list, "\(status)")
        }
        // The host has a place, and taps like anyone.
        XCTAssertEqual(Engine.apply(.checkIn(personId: host, stopId: "s2"), to: state, plan: plan, roster: roster, now: time).state.checkIns.count, 1)
        // Ids are compared as the server compares them.
        XCTAssertEqual(Engine.apply(.checkIn(personId: S.sam.id.uppercased(), stopId: "s2"), to: state, plan: plan, roster: roster,
                                    now: time).state.checkIns.count, 1)
    }

    func testACheckInIsOnlyAtThisStopOrTheNext() {
        let state = at(1, since: S.at(16, 21, 13)), time = S.at(16, 21, 20)
        XCTAssertEqual(place(state, time).checkInIndexes, [1, 2])
        dropped(.checkIn(personId: S.sam.id, stopId: "s1"), on: state, at: time, "the bar it left")
        dropped(.checkIn(personId: S.sam.id, stopId: "s4"), on: state, at: time, "two bars ahead")
        dropped(.checkIn(personId: S.sam.id, stopId: "nowhere"), on: state, at: time, "not on the route")
        _ = played([(time, .checkIn(personId: S.sam.id, stopId: "s2")), (time, .checkIn(personId: S.ava.id, stopId: "s3"))], from: state)

        // Walking: only where it's walking to.
        let walking = CrawlLiveState(phase: .walking(toStopIndex: 2), since: S.at(16, 22, 20))
        XCTAssertEqual(place(walking, S.at(16, 22, 24)).checkInIndexes, [2])
        dropped(.checkIn(personId: S.sam.id, stopId: "s2"), on: walking, at: S.at(16, 22, 24))
        dropped(.checkIn(personId: S.sam.id, stopId: "s4"), on: walking, at: S.at(16, 22, 24))
        _ = played([(S.at(16, 22, 24), .checkIn(personId: S.sam.id, stopId: "s3"))], from: walking)

        // The last bar has no next.
        XCTAssertEqual(place(at(3, since: S.at(16, 23, 44)), S.at(16, 23, 50)).checkInIndexes, [3])
        // Before it starts there's nowhere to be.
        XCTAssertEqual(place(fresh, S.at(16, 19, 55)).checkInIndexes, [])
        dropped(.checkIn(personId: S.sam.id, stopId: "s1"), on: fresh, at: S.at(16, 19, 55), "not before it starts")
        // With no taps from the host, it's where the plan's times have it.
        _ = played([(S.at(16, 21, 20), .checkIn(personId: S.sam.id, stopId: "s2"))])
        dropped(.checkIn(personId: S.sam.id, stopId: "s1"), on: fresh, at: S.at(16, 21, 20))
    }

    func testACheckInIsOncePerStop() {
        let state = at(1, since: S.at(16, 21, 13))
        let once = played([(S.at(16, 21, 20), .checkIn(personId: S.sam.id, stopId: "s2"))], from: state)
        dropped(.checkIn(personId: S.sam.id, stopId: "s2"), on: once, at: S.at(16, 21, 50), "a second tap changes nothing")
        XCTAssertEqual(once.checkIns.map(\.at), [S.at(16, 21, 20)], "and the first time stands")
        // The next stop is another stop.
        XCTAssertEqual(played([(S.at(16, 22, 25), .checkIn(personId: S.sam.id, stopId: "s3"))], from: once).checkIns.map(\.stopId), ["s2", "s3"])
    }

    func testNoActionCarriesALocation() {
        // A check-in is a person, a stop and a time: there is nowhere to put a spot on the map.
        let names = Mirror(reflecting: CrawlCheckIn(personId: "p", stopId: "s", at: .distantPast)).children.compactMap(\.label)
        XCTAssertEqual(names, ["personId", "stopId", "at"])
        XCTAssertEqual(Mirror(reflecting: CrawlLateNote(personId: "p", meetsAtStopId: nil, at: .distantPast)).children.compactMap(\.label),
                       ["personId", "meetsAtStopId", "at"])
    }

    // MARK: 4. "Time to move"

    func testAMoveIsTheHostsOncePerWalk() {
        let atDante = at(1, since: S.at(16, 21, 13)), time = S.at(16, 22, 20)
        dropped(.move(by: S.sam.id), on: atDante, at: time, "only the host")
        let moved = Engine.apply(.move(by: host), to: atDante, plan: plan, roster: roster, now: time)
        let move = CrawlMove(toStopId: "s3", sentBy: host, at: time)
        XCTAssertEqual(moved.state, CrawlLiveState(phase: .walking(toStopIndex: 2), since: time, moves: [move]))
        XCTAssertEqual(moved.events, [.moved(move)])
        dropped(.move(by: host), on: moved.state, at: S.at(16, 22, 21), "a second for the same walk is dropped")
        XCTAssertFalse(Engine.canMove(moved.state, plan: plan, moment: place(moved.state, S.at(16, 22, 21))))

        // The next walk has its own.
        let there = played([(S.at(16, 22, 28), .arrive(stopIndex: 2, by: host))], from: moved.state)
        let again = played([(S.at(16, 23, 35), .move(by: host))], from: there)
        XCTAssertEqual(again.moves.map(\.toStopId), ["s3", "s4"], "one per walk")
        XCTAssertEqual(Set(again.moves.map(\.toStopId)).count, again.moves.count)
    }

    func testNoMoveBeforeTheStartOrAfterTheLastStop() {
        dropped(.move(by: host), on: fresh, at: S.at(16, 19, 55), "not before it starts")
        dropped(.move(by: host), on: at(3, since: S.at(16, 23, 44)), at: S.at(16, 23, 59), "there's nowhere after the last stop")
        // Walking to the last stop, and a move for that walk already said.
        let toLast = played([(S.at(16, 23, 35), .move(by: host))], from: at(2, since: S.at(16, 22, 28)))
        dropped(.move(by: host), on: toLast, at: S.at(16, 23, 40))
        // Every night has at most one move per walk: three walks, three moves.
        XCTAssertEqual(plan.legs.count, 3)
    }

    // MARK: 5. "Running late"

    func testRunningLateIsSetOnlyByThePersonThemselves() {
        let state = at(1, since: S.at(16, 21, 13)), time = S.at(16, 21, 30)
        let said = Engine.apply(.runningLate(personId: S.sam.id, meetsAtStopId: "s3"), to: state, plan: plan, roster: roster, now: time)
        let note = CrawlLateNote(personId: S.sam.id, meetsAtStopId: "s3", at: time)
        XCTAssertEqual(said.state.late, [note])
        XCTAssertEqual(said.events, [.saidLate(note)])
        XCTAssertEqual(said.state.phase, state.phase, "it never moves the crawl")

        // There's no action by which a host, or anyone else, says it of someone: every action
        // that touches the late list names the person it's about as the one acting.
        let actions: [CrawlLiveAction] = [.start(by: host), .arrive(stopIndex: 2, by: host), .move(by: host), .finish(by: host),
                                          .checkIn(personId: host, stopId: "s2")]
        for action in actions {
            let result = Engine.apply(action, to: state, plan: plan, roster: roster, now: time)
            XCTAssertEqual(result.state.late, [], "\(action) marked someone late")
        }
        XCTAssertEqual(CrawlLiveAction.runningLate(personId: S.sam.id, meetsAtStopId: nil).actorId, S.sam.id)

        // And the clock never does. Hours on, with nobody having tapped anything, nobody is late.
        for hour in 0..<6 {
            let later = S.at(16, 20).addingTimeInterval(Double(hour) * 3600)
            XCTAssertEqual(Engine.apply(.checkIn(personId: S.ava.id, stopId: "s1"), to: fresh, plan: plan, roster: roster, now: later).state.late, [])
        }
    }

    func testRunningLateIsTheNextStopOrJustOnTheWay() {
        let state = at(1, since: S.at(16, 21, 13)), time = S.at(16, 21, 30)
        XCTAssertEqual(place(state, time).meetIndex, 2)
        dropped(.runningLate(personId: S.sam.id, meetsAtStopId: "s2"), on: state, at: time, "not the stop the crawl is at")
        dropped(.runningLate(personId: S.sam.id, meetsAtStopId: "s4"), on: state, at: time, "not two ahead")
        dropped(.runningLate(personId: S.sam.id, meetsAtStopId: "nowhere"), on: state, at: time)
        dropped(.runningLate(personId: S.jordan.id, meetsAtStopId: nil), on: state, at: time, "only someone going")
        dropped(.runningLate(personId: S.sam.id, meetsAtStopId: nil), on: fresh, at: S.at(16, 19, 50), "not before it starts")

        let onTheWay = played([(time, .runningLate(personId: S.sam.id, meetsAtStopId: nil))], from: state)
        XCTAssertEqual(onTheWay.late, [CrawlLateNote(personId: S.sam.id, meetsAtStopId: nil, at: time)])
        dropped(.runningLate(personId: S.sam.id, meetsAtStopId: nil), on: onTheWay, at: S.at(16, 21, 40), "said already")
        // Changing their mind replaces it: one note each.
        let meet = played([(S.at(16, 21, 40), .runningLate(personId: S.sam.id, meetsAtStopId: "s3"))], from: onTheWay)
        XCTAssertEqual(meet.late, [CrawlLateNote(personId: S.sam.id, meetsAtStopId: "s3", at: S.at(16, 21, 40))])

        // Walking: the stop it's walking to. At the last stop: only "On my way".
        let walking = CrawlLiveState(phase: .walking(toStopIndex: 2), since: S.at(16, 22, 20))
        _ = played([(S.at(16, 22, 22), .runningLate(personId: S.sam.id, meetsAtStopId: "s3"))], from: walking)
        let last = at(3, since: S.at(16, 23, 44))
        dropped(.runningLate(personId: S.sam.id, meetsAtStopId: "s4"), on: last, at: S.at(16, 23, 50))
        _ = played([(S.at(16, 23, 50), .runningLate(personId: S.sam.id, meetsAtStopId: nil))], from: last)

        // Someone who's tapped "I'm here" where the crawl is isn't running late.
        let here = played([(time, .checkIn(personId: S.ava.id, stopId: "s2"))], from: state)
        dropped(.runningLate(personId: S.ava.id, meetsAtStopId: nil), on: here, at: S.at(16, 21, 35))
    }

    func testACheckInClearsRunningLateWithoutComment() {
        let state = at(1, since: S.at(16, 21, 13))
        let late = played([(S.at(16, 21, 30), .runningLate(personId: S.sam.id, meetsAtStopId: "s3")),
                           (S.at(16, 21, 31), .runningLate(personId: S.leo.id, meetsAtStopId: nil))], from: state)
        XCTAssertEqual(late.late.map(\.personId), [S.sam.id, S.leo.id])
        // Sam gets to the bar he said, before the crawl does.
        let time = S.at(16, 22, 15)
        let result = Engine.apply(.checkIn(personId: S.sam.id, stopId: "s3"), to: late, plan: plan, roster: roster, now: time)
        XCTAssertEqual(result.state.late.map(\.personId), [S.leo.id], "cleared, and only his")
        XCTAssertEqual(result.events, [.checkedIn(CrawlCheckIn(personId: S.sam.id, stopId: "s3", at: time)), .lateCleared(personId: S.sam.id)])
        // Anywhere clears it: Leo turns up at the bar the crawl is still at.
        let leo = Engine.apply(.checkIn(personId: S.leo.id, stopId: "s2"), to: result.state, plan: plan, roster: roster, now: time)
        XCTAssertEqual(leo.state.late, [])
        // Nothing else clears it: the crawl moving on leaves what he said as he said it.
        let moved = played([(S.at(16, 22, 20), .move(by: host)), (S.at(16, 22, 28), .arrive(stopIndex: 2, by: host))], from: late)
        XCTAssertEqual(moved.late, late.late)
    }

    // MARK: 6. The end

    func testTheNightEndsByTheHostsTapAtTheLastStop() {
        let time = S.at(17, 1, 10)
        dropped(.finish(by: host), on: at(2, since: S.at(16, 22, 28)), at: S.at(16, 23), "not before the last stop")
        dropped(.finish(by: host), on: CrawlLiveState(phase: .walking(toStopIndex: 3), since: S.at(16, 23, 35)), at: S.at(16, 23, 40),
                "not while walking there")
        let last = at(3, since: S.at(16, 23, 44))
        dropped(.finish(by: S.sam.id), on: last, at: time, "only the host")
        let done = Engine.apply(.finish(by: host), to: last, plan: plan, roster: roster, now: time)
        XCTAssertEqual(done.state, CrawlLiveState(phase: .over, since: time))
        XCTAssertEqual(done.events, [.finished])
        XCTAssertEqual(place(done.state, time).place, .over)
        XCTAssertTrue(Engine.isOver(done.state, plan: plan, now: time))
        XCTAssertFalse(plan.isOver(now: time), "though the crawl's link is open for hours yet")
        XCTAssertFalse(CrawlVisibility.isOn(plan, state: done.state, now: time))
    }

    func testTheNightEndsByTheClock() {
        // Three hours after the last stop's time: 2:45 AM.
        XCTAssertEqual(Engine.endsAt(plan), S.at(17, 2, 45))
        let last = at(3, since: S.at(16, 23, 44))
        XCTAssertEqual(place(last, S.at(17, 2, 44)).place, .at)
        XCTAssertEqual(place(last, S.at(17, 2, 45)).place, .over)
        XCTAssertEqual(place(fresh, S.at(17, 2, 45)).place, .over, "with no taps at all, too")
        XCTAssertFalse(Engine.isOver(last, plan: plan, now: S.at(17, 2, 44)))
        XCTAssertTrue(Engine.isOver(nil, plan: plan, now: S.at(17, 2, 45)))
        XCTAssertTrue(CrawlVisibility.isOn(plan, state: last, now: S.at(17, 2, 44)))
        XCTAssertFalse(CrawlVisibility.isOn(plan, state: last, now: S.at(17, 2, 45)), "and nobody is handed the night from then")

        // Or twelve hours after the start, whichever is first: a crawl whose last stop is very late.
        var long = plan
        long.stops[3].arrivesAt = S.at(17, 6)
        XCTAssertEqual(Engine.endsAt(long), S.at(17, 8), "12 hours after 8 PM, not 9 AM")
        XCTAssertEqual(Engine.moment(at(3, since: S.at(17, 6)), plan: long, now: S.at(17, 8)).place, .over)
        XCTAssertEqual(Engine.moment(at(3, since: S.at(17, 6)), plan: long, now: S.at(17, 7, 59)).place, .at)
    }

    func testACrawlThatWasCalledOffHasNoNight() {
        var off = plan
        off.cancelledAt = S.at(16, 12)
        XCTAssertEqual(Engine.moment(fresh, plan: off, now: S.at(16, 21)).place, .over)
        XCTAssertTrue(Engine.isOver(fresh, plan: off, now: S.at(16, 21)))
        dropped(.start(by: host), on: fresh, at: S.at(16, 19, 50), plan: off)
        dropped(.checkIn(personId: S.sam.id, stopId: "s2"), on: at(1, since: S.at(16, 21, 13)), at: S.at(16, 21, 20), plan: off)
    }

    // MARK: 7. After the end, nothing changes

    func testEveryActionAfterTheEndChangesNothing() {
        let everything: [CrawlLiveAction] = [
            .start(by: host), .arrive(stopIndex: 3, by: host), .arrive(stopIndex: 0, by: host), .move(by: host), .finish(by: host),
            .checkIn(personId: S.sam.id, stopId: "s4"), .checkIn(personId: host, stopId: "s1"),
            .runningLate(personId: S.sam.id, meetsAtStopId: nil), .runningLate(personId: S.sam.id, meetsAtStopId: "s4"),
        ]
        // By the tap.
        let done = CrawlLiveState(phase: .over, since: S.at(17, 1, 10), checkIns: [CrawlCheckIn(personId: S.ava.id, stopId: "s4", at: S.at(16, 23, 50))])
        for action in everything {
            dropped(action, on: done, at: S.at(17, 1, 11), "\(action), after the host said that's the night")
        }
        // By the clock, with the host never having said so.
        let left = CrawlLiveState(phase: .at(stopIndex: 2), since: S.at(16, 22, 28),
                                  late: [CrawlLateNote(personId: S.leo.id, meetsAtStopId: nil, at: S.at(16, 22, 40))])
        for action in everything {
            dropped(action, on: left, at: S.at(17, 2, 45), "\(action), three hours after the last stop")
            dropped(action, on: fresh, at: S.at(17, 9), "\(action), the morning after")
        }
    }

    // MARK: The seed's night, tap by tap

    /// The made-up night in `CrawlSeed` is one the rules allow: played through the engine, tap by
    /// tap, it comes out as the seed has it. (Maya is going and never taps.)
    func testTheSeedsNightIsOneTheEngineAllows() {
        func here(_ person: CrawlPerson, _ stop: Int) -> CrawlLiveAction { .checkIn(personId: person.id, stopId: "s\(stop)") }
        let night: [(Date, CrawlLiveAction)] = [
            (S.at(16, 20, 0), .start(by: host)),
            (S.at(16, 20, 1), here(S.noah, 1)), (S.at(16, 20, 4), here(S.sam, 1)), (S.at(16, 20, 6), here(S.ava, 1)),
            (S.at(16, 20, 12), here(S.jo, 1)), (S.at(16, 20, 20), here(S.leo, 1)),
            (S.at(16, 21, 5), .move(by: host)),
            (S.at(16, 21, 13), .arrive(stopIndex: 1, by: host)),
            (S.at(16, 21, 14), here(S.noah, 2)), (S.at(16, 21, 16), here(S.ava, 2)), (S.at(16, 21, 17), here(S.jo, 2)),
            (S.at(16, 21, 25), here(S.leo, 2)),
            (S.at(16, 21, 30), .runningLate(personId: S.sam.id, meetsAtStopId: "s3")),
            (S.at(16, 22, 28), .arrive(stopIndex: 2, by: host)),
            (S.at(16, 22, 29), here(S.noah, 3)), (S.at(16, 22, 31), here(S.ava, 3)), (S.at(16, 22, 33), here(S.jo, 3)),
            (S.at(16, 22, 34), here(S.sam, 3)),
            (S.at(16, 23, 44), .arrive(stopIndex: 3, by: host)),
            (S.at(16, 23, 46), here(S.noah, 4)), (S.at(16, 23, 47), here(S.sam, 4)), (S.at(16, 23, 50), here(S.ava, 4)),
            (S.at(17, 1, 10), .finish(by: host)),
        ]
        // The seed's own night starts from the day the crawl was made.
        let start = CrawlLiveState(phase: .notStarted, since: plan.createdAt)
        for clock in [S.Moment.atStopTwo.date, S.at(16, 21, 8), S.at(16, 22, 40), S.Moment.morningAfter.date] {
            let mine = played(night.filter { $0.0 <= clock }, from: start)
            XCTAssertEqual(mine, S.world(now: clock).live[S.westVillageId], "at \(clock)")
        }
        let tonight = played(night.filter { $0.0 <= S.Moment.atStopTwo.date }, from: start)
        XCTAssertEqual(place(tonight, S.Moment.atStopTwo.date), CrawlMoment(place: .at, stopIndex: 1, stopCount: 4), "stop 2 of 4")
    }

    // MARK: What the phone shows at once

    func testThePreviewIsTheEnginesAnswerOverWhatTheViewerSees() throws {
        let tonight = S.Moment.atStopTwo.date
        let world = S.world(now: tonight)
        let mayas = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world, for: .person(S.maya.id), now: tonight))
        let shown = Engine.preview(.checkIn(personId: S.maya.id, stopId: "s2"), on: mayas, now: tonight)
        XCTAssertEqual(shown.live?.checkIns.last, CrawlCheckIn(personId: S.maya.id, stopId: "s2", at: tonight))
        XCTAssertEqual(shown.live?.checkIns.count, 10)
        XCTAssertEqual(shown.people, mayas.people, "who's going is as it was")
        // A tap that isn't allowed shows nothing.
        XCTAssertEqual(Engine.preview(.checkIn(personId: S.maya.id, stopId: "s4"), on: mayas, now: tonight), mayas)
        XCTAssertEqual(Engine.preview(.move(by: S.maya.id), on: mayas, now: tonight), mayas, "not the host")
        // Someone who isn't on it has no night to change.
        let strangers = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: world, for: .person(S.jordan.id), now: tonight))
        XCTAssertEqual(Engine.preview(.checkIn(personId: S.jordan.id, stopId: "s2"), on: strangers, now: tonight), strangers)

        // The host, an hour early: the night comes on for them at once.
        let early = S.at(16, 19, 30)
        let noahs = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(now: early), for: .person(host), now: early))
        XCTAssertNil(noahs.live)
        XCTAssertEqual(Engine.preview(.start(by: host), on: noahs, now: early).live, at(0, since: early))
        // "That's the night": it's gone from the page.
        let late = S.at(16, 23, 59)
        let last = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(now: late), for: .person(host), now: late))
        XCTAssertNotNil(last.live)
        XCTAssertNil(Engine.preview(.finish(by: host), on: last, now: late).live)
        // Once it's over there's nothing to preview a change on.
        let morning = S.Moment.morningAfter.date
        let after = try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(now: morning), for: .person(host), now: morning))
        XCTAssertEqual(Engine.preview(.start(by: host), on: after, now: morning), after)
    }

    func testOnABarsCrawlThePreviewNeedsOnlyTheViewersOwnPlace() throws {
        // Dana follows nobody, so on Juniper Room's crawl she sees only herself. Her own tap still takes.
        let night = S.at(21, 19, 30)
        let world = S.world(now: night)
        let danas = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(S.dana.id), now: night))
        XCTAssertEqual(danas.people, [S.dana])
        let shown = Engine.preview(.checkIn(personId: S.dana.id, stopId: "s1"), on: danas, now: night)
        XCTAssertEqual(shown.live?.checkIns, [CrawlCheckIn(personId: S.dana.id, stopId: "s1", at: night)])
        // Whoever set it up runs its night, though they see no more names than the bar does.
        let noahs = try XCTUnwrap(CrawlVisibility.snapshot(of: S.juniper, in: world, for: .person(S.noah.id), now: night))
        XCTAssertEqual(Engine.preview(.move(by: S.noah.id), on: noahs, now: S.at(21, 20)).live?.phase, .walking(toStopIndex: 1))
    }
}
