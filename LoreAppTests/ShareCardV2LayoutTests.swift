import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Card geometry in mockup pixels (the 1080x1920 export), as SwiftUI draws it: a polaroid and the
/// ticket turn about their own centres (`rotationEffect`), clockwise for positive degrees.
enum CardGeometry {
    typealias Quad = [CGPoint]

    /// `rect` turned by `degrees` about `center`.
    static func turned(_ rect: CGRect, degrees: Double, about center: CGPoint) -> Quad {
        let a = degrees * .pi / 180
        let c = CGFloat(cos(a)), s = CGFloat(sin(a))
        return [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)].map { p in
            let dx = p.x - center.x, dy = p.y - center.y
            return CGPoint(x: center.x + dx * c - dy * s, y: center.y + dx * s + dy * c)
        }
    }

    static func paperRect(_ spec: PolaroidSpec) -> CGRect {
        CGRect(x: spec.x, y: spec.y, width: spec.photoWidth + 40, height: spec.photoHeight + 20 + spec.bottom)
    }

    /// A rectangle on the polaroid (untilted), turned with it.
    static func onPaper(_ rect: CGRect, _ spec: PolaroidSpec) -> Quad {
        let paper = paperRect(spec)
        return turned(rect, degrees: spec.rotation, about: CGPoint(x: paper.midX, y: paper.midY))
    }

    static func paperQuad(_ spec: PolaroidSpec) -> Quad { onPaper(paperRect(spec), spec) }

    /// The paper under the photo where the caption is set, or nil when the caption is hidden.
    static func captionQuad(_ spec: PolaroidSpec) -> Quad? {
        let paper = paperRect(spec)
        let top = spec.y + 20 + spec.photoHeight
        switch spec.captionStyle {
        case .hidden:
            return nil
        case .leading:
            return onPaper(CGRect(x: spec.x + 20, y: top, width: spec.photoWidth, height: paper.maxY - top), spec)
        case .centered:
            let w = PolaroidSpec.centeredCaptionWidth
            return onPaper(CGRect(x: paper.midX - w / 2, y: top, width: w, height: paper.maxY - top), spec)
        }
    }

    /// The main photo's date stamp ("12 06 '26", bottom-right of the photo), with room to spare.
    static func stampQuad(_ spec: PolaroidSpec) -> Quad {
        let right = spec.x + 20 + spec.photoWidth - 16, bottom = spec.y + 20 + spec.photoHeight - 12
        return onPaper(CGRect(x: right - 150, y: bottom - 36, width: 150, height: 36), spec)
    }

    static var ticketQuad: Quad {
        let size = ScoreTicket.mockupSize
        let rect = CGRect(origin: ShareCardView.ticketOrigin, size: size)
        return turned(rect, degrees: ShareCardView.ticketRotation, about: CGPoint(x: rect.midX, y: rect.midY))
    }

    /// The polaroids in the order they're drawn: the main photo, then the others over it.
    static func paintOrder(_ layout: CardLayout) -> [PolaroidSpec] {
        let specs = ShareCardView.specs(layout)
        return (specs.main.map { [$0] } ?? []) + specs.others
    }

    static func quad(_ rect: CGRect) -> Quad { turned(rect, degrees: 0, about: .zero) }

    /// Whether two convex quads overlap (separating axis test; touching edges don't count).
    static func intersects(_ a: Quad, _ b: Quad) -> Bool {
        for poly in [a, b] {
            for i in poly.indices {
                let p = poly[i], q = poly[(i + 1) % poly.count]
                let axis = CGPoint(x: q.y - p.y, y: p.x - q.x)
                let pa = a.map { $0.x * axis.x + $0.y * axis.y }, pb = b.map { $0.x * axis.x + $0.y * axis.y }
                if pa.max()! <= pb.min()! + 0.01 || pb.max()! <= pa.min()! + 0.01 { return false }
            }
        }
        return true
    }
}

/// Share card v2, "bigger photos" (mockups/cards-v2): the main photo fills the band between the
/// header and the route, the ticket is pinned on its top-right corner, the other photos overlap
/// its right edge (2 photos) or sit in a row along its bottom edge (3 and 4).
final class ShareCardV2LayoutTests: XCTestCase {
    private let photoLayouts: [CardLayout] = [.single, .pair, .trio, .quad]

