import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression (InvitedFriendJourneyTests at ax-xl, Dec 31 2026): Profile's pinned People · Nights ·
/// Gallery had no ground of its own on a main tab, where the sky is the page's ground, so the night
/// cards scrolling up showed through the tabs and could be tapped there. And a night the page
/// scrolled to landed partly behind them.
@MainActor
final class ProfilePinnedTabsTests: XCTestCase {

    /// The slim header card's height over the tabs, about as at XL.
    private static let slimCard: CGFloat = 100
    private static let tile: CGFloat = 600
    private static let before: CGFloat = 300
    private static let card: CGFloat = 294
    private static let after: CGFloat = 2000

    private final class Page: ObservableObject {
        @Published var scrolls = 0
        var tabsHeight: CGFloat = 0
        var hasSky = false
    }

    private struct SkyProbe: View {
        let page: Page
        @Environment(\.tabSky) private var sky

        var body: some View {
            Color.clear.frame(height: 0).onChange(of: sky != nil, initial: true) { _, on in page.hasSky = on }
        }
    }

    /// The page as ProfileV2OwnPage lays it out, on a main tab's sky: a tile, the real tabs pinned, and
    /// pure red where the nights are (`allRed`), or one red card to scroll to.
    private struct Harness: View {
        @ObservedObject var page: Page
        let size: DynamicTypeSize
        let allRed: Bool
        @State private var tabsHeight: CGFloat = 0

        private static let red = Color(.sRGB, red: 1, green: 0, blue: 0)

        private var margin: CGFloat {
            CGFloat(ProfileHeaderPin.scrollMargin(headerHeight: Double(tabsHeight), largeText: size.isAccessibilitySize))
        }

        private var nights: some View {
            VStack(spacing: 0) {
                (allRed ? Self.red : Color.clear).frame(height: ProfilePinnedTabsTests.before)
                Self.red.frame(height: ProfilePinnedTabsTests.card)
                    .profileScrollTarget(.night("landed"))
                (allRed ? Self.red : Color.clear).frame(height: ProfilePinnedTabsTests.after)
            }
            .environment(\.profileScrollMargin, margin)
        }

        private var list: some View {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                Color.clear.frame(height: ProfilePinnedTabsTests.tile)
                Section {
                    nights
                } header: {
                    ProfilePinnedTabs(clearance: ProfilePinnedTabsTests.slimCard, height: $tabsHeight) {
                        ProfileV2TabBar(selection: .constant(.nights))
                    }
                }
            }
        }

