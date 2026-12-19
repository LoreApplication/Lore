import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// What's New's app side (docs/whats-new.md). The rules are tested in LoreCore (WhatsNewTests);
/// these check what only the app can: the build's version parses, every highlight's SF Symbol
/// exists, and the sheet uses Theme's Dynamic Type styles.
final class WhatsNewViewTests: XCTestCase {

    /// If the Version in Xcode (`MARKETING_VERSION`) didn't parse, no popup would ever show.
    func testThisBuildsVersionParses() {
        let version = WhatsNewEvaluator.appShortVersion
        XCTAssertNotNil(AppVersion(version), "MARKETING_VERSION \"\(version)\" must look like 1.0 or 2.1.3")
    }

    /// A misspelled symbol draws nothing, silently.
    func testEveryHighlightSymbolExists() {
        for release in WhatsNewCatalog.releases + [WhatsNewCatalog.sample] {
            for f in release.features {
                XCTAssertNotNil(UIImage(systemName: f.symbol),
                                "\(release.id): \"\(f.symbol)\" isn't an SF Symbol (check the SF Symbols app)")
            }
        }
    }

    func testSheetFollowsDynamicType() {
        XCTAssertEqual(WhatsNewView.titleFont, Theme.display)
        XCTAssertEqual(WhatsNewView.subtitleFont, Theme.body)
        XCTAssertEqual(WhatsNewView.detailFont, Theme.meta)
    }

    /// #335 finding 57: the sheet said "LORE 2.0" (the sample's version) in a 1.0 app. It names
    /// the version in the app's own Info.plist.
    func testOverlineNamesThisAppsVersion() throws {
        let version = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        let parsed = try XCTUnwrap(AppVersion(version))
        XCTAssertEqual(WhatsNewView.overline, "LORE \(parsed)")
    }
}
