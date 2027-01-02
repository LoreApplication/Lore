import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 4's screens for the screenshot harness (`CrawlLiveShots`): the names are the plan's, each is
/// a dark screen or has a dark twin, each one builds and lays out at standard and at the biggest
/// text, and each stands on the minute of the night its name says. Offline: the made-up world on a
/// fixed clock.
@MainActor
final class CrawlLiveShotTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Shots = CrawlLiveShots

    private func content(_ name: String) -> CrawlLiveContent {
        let scene = Shots.scene(name)
        return CrawlLiveMount.content(Shots.seen(scene), now: scene.time, live: true)
    }

    /// Everything a person could read in one content.
    private func everyLine(_ c: CrawlLiveContent) -> [String] {
        var out = [c.card?.kicker, c.card?.title, c.card?.line, c.card?.here, c.checkIn, c.whoSees, c.late?.title, c.pill,
                   c.host?.start, c.host?.move, c.host?.moveLine, c.host?.moveSent, c.host?.arrive, c.host?.finish].compactMap { $0 }
        out += c.card?.late ?? []
        out += c.late?.choices.map(\.title) ?? []
        out += c.rows.flatMap { [$0.name, $0.detail, $0.mine].compactMap { $0 } }
        return out
    }

    // MARK: The names

    func testTheNamesAreThePlans() {
        XCTAssertEqual(Shots.names, ["crawl-live-before-dark", "crawl-live-stop-dark", "crawl-live-here-dark", "crawl-live-walking-dark",
                                     "crawl-live-move-dark", "crawl-live-late-dark", "crawl-live-host-dark", "crawl-live-last-dark",
                                     "crawl-live-pill-dark", "crawl-live-stop", "crawl-live-host"], "docs/universe/bar-crawls.md, Part 4")
    }

    func testTheNamesAreUnique() {
        XCTAssertEqual(Set(Shots.names).count, Shots.names.count)
        XCTAssertEqual(Set(CrawlShot.screens).count, CrawlShot.screens.count, "across every part's list")
        for name in Shots.names {
            XCTAssertTrue(name.hasPrefix("crawl-live"), name)
            XCTAssertFalse(CrawlPlanShots.names.contains(name), "\(name) is one of Part 2's")
            XCTAssertFalse(CrawlRSVPShots.names.contains(name), "\(name) is one of Part 3's")
            XCTAssertFalse(PlanShot.screens.contains(name), "\(name) is a plan's screen")
            XCTAssertFalse(name.contains("@"), "\(name): a page number isn't part of a name")
            XCTAssertEqual(name, name.lowercased())
        }
    }

    func testEachHasADarkTwinOrIsOne() {
        for name in Shots.names {
            XCTAssertTrue(CrawlShot.isDark(name) || Shots.names.contains(name + "-dark"), "\(name) has no dark twin")
        }
        XCTAssertEqual(Shots.names.filter { !CrawlShot.isDark($0) }, ["crawl-live-stop", "crawl-live-host"], "dark, plus two light")
        // A light screen is the same minute on the same phone as its dark twin.
        XCTAssertEqual(Shots.scene("crawl-live-stop"), Shots.scene("crawl-live-stop-dark"))
        XCTAssertEqual(Shots.scene("crawl-live-host"), Shots.scene("crawl-live-host-dark"))
    }

    func testTheHarnessTakesTheseNames() {
        for name in Shots.names { XCTAssertTrue(CrawlShot.screens.contains(name), name) }
        XCTAssertEqual(CrawlShot.screens, CrawlPlanShots.names + CrawlRSVPShots.names + Shots.names + CrawlRecapShots.names,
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

    func testEachScreenIsAMinuteOfTheSeedsFirstNight() {
        for name in Shots.names {
            let scene = Shots.scene(name)
            XCTAssertEqual(CrawlShot.ny.component(.day, from: scene.time), 16, "\(name): Saturday Jan 16 2027")
            XCTAssertTrue([S.noah, S.ava, S.maya].contains(scene.person), name)
            let snapshot = Shots.seen(scene)
            XCTAssertEqual(snapshot.plan.name, "West Village Winter Crawl")
            XCTAssertEqual(snapshot.mine?.status, .going, "\(name): the night is for people going")
            XCTAssertFalse(content(name).isEmpty, name)
        }
    }

    func testTheGuestsScreensShowTheStateTheirNameSays() throws {
        // crawl-live-stop: stop 2 of 4, and Maya hasn't tapped.
        let stop = content("crawl-live-stop-dark")
        XCTAssertEqual(stop.card?.kicker, "Stop 2 of 4")
        XCTAssertEqual(stop.card?.title, "Dante")
        XCTAssertEqual(stop.card?.line, "next Employees Only, 10:30 PM \u{00B7} about 6 min walk")
        XCTAssertEqual(stop.card?.here, "Noah, Ava and others are here")
        XCTAssertEqual(stop.checkIn, "I'm here")
        XCTAssertNotNil(stop.whoSees, "said before the first tap")
        XCTAssertEqual(stop.late?.title, "Running late")
        XCTAssertNil(stop.host)
        XCTAssertFalse(Shots.scene("crawl-live-stop-dark").lateOpen)

        // crawl-live-here: Ava tapped. No button, and her own row says so.
        let here = content("crawl-live-here-dark")
        XCTAssertNil(here.checkIn)
        XCTAssertEqual(here.card?.here, "You, Noah and others are here")
        XCTAssertEqual(here.rows.map(\.mine), ["You were here", "You're here", nil, nil])
        XCTAssertNil(here.late, "someone who's here isn't running late")

        // crawl-live-walking.
        let walking = content("crawl-live-walking-dark")
        XCTAssertEqual(walking.card?.kicker, "Heading to stop 2 of 4")
        XCTAssertEqual(walking.card?.line, "about 6 min walk \u{00B7} 9:15 PM")
        XCTAssertEqual(walking.rows.map(\.detail), [nil, "on the way", "10:30 PM", "11:45 PM"])

        // crawl-live-move: the host's word is across the top, a minute after he said it.
        let scene = Shots.scene("crawl-live-move-dark")
        XCTAssertTrue(scene.banner)
        let note = try XCTUnwrap(Shots.banner(scene))
        XCTAssertEqual(CrawlLiveCopy.moveBanner(note), "Heading to Dante. About 6 min walk.")
        XCTAssertTrue(note.isFor(scene.person.id))
        XCTAssertEqual(content("crawl-live-move-dark").card?.kicker, "Heading to stop 2 of 4")
        for other in Shots.names where other != "crawl-live-move-dark" { XCTAssertFalse(Shots.scene(other).banner, other) }

        // crawl-live-late: the two choices are showing, under what Sam said for himself.
        let late = content("crawl-live-late-dark")
        XCTAssertTrue(Shots.scene("crawl-live-late-dark").lateOpen)
        XCTAssertEqual(late.late?.choices.map(\.title), ["Meet you at Employees Only", "On my way"])
        XCTAssertEqual(late.late?.choices.map(\.isPicked), [false, false])
        XCTAssertEqual(late.card?.late, ["Sam will meet you at Employees Only."])

        // crawl-live-pill: over the tab bar, where the crawl is.
        let pill = Shots.scene("crawl-live-pill-dark")
        XCTAssertTrue(pill.pill)
        XCTAssertEqual(CrawlLivePillHost.pick(from: [Shots.seen(pill)], now: pill.time, live: true)?.text, "Stop 2 of 4 \u{00B7} Dante")
    }

    func testTheHostsScreensShowTheStateTheirNameSays() {
        // crawl-live-before: half an hour to go, and the host can start it.
        let before = content("crawl-live-before-dark")
        XCTAssertEqual(before.card?.kicker, "Starts at 8 PM")
        XCTAssertEqual(before.card?.title, "Bar Pisellino")
        XCTAssertEqual(before.card?.line, "The first of 4 bars.")
        XCTAssertEqual(before.host, CrawlLiveContent.Host(start: "Start the crawl"))
        XCTAssertEqual(before.rows, [], "no list and no button until it starts")
        XCTAssertNil(before.checkIn)
        XCTAssertNil(before.pill)

        // crawl-live-host: it's about time, so "Time to move" is the bright one.
        let host = content("crawl-live-host-dark")
        XCTAssertEqual(host.card?.kicker, "Stop 2 of 4")
        XCTAssertEqual(host.host?.move, "Time to move")
        XCTAssertEqual(host.host?.moveIsLit, true)
        XCTAssertEqual(host.host?.moveLine, "It's about time to head to Employees Only.")
        XCTAssertEqual(host.host?.arrive, "We're at Employees Only")
        XCTAssertNil(host.host?.finish)

        // crawl-live-last: the last stop, and the way to end the night.
        let last = content("crawl-live-last-dark")
        XCTAssertEqual(last.card?.kicker, "Stop 4 of 4")
        XCTAssertEqual(last.card?.title, "Smalls")
        XCTAssertEqual(last.card?.line, "The last stop.")
        XCTAssertEqual(last.card?.here, "You, Sam and Ava are here")
        XCTAssertEqual(last.host, CrawlLiveContent.Host(finish: "That's the night"))
    }

    func testNoScreenCountsPeopleOrMarksAnyoneLate() {
        for name in Shots.names {
            let c = content(name)
            // The only numbers are the crawl's own: which stop of how many, a time, a walk.
            for line in [c.card?.here].compactMap({ $0 }) + (c.card?.late ?? []) {
                XCTAssertNil(line.rangeOfCharacter(from: .decimalDigits), "\(name): \(line)")
            }
            let words = everyLine(c).filter { $0 != c.late?.title }.joined(separator: " | ").lowercased()
            for word in ["late", "behind", "missing", "hasn't", "isn't here", "hurry"] {
                XCTAssertFalse(words.contains(word), "\(name): \"\(word)\" in \(words)")
            }
        }
    }

    func testNothingAScreenDoesIsKept() async {
        let scene = Shots.scene("crawl-live-stop-dark")
        let mount = Shots.mount(scene)
        XCTAssertTrue(mount.liveOn, "the switch is passed in: the shipping flags stay off")
        XCTAssertFalse(CrawlSwitch.isOn(.live))
        XCTAssertTrue(mount.moves is RecordingCrawlMoves, "and no banner is put up anywhere else")
        do {
            _ = try await mount.center.live(.checkIn(personId: scene.person.id, stopId: "s2"), on: mount.snapshot,
                                            through: mount.store(), moves: mount.moves, now: scene.time)
            XCTFail("the shots' store takes nothing")
        } catch {
            XCTAssertEqual(error as? CrawlStoreError, .unavailable)
        }
        XCTAssertEqual(mount.center.crawls, [], "and nothing was listed")
    }
}
