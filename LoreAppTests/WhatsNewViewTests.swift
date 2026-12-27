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
        for release in WhatsNewCatalog.releases + [WhatsNewCatalog.lore11Draft, WhatsNewCatalog.sample] {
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

    func testOverlineNamesTheVersion() {
        XCTAssertEqual(WhatsNewView.overline(WhatsNewCatalog.sample), "LORE 2.0")
        XCTAssertEqual(WhatsNewView.overline(WhatsNewCatalog.lore11Draft), "LORE 1.1")
    }
}