    func testCardsGeometryHelpers() {
        let square = CardGeometry.quad(CGRect(x: 0, y: 0, width: 10, height: 10))
        XCTAssertTrue(CardGeometry.intersects(square, CardGeometry.quad(CGRect(x: 5, y: 5, width: 10, height: 10))))
        XCTAssertFalse(CardGeometry.intersects(square, CardGeometry.quad(CGRect(x: 11, y: 0, width: 10, height: 10))))
        // A diamond beside the square's corner: the boxes overlap, the shapes don't.
        let diamond = CardGeometry.turned(CGRect(x: 10.5, y: 10.5, width: 6, height: 6), degrees: 45,
                                          about: CGPoint(x: 13.5, y: 13.5))
        XCTAssertFalse(CardGeometry.intersects(square, diamond))
        // Positive degrees turn clockwise on screen (y down): the top-right corner moves down.
        let turned = CardGeometry.turned(CGRect(x: -1, y: -1, width: 2, height: 2), degrees: 10, about: .zero)
        XCTAssertGreaterThan(turned[1].y, -1)
    }

    func testMainPhotoIsBigger() {
        XCTAssertEqual(ShareCardView.specs(.single).main?.photoWidth, 820)
        XCTAssertEqual(ShareCardView.specs(.pair).main?.photoWidth, 720)
        XCTAssertEqual(ShareCardView.specs(.trio).main?.photoWidth, 820)
        XCTAssertEqual(ShareCardView.specs(.quad).main?.photoWidth, 820)
        XCTAssertNil(ShareCardView.specs(.receipt).main, "the 0-photo receipt is unchanged")
    }

    func testCaptionStyles() {
        XCTAssertEqual(ShareCardView.specs(.single).main?.captionStyle, .leading)
        XCTAssertEqual(ShareCardView.specs(.pair).main?.captionStyle, .leading)
        XCTAssertEqual(ShareCardView.specs(.trio).main?.captionStyle, .centered, "between the two lower photos")
        XCTAssertEqual(ShareCardView.specs(.quad).main?.captionStyle, .hidden, "the row covers it; the route names it")
        for layout in photoLayouts {
            for spec in ShareCardView.specs(layout).others {
                XCTAssertEqual(spec.captionStyle, .leading, "\(layout)")
            }
        }
    }

    /// 3 and 4 photos crop the main photo to landscape and keep its upper part.
    func testRowLayoutsCropTheMainPhotoFromTheTop() {
        XCTAssertEqual(ShareCardView.specs(.trio).main?.cropAnchorY, 0.3)
        XCTAssertEqual(ShareCardView.specs(.quad).main?.cropAnchorY, 0.3)
        XCTAssertEqual(ShareCardView.specs(.single).main?.cropAnchorY, 0.5)
        XCTAssertEqual(ShareCardView.specs(.pair).main?.cropAnchorY, 0.5)
    }

    func testCropRect() {
        let box = CGSize(width: 820, height: 540)
        // A portrait photo fills the width; 30% of the overflow goes above the frame.
        let portrait = PolaroidSpec.cropRect(imageSize: CGSize(width: 600, height: 800), box: box, anchorY: 0.3)
        XCTAssertEqual(portrait.width, 820, accuracy: 0.01)
        XCTAssertEqual(portrait.height, 820 * 4 / 3, accuracy: 0.01)
        XCTAssertEqual(portrait.minX, 0, accuracy: 0.01)
        XCTAssertEqual(portrait.minY, -(820 * 4 / 3 - 540) * 0.3, accuracy: 0.01)
        // 0.5 is the plain centred fill; 0 keeps the top edge.
        let centred = PolaroidSpec.cropRect(imageSize: CGSize(width: 600, height: 800), box: box, anchorY: 0.5)
        XCTAssertEqual(centred.midY, 270, accuracy: 0.01)
        XCTAssertEqual(PolaroidSpec.cropRect(imageSize: CGSize(width: 600, height: 800), box: box, anchorY: 0).minY, 0)
        // A wide photo fills the height and is centred across, whatever the anchor.
        let wide = PolaroidSpec.cropRect(imageSize: CGSize(width: 2000, height: 500), box: box, anchorY: 0.3)
        XCTAssertEqual(wide.height, 540, accuracy: 0.01)
        XCTAssertEqual(wide.minY, 0, accuracy: 0.01)
        XCTAssertEqual(wide.midX, 410, accuracy: 0.01)
        // The frame is always covered.
        for r in [portrait, centred, wide] {
            XCTAssertLessThanOrEqual(r.minX, 0.01); XCTAssertLessThanOrEqual(r.minY, 0.01)
            XCTAssertGreaterThanOrEqual(r.maxX, box.width - 0.01); XCTAssertGreaterThanOrEqual(r.maxY, box.height - 0.01)
        }
        XCTAssertEqual(PolaroidSpec.cropRect(imageSize: .zero, box: box, anchorY: 0.3).size, box)
    }

