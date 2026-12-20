import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The layout spruce-ups on screen: the big lowercase titles fit at every text size, the night
/// cards' ground, and the night page's "the details". Offline: made-up data only.
@MainActor
final class LayoutSpruceAppTests: XCTestCase {

    // MARK: Big titles

    /// Activity's row: 14 pt each side, Back and Search (44 pt each) beside the title.
    private let activityTitleRoom: CGFloat = 393 - 28 - 88 - 2 * Theme.spaceXS

    func testTitlesFitOnOneLineAtEveryTextSize() {
        for title in ["Activity", "Lists"] {
            for size in [DynamicTypeSize.xSmall, .large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
                let fit = XLLayoutProbe.fittingSize(SpruceScreenTitle(title: title), width: activityTitleRoom, size: size)
                XCTAssertLessThanOrEqual(fit.width, activityTitleRoom + 1, "\(title) at \(size) runs past its row")
                XCTAssertLessThan(fit.height, CGFloat(SpruceTitle.maxSize) * 1.8,
                                  "\(title) at \(size) broke onto a second line")
            }
        }
    }

    func testTitlesAreBiggerThanTheOldOnes() {
        let old = XLLayoutProbe.fittingSize(Text("Lists").font(Theme.display), width: 393, size: .large).height
        let new = XLLayoutProbe.fittingSize(SpruceScreenTitle(title: "Lists"), width: 393, size: .large).height
        XCTAssertGreaterThan(new, old * 1.3)
    }

    func testTitleGrowsWithTextSizeAndStopsAtTheCap() {
        XCTAssertEqual(SpruceScreenTitle.pointSize(scaled: 52), 52)
        XCTAssertEqual(SpruceScreenTitle.pointSize(scaled: 300), CGFloat(SpruceTitle.maxSize))
        let large = XLLayoutProbe.fittingSize(SpruceScreenTitle(title: "Lists"), width: 393, size: .large).height
        let xxxl = XLLayoutProbe.fittingSize(SpruceScreenTitle(title: "Lists"), width: 393, size: .xxxLarge).height
        XCTAssertGreaterThan(xxxl, large, "it follows Dynamic Type")
    }

    func testTitleUsesGelasio() {
        XCTAssertTrue(Facelift.FontName.isAvailable(Facelift.FontName.serifSemiBoldItalic))
    }

    // MARK: Night cards

    func testCardsDrawInDarkAndLight() {
        for scheme in [ColorScheme.light, .dark] {
            let view = Text("WV Holiday Bar Crawl").padding(16).spruceNightCard()
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            XCTAssertNotNil(renderer.uiImage, "\(scheme)")
        }
    }

    func testBleedPutsTheCardSixPointsFromTheEdge() {
        XCTAssertEqual(Theme.pageEdge - CGFloat(SpruceCard.bleed(containerEdge: Double(Theme.pageEdge))), 6)
        XCTAssertEqual(nightCardPadding, 16)
    }

    func testFeedCardFitsNearEdgeToEdgeAtEveryAccessibilitySize() {
        let width: CGFloat = 393 - 12
        let post = FeedPost(id: "0de00000-0000-4000-8000-000000000021", who: "maya", initials: "M", when: "8h",
                            dateLabel: "Dec 18", title: "WV Holiday Bar Crawl", person: "Jake and Sam", score: 9.6,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 0),
                                    FeedStop(name: "Bar Pisellino", category: .drinks, subtype: nil, highlight: true, repeatCount: 0)],
                            rankContext: "", comments: 0)
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let fit = XLLayoutProbe.fittingSize(FeedPostCard(post: .constant(post)), width: width, size: size)
            XCTAssertLessThanOrEqual(fit.width, width + 1, "\(size)")
        }
    }

    // MARK: The details

    func testDetailsAreTwoAcrossThenOneAtAccessibilitySizes() {
        XCTAssertEqual(NightDetailsBlock.columns(at: .large), 2)
        XCTAssertEqual(NightDetailsBlock.columns(at: .xxxLarge), 2)
        XCTAssertEqual(NightDetailsBlock.columns(at: .accessibility1), 1)
        XCTAssertEqual(NightDetailsBlock.columns(at: .accessibility5), 1)
    }

    func testDetailsReadInOrder() {
        let rows = NightDetail.Kind.allCases.prefix(5).map { NightDetail(kind: $0, answer: "x") }
        XCTAssertEqual(NightDetailsBlock.lines(rows, columns: 2).map { $0.map(\.kind) },
                       [[.when, .place], [.onlyStop, .firstStop], [.lastStop]])
        XCTAssertEqual(NightDetailsBlock.lines(rows, columns: 1).count, 5)
        XCTAssertEqual(NightDetailsBlock.lines([], columns: 2).count, 0)
        XCTAssertEqual(NightDetailsBlock.lines(rows, columns: 0).count, 5, "never zero columns")
    }

    #if DEBUG
    private func halloweenDetails() -> [NightDetail] {
        let db = NightPageShots.database
        let ev = db.evenings[NightPageShots.halloweenId]!
        let stops = ev.stopIds.compactMap { db.items[$0] }
            .sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
        return NightDetails.rows(date: ev.date, stops: stops.map {
            NightDetailStop(name: $0.name, area: $0.area, timeMinutes: $0.timeMinutes,
                            highlight: db.highlights.contains($0.id))
        }, locale: Locale(identifier: "en_US"))
    }

    func testHalloweenDetails() {
        XCTAssertEqual(halloweenDetails().map { "\($0.question) \($0.answer)" }, [
            "when? Sat, Oct 31", "where? East Village",
            "first stop? Lucien", "last stop? Joe's Pizza",
            "made the night? Insa", "how many stops? 4",
            "out at? 7:30 PM", "wrapped at? 2:30 AM",
        ])
    }

    func testDetailsFitAtEveryTextSize() {
        let rows = halloweenDetails()
        let width: CGFloat = 393 - 2 * Theme.pageEdge
        var last: CGFloat = 0
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility3, .accessibility5] {
            let fit = XLLayoutProbe.fittingSize(NightDetailsBlock(rows: rows), width: width, size: size)
            XCTAssertLessThanOrEqual(fit.width, width + 1, "\(size)")
            XCTAssertGreaterThan(fit.height, last, "\(size): it grows with the text instead of clipping")
            last = fit.height
        }
    }

    func testDetailsScreenScrollsToTheDetails() {
        XCTAssertEqual(NightPageShots.screen("night-page-details").fixture.scrollTo, NightPageAnchor.details)
        XCTAssertEqual(NightPageShots.screen("night-page-details-dark").fixture.scrollTo, NightPageAnchor.details)
        XCTAssertTrue(NightPageShots.screens.contains("night-page-details"))
    }
    #endif
}
