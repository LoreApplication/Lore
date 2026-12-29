import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Loading (Noah, Dec 23 2026): one calm loader on every page, and a launch screen that is the
/// app's own ground.
@MainActor
final class LoreLoaderTests: XCTestCase {

    func testTheLoaderFitsASmallPhoneAtXL() {
        for screen in StateScreen.allCases {
            for width in [CGFloat(320), 393] {
                let size = XLLayoutProbe.fittingSize(ScreenLoading(screen: screen), width: width)
                XCTAssertLessThanOrEqual(size.width, width + 1, "\(screen) at \(width)")
                XCTAssertGreaterThan(size.height, CGFloat(RouteLoader.height), "\(screen): the route and its line")
            }
        }
    }

    func testARowStaysSmallerThanAPage() {
        let row = XLLayoutProbe.fittingSize(ScreenLoading(screen: .lists, compact: true), width: 393)
        let page = XLLayoutProbe.fittingSize(ScreenLoading(screen: .lists), width: 393)
        XCTAssertGreaterThanOrEqual(row.height, Theme.minTarget)
        XCTAssertLessThan(row.height, page.height)
    }

    /// It's as tall as the system's spinner, so a row or a button is no taller while it waits.
    func testTheSmallLoaderIsNoTallerThanTheSpinner() {
        let size = XLLayoutProbe.fittingSize(ProgressView().progressViewStyle(RouteProgressStyle()), width: 200)
        XCTAssertEqual(size.width, CGFloat(RouteLoaderSize.inline.width), accuracy: 1)
        XCTAssertEqual(size.height, 20, accuracy: 1)
    }

    func testTheLaunchScreenIsTheAppsDarkGround() throws {
        let app = Bundle(for: AppModel.self)
        let launch = try XCTUnwrap(app.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        let name = try XCTUnwrap(launch["UIColorName"] as? String)
        for style in [UIUserInterfaceStyle.dark, .light] {
            let color = try XCTUnwrap(UIColor(named: name, in: app, compatibleWith: UITraitCollection(userInterfaceStyle: style)))
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
            let red = Int((r * 255).rounded()), green = Int((g * 255).rounded()), blue = Int((b * 255).rounded())
            XCTAssertEqual(red << 16 | green << 8 | blue, Int(FaceliftPalette.background.dark))
            XCTAssertEqual(a, 1, accuracy: 0.001)
        }
        XCTAssertEqual(AppearancePreference.defaultValue, .dark, "what the launch screen matches")
    }
}