    /// 2 photos: the second overlaps the main photo's right edge, below its top.
    func testSecondPhotoOverlapsTheMainPhotosRightEdge() throws {
        let specs = ShareCardView.specs(.pair)
        let main = try XCTUnwrap(specs.main)
        let second = try XCTUnwrap(specs.others.first)
        XCTAssertTrue(CardGeometry.intersects(CardGeometry.paperQuad(main), CardGeometry.paperQuad(second)))
        XCTAssertGreaterThan(second.drawnBounds.maxX, main.drawnBounds.maxX)
        XCTAssertGreaterThan(second.drawnBounds.minY, main.drawnBounds.minY)
    }

    /// 3 and 4 photos: the others sit in a row along the main photo's bottom edge, side by side.
    func testOtherPhotosFormARowAlongTheMainPhotosBottomEdge() throws {
        for layout in [CardLayout.trio, .quad] {
            let specs = ShareCardView.specs(layout)
            let main = try XCTUnwrap(specs.main)
            let photoBottom = main.y + 20 + main.photoHeight
            XCTAssertEqual(specs.others.count, layout.photoCount - 1)
            for spec in specs.others {
                XCTAssertTrue(CardGeometry.intersects(CardGeometry.paperQuad(main), CardGeometry.paperQuad(spec)),
                              "\(layout): photo at x \(spec.x) is pinned on the main photo's edge")
                XCTAssertGreaterThanOrEqual(spec.drawnBounds.minY, photoBottom - 30, "\(layout)")
                XCTAssertLessThanOrEqual(spec.drawnBounds.minY, CardGeometry.paperRect(main).maxY, "\(layout)")
            }
            for (a, b) in zip(specs.others, specs.others.dropFirst()) {
                XCTAssertLessThan(a.x, b.x, "\(layout): left to right")
                XCTAssertFalse(CardGeometry.intersects(CardGeometry.paperQuad(a), CardGeometry.paperQuad(b)),
                               "\(layout): the photos in the row don't overlap each other")
            }
        }
    }

    /// The main photo's date stamp stays in view under the other photos.
    func testOtherPhotosLeaveTheMainPhotosDateStamp() throws {
        for layout in photoLayouts {
            let specs = ShareCardView.specs(layout)
            let main = try XCTUnwrap(specs.main)
            for spec in specs.others {
                XCTAssertFalse(CardGeometry.intersects(CardGeometry.stampQuad(main), CardGeometry.paperQuad(spec)),
                               "\(layout): photo at x \(spec.x) covers the date stamp")
            }
        }
    }

    /// The ticket is pinned on the main photo's top-right corner, and never on the header.
    func testTicketOverlapsTheMainPhotosTopRightCorner() throws {
        for layout in photoLayouts {
            let main = try XCTUnwrap(ShareCardView.specs(layout).main)
            let paper = CardGeometry.paperRect(main)
            XCTAssertTrue(CardGeometry.intersects(CardGeometry.ticketQuad, CardGeometry.paperQuad(main)), "\(layout)")
            let ticket = CardGeometry.ticketQuad
            XCTAssertGreaterThan(ticket.map(\.x).max()!, paper.maxX - 40, "\(layout): on the right-hand corner")
            XCTAssertLessThan(ticket.map(\.y).min()!, paper.minY, "\(layout): pinned over the top edge")
        }
    }

    func testTicketClearsTheHeader() {
        let header = ShareCardView.headerFrame
        XCTAssertEqual(header.height, 440)
        XCTAssertFalse(CardGeometry.intersects(CardGeometry.quad(header), CardGeometry.ticketQuad),
                       "the ticket covers the header's box \(header)")
    }

    /// The header ends above every photo's top edge: a long title shrinks rather than running into it.
    func testHeaderEndsAboveThePhotos() throws {
        for layout in photoLayouts {
            let main = try XCTUnwrap(ShareCardView.specs(layout).main)
            XCTAssertLessThanOrEqual(ShareCardView.headerFrame.maxY, main.y, "\(layout)")
        }
    }

