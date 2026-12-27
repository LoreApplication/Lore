import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Regression tests for the Dec 19 screenshot audit of PR 335: the share card and its editor, the
/// last screen of the add flow, past-nights import and the Lists tab.
@MainActor
final class Audit335ShareTests: XCTestCase {

    // MARK: The ticket counts everyone who was there

    private func cardData(person: String) -> ShareCardData {
        ShareCardData(title: "WV Holiday Bar Crawl", person: person, score: 9.1, dateLabel: "Dec 12, 2026",
                      venues: [("Dante", .drinks, 21 * 60 + 15)], photoURLs: [])
    }

    /// The ticket always said "Admit two", whoever was there.
    func testTheTicketMatchesTheParty() {
        XCTAssertEqual(cardData(person: "").admitLine, "Admit one")
        XCTAssertEqual(cardData(person: "Sam").admitLine, "Admit two")
        XCTAssertEqual(cardData(person: "Sam and Maya").admitLine, "Admit three")
    }

    /// Every wording fits the ticket on one line at its full size, so the line never shrinks or
    /// wraps in any layout (the ticket is the same size in all of them).
    func testEveryAdmitLineFitsTheTicket() {
        for party in 1...13 {
            let line = Text(shareAdmitLine(partySize: party)).font(ScoreTicket.admitFont).fixedSize()
            let width = XLLayoutProbe.fittingSize(line, width: 1_000, size: .large).width
            XCTAssertGreaterThan(width, 10)
            XCTAssertLessThanOrEqual(width, ScoreTicket.stubWidth, "party of \(party)")
        }
    }

    // MARK: The card

    /// The main photo's tape covered the end of "with Sam and Maya" at the bottom of the header.
    func testTheMainTapeStartsBelowTheHeader() throws {
        for layout in [CardLayout.single, .pair, .trio, .quad] {
            let main = try XCTUnwrap(ShareCardView.specs(layout).main, "\(layout)")
            XCTAssertGreaterThanOrEqual(main.y + ShareCardView.mainTapeY, ShareCardView.headerFrame.maxY, "\(layout)")
        }
    }

    // MARK: The editor

    /// "★" ended one line and "Main" started the next.
    func testTheStarStaysWithItsWord() {
        XCTAssertEqual(ShareCardEditor.mainAfterStar, "\u{00A0}Main")
    }

    /// The marks grow with the text, up to what their circle and the 76 pt tile have room for.
    func testBadgesAndChevronsGrowWithTheText() {
        XCTAssertEqual(ShareCardEditor.chevronSize(scale: 1), 12)
        XCTAssertEqual(ShareCardEditor.badgeSize(scale: 1), 20)
        XCTAssertGreaterThan(ShareCardEditor.chevronSize(scale: 1.5), 12)
        XCTAssertGreaterThan(ShareCardEditor.badgeSize(scale: 1.4), 20)
        XCTAssertLessThan(ShareCardEditor.chevronSize(scale: 4), ShareCardEditor.maxMoveButtonSize / 2)
        XCTAssertLessThan(ShareCardEditor.badgeSize(scale: 4), ShareCardEditor.tileWidth / 2)
    }

    /// "Dante" was set bigger than "Employees Only" beside it.
    func testCaptionsInOneStripShareASize() {
        let strip = ["Dante", "Bar Pisellino", "Employees Only"]
        for size in [DynamicTypeSize.large, .accessibility3] {
            let sizes = strip.map { ShareCardEditor.tileCaptionPointSize($0, beside: strip, at: size) }
            // UIKit measures the same word a hair differently from one call to the next (about 1e-9 pt).
            XCTAssertEqual(try XCTUnwrap(sizes.min()), try XCTUnwrap(sizes.max()), accuracy: 0.001, "\(size): \(sizes)")
            XCTAssertGreaterThanOrEqual(sizes[0], 10.5, "\(size)")
        }
    }

    // MARK: Import

    /// The map zooms in as far as it can with every photo pin whole: stops a block apart covered
    /// each other.
    func testTheImportMapIsTightAndKeepsItsPinsWhole() {
        for height in [ImportCardView.mapHeight, ImportCardView.mapHeightXL] {
            let spread = ImportPhotoMap.spread(height: height)
            XCTAssertLessThan(spread, 2.2, "closer in than before at \(height)")
            let margin = Double(height) * (1 - 1 / spread) / 2
            XCTAssertGreaterThanOrEqual(margin, Double(ImportMapPinView.side) / 2, "a pin at the edge at \(height)")
        }
    }

    // MARK: Lists

    /// The "Top bars" chip covered the pins at large text. The chips are on the panel now, at every
    /// size: they wrap inside it instead of running past its edge.
    func testTheCategoryChipsStayInsideThePanel() {
        let room = 375 - 2 * ListsHomeView.cardEdge - 2 * ListsMenuPanel.inset
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            for kind in ListShelfKind.allCases {
                let fit = XLLayoutProbe.fittingSize(ListsCategoryChip(kind: kind, isOn: true, onTap: {}),
                                                    width: room, size: size)
                XCTAssertLessThanOrEqual(fit.width, room + 0.5, "\(kind) at \(size)")
                XCTAssertGreaterThanOrEqual(fit.height, Theme.minTarget, "\(kind) at \(size)")
            }
        }
    }

    /// The bookmark filled its tile at large text: the icon and its tile keep one size.
    func testARowIconKeepsItsTile() {
        for size in [DynamicTypeSize.large, .accessibility5] {
            let fitted = XLLayoutProbe.fittingSize(ListsRowIcon(name: "bookmark"), width: 300, size: size)
            XCTAssertEqual(fitted.width, 44, accuracy: 0.5, "\(size)")
            XCTAssertEqual(fitted.height, 44, accuracy: 0.5, "\(size)")
        }
    }

    // MARK: Spots

    /// The night's title and who was there are separate parts, so no line ends on the dot.
    func testASpotsNightLineIsInParts() {
        let venue = Venue(id: "v", name: "Dante", category: .drinks, eveningId: "n", bucket: .loved)
        func parts(_ person: String) -> [String] {
            let night = Evening(id: "n", title: "WV Holiday Bar Crawl", person: person, date: "2026-12-12",
                                stopIds: ["v"])
            return SpotRow(index: 1, v: venue, ev: night, score: nil).nightParts
        }
        XCTAssertEqual(parts("Sam and Maya"), ["WV Holiday Bar Crawl", "Sam and Maya"])
        XCTAssertEqual(parts(" "), ["WV Holiday Bar Crawl"])
        XCTAssertEqual(SpotRow(index: 1, v: venue, ev: nil, score: nil).nightParts, [])
    }

    // MARK: Screenshot data

    #if DEBUG
    /// The same night reads the same on every share screenshot.
    func testTheShareShotsTellOneNight() {
        let end = ShareEndShotScreen.data
        XCTAssertEqual(end.person, "Sam and Maya")
        XCTAssertEqual(end.admitLine, "Admit three")
        XCTAssertEqual(end.venues.map { $0.name }, ["Dante", "Bar Pisellino", "Employees Only"])

        let reveal = RevealShareShotScreen.result("share-card-reveal")
        XCTAssertEqual(reveal.person, "Sam and Maya")
        XCTAssertEqual(reveal.stops.map { $0.name }, end.venues.map { $0.name })
        XCTAssertEqual(reveal.stops.map { $0.timeMinutes }, end.venues.map { $0.timeMinutes })
    }
    #endif
}
