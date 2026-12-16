import XCTest
import SwiftUI
@testable import LoreApp

/// Round-4 XL check on Settings: at AX3 a row's title ("Blocked people", "Terms of Service")
/// wrapped with its second line under the icon at the row's left edge. At accessibility sizes
/// the icon now sits above the title, so the title has the whole width to itself.
@MainActor
final class SettingsRowLabelXLTests: XCTestCase {

    private func width<V: View>(_ view: V, size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
            .width
    }

    func testIconAboveTitleOnlyAtAccessibilitySizes() {
        XCTAssertTrue(SettingsRowLabel.iconAboveTitle(at: .accessibility1))
        XCTAssertTrue(SettingsRowLabel.iconAboveTitle(at: .accessibility3))
        XCTAssertFalse(SettingsRowLabel.iconAboveTitle(at: .large))
        XCTAssertFalse(SettingsRowLabel.iconAboveTitle(at: .xxxLarge))
    }

    /// At AX3 nothing sits beside the title: the label is exactly as wide as its title on one line.
    func testTitleHasTheWholeWidthAtAccessibilityXL() {
        for title in ["Blocked people", "Terms of Service", "Private account"] {
            let label = width(SettingsRowLabel(title: title, icon: "hand.raised"), size: .accessibility3)
            let text = width(Text(title), size: .accessibility3)
            XCTAssertEqual(label, text, accuracy: 1, "\(title): something sits beside the title at AX3")
        }
    }

    /// At the standard size the icon stays beside the title, as before.
    func testIconBesideTitleAtStandardSize() {
        let label = width(SettingsRowLabel(title: "Blocked people", icon: "hand.raised"), size: .large)
        let text = width(Text("Blocked people"), size: .large)
        XCTAssertGreaterThan(label, text + 10)
    }

    /// At AX3 a switch beside "Private account" squeezed it to one word per line; at the
    /// accessibility sizes the switch goes under the title instead.
    func testPrivateAccountSwitchStacksOnlyAtAccessibilitySizes() {
        XCTAssertFalse(SettingsView.toggleStacks(at: .large))
        XCTAssertFalse(SettingsView.toggleStacks(at: .xxxLarge))
        XCTAssertTrue(SettingsView.toggleStacks(at: .accessibility1))
        XCTAssertTrue(SettingsView.toggleStacks(at: .accessibility5))
    }
}
