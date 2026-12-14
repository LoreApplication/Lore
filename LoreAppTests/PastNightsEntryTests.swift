import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Where "Add past nights" starts (Ben's call, Dec 13): after Find friends in onboarding, in
/// Settings, and on Nights while it's empty. Reads each screen the way VoiceOver does and taps
/// the button it finds.
@MainActor
final class PastNightsEntryTests: XCTestCase {

    /// Turns on the accessibility runtime, so SwiftUI builds accessibility elements in a test.
    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW))
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"))
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    /// Draws `view` and runs `body` with every labelled accessibility element on it.
    private func withElements<V: View>(_ view: V, _ body: ([NSObject]) throws -> Void) throws {
        try Self.enableAccessibility()
        let host = UIHostingController(rootView: AnyView(view))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 1_600)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        var found: [NSObject] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80 else { return }
            if !(object.accessibilityLabel ?? "").isEmpty { found.append(object) }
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
        visit(host.view, depth: 0)
        try body(found)
    }

    private func button(_ label: String, in elements: [NSObject]) -> NSObject? {
        elements.first { $0.accessibilityLabel == label && $0.accessibilityTraits.contains(.button) }
    }

    func testAnEmptyNightsOffersPastNightsUnderLogLastNight() throws {
        let model = AppModel()
        model.db = AppDatabase()
        var logged = 0, past = 0
        let nights = ScrollView { NightsView(model: model, onLogLastNight: { logged += 1 }, onAddPastNights: { past += 1 }) }
        try withElements(nights) { elements in
            let log = try XCTUnwrap(button("Log last night →", in: elements), "\(elements.compactMap(\.accessibilityLabel))")
            let add = try XCTUnwrap(button("Add past nights", in: elements), "\(elements.compactMap(\.accessibilityLabel))")
            XCTAssertGreaterThanOrEqual(add.accessibilityFrame.minY, log.accessibilityFrame.maxY, "the main button comes first")
            XCTAssertGreaterThanOrEqual(add.accessibilityFrame.height, 44)
            XCTAssertTrue(add.accessibilityActivate())
            XCTAssertEqual([logged, past], [0, 1])
        }
    }

    func testNightsWithANightDoesnt() throws {
        let model = AppModel()
        model.db = AppDatabase()
        model.db.evenings["n"] = Evening(id: "n", title: "Friday dinner", person: "", date: "2026-12-04", stopIds: [])
        model.db.eveningRank = ["n"]
        try withElements(ScrollView { NightsView(model: model) }) { elements in
            XCTAssertNil(button("Add past nights", in: elements))
        }
    }

    /// In onboarding it's the step after Find friends, not a third button on the intro.
    func testTheIntroLeavesPastNightsForAfterFindFriends() throws {
        try withElements(OnboardingView(isPresented: .constant(true))) { elements in
            XCTAssertNotNil(button(OnboardingView.friendsAction, in: elements), "\(elements.compactMap(\.accessibilityLabel))")
            XCTAssertNil(button("Add past nights", in: elements))
        }
    }

    func testSettingsHasIt() throws {
        let settings = SettingsView(model: AppModel(), auth: AuthModel(), profile: ProfileModel(),
                                    privacy: AccountPrivacyModel(), isPresented: .constant(true))
        try withElements(settings) { elements in
            XCTAssertNotNil(button("Add past nights", in: elements), "\(elements.compactMap(\.accessibilityLabel))")
        }
    }
}
