import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The facelift on the screens: the app's tokens are the facelift's, dark is the default look,
/// the accent fills are the pastel gradient under ink, the night page's big title never runs into
/// its buttons, and the restyled pieces draw in dark and light. Offline: made-up data only.
@MainActor
final class FaceliftApplyAppTests: XCTestCase {
    private let modes: [UIUserInterfaceStyle] = [.light, .dark]

    private func hex(_ color: Color, _ style: UIUserInterfaceStyle) -> UInt32 {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(resolved.getRed(&r, green: &g, blue: &b, alpha: &a))
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    // MARK: Tokens

    /// The screens' `Theme` grounds, text and hairlines are the facelift's, in both modes.
    func testThemeUsesTheFaceliftTokens() {
        let pairs: [(String, Color, Color)] = [
            ("background", Theme.background, Facelift.Colors.background),
            ("surface", Theme.surface, Facelift.Colors.card),
            ("text", Theme.text, Facelift.Colors.text),
            ("textSecondary", Theme.textSecondary, Facelift.Colors.textSecondary),
            ("border", Theme.border, Facelift.Colors.line),
        ]
        for style in modes {
            for (name, theme, facelift) in pairs {
                XCTAssertEqual(hex(theme, style), hex(facelift, style), "\(name) \(style == .dark ? "dark" : "light")")
            }
        }
        XCTAssertEqual(hex(Theme.background, .dark), 0x141312)
        XCTAssertEqual(hex(Theme.surface, .dark), 0x1F1D1B)
    }

    /// The crimson is gone: the accent is the gradient's pink in dark and a deeper rose of it
    /// in light.
    func testAccentIsThePastelPink() {
        XCTAssertEqual(hex(Theme.accent, .dark), FaceliftPalette.pastel[0].hex)
        XCTAssertEqual(hex(Theme.accent, .light), 0xB8386F)
        XCTAssertNotEqual(hex(Theme.accent, .light), 0xBE3753, "not the old crimson")
    }

    func testDarkIsTheDefaultLook() {
        XCTAssertEqual(AppearancePreference.defaultValue, .dark)
        XCTAssertEqual(AppearancePreference(stored: nil).colorScheme, .dark)
        XCTAssertEqual(AppearancePreference(stored: "light").colorScheme, .light, "Light stays")
        XCTAssertNil(AppearancePreference(stored: "system").colorScheme, "Match system stays")
    }

    /// Filled pills are ink on the gradient; faces are the pastels with ink initials.
    func testAccentFillsAreInkOnThePastel() {
        XCTAssertEqual(hex(RequestPill.foreground(filled: true), .light), FaceliftPalette.ink)
        XCTAssertEqual(hex(RequestPill.foreground(filled: true), .dark), FaceliftPalette.ink)
        XCTAssertEqual(hex(RequestPill.fill(filled: true), .dark), FaceliftPalette.pastel[0].hex)
        for key in ["u:a", "u:b", "u:c", "maya", "ben"] {
            let face = personFaceColor(key)
            XCTAssertTrue(PastelFace.tones.contains(hex(face, .dark)), key)
            XCTAssertEqual(hex(faceInitialInk(on: face, scheme: .dark), .dark), FaceliftPalette.ink)
        }
        // A dark face (the profile header's) gets the light ink.
        XCTAssertEqual(hex(faceInitialInk(on: Facelift.Colors.headerFace, scheme: .dark), .dark),
                       FaceliftPalette.faceInk)
    }

    func testScreenFontsAreBundled() {
        for name in [Facelift.FontName.serifSemiBold, Facelift.FontName.wide, Facelift.FontName.mono,
                     Facelift.FontName.serifSemiBoldItalic, Facelift.FontName.nameItalic] {
            XCTAssertTrue(Facelift.FontName.isAvailable(name), name)
        }
    }

    // MARK: The night page's header

    /// The bug in #354's 167-night-page-details.png: scrolled, the title ran into the back and
    /// ••• buttons. With the title's real size (Syne 36, at standard and accessibility text) and
    /// a phone's status bar, the top bar is solid whenever any of the title is under it, at
    /// every offset up to the details and past them.
    func testNightTitleNeverOverlapsTheBarWhenScrolled() {
        let width = XLLayoutProbe.phone.width - 2 * NightRecapView.textEdge
        let barBottom = 59 + NightHeaderChrome.barHeight
        for title in ["Halloween", "WV Holiday Bar Crawl", "Birthday that ended on a ferry at sunrise"] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let view = Text(title).font(NightRecapView.titleFont).kerning(-0.9)
                    .fixedSize(horizontal: false, vertical: true)
                let height = Double(XLLayoutProbe.fittingSize(view, width: width, size: size).height)
                XCTAssertGreaterThan(height, 30, "\(title) at \(size)")
                let rest = NightHeaderChrome.coverHeight - NightHeaderChrome.titleOverlap + 22
                var offset = 0.0
                while offset <= 1600 {
                    let top = rest - offset
                    XCTAssertFalse(NightHeaderChrome.collides(titleMinY: top, titleMaxY: top + height,
                                                              barBottom: barBottom),
                                   "\(title) at \(size), offset \(offset)")
                    offset += 1
                }
                // Scrolled to "the details" (the screenshot), the big title is gone and its name
                // sits small in the solid bar.
                let scrolled = NightHeaderChrome.state(titleMinY: rest - 900, titleMaxY: rest - 900 + height,
                                                       barBottom: barBottom)
                XCTAssertEqual(scrolled.barOpacity, 1)
                XCTAssertTrue(scrolled.showsCompactTitle)
            }
        }
    }

    func testNightTitleUsesTheWideFace() {
        XCTAssertEqual(NightRecapView.textEdge, 24)
        XCTAssertEqual(NightRecapView.cardEdge, 16)
        XCTAssertTrue(Facelift.FontName.isAvailable(Facelift.FontName.wide))
    }

    /// The profile name is the mockups' Playfair Display Bold Italic.
    func testProfileNameIsPlayfair() {
        XCTAssertEqual(Facelift.FontName.nameItalic, "PlayfairDisplay-BoldItalic")
        let font = UIFont(name: Facelift.FontName.nameItalic, size: 50)
        XCTAssertNotNil(font)
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.traitItalic) ?? false)
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.traitBold) ?? false)
    }

    // MARK: Motion

    func testShimmerCyclesAndRests() {
        XCTAssertEqual(FaceliftShimmer.phase(at: 0), 0, accuracy: 0.0001)
        XCTAssertEqual(FaceliftShimmer.phase(at: 1.7), 0.5, accuracy: 0.0001)
        XCTAssertEqual(FaceliftShimmer.phase(at: 3.4 + 0.34), 0.1, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(FaceliftShimmer.phase(at: -1), 0)
        XCTAssertEqual(FaceliftShimmer.restingPhase, 0.3, "the mockup's 60% resting place")
        XCTAssertEqual(FaceliftShimmer.stops.first?.hex, FaceliftShimmer.stops.last?.hex, "seamless")
    }

    /// With Reduce Motion the shimmer rests, the sheen isn't drawn and the pins are simply there.
    func testReduceMotionHoldsEverythingStill() {
        for time in [0.0, 1.0, 2.5, 100] {
            XCTAssertEqual(ShimmerText.phase(at: time, reduceMotion: true), FaceliftShimmer.restingPhase)
        }
        XCTAssertNotEqual(ShimmerText.phase(at: 1.0, reduceMotion: false), ShimmerText.phase(at: 2.5, reduceMotion: false),
                          "it moves when motion is allowed")
        XCTAssertFalse(FaceliftSheen.shows(reduceMotion: true))
        XCTAssertTrue(FaceliftSheen.shows(reduceMotion: false))
        XCTAssertEqual(NightMapPin.startScale(reduceMotion: true), 1)
        XCTAssertLessThan(NightMapPin.startScale(reduceMotion: false), 0.1)
        var env = EnvironmentValues()
        XCTAssertNil(env.faceliftReduceMotion, "follows the system by default")
        env.faceliftReduceMotion = true
        XCTAssertEqual(env.faceliftReduceMotion, true)
    }

    // MARK: Pieces draw

    private func renders<V: View>(_ view: V, _ name: String) {
        for scheme in [ColorScheme.light, .dark] {
            let image = ImageRenderer(content: view.environment(\.colorScheme, scheme).frame(width: 393)).uiImage
            XCTAssertNotNil(image, "\(name) \(scheme)")
        }
    }

    func testRestyledPiecesDrawInDarkAndLight() {
        var post = FeedPost(id: "0de00000-0000-4000-8000-000000000031", who: "ben", initials: "B", when: "10h",
                            dateLabel: "Dec 18", title: "WV Holiday Bar Crawl", person: "Jake and Sam", score: 9.6,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 0),
                                    FeedStop(name: "Bar Pisellino", category: .drinks, subtype: nil, highlight: true, repeatCount: 0)],
                            photoURLs: ["file:///nonexistent.png"], rankContext: "", comments: 0)
        post.ownerRank = 1
        renders(FeedPostCard(post: .constant(post)), "feed card with a cover")
        renders(FeedRankChip(rank: 1, scoreText: "9.6", scoresVisible: true), "rank chip")
        renders(FeedRankChip(rank: 1, scoreText: "9.6", scoresVisible: true)
            .environment(\.faceliftReduceMotion, true), "rank chip, Reduce Motion")
        renders(ShimmerText(text: "#1"), "shimmer")
        renders(FaceliftSheen().frame(width: 200, height: 38), "sheen")
        renders(NightMapPin(number: 1, name: "Dante").environment(\.faceliftReduceMotion, true), "map pin")
        renders(FaceliftProfileHeader(avatar: AnyView(Circle().frame(width: 64, height: 64)), name: "Maya",
                                      username: "maya.nyc"), "profile header")
        renders(FaceliftProfileStats(stats: FaceliftProfileStat.own(nights: 31, spots: 47, streakWeeks: 4)), "stats")
        renders(FaceliftSectionLabel(title: "The route", trailing: "3 stops"), "section label")
        let venue = Venue(id: "v", name: "Dante", category: .drinks, eveningId: "n", timeMinutes: 20 * 60 + 40)
        renders(NightPageStopRow(venue: venue, highlight: true, number: 1), "stop row")
    }

    /// A photo leads the card; with no photo, place or date it starts at its name.
    func testFeedCardWithACoverIsTallerThanWithout() {
        let base = FeedPost(id: "0de00000-0000-4000-8000-000000000032", who: "ben", initials: "B", when: "10h",
                            dateLabel: "Dec 18", title: "WV Holiday Bar Crawl", person: "", score: 9.6,
                            stops: [FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: false, repeatCount: 0)],
                            rankContext: "", comments: 0)
        var covered = base
        covered.photoURLs = ["file:///nonexistent.png"]
        let width: CGFloat = 381
        let plain = XLLayoutProbe.fittingSize(FeedPostCard(post: .constant(base)), width: width, size: .large)
        let photo = XLLayoutProbe.fittingSize(FeedPostCard(post: .constant(covered)), width: width, size: .large)
        // No date, so no sky to leave room for either.
        XCTAssertEqual(photo.height - plain.height, CGFloat(NightBriefLayout.bigPhotoHeight), accuracy: 1)
        XCTAssertLessThanOrEqual(photo.width, width + 1)
    }
}
