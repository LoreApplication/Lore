import SwiftUI
import XCTest
import LoreCore
@testable import LoreApp

/// Part 2's screens for the screenshot harness (`CrawlPlanShots`): the names are the plan's, each is
/// a dark screen or has a dark twin, and each one builds and lays out at standard and at the biggest
/// text. Offline: the made-up world on a fixed clock, the sketch in place of the map.
@MainActor
final class CrawlPlanShotTests: XCTestCase {

    private typealias S = CrawlSeed

    private func size<V: View>(_ view: V) -> CGSize { XLLayoutProbe.fittingSize(view, width: 393, size: .large) }

    /// The height a view adds to a column that already has a line in it (`CrawlHooksAppTests.added`).
    private func added<V: View>(_ view: V) -> CGFloat {
        let line = Text("Plan a night").padding(20)
        return size(VStack(spacing: 0) { line; view }).height - size(VStack(spacing: 0) { line }).height
    }

    // MARK: The names

    func testTheNamesAreThePlans() {
        XCTAssertEqual(Set(CrawlPlanShots.names), [
            "crawl-row-dark", "crawl-make-empty-dark", "crawl-make-dark", "crawl-make-eight-dark", "crawl-make-problem-dark",
            "crawl-stop-dark", "crawl-host-pick-dark", "crawl-page-dark", "crawl-page-hosted-dark", "crawl-page-owner-dark",
            "crawl-make", "crawl-page",
        ], "docs/universe/bar-crawls.md, Part 2")
        XCTAssertEqual(CrawlPlanShots.names.count, 12)
    }

    func testTheNamesAreUnique() {
        XCTAssertEqual(Set(CrawlPlanShots.names).count, CrawlPlanShots.names.count)
        XCTAssertEqual(Set(CrawlShot.screens).count, CrawlShot.screens.count, "across every part's list")
        for name in CrawlPlanShots.names {
            XCTAssertTrue(name.hasPrefix("crawl-"), name)
            XCTAssertFalse(PlanShot.screens.contains(name), "\(name) is a plan's screen")
            XCTAssertFalse(name.contains("@"), "\(name): a page number isn't part of a name")
            XCTAssertEqual(name, name.lowercased())
        }
    }

    func testEachHasADarkTwinOrIsOne() {
        for name in CrawlPlanShots.names {
            XCTAssertTrue(CrawlShot.isDark(name) || CrawlPlanShots.names.contains(name + "-dark"), "\(name) has no dark twin")
        }
        XCTAssertEqual(CrawlPlanShots.names.filter { !CrawlShot.isDark($0) }, ["crawl-make", "crawl-page"], "dark, plus two light")
    }

    func testTheHarnessTakesTheseNamesAndNoOthers() {
        for name in CrawlPlanShots.names { XCTAssertTrue(CrawlShot.screens.contains(name), name) }
        XCTAssertFalse(CrawlShot.screens.contains("crawl-nothing"))
        XCTAssertFalse(CrawlShot.screens.contains("plan-make-dark"))
        XCTAssertEqual(added(CrawlShot(name: "crawl-nothing")), 0, "a name that isn't a crawl screen draws nothing")
    }

    // MARK: Each builds a view

