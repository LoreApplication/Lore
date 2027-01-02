import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 5's screens for the screenshot harness (`CrawlRecapShots`): the names are the plan's, each
/// is a dark screen or has a dark twin, each one builds and lays out at standard and at the biggest
/// text, and each stands on the morning after the seed's first crawl and shows what its name says.
/// Offline: the made-up world on a fixed clock, and drawn tiles for photos.
@MainActor
final class CrawlRecapShotTests: XCTestCase {

    private typealias S = CrawlSeed
    private typealias Shots = CrawlRecapShots

    private func content(_ name: String) throws -> CrawlRecapContent {
        let scene = Shots.scene(name)
        return CrawlRecapMount.content(try XCTUnwrap(Shots.recap(scene), name), logIsFilled: true)
    }

    /// Everything a person could read in one content.
    private func everyLine(_ c: CrawlRecapContent) -> [String] {
        var out = [c.ask, c.favoriteAsk, c.mine, c.favorite, c.logLine, c.rollEmpty, c.add, c.rollFull, c.whoSees, c.share].compactMap { $0 }
        out += c.guts.map(\.title) + c.stopChoices.map(\.name) + c.sides.map(\.text)
        out += c.sections.map(\.title) + c.tiles.flatMap { [$0.credit, $0.spoken, $0.note].compactMap { $0 } }
        return out
    }

    // MARK: The names

    func testTheNamesAreThePlans() {
        XCTAssertEqual(Shots.names, ["crawl-morning-log-dark", "crawl-recap-ask-dark", "crawl-recap-dark", "crawl-recap-takes-dark",
                                     "crawl-recap-roll-dark", "crawl-recap-roll-empty-dark", "crawl-recap-photo-dark",
                                     "crawl-recap-card-dark", "crawl-recap", "crawl-recap-card"], "docs/universe/bar-crawls.md, Part 5")
    }

    func testTheNamesAreUnique() {
        XCTAssertEqual(Set(Shots.names).count, Shots.names.count)
        XCTAssertEqual(Set(CrawlShot.screens).count, CrawlShot.screens.count, "across every part's list")
        for name in Shots.names {
            XCTAssertTrue(name.hasPrefix("crawl-recap") || name.hasPrefix("crawl-morning"), name)
            XCTAssertFalse(CrawlPlanShots.names.contains(name), "\(name) is one of Part 2's")
            XCTAssertFalse(CrawlRSVPShots.names.contains(name), "\(name) is one of Part 3's")
            XCTAssertFalse(CrawlLiveShots.names.contains(name), "\(name) is one of Part 4's")
            XCTAssertFalse(PlanShot.screens.contains(name), "\(name) is a plan's screen")
            XCTAssertFalse(name.contains("@"), "\(name): a page number isn't part of a name")
            XCTAssertEqual(name, name.lowercased())
        }
    }

    func testEachHasADarkTwinOrIsOne() {
        for name in Shots.names {
            XCTAssertTrue(CrawlShot.isDark(name) || Shots.names.contains(name + "-dark"), "\(name) has no dark twin")
        }
        XCTAssertEqual(Shots.names.filter { !CrawlShot.isDark($0) }, ["crawl-recap", "crawl-recap-card"], "dark, plus two light")
        // A light screen is the same morning on the same phone as its dark twin.
        XCTAssertEqual(Shots.scene("crawl-recap"), Shots.scene("crawl-recap-dark"))
        XCTAssertEqual(Shots.scene("crawl-recap-card"), Shots.scene("crawl-recap-card-dark"))
    }

    func testTheHarnessTakesTheseNames() {
        for name in Shots.names { XCTAssertTrue(CrawlShot.screens.contains(name), name) }
        XCTAssertEqual(CrawlShot.screens, CrawlPlanShots.names + CrawlRSVPShots.names + CrawlLiveShots.names + Shots.names,
                       "each part's list, in order")
    }

    // MARK: Each builds a view

