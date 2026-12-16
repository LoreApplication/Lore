import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression (#230 sim tests): Feed and Profile shared one ScrollView in RootView, so after
/// scrolling the feed, Profile opened just as far down. Each tab now has its own ScrollView
/// (`TabScrollPages`), kept while the other tab is shown: a tab opens at its own place, and
/// switching back restores where it was.
@MainActor
final class TabScrollPositionTests: XCTestCase {

    private final class Selection: ObservableObject {
        @Published var tab: AppTab = .feed
    }

    private struct Harness: View {
        @ObservedObject var selection: Selection
        /// As RootView builds Profile: a page that is its own ScrollView (its tab bar pins).
        var profileScrollsItself = false
        var body: some View {
            TabScrollPages(tab: selection.tab, feed: {
                VStack(spacing: 0) {
                    ForEach(0..<60) { i in Text("Feed row \(i)").frame(height: 80) }
                }
            }, profile: {
                if profileScrollsItself {
                    ScrollView { profileRows }
                } else {
                    profileRows
                }
            }, profileScrollsItself: profileScrollsItself)
        }

        private var profileRows: some View {
            VStack(spacing: 0) {
                ForEach(0..<40) { i in Text("Profile row \(i)").frame(height: 80) }
            }
        }
    }

    private func settle(_ host: UIViewController) {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    /// The tab's ScrollView, told apart by its content: 60 feed rows, 40 profile rows.
    private func scrollView(_ tab: AppTab, in host: UIViewController) -> UIScrollView? {
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let height: CGFloat = tab == .feed ? 60 * 80 : 40 * 80
        return all(host.view).compactMap { $0 as? UIScrollView }
            .first { abs($0.contentSize.height - height) < 2 }
    }

    func testEachTabKeepsItsOwnScrollPosition() throws {
        try checkEachTabKeepsItsOwnScrollPosition(profileScrollsItself: false)
    }

    /// RootView's Profile is a ScrollView already (its Nights/Spots/Map/Stats bar pins): it isn't
    /// put in a second one, and keeps its place the same way.
    func testAProfileThatScrollsItselfKeepsItsOwnScrollPosition() throws {
        try checkEachTabKeepsItsOwnScrollPosition(profileScrollsItself: true)
    }

    private func checkEachTabKeepsItsOwnScrollPosition(profileScrollsItself: Bool) throws {
        let selection = Selection()
        let host = UIHostingController(rootView: Harness(selection: selection,
                                                         profileScrollsItself: profileScrollsItself))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 800)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        settle(host)

        // Scroll the feed well down.
        let feed = try XCTUnwrap(scrollView(.feed, in: host), "the feed's scroll view")
        feed.setContentOffset(CGPoint(x: 0, y: 1_500), animated: false)
        settle(host)
        XCTAssertEqual(feed.contentOffset.y, 1_500, accuracy: 1)

        // Profile opens at its own top, not 1,500 points down.
        selection.tab = .profile
        settle(host)
        let profile = try XCTUnwrap(scrollView(.profile, in: host), "the profile's scroll view")
        XCTAssertFalse(profile === feed, "each tab has its own scroll view")
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        XCTAssertEqual(all(host.view).compactMap { $0 as? UIScrollView }.count, 2,
                       "one scroll view per tab, none wrapped in another")
        XCTAssertLessThan(profile.contentOffset.y + profile.adjustedContentInset.top, 1)
        profile.setContentOffset(CGPoint(x: 0, y: 600), animated: false)
        settle(host)

        // Back to the feed: where it was. And Profile again: where that was.
        selection.tab = .feed
        settle(host)
        XCTAssertEqual(try XCTUnwrap(scrollView(.feed, in: host)).contentOffset.y, 1_500, accuracy: 1)
        selection.tab = .profile
        settle(host)
        XCTAssertEqual(try XCTUnwrap(scrollView(.profile, in: host)).contentOffset.y, 600, accuracy: 1)
    }

    /// A tab is built the first time it's shown, so a launch doesn't load Profile's data too.
    func testATabIsBuiltOnlyOnceShown() throws {
        let selection = Selection()
        selection.tab = .profile
        var labels: [String] = []
        try ScreenElements.read(Harness(selection: selection), height: 800) { labels = ScreenElements.labels($0) }
        XCTAssertTrue(labels.contains("Profile row 0"))
        XCTAssertFalse(labels.contains { $0.hasPrefix("Feed row") }, "the feed isn't built until shown")
    }
}
