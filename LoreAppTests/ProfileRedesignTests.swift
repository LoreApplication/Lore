import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The nights-first Profile and the friend profile (profile redesign): the Together numbers
/// worked out from loaded data, a friend's best night, spots and ranks, and the layouts at
/// accessibility text sizes. Offline: nothing here reaches Supabase.
@MainActor
final class ProfileRedesignTests: XCTestCase {

    // MARK: Fixtures

    private let me = "00000000-0000-4000-8000-0000000000aa"
    private let friend = "00000000-0000-4000-8000-0000000000bb"

    /// A night as the server sends it, decoded the way the app decodes one.
    private func night(_ id: String, score: Double, tagsMe: Bool = false,
                       stops: [(name: String, area: String?, bucket: String?)] = []) throws -> SBNight {
        var json: [String: Any] = [
            "id": id, "user_id": friend, "title": "Night \(id)", "person": "", "date": "2026-12-01",
            "score": score, "created_at": "2026-12-02T10:00:00Z",
            "stops": stops.enumerated().map { (i, s) -> [String: Any] in
                var row: [String: Any] = ["id": "\(id)-s\(i)", "name": s.name, "category": "Drinks",
                                          "highlight": false, "sort_order": i]
                if let area = s.area { row["area"] = area }
                if let bucket = s.bucket { row["bucket"] = bucket }
                return row
            },
        ]
        if tagsMe {
            json["night_tags"] = [["tagged_user_id": me, "tagged": ["username": "riley", "avatar_url": NSNull()]]]
        }
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(SBNight.self, from: data)
    }

    private func myLibrary() -> AppDatabase {
        var db = emptyDatabase()
        let sam = SBFriend(id: friend, username: "sam", displayName: "Sam", avatarUrl: nil)
        db.evenings["m1"] = Evening(id: "m1", title: "Karaoke till close", person: "Sam", date: "2026-09-25", stopIds: ["v1"])
        db.evenings["m2"] = Evening(id: "m2", title: "Copy", person: "", date: "2026-12-05", stopIds: ["v2", "v3"])
        db.eveningRank = ["m2", "m1"]
        db.nightTags["m1"] = [NightTag(friend: sam, stopId: nil)]
        db.items["v1"] = Venue(id: "v1", name: "Dante", category: .drinks, eveningId: "m1", bucket: .loved, area: "West Village")
        db.items["v2"] = Venue(id: "v2", name: "Insa", category: .club, eveningId: "m2", bucket: .loved, area: "Gowanus")
        db.items["v3"] = Venue(id: "v3", name: "Lucien", category: .dinner, eveningId: "m2", bucket: .fine, area: "East Village")
        return db
    }

    // MARK: Together

    func testLocalTogetherCountsEachNightOnce() throws {
        // t1 tags me; m1 (mine) tags them; m2 is my copy of t2.
        let theirs = [try night("t1", score: 9.2, tagsMe: true), try night("t2", score: 8.0), try night("t3", score: 6.0)]
        let stats = localTogetherStats(TogetherRequest(
            friendId: friend, myId: me, myLibrary: myLibrary(), rankedCopies: ["t2": "m2"],
            theirNights: theirs, canSeeTheirNights: true))
        XCTAssertEqual(stats.nightsTogether, 3)
    }

    func testLocalTasteMatchUsesTheirStopBands() throws {
        let theirs = [try night("t1", score: 9, stops: [("Dante", "West Village", "loved"),
                                                        ("Insa", "Gowanus", "loved"),
                                                        ("Lucien", "East Village", "loved")])]
        let stats = localTogetherStats(TogetherRequest(
            friendId: friend, myId: me, myLibrary: myLibrary(), rankedCopies: [:],
            theirNights: theirs, canSeeTheirNights: true))
        XCTAssertEqual(stats.taste?.matched, 3)
        XCTAssertEqual(stats.taste?.sameBand, 2)
        XCTAssertEqual(stats.ringPercent, 67)
        XCTAssertEqual(Set(stats.taste?.bothLoved ?? []), ["Dante", "Insa"])
    }

