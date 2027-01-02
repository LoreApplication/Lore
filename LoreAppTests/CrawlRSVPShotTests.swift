import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 3's screens for the screenshot harness (`CrawlRSVPShots`): the names are the plan's, each is
/// a dark screen or has a dark twin, each one builds and lays out at standard and at the biggest
/// text, and each stands on the state its name says. Offline: the made-up world on a fixed clock.
@MainActor
final class CrawlRSVPShotTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Shots = CrawlRSVPShots

    private let now = CrawlRSVPShots.now

    private func join(_ crawlId: String, as person: CrawlPerson, in world: CrawlWorld = CrawlRSVPShots.world,
                      movedUp: Bool = false) -> CrawlJoinContent {
        CrawlRSVPMount.join(Shots.seen(crawlId, as: person, in: world), now: now, rsvp: true, me: person, ageBand: nil, movedUp: movedUp)
    }

    private func everyLine(_ c: CrawlJoinContent) -> [String] {
        [c.room, c.button, c.answer, c.line, c.leave, c.whoSees, c.quiet].compactMap { $0 }
    }

    // MARK: The names

    func testTheNamesAreThePlans() {
        let plans = ["crawl-join-dark", "crawl-join-21-dark", "crawl-join-full-dark", "crawl-in-dark", "crawl-waiting-dark",
                     "crawl-waiting-next-dark", "crawl-moved-up-dark", "crawl-asked-dark", "crawl-roster-dark",
                     "crawl-roster-asked-dark", "crawl-cap-dark", "crawl-join", "crawl-roster"]
        XCTAssertEqual(Array(Shots.names.prefix(13)), plans, "docs/universe/bar-crawls.md, Part 3")
        // One more than the plan lists: the host's own row on the page, which none of the thirteen shows.
        XCTAssertEqual(Array(Shots.names.dropFirst(13)), ["crawl-host-row-dark"])
    }

    func testTheNamesAreUnique() {
        XCTAssertEqual(Set(Shots.names).count, Shots.names.count)
        XCTAssertEqual(Set(CrawlShot.screens).count, CrawlShot.screens.count, "across every part's list")
        for name in Shots.names {
            XCTAssertTrue(name.hasPrefix("crawl-"), name)
            XCTAssertFalse(CrawlPlanShots.names.contains(name), "\(name) is one of Part 2's")
            XCTAssertFalse(PlanShot.screens.contains(name), "\(name) is a plan's screen")
            XCTAssertFalse(name.contains("@"), "\(name): a page number isn't part of a name")
            XCTAssertEqual(name, name.lowercased())
        }
    }

    func testEachHasADarkTwinOrIsOne() {
        for name in Shots.names {
            XCTAssertTrue(CrawlShot.isDark(name) || Shots.names.contains(name + "-dark"), "\(name) has no dark twin")
        }
        XCTAssertEqual(Shots.names.filter { !CrawlShot.isDark($0) }, ["crawl-join", "crawl-roster"], "dark, plus two light")
    }

    func testTheHarnessTakesTheseNames() {
        for name in Shots.names { XCTAssertTrue(CrawlShot.screens.contains(name), name) }
        XCTAssertEqual(CrawlShot.screens, CrawlPlanShots.names + Shots.names + CrawlLiveShots.names + CrawlRecapShots.names,
                       "each part's list, in order")
    }

    // MARK: Each builds a view

    func testEachBuildsAView() {
        for name in Shots.names {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let scrolls = XLLayoutProbe.scrollViews(CrawlShot(name: name), size: size, settle: 0.05)
                XCTAssertFalse(scrolls.isEmpty, "\(name) at \(size) drew nothing to scroll")
                XCTAssertGreaterThan(scrolls.first?.contentHeight ?? 0, 100, "\(name) at \(size)")
                XCTAssertGreaterThan(scrolls.first?.frame.width ?? 0, 300, "\(name) at \(size)")
            }
        }
    }

    // MARK: What each one stands on

    func testTheJoinScreensShowTheStateTheirNameSays() {
        XCTAssertEqual(Shots.now, S.Moment.weekBefore.date)

        // crawl-join: a crawl with room, and someone who isn't on it.
        let open = join(S.westVillageId, as: S.ben, in: Shots.roomy)
        XCTAssertEqual(open.room, "Room for 12")
        XCTAssertEqual(open.button, "I'm in")
        XCTAssertTrue(open.needs21)
        XCTAssertEqual(open.whoSees, "People going see that you're in. The bars on the route see how many are coming, never who.")

        // crawl-join-full: a bar's crawl, full.
        let full = join(S.juniperId, as: Shots.kit)
        XCTAssertEqual(full.room, "Room for 12")
        XCTAssertEqual(full.button, "Join the waitlist")
        XCTAssertEqual(full.line, "If a spot opens, you're in.")

        // crawl-in.
        let going = join(S.westVillageId, as: S.sam, in: Shots.roomy)
        XCTAssertEqual(going.answer, "You're in")
        XCTAssertEqual(going.leave, "Can't make it")
        XCTAssertNil(going.button)
        XCTAssertNil(going.whoSees, "said before the first tap, not after")

        // crawl-waiting, and crawl-waiting-next: the place is words.
        XCTAssertEqual(join(S.juniperId, as: S.ben).answer, "You're on the waitlist")
        XCTAssertEqual(join(S.juniperId, as: S.morgan).answer, "You're next")
        XCTAssertEqual(join(S.juniperId, as: S.morgan).line, "If a spot opens, you're in.")

        // crawl-moved-up: Sam couldn't make it, and Morgan had waited longest.
        XCTAssertEqual(Shots.seen(S.juniperId, as: S.morgan, in: Shots.opened).mine?.status, .going)
        XCTAssertEqual(Shots.seen(S.juniperId, as: S.ben, in: Shots.opened).isNext, true)
        XCTAssertEqual(join(S.juniperId, as: S.morgan, in: Shots.opened, movedUp: true).answer, "A spot opened. You're in.")

        // crawl-asked.
        let asked = join(S.birthdayId, as: S.theo)
        XCTAssertEqual(asked.answer, "Asked to join")
        XCTAssertEqual(asked.line, "You're in once Jo says yes.")

        // Nothing a guest reads on any of them counts people: the one number is the room.
        for content in [open, full, going, asked, join(S.juniperId, as: S.ben), join(S.juniperId, as: S.morgan),
                        join(S.juniperId, as: S.morgan, in: Shots.opened, movedUp: true)] {
            let words = everyLine(content).filter { $0 != content.room }.joined(separator: " ")
            XCTAssertNil(words.rangeOfCharacter(from: .decimalDigits), words)
        }
    }

    func testTheHostsScreensShowTheStateTheirNameSays() {
        // crawl-roster: Noah's own crawl, full, with a line.
        let roster = CrawlRosterContent(Shots.seen(S.westVillageId, as: S.noah, in: Shots.full), now: now)
        XCTAssertEqual(roster.title, "Who's coming")
        XCTAssertEqual(roster.groups.map(\.title), ["Going", "Waitlist"], "no totals in the headers")
        XCTAssertEqual(roster.groups[0].rows.map(\.person.firstName), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"])
        XCTAssertEqual(roster.groups[1].rows.map(\.person), [S.jordan, S.nia])
        XCTAssertEqual(roster.groups[0].rows.map(\.canTakeOff), [false, true, true, true, true, true], "anyone but the host")
        XCTAssertNil(roster.headcount, "a person's own crawl: names, and no number")
        XCTAssertNil(roster.privacy)
        XCTAssertEqual(roster.fine, "Taking someone off is quiet. The link won't let them back on.")

        // crawl-roster-asked, and crawl-host-row: Jo's birthday crawl, with two waiting on an answer.
        let jos = Shots.seen(S.birthdayId, as: S.jo)
        let asked = CrawlRosterContent(jos, now: now)
        XCTAssertEqual(asked.groups.map(\.title), ["Asked", "Going"])
        XCTAssertEqual(asked.groups[0].rows.map(\.person), [S.theo, S.dev])
        XCTAssertTrue(asked.groups[0].rows.allSatisfy { $0.canAnswer && $0.canTakeOff })
        XCTAssertTrue(asked.groups[1].rows.allSatisfy { !$0.canAnswer })
        let row = CrawlHostJoinContent(jos, now: now, rsvp: true)
        XCTAssertEqual(row.roster, "Who's coming")
        XCTAssertEqual(row.room, "Room for 8")
        XCTAssertTrue(row.canSetRoom)
        XCTAssertEqual(row.asked, "Someone's asked to join.", "and never how many")

        // A bar's crawl, as whoever set it up: what the bar sees (`CrawlVisibility.organizerOfABarsCrawlSees`).
        let bars = CrawlRosterContent(Shots.seen(S.juniperId, as: S.noah), now: now)
        XCTAssertEqual(bars.groups.map(\.title), ["Going"], "never who's waiting")
        XCTAssertEqual(bars.groups[0].rows.map(\.person.firstName), ["Noah", "Sam", "Ava", "Jo", "Leo", "Maya"], "the friends they follow")
        XCTAssertEqual(bars.headcount, "12 are coming")
        XCTAssertNotNil(bars.privacy)
    }

    func testNothingAScreenDoesIsKept() async {
        let snapshot = Shots.seen(S.westVillageId, as: S.ben, in: Shots.roomy)
        let mount = Shots.mount(snapshot, as: S.ben)
        XCTAssertTrue(mount.rsvpOn, "the switch is passed in: the shipping flags stay off")
        XCTAssertNil(mount.seen.defaults)
        do {
            _ = try await mount.center.rsvp(.ask(S.ben, confirmed21: true, via: .app), on: snapshot, through: mount.store(), now: now)
            XCTFail("the shots' store takes nothing")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        XCTAssertEqual(mount.center.crawls, [], "and nothing was listed")
    }
}
