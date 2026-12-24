import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// The profile's banner with Following and Edit profile inside it, and the streak's heat on the
/// screens that show it (Ben, Dec 22). Offline: the views are drawn with made-up numbers.
@MainActor
final class ProfileBannerTests: XCTestCase {

    private let stats = [ProfileTileStat(value: "32", label: "nights"),
                         ProfileTileStat(value: "4", label: "weeks in a row"),
                         ProfileTileStat(value: "Top 5%", label: "in NYC")]

    private func tile(_ stats: [ProfileTileStat], username: String = "riley", bio: String = "") -> some View {
        FaceliftProfileTile(name: "Riley Park", username: username, stats: stats, bio: bio) {
            FaceliftTileAvatar(initial: "R", photoURL: nil).frame(width: 48, height: 48)
        } actions: {
            HStack(spacing: 10) {
                FaceliftTileButton(symbol: "square.and.arrow.up", label: "Share profile") {}
                FaceliftTileButton(symbol: "gearshape", label: "Settings") {}
            }
        } buttons: {
            FaceliftTilePill(title: "Following", hint: "") {}
            FaceliftTilePill(title: "Edit profile", hint: "") {}
        }
        .padding(.horizontal, CGFloat(ProfileBannerSpec.outer))
    }

    func testTheBannerIsCompact() throws {
        let renderer = ImageRenderer(content: tile(stats).frame(width: 393).environment(\.dynamicTypeSize, .large))
        let height = try XCTUnwrap(renderer.uiImage).size.height
        XCTAssertLessThanOrEqual(height, CGFloat(ProfileBannerSpec.height) + 6)
    }

    /// Every control and stat is there, on the banner and tappable, at every text size.
    func testEverythingFitsAtEveryTextSize() throws {
        let width = XLLayoutProbe.phone.width
        for size in [DynamicTypeSize.large, .xLarge, .xxxLarge, .accessibility3, .accessibility5] {
            try ScreenElements.read(tile(stats), size: size, height: 1200) { elements in
                let labels = ScreenElements.labels(elements)
                for stat in ["32 nights", "4 weeks in a row", "Top 5% in NYC"] {
                    let element = try XCTUnwrap(elements.first { $0.accessibilityLabel == stat }, "\(size): no \(stat) in \(labels)")
                    XCTAssertLessThanOrEqual(element.accessibilityFrame.maxX, width + 0.5, "\(size): \(stat) runs off")
                }
                for title in ["Share profile", "Settings", "Following", "Edit profile"] {
                    let button = try XCTUnwrap(ScreenElements.button(title, in: elements), "\(size): no \(title) in \(labels)")
                    XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 43.5, "\(size): \(title)")
                    XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, 43.5, "\(size): \(title)")
                    XCTAssertLessThanOrEqual(button.accessibilityFrame.maxX, width + 0.5, "\(size): \(title) runs off")
                }
            }
        }
    }

    func testTheButtonsSitUnderTheStats() throws {
        try ScreenElements.read(tile(stats), height: 600) { elements in
            let streak = try XCTUnwrap(elements.first { $0.accessibilityLabel == "4 weeks in a row" }).accessibilityFrame
            let edit = try XCTUnwrap(ScreenElements.button("Edit profile", in: elements)).accessibilityFrame
            let settings = try XCTUnwrap(ScreenElements.button("Settings", in: elements)).accessibilityFrame
            XCTAssertLessThan(edit.midY - streak.midY, 60, "near the streak")
            XCTAssertLessThan(settings.maxY, streak.minY, "Settings stays at the top")
        }
    }

    private func height(bio: String) throws -> CGFloat {
        let view = tile(stats, bio: bio).frame(width: 393).environment(\.dynamicTypeSize, .large)
        return try XCTUnwrap(ImageRenderer(content: view).uiImage).size.height
    }

    /// The bio is part of the card: under your name, over the stats, at every text size.
    func testTheBioSitsBetweenTheNameAndTheStats() throws {
        let bio = "Natural wine, late dinners, and any karaoke bar that stays open past two."
        let width = XLLayoutProbe.phone.width
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            try ScreenElements.read(tile(stats, bio: bio), size: size, height: 2400) { elements in
                let labels = ScreenElements.labels(elements)
                let name = try XCTUnwrap(elements.first { $0.accessibilityLabel == "Riley Park" }, "\(size): \(labels)")
                let line = try XCTUnwrap(elements.first { $0.accessibilityLabel == bio }, "\(size): \(labels)")
                let nights = try XCTUnwrap(elements.first { $0.accessibilityLabel == "32 nights" }, "\(size): \(labels)")
                XCTAssertGreaterThanOrEqual(line.accessibilityFrame.minY, name.accessibilityFrame.maxY - 0.5, "\(size)")
                XCTAssertLessThanOrEqual(line.accessibilityFrame.maxY, nights.accessibilityFrame.minY + 0.5, "\(size)")
                XCTAssertLessThanOrEqual(line.accessibilityFrame.maxX, width + 0.5, "\(size): the bio runs off")
            }
        }
    }

    /// No bio, no gap; a longer bio makes a taller card, so no line of it is cut.
    func testTheCardGrowsOnlyForABio() throws {
        let none = try height(bio: "")
        XCTAssertEqual(try height(bio: " \n "), none, accuracy: 0.5, "a blank bio leaves no gap")
        let one = try height(bio: "I hate vinegar")
        let three = try height(bio: "I hate vinegar\nI love limes\nAsk me about both")
        XCTAssertGreaterThan(one, none)
        XCTAssertGreaterThan(three, one + 25)
    }

    /// Each tier draws, in both modes, in the recap's streak line and the stat tile.
    func testEveryTierDrawsInLightAndDark() throws {
        for scheme in [ColorScheme.light, .dark] {
            for tier in StreakHeatTier.allCases {
                let weeks = tier.firstWeek
                let view = VStack {
                    StreakLine(line: "\(weeks)-week streak", weeks: weeks)
                    StatCard(icon: "flame", label: "Longest weekly streak", value: "\(weeks)", heat: tier)
                }
                .frame(width: 393).environment(\.colorScheme, scheme)
                XCTAssertNotNil(ImageRenderer(content: view).uiImage, "\(tier) \(scheme)")
            }
        }
    }
}