    /// Behind a private account: the nights you tagged them on still count; no taste match.
    func testLockedAccountHasNightsButNoTaste() {
        let stats = localTogetherStats(TogetherRequest(
            friendId: friend, myId: me, myLibrary: myLibrary(), rankedCopies: [:],
            theirNights: [], canSeeTheirNights: false))
        XCTAssertEqual(stats.nightsTogether, 1)
        XCTAssertNil(stats.taste)
        XCTAssertNil(stats.ringPercent)
    }

    /// The card asks the provider in the environment, so a server call can replace it.
    func testProviderCanBeSwapped() async {
        let fixed = TogetherStats(nightsTogether: 7, taste: TasteMatch(matched: 4, sameBand: 4, bothLoved: []))
        let provider = TogetherStatsProvider { _ in fixed }
        let got = await provider.stats(TogetherRequest(friendId: friend, myId: me, myLibrary: emptyDatabase(),
                                                       rankedCopies: [:], theirNights: [], canSeeTheirNights: true))
        XCTAssertEqual(got, fixed)
    }

    // MARK: A friend's nights

    func testBestPostAndRanks() throws {
        let posts = [try night("a", score: 7.0), try night("b", score: 9.6), try night("c", score: 9.6),
                     try night("d", score: 8.1)].map { $0.toFeedPost() }
        // Equal scores: the newer (earlier in the list) wins.
        XCTAssertEqual(friendBestPost(posts)?.id, "b")
        XCTAssertEqual(friendRankedPosts(posts).map(\.post.id), ["b", "c", "d", "a"])
        XCTAssertEqual(friendRankedPosts(posts).map(\.rank), [1, 2, 3, 4])
        XCTAssertNil(friendBestPost([]))
    }

    func testFriendSpotsGroupByNameAndArea() throws {
        let nights = [try night("a", score: 9, stops: [("Dante", "West Village", "loved"), ("Insa", nil, nil)]),
                      try night("b", score: 5, stops: [("dante", "west village", "fine")])]
        let spots = friendSpots(nights)
        XCTAssertEqual(spots.map(\.name), ["Dante", "Insa"])
        XCTAssertEqual(spots[0].visits, 2)
        XCTAssertEqual(spots[0].bucket, .loved)
        // No band of its own: the night's score decides (9 is Loved).
        XCTAssertEqual(spots[1].bucket, .loved)
    }

    func testFirstName() {
        XCTAssertEqual(profileFirstName("Lee Tran"), "Lee")
        XCTAssertEqual(profileFirstName("jordan_r"), "jordan_r")
        XCTAssertEqual(profileFirstName(""), "")
    }

    // MARK: Accessibility sizes

    private let standard: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
    private let accessibility: [DynamicTypeSize] = [.accessibility1, .accessibility2, .accessibility3,
                                                    .accessibility4, .accessibility5]

    func testLayoutsSwitchOnlyAtAccessibilitySizes() {
        for size in accessibility {
            XCTAssertTrue(profileStatsStripIsGrid(at: size), "stats strip \(size)")
            XCTAssertTrue(profileTabsTwoLine(at: size), "tabs \(size)")
            XCTAssertTrue(heroHidesPolaroids(at: size), "hero \(size)")
            XCTAssertTrue(heroTicketInFlow(at: size), "hero ticket \(size)")
            XCTAssertTrue(getStartedHeaderStacks(at: size), "get started \(size)")
            XCTAssertTrue(togetherCardStacks(at: size), "together \(size)")
        }
        for size in standard {
            XCTAssertFalse(profileStatsStripIsGrid(at: size), "stats strip \(size)")
            XCTAssertFalse(profileTabsTwoLine(at: size), "tabs \(size)")
            XCTAssertFalse(heroHidesPolaroids(at: size), "hero \(size)")
            XCTAssertFalse(heroTicketInFlow(at: size), "hero ticket \(size)")
            XCTAssertFalse(getStartedHeaderStacks(at: size), "get started \(size)")
            XCTAssertFalse(togetherCardStacks(at: size), "together \(size)")
        }
    }

    private let pageWidth = XLLayoutProbe.phone.width - 2 * Theme.spaceLG

    private var stripCells: [ProfileStatCell] {
        profileStatsStrip(nightCount: 24, spotCount: 61, best: 9.4, scoresVisible: true, currentStreak: 5)
    }

