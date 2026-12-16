import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression (#230 sim tests): Profile → Nights built every night's card at once (a VStack over
/// all nights). With 60 nights that was 924 accessibility elements and a 20–24 s read before
/// VoiceOver or the UI tests could do anything. The list is lazy now: only the cards near the
/// screen are built, and scrolling builds the rest, with the same ranks.
@MainActor
final class NightsListLazyTests: XCTestCase {

    private let keys = ["sb.access", "sb.refresh", "sb.uid", "sb.username"]
    private var saved: [String: Any] = [:]

    override func setUp() async throws {
        for k in keys { saved[k] = UserDefaults.standard.object(forKey: k) }
        for k in keys { UserDefaults.standard.removeObject(forKey: k) }
        // Photo and tag loads answer empty; nothing leaves the phone.
        StubNetwork.start { _ in (200, "[]") }
    }

    override func tearDown() async throws {
        StubNetwork.stop()
        for k in keys {
            if let v = saved[k] { UserDefaults.standard.set(v, forKey: k) }
            else { UserDefaults.standard.removeObject(forKey: k) }
        }
    }

    private static func title(_ i: Int) -> String { String(format: "Outing %02d", i) }

    /// 60 ranked nights, best first, one stop each.
    private func modelWith60Nights() -> AppModel {
        var db = emptyDatabase()
        for i in 1...60 {
            let id = "night-\(i)"
            let stop = "stop-\(i)"
            db.items[stop] = Venue(id: stop, name: "Place \(i)", category: .drinks, eveningId: id,
                                   bucket: i <= 20 ? .loved : i <= 40 ? .fine : .meh)
            db.catRanks[.drinks, default: []].append(stop)
            db.evenings[id] = Evening(id: id, title: Self.title(i), person: "", date: "2026-11-01", stopIds: [stop])
            db.eveningRank.append(id)
            db.eveningBucket[id] = i <= 20 ? .loved : i <= 40 ? .fine : .meh
        }
        let m = AppModel()
        m.db = db
        return m
    }

    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"))
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    private func labels(in root: NSObject) -> [String] {
        var found: [String] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80 else { return }
            if let l = object.accessibilityLabel, !l.isEmpty { found.append(l) }
            if let children = object.accessibilityElements as? [NSObject], !children.isEmpty {
                children.forEach { visit($0, depth: depth + 1) }
                return
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for i in 0..<count {
                    if let child = object.accessibilityElement(at: i) as? NSObject { visit(child, depth: depth + 1) }
                }
                return
            }
            if let view = object as? UIView {
                for sub in view.subviews where !sub.isHidden { visit(sub, depth: depth + 1) }
            }
        }
        visit(root, depth: 0)
        return found
    }

    private func titlesShown(_ labels: [String]) -> Set<Int> {
        Set((1...60).filter { i in labels.contains { $0.contains(Self.title(i)) } })
    }

    func testOnlyTheCardsNearTheScreenAreBuiltAndScrollingBuildsTheRest() throws {
        try Self.enableAccessibility()
        let m = modelWith60Nights()
        let host = UIHostingController(rootView: AnyView(
            NavigationStack { ScrollView { NightsView(model: m) } }))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 852)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }

        let top = labels(in: host.view)
        let shownAtTop = titlesShown(top)
        // The #1 night is the hero above this list on Profile, so the list starts at #2.
        XCTAssertFalse(shownAtTop.contains(1), "the #1 night is the hero, not a card here")
        XCTAssertTrue(shownAtTop.contains(2), "the #2 night is on screen: \(top.prefix(40))")
        XCTAssertFalse(shownAtTop.contains(60), "the 60th card isn't built before it's near the screen")
        XCTAssertLessThan(shownAtTop.count, 20, "cards built at the top: \(shownAtTop.sorted())")
        XCTAssertLessThan(top.count, 400, "accessibility elements at the top (924 before)")
        // #2 is in the top three, so its rank is a trophy, read as "Rank 2" (`NightRankColumn`).
        XCTAssertTrue(top.contains { $0.contains("Rank 2") }, "ranks as before: a trophy for #2 on the first card")

        // Scroll to the end: the last cards are built, with their ranks.
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let scroll = try XCTUnwrap(all(host.view).compactMap { $0 as? UIScrollView }
            .max { $0.contentSize.height < $1.contentSize.height })
        for _ in 0..<12 {
            let bottom = max(0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        }
        let end = labels(in: host.view)
        XCTAssertTrue(titlesShown(end).contains(60), "the last night is built once scrolled to: \(end.suffix(40))")
        XCTAssertTrue(end.contains { $0.contains("#60") }, "with its rank")
    }
}