        var body: some View {
            ZStack {
                TabSkyGround(tab: .profile)
                VStack(spacing: 0) {
                    SkyProbe(page: page)
                    // Profile's strip of page under the status bar.
                    Theme.background.frame(height: 8)
                    ScrollViewReader { proxy in
                        ScrollView { list }
                            .coordinateSpace(name: ProfileHeaderSpace.name)
                            .onChange(of: page.scrolls) { _, _ in
                                proxy.scrollTo(ProfileScrollID.night("landed"), anchor: .center)
                            }
                    }
                }
            }
            .modifier(TabSkyHost(following: 5))
            .dynamicTypeSize(size)
            .onChange(of: tabsHeight, initial: true) { _, height in page.tabsHeight = height }
        }
    }

    private struct Drawn {
        let pixels: [UInt8]
        let width: Int
        let height: Int

        func isRed(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            return pixels[i] > 200 && pixels[i + 1] < 60 && pixels[i + 2] < 60
        }
    }

    private func settle(_ host: UIViewController) {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    /// One point to a pixel, top down.
    private func draw(_ window: UIWindow) throws -> Drawn {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let cg = try XCTUnwrap(image.cgImage)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: cg.width, height: cg.height,
                                          bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return true
        }
        XCTAssertTrue(drawn)
        return Drawn(pixels: pixels, width: cg.width, height: cg.height)
    }

    /// Scrolls the harness until the tabs are pinned, then hands over the page, its scroll view and window.
    private func pinned(size: DynamicTypeSize, style: UIUserInterfaceStyle, allRed: Bool,
                        _ check: (Page, UIScrollView, UIWindow, UIViewController) throws -> Void) throws {
        let page = Page()
        let host = UIHostingController(rootView: Harness(page: page, size: size, allRed: allRed))
        host.overrideUserInterfaceStyle = style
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
        settle(host)
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        let scroll = try XCTUnwrap(all(host.view).compactMap { $0 as? UIScrollView }.first { $0.bounds.height > 300 })
        scroll.setContentOffset(CGPoint(x: 0, y: Self.tile + 150 - scroll.adjustedContentInset.top), animated: false)
        settle(host)
        XCTAssertTrue(page.hasSky, "the sky is behind the page, as on the real tab")
        XCTAssertGreaterThan(page.tabsHeight, Self.slimCard + 44, "the tabs were measured")
        try check(page, scroll, window, host)
    }

    func testNoNightShowsThroughThePinnedTabs() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
                let what = "\(size), \(style == .dark ? "dark" : "light")"
                try pinned(size: size, style: style, allRed: true) { page, scroll, window, _ in
                    let top = Int(scroll.convert(scroll.bounds, to: window).minY.rounded())
                    let foot = top + Int(page.tabsHeight.rounded())
                    let image = try draw(window)
                    XCTAssertTrue(image.isRed(image.width / 2, foot + 6), "\(what): the nights start under the tabs")
                    var through = 0
                    for y in stride(from: top + 1, to: foot - 1, by: 2) {
                        for x in stride(from: 1, to: image.width, by: 3) where image.isRed(x, y) { through += 1 }
                    }
                    XCTAssertEqual(through, 0, "\(what): a night shows through the tabs")
                }
            }
        }
    }

    /// The whole card the page scrolls to is under the tabs' bottom edge, at the sizes where they stack.
    func testANightThePageScrollsToLandsClearOfThePinnedTabs() throws {
        for size in [DynamicTypeSize.accessibility3, .accessibility5] {
            try pinned(size: size, style: .light, allRed: false) { page, scroll, window, host in
                page.scrolls += 1
                settle(host)
                let frame = scroll.convert(scroll.bounds, to: window)
                let image = try draw(window)
                let rows = (Int(frame.minY)..<image.height).filter { image.isRed(image.width / 2, $0) }
                let first = try XCTUnwrap(rows.first, "\(size): the card isn't on screen")
                XCTAssertGreaterThanOrEqual(CGFloat(first), frame.minY + page.tabsHeight - 1,
                                            "\(size): its top is behind the tabs")
                XCTAssertEqual(CGFloat(rows.count), Self.card, accuracy: 2, "\(size): all of it shows")
                // The room kept over the card is given back: the page is no longer for it.
                let whole = Self.tile + page.tabsHeight + Self.before + Self.card + Self.after
                XCTAssertEqual(scroll.contentSize.height, whole, accuracy: 2, "\(size)")
            }
        }
    }

    private final class Requests: ObservableObject {
        @Published var request: ProfileScrollRequest?
    }

    /// The real page, with a tile over the nights taller than the screen, as at XL.
    private struct OwnPage: View {
        @ObservedObject var requests: Requests
        let model: AppModel

        var body: some View {
            ProfileV2OwnPage(model: model, header: AnyView(Color.clear.frame(height: 1300)),
                             me: CircleOwner(id: ProfileShots.rileyId, firstName: "Riley", initial: "R", avatarURL: nil),
                             photosByNight: [:], coverControls: [:], social: [:], scrollRequest: $requests.request,
                             fixture: ProfileV2Shots.ownFixture(tab: .people).v2)
                .dynamicTypeSize(.accessibility3)
        }
    }

    /// The lazy page hasn't built the Nights tab when it is that far down, and scrolling to a night on
    /// it did nothing: Profile stayed at its top after a night was logged.
    func testANightJustLoggedIsScrolledToBeforeTheNightsAreBuilt() throws {
        let model = AppModel()
        model.db = ProfileShots.rileyDatabase
        let requests = Requests()
        let host = UIHostingController(rootView: OwnPage(requests: requests, model: model))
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
        settle(host)
        func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
        let scroll = try XCTUnwrap(all(host.view).compactMap { $0 as? UIScrollView }.first { $0.bounds.height > 300 })
        func offset() -> CGFloat { scroll.contentOffset.y + scroll.adjustedContentInset.top }
        XCTAssertEqual(offset(), 0, accuracy: 1, "it opens at the top")

        requests.request = ProfileScrollRequest(id: 1, target: .night("n5"))
        let deadline = Date().addingTimeInterval(5)
        while offset() < 1200, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertGreaterThan(offset(), 1200, "the page went down to the nights")
    }
}