    func testPiecesFitThePageAtAccessibility3() {
        let db = myLibrary()
        let hero = NightHeroContent.own(db.evenings["m1"]!, db: db, score: 9.4, scoresVisible: true,
                                        total: 24, photoURLs: [])
        let views: [(String, AnyView)] = [
            ("stats strip", AnyView(ProfileStatsStrip(cells: stripCells))),
            ("hero", AnyView(NightHero(content: hero))),
            ("night card", AnyView(NightCard(ev: db.evenings["m2"]!, rank: 2, score: 8.1, db: db, fresh: false,
                                             bucket: .loved, showScore: true, onShare: {}, onEdit: {}))),
            ("together", AnyView(TogetherCard(stats: TogetherStats(nightsTogether: 3, taste: TasteMatch(
                matched: 5, sameBand: 4, bothLoved: [])), me: ("R", nil), them: ("S", nil)))),
            ("empty frame", AnyView(HeroPlaceholder(kind: .own, onAction: {}))),
            ("locked", AnyView(LockedHero(name: "Jordan"))),
        ]
        for (name, view) in views {
            let size = XLLayoutProbe.fittingSize(view, width: pageWidth, size: .accessibility3)
            XCTAssertLessThanOrEqual(size.width, pageWidth + 1, "\(name) is wider than the page")
            XCTAssertGreaterThan(size.height, 0, name)
        }
    }

    /// The stats strip goes 2 x 2 at accessibility sizes: taller than one line of four.
    func testStatsStripIsTwoRowsAtAccessibilitySizes() {
        let row = XLLayoutProbe.fittingSize(ProfileStatsStrip(cells: stripCells), width: pageWidth, size: .large)
        let grid = XLLayoutProbe.fittingSize(ProfileStatsStrip(cells: stripCells), width: pageWidth, size: .accessibility1)
        XCTAssertGreaterThan(grid.height, row.height * 1.6)
    }

    /// At accessibility sizes the stub goes under the title: the card is a column, so a long
    /// title gets the card's width and the card grows instead of running off the page.
    func testCardWithStubUnderTheTitleFitsAtAccessibility5() {
        let db = myLibrary()
        var long = db.evenings["m1"]!
        long.title = "Jazz at midnight, pizza at 3, then the long walk home"
        var brief = db.evenings["m1"]!
        brief.title = "Tacos"
        let card = NightCard(ev: long, rank: 12, score: 8.1, db: db, fresh: false, bucket: .loved)
        let short = NightCard(ev: brief, rank: 12, score: 8.1, db: db, fresh: false, bucket: .loved)
        let size = XLLayoutProbe.fittingSize(card, width: pageWidth, size: .accessibility5)
        XCTAssertLessThanOrEqual(size.width, pageWidth + 1)
        XCTAssertGreaterThan(size.height,
                             XLLayoutProbe.fittingSize(short, width: pageWidth, size: .accessibility5).height)
    }

    // MARK: Fixes from the CI screenshots (run 49042291954)

