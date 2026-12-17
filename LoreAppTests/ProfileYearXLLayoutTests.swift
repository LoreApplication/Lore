import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// XL layout fixes from the PR 241 screenshot audit (Dec 15 2026):
/// - Profile: a starred spot's ★ floated between two lines of its name; the header squeezed the
///   nights line to a word per line; the row cards' titles started at different x; the Activity
///   and Coffee icons spilled past the page margin; a strip of page background showed under the
///   tab bar.
/// - Year in review: the night cards broke titles mid-word ("dumplin / gs") and "#2" into "#"
///   over "2"; the star touched its text; the four tiles had uneven heights.
/// Plus the Longest weekly streak tile, back on Dec 17 2026, and PR 263's month-chart width cap
/// and centred rank column.
@MainActor
final class ProfileYearXLLayoutTests: XCTestCase {

    // MARK: Helpers

    private func frame(_ label: String, in elements: [NSObject]) throws -> CGRect {
        try XCTUnwrap(elements.first { $0.accessibilityLabel == label },
                      "no \(label): \(ScreenElements.labels(elements))").accessibilityFrame
    }

    /// `view` drawn at 1x on a transparent background.
    private func render<V: View>(_ view: V, size: DynamicTypeSize) throws -> CGImage {
        let renderer = ImageRenderer(content: view.environment(\.dynamicTypeSize, size))
        renderer.scale = 1
        return try XCTUnwrap(renderer.cgImage, "nothing rendered")
    }