    func testEachBuildsAView() {
        for name in CrawlPlanShots.names {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let scrolls = XLLayoutProbe.scrollViews(CrawlShot(name: name), size: size, settle: 0.05)
                XCTAssertFalse(scrolls.isEmpty, "\(name) at \(size) drew nothing to scroll")
                XCTAssertGreaterThan(scrolls.first?.contentHeight ?? 0, 100, "\(name) at \(size)")
                XCTAssertGreaterThan(scrolls.first?.frame.width ?? 0, 300, "\(name) at \(size)")
            }
        }
    }

    // MARK: What they draw from

    func testTheShotsStandOnTheSeedAWeekBefore() {
        XCTAssertEqual(CrawlPlanShots.now, S.Moment.weekBefore.date)
        XCTAssertEqual(CrawlPlanShots.yours.map(\.plan.name),
                       ["West Village Winter Crawl", "Juniper Room's Thursday Crawl", "Jo's Birthday Crawl", "East Village, All Eight"])
        XCTAssertEqual(CrawlPlanShots.yours.map(\.isHost), [true, true, false, true])
        XCTAssertEqual(CrawlPlanShots.seen(S.westVillage, as: S.sam).isHost, false)
        XCTAssertEqual(CrawlPlanShots.seen(S.juniper, as: S.sam).people, [S.noah, S.sam, S.ava], "friends only, on a bar's crawl")
    }

    func testTheDraftsTheMakerScreensOpenOn() {
        let ny = S.calendar
        let made = CrawlPlanShots.westVillage
        XCTAssertEqual(made.problems(legs: made.legs, going: 1), [])
        XCTAssertEqual(made.lines().map(\.time), ["8 PM", "8:51 PM", "9:42 PM", "10:35 PM"])
        XCTAssertEqual(made.distance, "0.9 miles on foot")
        XCTAssertEqual(made.title(calendar: ny), "West Village Winter Crawl")

        let eight = CrawlPlanShots.eight
        XCTAssertTrue(eight.isFull)
        XCTAssertEqual(eight.problems(legs: eight.legs, going: 1), [])
        XCTAssertEqual(eight.distance, "1.6 miles on foot")

        let tight = CrawlPlanShots.tooTight
        XCTAssertEqual(tight.problems(legs: tight.legs, going: 1), [.notEnoughTimeToWalk(stopId: "s3", walkMinutes: 6)])
        XCTAssertEqual(CrawlPlanShots.model(tight).standingProblem,
                       "Employees Only is a 6 minute walk from the bar before it. Give it a little longer.")
        XCTAssertEqual(CrawlPlanShots.model(tight).troubled, ["s3"])

        let hosted = CrawlPlanShots.hosted
        XCTAssertEqual(hosted.host, .bar(S.juniperRoom))
        XCTAssertEqual(hosted.lines().map(\.mark), ["Host", "Partner", "Partner, asked", nil, nil])
        XCTAssertEqual(CrawlStopSheet.Partner(stop: hosted.stops[2], venue: S.halfMoonSocial), .asked)
        XCTAssertEqual(CrawlPlanShots.model(made).hostChoices, [.person(S.noah), .bar(S.juniperRoom)])
    }

    func testNothingAScreenDoesIsKept() async {
        let model = CrawlPlanShots.model(CrawlPlanShots.westVillage)
        let saved = await model.save()
        XCTAssertNil(saved, "the shots' store takes nothing")
        XCTAssertEqual(model.line, "Couldn't save the crawl. Try again.")
        XCTAssertEqual(model.center.crawls, [], "and nothing was listed")
        XCTAssertEqual(model.draft, CrawlPlanShots.westVillage, "the draft is as it was")
    }

    // MARK: The pieces on their own

    func testTheExploreRows() {
        let none = CrawlExploreRows(crawls: [], canMake: false, showsHosts: false, onOpen: { _ in })
        XCTAssertEqual(added(none), 0, "no crawls and nobody to make one: nothing at all")
        let make = added(CrawlExploreRows(crawls: [], canMake: true, showsHosts: false, onOpen: { _ in }))
        XCTAssertGreaterThan(make, 60, "one row: Plan a crawl")
        XCTAssertLessThan(make, 140, "and no header over it with no crawls")
        let yours = added(CrawlExploreRows(crawls: CrawlPlanShots.yours, canMake: true, showsHosts: false, onOpen: { _ in }))
        XCTAssertGreaterThan(yours, make + 4 * 70, "a row for each of your crawls, and the header")
        // With the shipping flags the section Explore holds is still nothing.
        XCTAssertEqual(added(CrawlExploreSection()), 0)
        XCTAssertEqual(added(CrawlExploreSection(isOn: false)), 0)
    }

    func testTheStopSheetsPartnerSwitch() {
        let draft = CrawlPlanShots.hosted
        XCTAssertNil(CrawlStopSheet.Partner(stop: draft.stops[3], venue: nil), "no bar Lore knows here: no switch")
        XCTAssertEqual(CrawlStopSheet.Partner(stop: draft.stops[3], venue: S.velvetAnchor), .off)
        XCTAssertEqual(CrawlStopSheet.Partner(stop: draft.stops[1], venue: S.theLantern), .confirmed)
        XCTAssertEqual(CrawlStopSheet.Partner(stop: draft.stops[1], venue: nil), .confirmed, "one that's there stays there to turn off")
        XCTAssertFalse(CrawlStopSheet.Partner.off.isOn)
        XCTAssertTrue(CrawlStopSheet.Partner.asked.isOn)
        XCTAssertTrue(CrawlStopSheet.Partner.confirmed.isOn)
        XCTAssertEqual(CrawlStopSheet.Partner.off.line, CrawlCopy.partnerLine)
        XCTAssertEqual(CrawlStopSheet.Partner.asked.line, "Asked. It shows as a partner once the bar says yes.")
        XCTAssertEqual(CrawlStopSheet.Partner.confirmed.line, "The bar said yes.")
    }

    func testThePinsKeepClearOfTheButtons() {
        let size = CGSize(width: 393, height: 375)
        for plan in [S.westVillage, S.juniper, S.birthday, S.eightStop] {
            let points = CrawlRouteSketch.points(for: plan.stops)
            // With no margins a pin is where the sketch puts it.
            for p in points {
                let at = CrawlRouteSketchView.spot(p, in: size)
                XCTAssertEqual(at.x, p.x * size.width, accuracy: 0.001)
                XCTAssertEqual(at.y, p.y * size.height, accuracy: 0.001)
            }
            // Under a bar of buttons and over a card, every pin is whole in the room between.
            let margins = EdgeInsets(top: 121, leading: 0, bottom: 44, trailing: 0)
            let spots = points.map { CrawlRouteSketchView.spot($0, in: size, margins: margins) }
            for at in spots {
                XCTAssertGreaterThanOrEqual(at.y - 15, 121 - 0.001, plan.name)
                XCTAssertLessThanOrEqual(at.y + 15, size.height - 44 + 0.001, plan.name)
                XCTAssertGreaterThanOrEqual(at.x - 15, 0, plan.name)
                XCTAssertLessThanOrEqual(at.x + 15, size.width, plan.name)
            }
            // The route keeps its shape: what was left of, or above, another pin still is.
            for (a, b) in zip(points, points.dropFirst()) {
                let A = CrawlRouteSketchView.spot(a, in: size, margins: margins), B = CrawlRouteSketchView.spot(b, in: size, margins: margins)
                if a.x < b.x { XCTAssertLessThan(A.x, B.x, plan.name) }
                if a.y < b.y { XCTAssertLessThan(A.y, B.y, plan.name) }
            }
        }
        // Margins with no room between them put the pins on one line, never outside the picture.
        let none = CrawlRouteSketchView.spot(CrawlRouteSketch.points(for: S.westVillage.stops)[1], in: CGSize(width: 393, height: 100),
                                             margins: EdgeInsets(top: 90, leading: 0, bottom: 60, trailing: 0))
        XCTAssertEqual(none.y, 105, accuracy: 0.001)
    }

    func testTheRouteIsSketchedNotMapped() {
        // The sketch draws, and takes the room it's given.
        let sketch = CrawlRouteSketchView(stops: S.westVillage.stops, look: .midnight).frame(width: 393, height: 300)
        XCTAssertEqual(size(sketch), CGSize(width: 393, height: 300))
        let map = CrawlRouteMapView(stops: S.westVillage.stops, legs: S.westVillage.legs, sketch: true).frame(width: 393, height: 300)
        XCTAssertEqual(size(map), CGSize(width: 393, height: 300))
        // With no stops, or a stop with no spot, there's nothing to map: the sketch, whatever was asked for.
        let empty = CrawlRouteMapView(stops: [], legs: [], sketch: false).frame(width: 393, height: 200)
        XCTAssertEqual(size(empty), CGSize(width: 393, height: 200))
        XCTAssertEqual(CrawlRouteSketch.points(for: S.westVillage.stops).map(\.number), [1, 2, 3, 4], "the pins carry the rows' numbers")
    }
}
