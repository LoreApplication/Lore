import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The share editor at accessibility sizes (CI screenshot share-editor-xl, run 49042291954): four
/// frames with two arrow buttons each were wider than the screen, so the whole editor ran off
/// both edges ("hotos", "3 of", "ick up to 4") and Share was cut. The frames now sit two across
/// and the arrows stop growing at the 44 pt tap target.
final class ShareCardEditorAXLayoutTests: XCTestCase {
    func testStandardSizesKeepAllFramesInOneRow() {
        for size in [DynamicTypeSize.large, .xxxLarge] {
            XCTAssertEqual(ShareCardEditor.slotRows(cap: 4, at: size), [[0, 1, 2, 3]])
        }
    }

    func testAccessibilitySizesPutTwoFramesAcross() {
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let rows = ShareCardEditor.slotRows(cap: 4, at: size)
            XCTAssertEqual(rows, [[0, 1], [2, 3]])
            XCTAssertEqual(rows.flatMap { $0 }, [0, 1, 2, 3], "every frame, once, in order")
        }
    }

    func testOddCapsListEveryFrameOnce() {
        XCTAssertEqual(ShareCardEditor.slotRows(cap: 3, at: .accessibility3), [[0, 1], [2]])
        XCTAssertEqual(ShareCardEditor.slotRows(cap: 0, at: .accessibility3), [])
    }

    func testArrowButtonsStopAtTheTapTarget() {
        XCTAssertEqual(ShareCardEditor.arrowSize(scaled: 28), 28, "standard size is unchanged")
        XCTAssertEqual(ShareCardEditor.arrowSize(scaled: 70), 44, "AX3 would be about 70 pt")
        XCTAssertEqual(ShareCardEditor.arrowSize(scaled: 93), 44, "AX5 would be about 93 pt")
    }

    /// A picked frame is at least its two arrows wide. At accessibility sizes the frames across
    /// one row must fit the narrowest iPhone (320 pt) inside the editor's 20 pt side padding.
    func testPickedFramesFitTheNarrowestPhoneAtAccessibilitySizes() {
        let columns = CGFloat(ShareCardEditor.slotColumns(at: .accessibility5))
        let frameMin = 2 * ShareCardEditor.maxMoveButtonSize
        let row = columns * frameMin + (columns - 1) * ShareCardEditor.slotGap
        XCTAssertLessThanOrEqual(row, 320 - 2 * 20)
    }
}

/// Every photo stays inside the card's safe area (CI screenshot share-card-4-photos: the side
/// polaroids ran past the left and right edges, which Instagram crops).
final class ShareCardPhotoSafeAreaTests: XCTestCase {
    func testDrawnBoundsOfAnUntiltedPolaroidIsItsPaper() {
        let spec = PolaroidSpec(x: 100, y: 200, photoWidth: 200, photoHeight: 200, rotation: 0, caption: 30)
        let b = spec.drawnBounds
        XCTAssertEqual(b.minX, 100, accuracy: 0.01)
        XCTAssertEqual(b.width, 240, accuracy: 0.01)
        XCTAssertEqual(b.height, 200 + 20 + 57, accuracy: 0.01)
    }

    func testTiltWidensTheBoundsEvenly() {
        let flat = PolaroidSpec(x: 100, y: 200, photoWidth: 200, photoHeight: 200, rotation: 0, caption: 30)
        for r in [-8.0, 8.0] {
            let tilted = PolaroidSpec(x: 100, y: 200, photoWidth: 200, photoHeight: 200, rotation: r, caption: 30)
            XCTAssertGreaterThan(tilted.drawnBounds.width, flat.drawnBounds.width)
            XCTAssertEqual(tilted.drawnBounds.midX, flat.drawnBounds.midX, accuracy: 0.01)
        }
    }

    func testEveryPolaroidStaysInsideTheSideMargins() {
        let inset = ShareCardView.photoSafeInset
        XCTAssertGreaterThanOrEqual(inset, 40)
        for layout in CardLayout.allCases {
            let specs = ShareCardView.specs(layout)
            let all = (specs.main.map { [$0] } ?? []) + specs.others
            XCTAssertEqual(all.count, layout.photoCount, "\(layout)")
            for (i, spec) in all.enumerated() {
                let b = spec.drawnBounds
                XCTAssertGreaterThanOrEqual(b.minX, inset - 0.5, "\(layout) photo \(i) runs past the left edge: \(b)")
                XCTAssertLessThanOrEqual(b.maxX, 1080 - inset + 0.5, "\(layout) photo \(i) runs past the right edge: \(b)")
                XCTAssertGreaterThanOrEqual(b.minY, inset, "\(layout) photo \(i): \(b)")
                XCTAssertLessThanOrEqual(b.maxY, 1920 - inset, "\(layout) photo \(i): \(b)")
            }
        }
    }

