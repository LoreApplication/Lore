import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// Regression tests for Edit Night's "When?" date field, a compact `DatePicker`:
/// - it had no range, so a night could be moved to a future day. It now stops at today, like the
///   logging screen's date pill. Before the fix the picker's `maximumDate` is nil.
/// - its title was `""`, so VoiceOver gave it no name. It is now "When". Before the fix no
///   accessibility element over the picker is named "When".
///
/// SwiftUI builds no accessibility tree in unit tests unless the app's accessibility runtime is
/// on, so the label test switches it on (as `PasswordFieldAccessibilityLabelTests` does).
@MainActor
final class EditNightDateFieldTests: XCTestCase {

    /// Not a server id, so Edit Night loads no tags or photos from the network.
    private let nightId = "local-night-1"

    private func model() -> AppModel {
        let m = AppModel()
        var db = emptyDatabase()
        db.evenings[nightId] = Evening(id: nightId, title: "Tacos night", person: "Sam",
                                       date: "2026-12-06", stopIds: [])
        m.db = db
        return m
    }

    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
                                   "accessibility runtime not available")
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"),
                                   "accessibility switch not available")
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    /// Every accessibility object under `root` with its label and frame.
    private func accessibilityObjects(_ root: NSObject) -> [(label: String, frame: CGRect)] {
        var out: [(label: String, frame: CGRect)] = []
        func visit(_ object: NSObject, depth: Int) {
            guard depth < 80 else { return }
            let label = (object.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty { out.append((label, object.accessibilityFrame)) }
            if let children = object.accessibilityElements as? [NSObject], !children.isEmpty {
                for child in children { visit(child, depth: depth + 1) }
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
        return out
    }

    /// Hosts Edit Night in a phone-sized window, runs `check` on its date picker, then closes it.
    private func withDatePicker(_ check: (UIDatePicker, UIView) throws -> Void) throws {
        let view = EditNightView(eveningId: nightId, model: model(), isPresented: .constant(true))
        let host = UIHostingController(rootView: AnyView(view))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 1_200)
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let picker = try XCTUnwrap(all(host.view).compactMap { $0 as? UIDatePicker }.first,
                                   "Edit Night has no date picker")
        try check(picker, host.view)
    }

    /// Regression: opened before the night was here, the sheet stayed blank and Save wrote that over the
    /// night: no name, no stops. Now Save waits, and the night comes in when it's there.
    func testANightThatIsntHereYetCantBeSavedOver() throws {
        let model = model()
        let night = model.db
        model.db = emptyDatabase()
        try ScreenElements.onScreen(EditNightView(eveningId: nightId, model: model, isPresented: .constant(true)),
                                    height: 1_600) { root in
            let blank = ScreenElements.elements(in: root)
            let waits = try XCTUnwrap(ScreenElements.button("Save changes", in: blank), "\(ScreenElements.labels(blank))")
            XCTAssertTrue(waits.accessibilityTraits.contains(.notEnabled))
            model.db = night
            Until.spin {
                let now = ScreenElements.elements(in: root)
                return ScreenElements.button("Save changes", in: now)?.accessibilityTraits.contains(.notEnabled) == false
                    && now.contains { $0.accessibilityValue == night.evenings[nightId]?.title }
            }
            let filled = ScreenElements.elements(in: root)
            let saves = try XCTUnwrap(ScreenElements.button("Save changes", in: filled), "\(ScreenElements.labels(filled))")
            XCTAssertFalse(saves.accessibilityTraits.contains(.notEnabled))
            let values = filled.compactMap(\.accessibilityValue)
            let title = try XCTUnwrap(night.evenings[nightId]?.title)
            XCTAssertTrue(values.contains(title), "its name is in the field: \(values)")
        }
    }

    /// A night can't be moved to a future day: the picker stops at today.
    func testEditNightDateExcludesFutureDays() throws {
        try withDatePicker { picker, _ in
            XCTAssertEqual(picker.datePickerMode, .date)
            let max = try XCTUnwrap(picker.maximumDate, "future dates can be picked")
            XCTAssertLessThanOrEqual(max, Date())
            XCTAssertEqual(isoString(max), isoString(Date()))
            // The night's own date still shows.
            XCTAssertEqual(isoString(picker.date), "2026-12-06")
        }
    }

    /// VoiceOver names the field "When".
    func testEditNightDateIsLabelledWhen() throws {
        try Self.enableAccessibility()
        try withDatePicker { picker, root in
            let frame = UIAccessibility.convertToScreenCoordinates(picker.bounds, in: picker).insetBy(dx: -4, dy: -4)
            @MainActor func spoken() -> [String] {
                let own = (picker.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let over = accessibilityObjects(root)
                    .filter { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
                    .map { $0.label }
                return (own.isEmpty ? [] : [own]) + over
            }
            Until.spin { spoken().contains("When") }
            let names = spoken()
            XCTAssertTrue(names.contains("When"), "VoiceOver names for the date field: \(names)")
        }
    }
}