    /// The route sits under every photo and ends well above the bottom of the card, clear of
    /// Instagram's reply bar (about the bottom 190 px of a 1920 px story).
    func testRouteIsBelowThePhotosAndOnTheCard() {
        let route = ShareCardView.routeFrame
        XCTAssertEqual(route.minY, 1556)
        XCTAssertLessThanOrEqual(route.maxY, 1920 - 190)
        XCTAssertGreaterThanOrEqual(route.minX, ShareCardView.photoSafeInset)
        XCTAssertLessThanOrEqual(route.maxX, 1080 - ShareCardView.photoSafeInset)
        for layout in photoLayouts {
            for spec in CardGeometry.paintOrder(layout) {
                XCTAssertLessThanOrEqual(spec.drawnBounds.maxY, route.minY, "\(layout): photo at x \(spec.x)")
            }
        }
    }
}

/// The header and route measured as SwiftUI lays them out (card points: mockup pixels / 3).
@MainActor
final class ShareCardV2TextFitTests: XCTestCase {
    private let width = ShareCardView.headerFrame.width / 3
    private let longTitle = "The night we tried every bar on Bleecker Street and still ended up at the diner"

    private func titleHeight(_ title: String, size: CGFloat) -> CGFloat {
        XLLayoutProbe.fittingSize(Text(title).font(ShareCardHeader.titleFont(size)).tracking(-0.33)
                                      .fixedSize(horizontal: false, vertical: true),
                                  width: width, size: .large).height
    }

    /// The largest title size (mockup pixels, down to the minimum scale) at which `title` fits the
    /// header's room in at most 3 lines without being cut off, or nil if none does.
    private func fittingTitleSize(_ title: String) -> CGFloat? {
        let one = XLLayoutProbe.fittingSize(ShareCardHeader(dayLine: "Sun, Dec 6, 2026", title: "A", withLine: "with Sam"),
                                            width: width, size: .large).height
        let rest = one - titleHeight("A", size: ShareCardHeader.titleSize)
        let room = ShareCardView.headerFrame.height / 3 - rest
        XCTAssertGreaterThan(room, 0)
        let minimum = ShareCardHeader.titleSize * ShareCardHeader.minimumTitleScale
        for size in stride(from: ShareCardHeader.titleSize, through: minimum, by: -1) {
            let h = titleHeight(title, size: size)
            let lines = (h / titleHeight("A", size: size)).rounded()
            if h <= room + 0.5 && lines <= CGFloat(ShareCardHeader.titleLines) { return size }
        }
        return nil
    }

    /// A long title shrinks to fit within 3 lines in the 440 px header instead of being cut off.
    func testLongTitleFitsInThreeLines() {
        let size = fittingTitleSize(longTitle)
        XCTAssertNotNil(size, "the long title doesn't fit in 3 lines even at the smallest size")
        print("ShareCard v2 long title size: \(size ?? 0) px")
    }

    func testShortTitleStaysBig() throws {
        let size = try XCTUnwrap(fittingTitleSize("Tacos and a long walk"))
        XCTAssertGreaterThanOrEqual(size, 80)
    }

    private func stops(_ names: [String]) -> [ShareCardStop] {
        names.enumerated().map { i, n in ShareCardStop(name: n, timeMinutes: i == 3 ? nil : 1180 + i * 75) }
    }

    /// The four-stop route of the screenshots shows every stop within its box.
    func testFourStopRouteFitsItsBox() {
        let route = stops(["Los Tacos No. 1", "High Line", "Dante", "Lucien"])
        let fit = XLLayoutProbe.fittingSize(ShareCardRoute(stops: route), width: ShareCardView.routeFrame.width / 3,
                                            size: .large)
        XCTAssertLessThanOrEqual(fit.height, ShareCardView.routeFrame.height / 3)
    }

    /// The shortest route the card falls back to (two stops and "+N more") fits even with long
    /// names, so the route never runs past its box (or the card).
    func testShortestRouteFitsItsBox() {
        let route = stops(["Russ & Daughters Cafe on Orchard", "The Long Island Bar and Restaurant", "Dante",
                           "Lucien", "Smalls Jazz Club", "Joe's Pizza", "Bar Pisellino"])
        let shortest = VStack(alignment: .leading, spacing: 2) {
            Text("The route").font(.system(size: 8, weight: .semibold))
            RouteTrail(route: ShareRoute(stops: route, maxStops: ShareCardRoute.fewestStops))
        }
        let fit = XLLayoutProbe.fittingSize(shortest, width: ShareCardView.routeFrame.width / 3, size: .large)
        XCTAssertLessThanOrEqual(fit.height, ShareCardView.routeFrame.height / 3)
    }
}