    /// v2 (bigger photos): the main photo is drawn first and the others overlap it, so no photo's
    /// caption may sit under a photo drawn after it. (Before v2 the main photo was drawn on top and
    /// this test checked that it started right of a right-hand photo's caption: it hid "D" of
    /// "Dante". The paint order changed by design, so the rule is now stated for every photo.)
    func testNoPhotoCoversTheCaptionOfAPhotoDrawnBeforeIt() {
        for layout in CardLayout.allCases {
            let painted = CardGeometry.paintOrder(layout)
            for (i, spec) in painted.enumerated() {
                guard let caption = CardGeometry.captionQuad(spec) else { continue }
                for later in painted.dropFirst(i + 1) {
                    XCTAssertFalse(CardGeometry.intersects(caption, CardGeometry.paperQuad(later)),
                                   "\(layout): the photo at x \(later.x) covers the caption of the photo at x \(spec.x)")
                }
            }
        }
    }
}

/// The card's layout pieces measured as drawn.
@MainActor
final class ShareCardReceiptAndTicketTests: XCTestCase {
    /// The longest receipt there is: six rows and "+1 more", a "With" line, scores locked.
    private var longestReceipt: ShareReceipt {
        let names = ["Los Tacos No. 1", "High Line", "Dante", "Lucien", "Smalls Jazz Club", "Joe's Pizza", "Diner"]
        let stops = names.enumerated().map { i, n in ShareCardStop(name: n, timeMinutes: i == 3 ? nil : 1180 + i * 70) }
        return ShareReceipt(stops: stops, person: "Sam", score: ShareCardScore(score: nil, bandLabel: "It was fine"))
    }

    /// CI screenshot share-card-0-locked-long: "Seven stops, one night" sat on the receipt's torn
    /// edge. The caption now follows the receipt, below its tilted corner.
    func testCaptionClearsTheTiltedReceipt() {
        let overhang = NightReceipt.width / 2 * CGFloat(sin(abs(ReceiptWithCaption.tilt) * .pi / 180))
        XCTAssertGreaterThanOrEqual(ReceiptWithCaption.captionGap, overhang + 4)
    }

    func testCaptionFollowsTheReceiptsHeight() {
        let r = longestReceipt
        XCTAssertNotNil(r.footer)
        let receipt = XLLayoutProbe.fittingSize(NightReceipt(receipt: r, dayLine: "Sun, Dec 6, 2026"),
                                                width: ShareCardView.size.width, size: .large)
        let block = XLLayoutProbe.fittingSize(ReceiptWithCaption(receipt: r, dayLine: "Sun, Dec 6, 2026"),
                                              width: ShareCardView.size.width, size: .large)
        XCTAssertGreaterThan(block.height, receipt.height + ReceiptWithCaption.captionGap,
                             "the caption is under the receipt, not on top of it")
    }

    func testLongestReceiptAndCaptionFitOnTheCard() {
        let block = XLLayoutProbe.fittingSize(ReceiptWithCaption(receipt: longestReceipt, dayLine: "Sun, Dec 6, 2026"),
                                              width: ShareCardView.size.width, size: .large)
        let top = ReceiptWithCaption.origin.y / 3
        XCTAssertLessThanOrEqual(top + block.height, ShareCardView.size.height - 16,
                                 "receipt and caption end above the card's bottom edge")
    }

    /// With scores locked the ticket broke its label as "Loved / it". Every band label is one line
    /// across the ticket.
    func testBandLabelIsOneLineOnTheTicket() {
        let oneLine = XLLayoutProbe.fittingSize(TicketBandLabel(text: "A"), width: 1000, size: .large).height
        XCTAssertGreaterThan(oneLine, 0)
        for label in ["Loved it", "It was fine", "Not great"] {
            let fit = XLLayoutProbe.fittingSize(TicketBandLabel(text: label), width: TicketBandLabel.width, size: .large)
            XCTAssertLessThanOrEqual(fit.height, oneLine + 1, "\(label) wrapped onto a second line")
            XCTAssertLessThanOrEqual(fit.width, TicketBandLabel.width + 0.5, "\(label) is wider than the ticket")
        }
    }
}