    /// Draws `view` offered `width` at `size` text in `scheme`, at 1 pixel per point.
    private func render<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize,
                                 scheme: ColorScheme = .light) throws -> (pixels: [UInt8], width: Int, height: Int) {
        let renderer = ImageRenderer(content: view
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme))
        renderer.proposedSize = ProposedViewSize(width: width, height: nil)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage, "nothing drawn")
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn)
        return (pixels, w, h)
    }

    /// RGBA at (x, y), y down from the top.
    private func pixel(_ image: (pixels: [UInt8], width: Int, height: Int), _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        let i = (y * image.width + x) * 4
        return (Int(image.pixels[i]), Int(image.pixels[i + 1]), Int(image.pixels[i + 2]), Int(image.pixels[i + 3]))
    }

    /// (c) Scrolled content showed through a strip between the header and the pinned tabs: the
    /// room above the tabs was padding outside the bar's ground. It's the bar's own now, opaque
    /// from its top edge, in both modes and at every size.
    func testPinnedTabBarIsOpaqueToItsTop() throws {
        for scheme in [ColorScheme.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let bar = ProfileTabBar(tabs: ProfileTab.own, selection: .constant(.nights),
                                        counts: [.nights: 24, .spots: 61], topInset: Theme.spaceMD)
                let image = try render(bar, width: XLLayoutProbe.phone.width, size: size, scheme: scheme)
                XCTAssertGreaterThan(image.height, Int(Theme.spaceMD) + 44)
                for y in 0..<(Int(Theme.spaceMD) + 4) {
                    for x in stride(from: 0, to: image.width, by: 7) {
                        XCTAssertEqual(pixel(image, x, y).a, 255, "see-through at (\(x), \(y)), \(scheme) \(size)")
                    }
                }
            }
        }
    }

    /// (d) At accessibility sizes one row of tabs ran off the page ("Nights 24 Spots 61 M…").
    /// The tabs go two to a row: the bar is two rows tall and no wider than the page.
    func testTabBarIsTwoRowsAtAccessibilitySizes() {
        for tabs in [ProfileTab.own, ProfileTab.friend] {
            let bar = ProfileTabBar(tabs: tabs, selection: .constant(.nights), counts: [.nights: 24, .spots: 61])
            let width = XLLayoutProbe.phone.width
            let one = XLLayoutProbe.fittingSize(bar, width: width, size: .large)
            for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
                let two = XLLayoutProbe.fittingSize(bar, width: width, size: size)
                XCTAssertLessThanOrEqual(two.width, width + 1, "\(tabs.count) tabs at \(size)")
                XCTAssertGreaterThan(two.height, one.height * 1.6, "\(tabs.count) tabs at \(size)")
            }
        }
    }

    /// (b) "1 of 4" ran into "Hide" at accessibility sizes. The count goes on its own line, and
    /// the header fits the card.
    func testGetStartedHeaderFitsTheCardAtAccessibilitySizes() {
        let inside = pageWidth - 2 * Theme.spaceLG
        let header = GetStartedHeader(done: 1, total: 4, onHide: {})
        let line = XLLayoutProbe.fittingSize(header, width: inside, size: .large)
        for size in [DynamicTypeSize.accessibility1, .accessibility3, .accessibility5] {
            let stacked = XLLayoutProbe.fittingSize(header, width: inside, size: size)
            XCTAssertLessThanOrEqual(stacked.width, inside + 1, "\(size)")
            XCTAssertGreaterThan(stacked.height, line.height * 1.5, "\(size): not on two lines")
        }
    }

    /// (a) At accessibility sizes the "?.?" ticket sat in the empty frame's top-right corner,
    /// over the title and the photo frames. It's in the column now: nothing rose is left in
    /// that corner, and the ticket is still drawn (under the title).
    func testEmptyFrameTicketLeavesTheCornerAtAccessibilitySizes() throws {
        func isRose(_ p: (r: Int, g: Int, b: Int, a: Int)) -> Bool { p.a > 200 && p.r - p.g > 50 && p.r - p.b > 30 }
        for kind in [HeroPlaceholder.Kind.own, .friend(name: "Lee")] {
            for size in [DynamicTypeSize.accessibility1, .accessibility3] {
                let image = try render(HeroPlaceholder(kind: kind, onAction: {}), width: pageWidth, size: size)
                // The top-right quarter of the frame, down to where the ticket used to reach.
                var cornerRose = 0, anyRose = 0
                for y in stride(from: 0, to: image.height, by: 3) {
                    for x in stride(from: 0, to: image.width, by: 3) where isRose(pixel(image, x, y)) {
                        anyRose += 1
                        if x > image.width * 3 / 5 && y < 200 { cornerRose += 1 }
                    }
                }
                XCTAssertEqual(cornerRose, 0, "\(kind) at \(size): the ticket is still in the corner")
                XCTAssertGreaterThan(anyRose, 100, "\(kind) at \(size): no ticket drawn")
            }
        }
        // Standard sizes keep the corner ticket.
        let standard = try render(HeroPlaceholder(kind: .own, onAction: {}), width: pageWidth, size: .large)
        var corner = 0
        for y in stride(from: 0, to: min(standard.height, 160), by: 3) {
            for x in stride(from: Int(Double(standard.width) * 0.6), to: standard.width, by: 3) {
                if isRose(pixel(standard, x, y)) { corner += 1 }
            }
        }
        XCTAssertGreaterThan(corner, 50, "the corner ticket is gone at standard sizes")
    }

    /// (a) The #1 hero, the empty frames and the locked hero fit the page at every
    /// accessibility size with the ticket in the column.
    func testHeroesFitThePageWithTheTicketInTheColumn() {
        let db = myLibrary()
        let hero = NightHeroContent.own(db.evenings["m1"]!, db: db, score: 9.4, scoresVisible: true,
                                        total: 24, photoURLs: [])
        for size in [DynamicTypeSize.accessibility1, .accessibility5] {
            for (name, view) in [("hero", AnyView(NightHero(content: hero))),
                                 ("empty", AnyView(HeroPlaceholder(kind: .friend(name: "Lee"), onAction: {}))),
                                 ("locked", AnyView(LockedHero(name: "Jordan")))] {
                let fit = XLLayoutProbe.fittingSize(view, width: pageWidth, size: size)
                XCTAssertLessThanOrEqual(fit.width, pageWidth + 1, "\(name) at \(size)")
                // The upright ticket alone is about 190 pt tall at its in-column cap.
                XCTAssertGreaterThan(fit.height, HeroTicket.inlineMaxWidth * 132 / 92, "\(name) at \(size)")
            }
        }
    }

    /// Minor: in dark mode the second blank polaroid (no icon) was paper the color of the frame
    /// under it. Its paper is `fieldBorder` now, 3:1 on `surface`, with the photo area darker.
    func testBlankPolaroidsReadInDarkMode() {
        func hex(_ color: Color) -> UInt32 {
            let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(ui.getRed(&r, green: &g, blue: &b, alpha: &a))
            func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
            return byte(r) << 16 | byte(g) << 8 | byte(b)
        }
        let paper = hex(BlankPolaroid.paper(.dark))
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(paper, hex(Theme.surface)), 3.0)
        XCTAssertGreaterThanOrEqual(ColorMath.contrastRatio(paper, hex(BlankPolaroid.photo)), 2.0)
        // Light mode keeps its paper.
        XCTAssertEqual(UIColor(BlankPolaroid.paper(.light)).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)),
                       UIColor(Theme.surface).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)))
    }

    // MARK: Follow-request dot on the gear

    /// No requests waiting: no dot, and the gear reads just "Settings".
    func testNoDotWithNoRequests() {
        XCTAssertFalse(showsFollowRequestDot(0))
        XCTAssertEqual(settingsButtonLabel(followRequests: 0), "Settings")
    }

    func testDotAndLabelWithRequests() {
        XCTAssertTrue(showsFollowRequestDot(1))
        XCTAssertTrue(showsFollowRequestDot(2))
        XCTAssertEqual(settingsButtonLabel(followRequests: 1), "Settings, 1 follow request")
        XCTAssertEqual(settingsButtonLabel(followRequests: 2), "Settings, 2 follow requests")
    }

    /// The dot is 4 pt at every text size, up and to the right of the glyph inside the 36 pt circle.
    func testDotIsAFixedFourPointsInsideTheCircle() {
        XCTAssertEqual(HeaderCircleButton.dotSize, 4)
        XCTAssertEqual(HeaderCircleButton.dotOffset.width, 7.2, accuracy: 0.01)
        XCTAssertEqual(HeaderCircleButton.dotOffset.height, -7.6, accuracy: 0.01)
        let reach = hypot(HeaderCircleButton.dotOffset.width, HeaderCircleButton.dotOffset.height)
            + HeaderCircleButton.dotSize / 2
        XCTAssertLessThan(reach, 18, "the dot stays inside the 36 pt circle")
        let small = XLLayoutProbe.fittingSize(HeaderCircleButton(symbol: "gearshape", label: "Settings", dot: true) {},
                                              width: 100, size: .large)
        let large = XLLayoutProbe.fittingSize(HeaderCircleButton(symbol: "gearshape", label: "Settings", dot: true) {},
                                              width: 100, size: .accessibility5)
        XCTAssertEqual(small, large, "the button and its dot don't grow with the text")
    }

    // MARK: Header sheets

    func testHeaderSheetsHaveDistinctIds() {
        XCTAssertNotEqual(ProfileHeaderSheet.wantToTry.id, ProfileHeaderSheet.settings.id)
    }
}
