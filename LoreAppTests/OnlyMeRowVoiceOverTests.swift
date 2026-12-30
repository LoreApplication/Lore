import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// The "Only me" switch on a night being logged, as VoiceOver finds it. The nightly's largest-text
/// journey listed a switch with no name there (Dec 25 2026): the control SwiftUI draws inside the
/// toggle, which VoiceOver never stops on. These check what it does stop on.
@MainActor
final class OnlyMeRowVoiceOverTests: XCTestCase {
    /// Everything VoiceOver can stop on under `root`, named or not. It doesn't look inside an element
    /// it stops on.
    private func stops(in root: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 80 else { return [] }
        if let view = root as? UIView, view.isHidden || view.accessibilityElementsHidden { return [] }
        if root.isAccessibilityElement { return [root] }
        var children = (root.accessibilityElements as? [NSObject]) ?? []
        if children.isEmpty {
            let count = root.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                children = (0..<count).compactMap { root.accessibilityElement(at: $0) as? NSObject }
            }
        }
        if children.isEmpty, let view = root as? UIView { children = view.subviews }
        return children.flatMap { stops(in: $0, depth: depth + 1) }
    }

    func testTheSwitchIsOneNamedStopAtEveryTextSize() throws {
        for size in [DynamicTypeSize.large, .accessibility3, .accessibility5] {
            try ScreenElements.read(OnlyMeRow(isOn: .constant(false)), size: size) { _ in
                let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).first { !$0.isHidden && $0.rootViewController is UIHostingController<AnyView> })
                let found = stops(in: try XCTUnwrap(window.rootViewController?.view))
                XCTAssertEqual(found.map { $0.accessibilityLabel ?? "(no name)" }, [OnlyMeCopy.title], "\(size)")
                // Off: who will see it, not what the switch would do (it said "Nobody else can see this").
                XCTAssertEqual(found.first?.accessibilityHint,
                               NightAudience.logLine(onlyMe: false, isPrivateAccount: MyAccountPrivacy.shared.isPrivate), "\(size)")
            }
        }
    }
}