    func testEachPageBuildsAView() {
        for name in Shots.names where Shots.scene(name).kind == .page {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let scrolls = XLLayoutProbe.scrollViews(CrawlShot(name: name), size: size, settle: 0.05)
                XCTAssertFalse(scrolls.isEmpty, "\(name) at \(size) drew nothing to scroll")
                XCTAssertGreaterThan(scrolls.first?.contentHeight ?? 0, 200, "\(name) at \(size)")
                XCTAssertGreaterThan(scrolls.first?.frame.width ?? 0, 300, "\(name) at \(size)")
            }
        }
    }

    func testTheBiggestTextMakesThePagesTallerNotCut() {
        for name in ["crawl-recap-dark", "crawl-recap-takes-dark", "crawl-recap-ask-dark", "crawl-recap-roll-dark"] {
            let standard = XLLayoutProbe.scrollViews(CrawlShot(name: name), size: .large, settle: 0.05).first?.contentHeight ?? 0
            let biggest = XLLayoutProbe.scrollViews(CrawlShot(name: name), size: .accessibility3, settle: 0.05).first?.contentHeight ?? 0
            XCTAssertGreaterThan(biggest, standard, name)
        }
    }

    /// The log, the pager and the card aren't the crawl's page. Each is laid out in a phone-sized
    /// window at both sizes; the log's own page scrolls, and the card is drawn whole.
    func testTheLogThePhotoAndTheCardBuildToo() {
        for name in Shots.names where Shots.scene(name).kind != .page {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let scrolls = XLLayoutProbe.scrollViews(CrawlShot(name: name), size: size, settle: 0.05)
                if Shots.scene(name).kind == .log { XCTAssertFalse(scrolls.isEmpty, "\(name) at \(size) drew nothing to scroll") }
            }
        }
        XCTAssertEqual(Shots.names.filter { Shots.scene($0).kind != .page },
                       ["crawl-morning-log-dark", "crawl-recap-photo-dark", "crawl-recap-card-dark", "crawl-recap-card"])
        // The card is the same size at any text size: it's a picture.
        let scene = Shots.scene("crawl-recap-card-dark")
        if let recap = Shots.recap(scene) {
            let card = CrawlRecapCardView(card: CrawlRecapCardContent(recap), look: recap.plan.look)
            XCTAssertEqual(XLLayoutProbe.fittingSize(card, width: 393, size: .large), CrawlRecapCardView.size)
            XCTAssertEqual(XLLayoutProbe.fittingSize(card, width: 393, size: .accessibility3), CrawlRecapCardView.size)
        } else {
            XCTFail("no recap to draw the card from")
        }
    }

    // MARK: What each one stands on

    func testEachScreenIsTheMorningAfterTheSeedsFirstNight() throws {
        XCTAssertEqual(Shots.morning, S.Moment.morningAfter.date)
        XCTAssertEqual(CrawlShot.ny.component(.day, from: Shots.morning), 17, "Sunday Jan 17 2027")
        for name in Shots.names {
            let scene = Shots.scene(name)
            XCTAssertTrue([S.noah, S.sam, S.maya].contains(scene.person), name)
            let snapshot = Shots.seen(scene)
            XCTAssertEqual(snapshot.plan.name, "West Village Winter Crawl")
            XCTAssertEqual(snapshot.mine?.status, .going, "\(name): the morning after is for people who went")
            XCTAssertNotNil(Shots.recap(scene), name)
        }
    }

    func testTheLogOpensWithSamsThreeBars() throws {
        let scene = Shots.scene("crawl-morning-log-dark")
        XCTAssertEqual(scene.kind, .log)
        XCTAssertEqual(scene.person, S.sam)
        let flow = Shots.log(scene)
        XCTAssertEqual(flow.title, "West Village Winter Crawl")
        XCTAssertEqual(flow.date, "2027-01-16")
        XCTAssertEqual(flow.stops.map(\.name), ["Bar Pisellino", "Employees Only", "Smalls"])
        XCTAssertTrue(flow.nightOnly)
        XCTAssertEqual(flow.tagged, [], "nobody is tagged")
        XCTAssertEqual(flow.phase, "log")
    }

    func testTheRecapScreensShowTheStateTheirNameSays() throws {
        // crawl-recap-ask: Maya went and hasn't said.
        let ask = try content("crawl-recap-ask-dark")
        XCTAssertEqual(ask.ask, "How was the crawl?")
        XCTAssertNil(ask.mine)
        XCTAssertEqual(ask.guts.map(\.title), ["Loved", "Fine", "Meh"])
        XCTAssertFalse(ask.guts.contains(where: \.isPicked))
        XCTAssertEqual(Shots.scene("crawl-recap-ask-dark").parts, [.takes])

        // crawl-recap-takes: Sam's own, and everyone else's side.
        let takes = try content("crawl-recap-takes-dark")
        XCTAssertNil(takes.ask)
        XCTAssertEqual(takes.mine, "You loved it. Favorite: Smalls")
        XCTAssertEqual(takes.sides.map(\.text), ["Noah loved it. Favorite: Dante", "Ava added their side. Favorite: Dante", "Jo added their side."])
        XCTAssertEqual(takes.favorite, "Dante")
        XCTAssertEqual(takes.logLine, CrawlRecapCopy.logWaiting)

        // crawl-recap: the whole of it, on the host's phone.
        let whole = try content("crawl-recap-dark")
        XCTAssertEqual(whole.mine, "You loved it. Favorite: Dante")
        XCTAssertEqual(whole.sides.map(\.person), [S.sam, S.ava, S.jo])
        XCTAssertEqual(whole.tiles.count, 6)
        XCTAssertEqual(whole.share, "Share the recap")
        XCTAssertEqual(Shots.scene("crawl-recap-dark").parts, Set(CrawlRecapView.Part.allCases))

        // crawl-recap-roll: six photos by stop, drawn, not photographs.
        let roll = try content("crawl-recap-roll-dark")
        XCTAssertEqual(roll.sections.map(\.title), ["Bar Pisellino", "Dante", "Employees Only", "Smalls", "Along the way"])
        XCTAssertEqual(roll.sections.map(\.number), [1, 2, 3, 4, nil])
        XCTAssertEqual(roll.sections.map(\.tiles.count), [2, 1, 1, 1, 1])
        XCTAssertTrue(roll.tiles.allSatisfy { !CrawlPhotoFiles.isFile($0.ref) }, "drawn tiles, no files")
        XCTAssertNil(roll.rollEmpty)
        XCTAssertEqual(roll.add, "Add yours")

        // crawl-recap-roll-empty: nobody has added one.
        let empty = try content("crawl-recap-roll-empty-dark")
        XCTAssertEqual(empty.tiles, [])
        XCTAssertEqual(empty.rollEmpty, "No photos yet.")
        XCTAssertEqual(empty.add, "Add yours")
    }

    func testThePagerOpensOnSomeoneElsesPhotoWithTheHostsWayToHideIt() throws {
        let scene = Shots.scene("crawl-recap-photo-dark")
        XCTAssertEqual(scene.kind, .photo)
        XCTAssertEqual(scene.person, S.noah, "the host")
        let content = try content("crawl-recap-photo-dark")
        let shown = try XCTUnwrap(content.tiles.first { $0.id == Shots.shownPhoto(content) })
        XCTAssertFalse(shown.isMine)
        XCTAssertTrue(shown.canHide)
        XCTAssertNil(shown.note)
    }

    func testTheCardIsTheCrawlsOwn() throws {
        let scene = Shots.scene("crawl-recap-card-dark")
        XCTAssertEqual(scene.kind, .card)
        let card = CrawlRecapCardContent(try XCTUnwrap(Shots.recap(scene)))
        XCTAssertEqual(card.title, "West Village Winter Crawl")
        XCTAssertEqual(card.day, "Saturday, January 16")
        XCTAssertEqual(card.stops.map(\.name), ["Bar Pisellino", "Dante", "Employees Only", "Smalls"])
        XCTAssertEqual(card.stops.map(\.number), [1, 2, 3, 4])
        XCTAssertEqual(card.stops.filter(\.isFavorite).map(\.name), ["Dante"])
        XCTAssertEqual(card.favorite, "Favorite: Dante")
        XCTAssertEqual(card.mark, "Lore")
    }

    // MARK: What none of them says

    func testNoScreenCountsPeopleOrSaysAnyonesFineOrMeh() throws {
        for name in Shots.names where Shots.scene(name).kind != .log {
            let content = try content(name)
            // The three choices are the viewer's own to tap; your own take is read back to you.
            let others = everyLine(content).filter { !content.guts.map(\.title).contains($0) && $0 != content.mine }
            for line in others {
                XCTAssertFalse(line.localizedCaseInsensitiveContains("meh"), "\(name): \(line)")
                XCTAssertFalse(line.localizedCaseInsensitiveContains(" fine"), "\(name): \(line)")
                for word in ["people", "guests", "photos each", "%", "score", "rank", "streak", "missed", "everyone else"] {
                    if line == content.rollFull || line == content.whoSees || line == content.rollEmpty { continue }
                    XCTAssertFalse(line.localizedCaseInsensitiveContains(word), "\(name): \(line)")
                }
            }
        }
    }
}
