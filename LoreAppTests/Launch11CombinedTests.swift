import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Launch 1.1 (#370): behaviour that only exists once the launch PRs are combined.
@MainActor
final class Launch11CombinedTests: XCTestCase {

    /// #358's top-10 chip sits on the same dark glass as #365's photo chips (0.78, not the
    /// mockup's 0.66), so the two chips match and the pastel "#1" reads at 4.5:1 over white.
    func testTheTopTenChipUsesThePhotoChipGlass() {
        XCTAssertEqual(FeedTopTenChip.glassOpacity, FaceliftPhotoChip.opacity)
        XCTAssertGreaterThan(FeedTopTenChip.glassOpacity, 0.66)
    }

    /// Your profile has one Settings gear: the one in #356's gradient tile. The top bar shows none
    /// on Profile while Profile v2 is on.
    func testProfileHasOneSettingsGear() {
        XCTAssertTrue(LaunchFlags.profileV2)
        XCTAssertFalse(HeaderView.showsProfileGear)
    }

    /// The tile's gear keeps the top bar gear's VoiceOver label, follow requests included, which
    /// the simulator journeys find it by.
    func testTheTileGearKeepsItsLabel() {
        XCTAssertEqual(settingsButtonLabel(followRequests: 0), "Settings")
        XCTAssertEqual(settingsButtonLabel(followRequests: 2), "Settings, 2 follow requests")
        XCTAssertTrue(showsFollowRequestDot(1))
    }

    /// The profile tile's numbers read as one phrase each ("60 nights", not "60, nights"), which
    /// VoiceOver and the PowerUser journey read.
    func testTileStatsReadAsOnePhrase() {
        XCTAssertEqual(ProfileTileStat(value: "60", label: "nights").spoken, "60 nights")
        XCTAssertEqual(ProfileTileStat(value: "3", label: "weeks in a row").spoken, "3 weeks in a row")
        XCTAssertEqual(ProfileTileStat(value: "Top 5%", label: "in NYC").spoken, "Top 5% in NYC")
    }
}