    /// The x columns of `image` (top-left origin) that have any visible pixel.
    private func inkColumns(_ image: CGImage) -> Set<Int> {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn)
        var columns = Set<Int>()
        for y in 0..<h {
            for x in 0..<w where data[(y * w + x) * 4 + 3] > 40 { columns.insert(x) }
        }
        return columns
    }

    // MARK: Profile

    /// The ★ is part of the name's text, so it follows the last word instead of sitting beside the
    /// whole (wrapped) name as a separate view.
    func testStarredSpotKeepsTheStarInTheNamesText() throws {
        let starred = RankedStatRow(index: 2, title: "Juniper Room", sub: "Lower East Side", starred: true, count: 5)
            .padding(.horizontal, 16)
        let plain = RankedStatRow(index: 2, title: "Juniper Room", sub: "Lower East Side", count: 5)
            .padding(.horizontal, 16)
        for size in [DynamicTypeSize.large, .accessibility1, .accessibility3] {
            try ScreenElements.read(starred, size: size) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertFalse(labels.contains("Highlight"), "\(size): the star is its own view again: \(labels)")
                XCTAssertTrue(labels.contains { $0.contains("Juniper Room") && $0.contains("Highlight") },
                              "\(size): the name's text should carry the star: \(labels)")
            }
        }
        // With room to spare, the star doesn't push the name onto a second line.
        var plainHeight: CGFloat = 0
        try ScreenElements.read(plain, size: .accessibility1) { elements in
            plainHeight = try frame("Juniper Room", in: elements).height
        }
        try ScreenElements.read(starred, size: .accessibility1) { elements in
            let title = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").contains("Juniper Room") })
            XCTAssertLessThanOrEqual(title.accessibilityFrame.height, plainHeight + 1,
                                     "AX1: \"Juniper Room ★\" wrapped although it fits on one line")
        }
    }

    /// Beside the avatar and buttons at standard size; under them, full width, at accessibility sizes.
    func testProfileHeaderStacksAtAccessibilitySizes() throws {
        let header = ProfileHeader(avatarUrl: nil, initial: "M", name: "Morgan Vale", username: "morganv",
                                   statsLine: "19 nights · 10 spots ranked", onEdit: {}, onSettings: {})
            .padding(.horizontal, 16)
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(header, size: size) { elements in
                let stats = try frame("19 nights · 10 spots ranked", in: elements)
                let settings = try frame("Settings", in: elements)
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(stats.minY, settings.maxY - 0.5, "AX3: the name block isn't under the buttons")
                    XCTAssertLessThan(stats.minX, 40, "AX3: the name block should start at the margin, not beside the avatar")
                } else {
                    // The buttons are centred on the taller name block, so its third line can start
                    // below them; "beside" is the name sharing their rows and the block right of the avatar.
                    let name = try frame("Morgan Vale", in: elements)
                    XCTAssertLessThan(name.minY, settings.maxY, "standard: the name should sit beside the buttons")
                    XCTAssertGreaterThan(stats.minX, 60, "standard: the name block should sit beside the avatar")
                    XCTAssertLessThan(stats.maxX, settings.minX, "standard: the name block should end before the buttons")
                }
            }
        }
    }

    /// Every row card's icon takes the same width, and that width holds the widest glyph.
    func testRowIconsShareOneColumnWideEnoughForEveryGlyph() {
        let names = ["bookmark", "map", "trophy", "person.badge.plus", "lock"]
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            func fit<V: View>(_ v: V) -> CGSize {
                UIHostingController(rootView: v.environment(\.dynamicTypeSize, size))
                    .sizeThatFits(in: CGSize(width: 1_000, height: 1_000))
            }
            let widths = names.map { fit(ProfileRowIcon(name: $0)).width }
            XCTAssertEqual(Set(widths.map { Int($0.rounded()) }).count, 1, "\(size): icon columns differ: \(widths)")
            for name in names {
                let glyph = fit(Image(systemName: name).font(Theme.body)).width
                XCTAssertGreaterThanOrEqual(widths[0] + 0.5, glyph, "\(size): \(name) is wider than its column")
            }
        }
    }

    /// Nothing is drawn left of the bars' own frame: at XL the Activity and Coffee glyphs spilled
    /// about 10pt past it, out past the page margin.
    func testCategoryIconsStayInsideTheirColumn() throws {
        let margin = 40
        let bars = CategoryBars(counts: [.dinner: 14, .drinks: 13, .activity: 10, .coffee: 3])
            .frame(width: 300)
            .padding(.leading, CGFloat(margin))
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let ink = inkColumns(try render(bars, size: size))
            let spill = ink.filter { $0 < margin - 1 }.sorted()
            XCTAssertTrue(spill.isEmpty, "\(size): drawn \(margin - (spill.first ?? margin))pt past the left edge")
        }
    }

    /// The tab bar's grey runs down through the home indicator area, with no strip of the page's
    /// background under it.
    func testTabBarFillsTheHomeIndicatorArea() throws {
        let view = VStack(spacing: 0) {
            Spacer()
            TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
        }
        .background(Color(red: 1, green: 0, blue: 0).ignoresSafeArea())
        let host = UIHostingController(rootView: view)
        host.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 0)
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(origin: .zero, size: XLLayoutProbe.phone)
        window.rootViewController = host
        window.isHidden = false
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let cg = try XCTUnwrap(image.cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            // The pixel 4pt above the bottom edge, a quarter of the way across (clear of the + button).
            ctx?.draw(cg, in: CGRect(x: -CGFloat(cg.width) / 4, y: -4, width: CGFloat(cg.width), height: CGFloat(cg.height)))
        }
        let isRed = pixel[0] > 200 && pixel[1] < 60 && pixel[2] < 60
        XCTAssertFalse(isRed, "the page background shows under the tab bar: \(pixel)")
    }

    // MARK: Reveal

    /// "Great night · 8.6" stays one line when it fits; at XL the score goes under the label
    /// without the dot, so no line starts with "· 8.6". 230pt is the column beside "#4" at XL.
    func testRevealScoreLineNeverStartsWithTheDot() throws {
        let line = RevealScoreLine(label: "Great night", color: .green, score: "8.6")
            .frame(width: 230, alignment: .leading)
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(line, size: size) { elements in
                let labels = ScreenElements.labels(elements)
                if size.isAccessibilitySize {
                    let label = try frame("Great night", in: elements)
                    let score = try frame("8.6", in: elements)
                    XCTAssertGreaterThanOrEqual(score.minY, label.maxY - 0.5, "XL: the score isn't under the label")
                    XCTAssertFalse(labels.contains { $0.contains("·") }, "XL: the dot is still there: \(labels)")
                } else {
                    XCTAssertTrue(labels.contains { $0.hasPrefix("Great night") && $0.hasSuffix("8.6") },
                                  "standard: label and score should share one line: \(labels)")
                }
            }
        }
    }

    // MARK: Year in review

    /// A perfect "10.0" keeps room at both sides of its pill at standard text (it filled the pill
    /// edge to edge on Year in review's best night), and short scores keep the 50pt pill.
    func testTenPointZeroHasRoomInItsPill() {
        let pill = ScorePill(score: 10.0, band: bandForScore(10.0))
        let number = Text("10.0").font(Theme.score)
        let pillWidth = XLLayoutProbe.fittingSize(pill, width: 300, size: .large).width
        let numberWidth = XLLayoutProbe.fittingSize(number, width: 300, size: .large).width
        XCTAssertGreaterThanOrEqual(pillWidth, numberWidth + 2 * ScorePill.standardSidePadding - 1)
        XCTAssertEqual(XLLayoutProbe.fittingSize(ScorePill(score: 9.5, band: bandForScore(9.5)), width: 300,
                                                 size: .large).width, 50, accuracy: 1)
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func review() -> YearReview {
        let c = cal
        let nights = (0..<3).map { i -> StatNight in
            StatNight(id: "local:n\(i)", nightId: "n\(i)", title: "Jazz and dumplings \(i + 1)", person: "Sam",
                      date: "", day: c.date(from: DateComponents(year: 2026, month: 11, day: 2 + 7 * i))!,
                      score: Double(6 + i),
                      stops: [StatStop(name: "Blue Hour Jazz", category: .activity, subtype: nil, area: nil,
                                       highlight: true, score: nil),
                              StatStop(name: "Harbor Noodle", category: .dinner, subtype: nil, area: nil,
                                       highlight: false, score: nil)])
        }
        return YearReview(year: 2026, nights: nights, now: c.date(from: DateComponents(year: 2026, month: 12, day: 9))!,
                          calendar: c)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            YearReviewContent(review: review(), calendar: cal, showScores: true)
        }.padding(18)
    }

    /// The best night's score pill sits beside its title at standard size and under it at XL, and
    /// "#2" stays on one line.
    func testYearNightCardsStackAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(content, size: size, height: 6_000) { elements in
                let title = try frame("Jazz and dumplings 3", in: elements)
                let pill = try XCTUnwrap(elements.first { ($0.accessibilityLabel ?? "").hasPrefix("Score 8.0") },
                                         "no pill: \(ScreenElements.labels(elements))").accessibilityFrame
                let rank = try frame("#2", in: elements)
                XCTAssertGreaterThan(rank.width, rank.height / 2, "\(size): \"#2\" wrapped onto two lines")
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(pill.minY, title.maxY - 0.5, "XL: the pill isn't under the title")
                } else {
                    XCTAssertLessThan(pill.minY, title.maxY, "standard: the pill should sit beside the title")
                }
            }
        }
    }

    /// The tiles pair up side by side at standard size and stack one per line at XL, so no tile
    /// grows to fit its neighbour's wrapped label.
    func testYearTilesStackAtAccessibilitySizes() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            try ScreenElements.read(content, size: size, height: 6_000) { elements in
                let avg = try frame("Avg night", in: elements)
                let streak = try frame("Longest weekly streak", in: elements)
                if size.isAccessibilitySize {
                    XCTAssertGreaterThanOrEqual(streak.minY, avg.maxY - 0.5, "XL: the tiles should stack")
                } else {
                    XCTAssertGreaterThan(streak.minX, avg.maxX, "standard: the tiles should sit side by side")
                }
            }
        }
    }

    // MARK: Year in Review streak (Ben, Dec 17 2026)

    /// The Longest weekly streak tile is back: three nights in three weeks in a row make a 3.
    func testYearInReviewShowsTheLongestWeeklyStreakTile() throws {
        let r = review()
        XCTAssertEqual(r.stats.longestStreak, 3)
        XCTAssertEqual(YearReviewContent.streakTileLabel, "Longest weekly streak")
        XCTAssertEqual(YearReviewContent.streakTileValue(3), "3")
        XCTAssertEqual(YearReviewContent.streakTileValue(nil), "—")
        for size in [DynamicTypeSize.large, .accessibility5] {
            try ScreenElements.read(content, size: size, height: 6_000) { elements in
                let labels = ScreenElements.labels(elements)
                XCTAssertTrue(labels.contains("Longest weekly streak"), "\(size): \(labels)")
                XCTAssertFalse(labels.contains("Most nights in a month"),
                               "\(size): the streak tile takes Most nights in a month's place: \(labels)")
            }
        }
    }

    /// Four tiles in two even rows of two at standard size (no half-empty row, rows aligned, tiles
    /// in a row the same height), one per line at accessibility sizes.
    func testYearTilesFormAnEvenGrid() throws {
        let tiles = ["Nights logged", "Spots", "Avg night", "Longest weekly streak"]
        func frames(_ elements: [NSObject]) throws -> [CGRect] { try tiles.map { try frame($0, in: elements) } }
        func sameRow(_ a: CGRect, _ b: CGRect) -> Bool { a.minY < b.maxY && b.minY < a.maxY }
        for size in [DynamicTypeSize.large, .xxxLarge] {
            try ScreenElements.read(content, size: size, height: 6_000) { elements in
                let f = try frames(elements)
                XCTAssertTrue(sameRow(f[0], f[1]), "\(size): first row isn't one row: \(f)")
                XCTAssertTrue(sameRow(f[2], f[3]), "\(size): second row isn't one row: \(f)")
                XCTAssertLessThan(f[0].maxX, f[1].minX)
                XCTAssertLessThan(f[2].maxX, f[3].minX)
                XCTAssertLessThanOrEqual(max(f[0].maxY, f[1].maxY), min(f[2].minY, f[3].minY), "\(size): rows overlap: \(f)")
                XCTAssertEqual(f[0].minX, f[2].minX, accuracy: 1, "\(size): columns aren't aligned: \(f)")
                XCTAssertEqual(f[1].minX, f[3].minX, accuracy: 1, "\(size): columns aren't aligned: \(f)")
            }
        }
        try ScreenElements.read(content, size: .accessibility5, height: 6_000) { elements in
            let f = try frames(elements)
            for i in 1..<f.count {
                XCTAssertLessThanOrEqual(f[i - 1].maxY, f[i].minY + 0.5, "AX5: tiles should stack: \(f)")
                XCTAssertEqual(f[i - 1].minX, f[i].minX, accuracy: 1)
            }
        }
    }

    // MARK: PR 263's XL fixes carried over

    /// At AX5 the month chart's twelve fixed-size columns made Year in Review wider than the
    /// phone, so the page's left edge was cut off. Its text is capped at xxxLarge, and the page
    /// fits the phone's width at every text size.
    func testYearInReviewFitsThePhoneWidthAtEveryTextSize() {
        XCTAssertEqual(MonthBars.maxTextSize, .xxxLarge)
        XCTAssertFalse(MonthBars.maxTextSize.isAccessibilitySize)
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            let fitted = XLLayoutProbe.fittingSize(content, width: XLLayoutProbe.phone.width, size: size)
            XCTAssertLessThanOrEqual(fitted.width, XLLayoutProbe.phone.width + 0.5,
                                     "\(size): Year in Review is wider than the phone")
        }
    }

    /// The rank column is centred beside the title at standard sizes (it went flush left when it
    /// became a minimum width) and flush left when the card stacks.
    func testYearNightRankColumnIsCentredBesideTheTitle() throws {
        XCTAssertEqual(YearNightCard.rankAlignment(stacked: false), .center)
        XCTAssertEqual(YearNightCard.rankAlignment(stacked: true), .leading)
        XCTAssertFalse(nightCardStacks(at: .large))
        XCTAssertTrue(nightCardStacks(at: .accessibility3))
    }

    /// The highlight row's icon stays in its 22pt column: at XL the star spilled into the gap
    /// and touched the text.
    func testHighlightIconStaysInItsColumn() throws {
        let row = HighlightRow(item: HighlightItem(icon: "star.fill", isStar: true,
                                                   label: "The highlight of the most nights",
                                                   value: "Blue Hour Jazz", trailing: "4×"),
                               isLast: true)
            .frame(width: 357)
        let gapStart = Int(HighlightRow.iconColumn) + 1
        let gapEnd = Int(HighlightRow.iconColumn + HighlightRow.columnGap) - 1
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            let ink = inkColumns(try render(row, size: size))
            let inGap = ink.filter { $0 >= gapStart && $0 < gapEnd }
            XCTAssertTrue(inGap.isEmpty, "\(size): the icon runs into the gap before the text: \(inGap.sorted())")
        }
    }
}
