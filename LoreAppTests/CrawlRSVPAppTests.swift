import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 3 in the app: joining a crawl through `CrawlCenter`. Join, wait, move up after someone
/// leaves; a change shows at once and goes back when the store throws; and with the RSVP switch off
/// the mount draws the plain "I'm in". Offline: a `LocalCrawlStore` in memory over the made-up
/// world, `FailingCrawlStore` for the store that can't be reached, and no session.
@MainActor
final class CrawlRSVPAppTests: XCTestCase {

    private typealias S = CrawlSeed

    private let now = CrawlSeed.Moment.weekBefore.date
    /// Two people on none of the seed's crawls. (Everyone in the seed is on Juniper Room's.)
    private let kit = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000063", name: "Kit Lam")
    private let ren = CrawlPerson(id: "0de00000-0000-4000-8000-c0a100000064", name: "Ren Ito")

    /// Holds whoever waits until it's opened, and counts who has arrived.
    private actor Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false
        private(set) var arrivals = 0

        func wait() async {
            arrivals += 1
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    /// An RSVP door that waits at a gate before it asks the store behind it.
    private struct Held: CrawlRSVPStoring {
        let gate: Gate
        let inner: any CrawlRSVPStoring

        func rsvp(_ action: CrawlRSVPAction, crawlId: String) async throws -> CrawlRSVPOutcome {
            await gate.wait()
            return try await inner.rsvp(action, crawlId: crawlId)
        }
    }

    private func arrived(at gate: Gate, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<2000 {
            if await gate.arrivals > 0 { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("the store was never asked", file: file, line: line)
    }

    /// The seed, with the first crawl (Noah's, six going) given this much room.
    private func local(westVillageCap cap: Int? = nil) -> LocalCrawlStore {
        let now = self.now
        var world = S.world(now: now)
        world.plans[0].spotCap = cap
        return LocalCrawlStore(world: world, now: { now }, makeId: CrawlSerialIds().maker)
    }

    private func center(_ store: any CrawlPlanStoring, as person: CrawlPerson?) -> CrawlCenter {
        CrawlCenter(plans: { store }, viewer: { person.map { .person($0.id) } ?? .signedOut })
    }

    private func ask(_ person: CrawlPerson, yes: Bool = true) -> CrawlRSVPAction { .ask(person, confirmed21: yes, via: .app) }

    private func seen(_ plan: CrawlPlan, as person: CrawlPerson) throws -> CrawlSnapshot {
        try XCTUnwrap(CrawlVisibility.snapshot(of: plan, in: S.world(now: now), for: .person(person.id), now: now))
    }

    private func join(_ snapshot: CrawlSnapshot, as person: CrawlPerson?, rsvp: Bool = true, movedUp: Bool = false) -> CrawlJoinContent {
        CrawlRSVPMount.join(snapshot, now: now, rsvp: rsvp, me: person, ageBand: nil, movedUp: movedUp)
    }

    private func size<V: View>(_ view: V) -> CGSize { XLLayoutProbe.fittingSize(view, width: 393, size: .large) }

    /// The height a view adds to a column that already has a line in it (`CrawlHooksAppTests.added`).
    private func added<V: View>(_ view: V) -> CGFloat {
        let line = Text("Plan a night").padding(20)
        return size(VStack(spacing: 0) { line; view }).height - size(VStack(spacing: 0) { line }).height
    }

    private func mount(_ snapshot: CrawlSnapshot, as person: CrawlPerson?, rsvp: Bool) -> CrawlRSVPMount {
        let now = self.now
        return CrawlRSVPMount(snapshot: snapshot, center: center(FailingCrawlStore(), as: nil), rsvpOn: rsvp, now: { now },
                              me: { person }, store: { FailingCrawlStore() }, ageBand: { nil }, seen: CrawlSeenPlaces(defaults: nil))
    }

    private func suite(_ test: String = #function) throws -> UserDefaults {
        let name = "crawl-seen-\(test)-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    // MARK: The doors

    func testTheDoorsOpenOntoThePhonesOwnStore() {
        XCTAssertTrue((CrawlServices.rsvps as? LocalCrawlStore) === CrawlServices.local)
        XCTAssertNil(CrawlServices.ageBandLowerBound(), "nothing on this branch asks for an age band: the tap is the answer")
        XCTAssertNil(CrawlServices.seenPlaces.defaults, "under tests it remembers nothing")
        XCTAssertFalse(CrawlSwitch.isOn(.rsvp))
    }

    // MARK: Join, wait, move up

    func testJoinWaitAndMoveUpAfterSomeoneLeaves() async throws {
        // Noah's crawl with room for seven: six are going.
        let store = local(westVillageCap: 7)
        let rens = center(store, as: ren), kits = center(store, as: kit)
        let link = try XCTUnwrap(S.westVillage.link)
        let id = S.westVillageId

        // Ren opens the link and joins: the last spot.
        let opened = await rens.open(link)
        let rensFirst = try XCTUnwrap(opened)
        XCTAssertEqual(rens.crawls, [])
        XCTAssertEqual(join(rensFirst, as: ren).button, "I'm in")
        XCTAssertEqual(join(rensFirst, as: ren).room, "Room for 7")
        let joined = try await rens.rsvp(ask(ren), on: rensFirst, through: store, now: now)
        XCTAssertEqual(joined.outcome, .going)
        XCTAssertEqual(joined.snapshot.mine?.status, .going)
        XCTAssertEqual(joined.snapshot.people.count, 7, "going, so they see who's going")
        XCTAssertTrue(joined.snapshot.isFull)
        XCTAssertEqual(rens.crawls.map(\.plan.name), ["West Village Winter Crawl"], "it's one of Ren's crawls now")
        XCTAssertEqual(rens.open(id), joined.snapshot)
        XCTAssertEqual(join(joined.snapshot, as: ren).answer, "You're in")

        // Kit opens it next: full, so Kit waits, and is first in line.
        let kitOpened = await kits.open(link)
        let kitsFirst = try XCTUnwrap(kitOpened)
        XCTAssertTrue(kitsFirst.isFull)
        XCTAssertEqual(kitsFirst.people, [], "and sees nobody")
        XCTAssertEqual(join(kitsFirst, as: kit).button, "Join the waitlist")
        let waited = try await kits.rsvp(ask(kit), on: kitsFirst, through: store, now: now)
        XCTAssertEqual(waited.outcome, .waitlisted(isNext: true))
        XCTAssertEqual(waited.snapshot.mine?.status, .waitlisted)
        XCTAssertTrue(waited.snapshot.isNext)
        XCTAssertEqual(waited.snapshot.people, [], "waiting, so still nobody's name")
        XCTAssertEqual(kits.open(id)?.mine?.status, .waitlisted, "waiting for it puts it on Kit's list")
        XCTAssertEqual(join(waited.snapshot, as: kit).answer, "You're next")
        XCTAssertEqual(join(waited.snapshot, as: kit).line, "If a spot opens, you're in.")
        // Kit's phone has shown them waiting.
        let places = CrawlSeenPlaces(defaults: try suite())
        XCTAssertFalse(places.spotOpened(on: waited.snapshot))
        places.note(waited.snapshot.mine?.status, for: id)

        // Ren can't make it. Nobody does anything for Kit: the spot is theirs.
        let left = try await rens.rsvp(.leave(personId: ren.id), on: joined.snapshot, through: store, now: now)
        XCTAssertEqual(left.outcome, .done)
        XCTAssertEqual(left.snapshot.mine?.status, .left)
        XCTAssertEqual(left.snapshot.people, [], "no longer going, so no names")
        XCTAssertEqual(rens.crawls, [], "and it's off Ren's list")
        XCTAssertTrue(left.snapshot.isFull, "the spot went to Kit")
        XCTAssertEqual(join(left.snapshot, as: ren).button, "Join the waitlist", "so the way back is the line")
        XCTAssertFalse(join(left.snapshot, as: ren).needs21, "and they aren't asked about 21 twice")

        // The next time Kit's phone reads the crawl, Kit is in, and it says so once.
        XCTAssertEqual(kits.open(id)?.mine?.status, .waitlisted, "not until it's read")
        let reread = await kits.reread(id)
        let fresh = try XCTUnwrap(reread)
        XCTAssertEqual(fresh.mine?.status, .going)
        XCTAssertEqual(fresh.people.count, 7)
        XCTAssertFalse(fresh.isNext)
        XCTAssertEqual(kits.open(id), fresh)
        XCTAssertTrue(places.spotOpened(on: fresh))
        XCTAssertEqual(join(fresh, as: kit, movedUp: places.spotOpened(on: fresh)).answer, "A spot opened. You're in.")
        places.note(fresh.mine?.status, for: id)
        XCTAssertFalse(places.spotOpened(on: fresh), "once")
        XCTAssertEqual(join(fresh, as: kit, movedUp: places.spotOpened(on: fresh)).answer, "You're in")

        let world = await store.world
        XCTAssertEqual(world.roster(of: id).going.count, 7)
        XCTAssertEqual(world.roster(of: id).waitlist, [])
    }

    func testMoreRoomFromTheHostMovesTheLineUp() async throws {
        // Juniper Room's crawl: twelve going, Morgan and Ben waiting. Noah speaks for the bar.
        let store = local()
        let noahs = center(store, as: S.noah), morgans = center(store, as: S.morgan)
        await noahs.refresh()
        await morgans.refresh()
        let mine = try XCTUnwrap(noahs.open(S.juniperId))
        XCTAssertEqual(mine.goingCount, 12)
        XCTAssertEqual(CrawlCapRules.range(going: mine.goingCount), 12...60, "the stepper can't go under who's going")
        let roomier = try await noahs.rsvp(.setCap(13, by: S.noah.id), on: mine, through: store, now: now)
        XCTAssertEqual(roomier.outcome, .done)
        XCTAssertEqual(roomier.snapshot.plan.spotCap, 13)
        XCTAssertEqual(roomier.snapshot.headcount, 13)
        XCTAssertEqual(noahs.open(S.juniperId)?.plan.spotCap, 13)
        XCTAssertEqual(roomier.snapshot.waitlist, [], "a bar's organizer never sees the line, before or after")
        let reread = await morgans.reread(S.juniperId)
        XCTAssertEqual(reread?.mine?.status, .going, "Morgan had waited longest")
        // It can't go under who's going: nothing changes, and it isn't an error.
        let under = try await noahs.rsvp(.setCap(12, by: S.noah.id), on: roomier.snapshot, through: store, now: now)
        XCTAssertEqual(under.outcome, .unchanged)
        XCTAssertEqual(under.snapshot.plan.spotCap, 13)
    }

    // MARK: The host's answers

    func testTheHostSaysYesNotThisTimeAndTakesSomeoneOff() async throws {
        // Jo's birthday crawl: ask to join. Theo and Dev have asked.
        let store = local()
        let jos = center(store, as: S.jo), theos = center(store, as: S.theo), devs = center(store, as: S.dev)
        await jos.refresh()
        let mine = try XCTUnwrap(jos.open(S.birthdayId))
        XCTAssertEqual(mine.asked.map(\.person), [S.theo, S.dev])
        XCTAssertEqual(CrawlHostJoinContent(mine, now: now, rsvp: true).asked, "Someone's asked to join.")
        XCTAssertEqual(CrawlRosterContent(mine, now: now).groups.map(\.title), ["Asked", "Going"])

        let yes = try await jos.rsvp(.approve(personId: S.theo.id, by: S.jo.id), on: mine, through: store, now: now)
        XCTAssertEqual(yes.outcome, .going)
        XCTAssertEqual(yes.snapshot.people.last, S.theo)
        XCTAssertEqual(yes.snapshot.asked.map(\.person), [S.dev])
        let theoRead = await theos.open(try XCTUnwrap(S.birthday.link))
        XCTAssertEqual(theoRead?.mine?.status, .going)

        // Not this time. Dev's page reads exactly as it did (G8).
        let devBeforeRead = await devs.open(try XCTUnwrap(S.birthday.link))
        let devBefore = try XCTUnwrap(devBeforeRead)
        let no = try await jos.rsvp(.turnDown(personId: S.dev.id, by: S.jo.id), on: yes.snapshot, through: store, now: now)
        XCTAssertEqual(no.outcome, .done)
        XCTAssertEqual(no.snapshot.asked, [])
        XCTAssertNil(CrawlHostJoinContent(no.snapshot, now: now, rsvp: true).asked)
        let devAfterRead = await devs.open(try XCTUnwrap(S.birthday.link))
        let devAfter = try XCTUnwrap(devAfterRead)
        XCTAssertEqual(join(devAfter, as: S.dev), join(devBefore, as: S.dev), "a no is silent")
        XCTAssertEqual(join(devAfter, as: S.dev).answer, "Asked to join")

        // Taken off: quiet, and the link won't let them back on.
        let off = try await jos.rsvp(.takeOff(personId: S.theo.id, by: S.jo.id), on: no.snapshot, through: store, now: now)
        XCTAssertEqual(off.outcome, .done)
        XCTAssertFalse(off.snapshot.people.contains(S.theo))
        let theoAfterRead = await theos.open(try XCTUnwrap(S.birthday.link))
        let theoAfter = try XCTUnwrap(theoAfterRead)
        XCTAssertEqual(join(theoAfter, as: S.theo).quiet, "This crawl isn't open to join any more.")
        let back = try await theos.rsvp(ask(S.theo), on: theoAfter, through: store, now: now)
        XCTAssertEqual(back.outcome, .notOpen)
        XCTAssertEqual(back.snapshot, theoAfter)
    }

    // MARK: Shown at once, and put back

    func testAChangeShowsAtOnceAndGoesBackWhenTheStoreThrows() async throws {
        let store = local()
        let center = self.center(store, as: S.sam)
        await center.refresh()
        let mine = try XCTUnwrap(center.open(S.westVillageId))
        XCTAssertEqual(mine.mine?.status, .going)
        let list = center.crawls

        // Sam can't make it, and the store can't be reached.
        let gate = Gate()
        let now = self.now
        let leaving = Task { try await center.rsvp(.leave(personId: S.sam.id), on: mine, through: Held(gate: gate, inner: FailingCrawlStore()), now: now) }
        await arrived(at: gate)
        XCTAssertEqual(center.open(S.westVillageId)?.mine?.status, .left, "shown before the store has answered")
        XCTAssertEqual(center.open(S.westVillageId)?.people, [], "with what someone who's left may see")
        await gate.open()
        do {
            _ = try await leaving.value
            XCTFail("the store threw, and so should this")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable, "the error is the caller's to put into words")
        }
        XCTAssertEqual(center.crawls, list, "back to how it was")
        XCTAssertEqual(center.open(S.westVillageId), mine)
        let world = await store.world
        XCTAssertEqual(world, S.world(now: now), "and nothing was kept")
        XCTAssertEqual(CrawlRSVPCopy.failed, "Couldn't reach Lore. Try again.")
    }

    func testAJoinFromALinkIsListedAtOnceAndUnlistedWhenTheStoreThrows() async throws {
        let store = local()
        let center = self.center(store, as: S.ben)
        await center.refresh()
        XCTAssertEqual(center.crawls.map(\.plan.name), ["Juniper Room's Thursday Crawl"], "Ben is waiting for Juniper Room's")
        let read = await center.open(try XCTUnwrap(S.westVillage.link))
        let opened = try XCTUnwrap(read)

        let gate = Gate()
        let now = self.now
        let joining = Task { try await center.rsvp(.ask(S.ben, confirmed21: true, via: .app), on: opened,
                                                  through: Held(gate: gate, inner: FailingCrawlStore()), now: now) }
        await arrived(at: gate)
        XCTAssertEqual(center.crawls.map(\.plan.name), ["West Village Winter Crawl", "Juniper Room's Thursday Crawl"], "soonest first")
        XCTAssertEqual(center.open(S.westVillageId)?.mine?.status, .going)
        await gate.open()
        do {
            _ = try await joining.value
            XCTFail("the store threw, and so should this")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        XCTAssertEqual(center.crawls.map(\.plan.name), ["Juniper Room's Thursday Crawl"])

        // The same tap over a store that takes it: shown at once, and then it's the store's own reading.
        let open = Gate()
        let again = Task { try await center.rsvp(.ask(S.ben, confirmed21: true, via: .app), on: opened,
                                                through: Held(gate: open, inner: store), now: now) }
        await arrived(at: open)
        let shown = try XCTUnwrap(center.open(S.westVillageId))
        XCTAssertEqual(shown.mine?.status, .going)
        await open.open()
        let result = try await again.value
        XCTAssertEqual(result.outcome, .going)
        XCTAssertEqual(center.open(S.westVillageId), result.snapshot)
        XCTAssertEqual(shown.people, [S.ben], "shown first: only who Ben could see, which was nobody but himself")
        XCTAssertEqual(result.snapshot.people.count, 7, "the store's reading has everyone going")
        XCTAssertEqual(result.snapshot.people.last, S.ben)
    }

    func testARefusalIsAnOutcomeNotAnError() async throws {
        let store = local()
        let center = self.center(store, as: kit)
        let read = await center.open(try XCTUnwrap(S.westVillage.link))
        let opened = try XCTUnwrap(read)
        XCTAssertTrue(join(opened, as: kit).needs21, "the crawl asks, so the sheet comes first")
        // Without the tap: nothing changes anywhere.
        let refused = try await center.rsvp(ask(kit, yes: false), on: opened, through: store, now: now)
        XCTAssertEqual(refused.outcome, .needs21)
        XCTAssertEqual(refused.snapshot, opened)
        XCTAssertEqual(center.crawls, [])
        let world = await store.world
        XCTAssertEqual(world, S.world(now: now))
        XCTAssertNil(CrawlRSVPCopy.line(for: .needs21), "Not now says nothing")

        // Once the crawl has started the list is closed.
        let night = S.Moment.atStopTwo.date
        let late = LocalCrawlStore(world: S.world(now: night), now: { night })
        let lateCenter = self.center(late, as: S.ben)
        let lateRead = await lateCenter.open(try XCTUnwrap(S.westVillage.link))
        let lateOpened = try XCTUnwrap(lateRead)
        XCTAssertEqual(CrawlRSVPMount.join(lateOpened, now: night, rsvp: true, me: S.ben, ageBand: nil, movedUp: false).quiet,
                       "This crawl is under way.")
        let closed = try await lateCenter.rsvp(ask(S.ben), on: lateOpened, through: late, now: night)
        XCTAssertEqual(closed.outcome, .closed)
        XCTAssertEqual(closed.snapshot, lateOpened)
        XCTAssertEqual(CrawlRSVPCopy.line(for: .closed), "This crawl is under way.")
    }

    // MARK: The RSVP switch

    func testWithRSVPOffTheMountDrawsThePlainImIn() async throws {
        // Juniper Room's crawl is full and asks for 21 and over. With the switch off none of that is asked.
        let full = try seen(S.juniper, as: kit)
        let plain = join(full, as: kit, rsvp: false)
        XCTAssertEqual(plain.button, "I'm in")
        XCTAssertEqual(plain.tap, .joinPlainly)
        XCTAssertFalse(plain.needs21)
        XCTAssertNil(plain.room)
        XCTAssertNil(plain.line)
        XCTAssertNotNil(plain.whoSees, "who'll see is still said first")

        // The mount draws exactly that bar.
        let bar = added(CrawlJoinBar(content: plain, onTap: {}, onLeave: {}))
        XCTAssertGreaterThan(bar, 54, "a button, and who'll see")
        XCTAssertEqual(added(mount(full, as: kit, rsvp: false)), bar, accuracy: 0.5)
        // With it on, the same person reads the room, "Join the waitlist" and its line.
        let on = join(full, as: kit)
        XCTAssertEqual(on.button, "Join the waitlist")
        XCTAssertEqual(on.tap, .ask)
        XCTAssertTrue(on.needs21)
        XCTAssertEqual(added(mount(full, as: kit, rsvp: true)), added(CrawlJoinBar(content: on, onTap: {}, onLeave: {})), accuracy: 0.5)
        XCTAssertGreaterThan(added(mount(full, as: kit, rsvp: true)), bar + 30)

        // Someone going reads "You're in" either way.
        let sams = try seen(S.westVillage, as: S.sam)
        XCTAssertEqual(join(sams, as: S.sam, rsvp: false).answer, "You're in")
        XCTAssertEqual(join(sams, as: S.sam, rsvp: false).leave, "Can't make it")
        XCTAssertGreaterThan(added(mount(sams, as: S.sam, rsvp: false)), 54)

        // Off: nothing for the host, and nothing for nobody.
        let noahs = try seen(S.westVillage, as: S.noah)
        XCTAssertEqual(added(mount(noahs, as: S.noah, rsvp: false)), 0)
        XCTAssertEqual(added(mount(full, as: nil, rsvp: false)), 0)
        // On: the host has their own row, and nobody signed in reads the room and nothing to tap.
        XCTAssertGreaterThan(added(mount(noahs, as: S.noah, rsvp: true)), 44)
        XCTAssertGreaterThan(added(mount(full, as: nil, rsvp: true)), 10)
        XCTAssertLessThan(added(mount(full, as: nil, rsvp: true)), 40)

        // With the shipping flags the page's own mount is the plain one, and nobody's signed in: nothing at all.
        let shipping = CrawlRSVPMount(snapshot: full, center: center(FailingCrawlStore(), as: nil))
        XCTAssertFalse(shipping.rsvpOn)
        XCTAssertEqual(added(shipping), 0)

        // The plain yes goes on whatever the room: a crawl is joined like any night people can join.
        let store = local()
        let kits = center(store, as: kit)
        let joined = try await kits.rsvp(.joinPlainly(kit), on: full, through: store, now: now)
        XCTAssertEqual(joined.outcome, .going)
        XCTAssertEqual(joined.snapshot.mine?.status, .going)
        XCTAssertNil(joined.snapshot.mine?.confirmed21At, "nothing was asked, so nothing is kept")
        XCTAssertEqual(join(joined.snapshot, as: kit, rsvp: false).answer, "You're in")
    }

    // MARK: What the phone remembers

    func testThePhoneRemembersWhereYouStoodAndNothingElse() throws {
        let defaults = try suite()
        let places = CrawlSeenPlaces(defaults: defaults)
        XCTAssertNil(places.last(S.juniperId))
        let waiting = try seen(S.juniper, as: S.morgan)
        XCTAssertFalse(places.spotOpened(on: waiting), "never shown before: nothing to say")
        places.note(.waitlisted, for: S.juniperId.uppercased())
        XCTAssertEqual(places.last(S.juniperId), .waitlisted, "whatever the id's case")
        XCTAssertFalse(places.spotOpened(on: waiting), "still waiting")

        // Only a status by crawl is kept: no name, nobody else.
        let kept = try XCTUnwrap(defaults.dictionary(forKey: CrawlSeenPlaces.key) as? [String: String])
        XCTAssertEqual(kept, [S.juniperId.lowercased(): "waitlisted"])

        // Going after waiting: a spot opened. Going after anything else: it didn't.
        var going = waiting
        going.mine?.status = .going
        XCTAssertTrue(places.spotOpened(on: going))
        places.note(.asked, for: S.juniperId)
        XCTAssertFalse(places.spotOpened(on: going), "the host said yes: the page just says You're in")
        places.note(nil, for: S.juniperId)
        XCTAssertNil(places.last(S.juniperId))
        XCTAssertEqual(defaults.dictionary(forKey: CrawlSeenPlaces.key)?.count, 0)

        // One that remembers nothing (tests, screenshots, the Debug walk through).
        let none = CrawlSeenPlaces(defaults: nil)
        none.note(.waitlisted, for: S.juniperId)
        XCTAssertNil(none.last(S.juniperId))
        XCTAssertFalse(none.spotOpened(on: going))
    }

    func testSigningOutForgetsWhereYouStood() async throws {
        let defaults = try suite()
        let places = CrawlSeenPlaces(defaults: defaults)
        places.note(.waitlisted, for: S.juniperId)
        places.note(.going, for: S.westVillageId)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crawl-seen-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = self.now
        await CrawlServices.signedOut(store: LocalCrawlStore(world: S.world(now: now), now: { now }),
                                      file: CrawlWorldFile(url: folder.appendingPathComponent(CrawlWorldFile.name)), seen: places)
        XCTAssertNil(places.last(S.juniperId))
        XCTAssertNil(places.last(S.westVillageId))
        XCTAssertNil(defaults.object(forKey: CrawlSeenPlaces.key))
    }

    // MARK: The sheets' own rules

    func testTheRoomSheetsStepperKeepsToWhatTheRoomCanBe() {
        XCTAssertEqual(CrawlCapRules.start(cap: nil, going: 6), 12, "no limit yet: it opens on the usual")
        XCTAssertEqual(CrawlCapRules.start(cap: 8, going: 5), 8)
        XCTAssertEqual(CrawlCapRules.start(cap: nil, going: 20), 20, "never under who's going")
        XCTAssertEqual(CrawlCapRules.range(going: 6), 6...60)
        XCTAssertNil(CrawlCapRules.range(going: 61), "more going than a cap can hold: it's no limit")
        // It builds with room, with no limit, and with more going than any cap.
        for (cap, going) in [(Int?.some(12), 6), (nil, 6), (nil, 61)] {
            let sheet = CrawlCapSheet(cap: cap, going: going, onDone: { _ in })
            XCTAssertGreaterThan(size(sheet).height, 0, "\(String(describing: cap)), \(going)")
        }
    }
}
