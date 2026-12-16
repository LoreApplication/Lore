import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Where "Add past nights" starts (Ben's call, Dec 13): after Find friends in onboarding, in
/// Settings, and on Nights while it's empty. Reads each screen the way VoiceOver does and taps
/// the button it finds (`ScreenElements`).
@MainActor
final class PastNightsEntryTests: XCTestCase {

    private func withElements<V: View>(_ view: V, _ body: ([NSObject]) throws -> Void) throws {
        try ScreenElements.read(view, body)
    }

    private func button(_ label: String, in elements: [NSObject]) -> NSObject? {
        ScreenElements.button(label, in: elements)
    }

    /// The profile redesign (#191) has no empty Nights list: a new account sees the empty #1
    /// frame instead, so "Add past nights" sits under its "Log last night →".
    func testAnEmptyNightsOffersPastNightsUnderLogLastNight() throws {
        var logged = 0, past = 0
        let nights = ScrollView {
            HeroPlaceholder(kind: .own, onAction: { logged += 1 }, onAddPastNights: { past += 1 })
        }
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

    /// A friend's empty frame is about them, not your past nights.
    func testAFriendsEmptyFrameDoesnt() throws {
        try withElements(ScrollView { HeroPlaceholder(kind: .friend(name: "Lee"), onAction: {}) }) { elements in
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
