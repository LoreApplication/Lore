import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression (#230 sim tests): the stop search field on New night out is
/// `TextField("Search a place", text:, prompt: Text(""))`. The empty prompt hides iOS's grey
/// placeholder (a SwiftUI one, hidden from VoiceOver, is drawn instead) and took the field's name
/// with it, so VoiceOver read just "text field". It is now labelled "Search a place", as
/// AppTextField is. Before the fix no element over the field had that name.
@MainActor
final class StopSearchFieldAccessibilityTests: XCTestCase {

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

    /// The names VoiceOver has for each text field on the screen: its own label and the label of
    /// every accessibility element whose centre is over it.
    private func textFieldNames() throws -> [[String]] {
        try Self.enableAccessibility()
        let view = StopSearchField(stops: .constant([]), city: nil).padding().background(Theme.background)
        let host = UIHostingController(rootView: AnyView(view))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 400)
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
        let fields = all(host.view).compactMap { $0 as? UITextField }
        let objects = accessibilityObjects(host.view)
        return fields.map { field in
            let frame = UIAccessibility.convertToScreenCoordinates(field.bounds, in: field).insetBy(dx: -4, dy: -4)
            let own = (field.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let over = objects.filter { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }.map { $0.label }
            return (own.isEmpty ? [] : [own]) + over
        }
    }

    func testSearchFieldIsNamedSearchAPlace() throws {
        let names = try textFieldNames()
        XCTAssertEqual(names.count, 1, "expected one text field")
        XCTAssertTrue(names.first?.contains("Search a place") == true,
                      "VoiceOver names for the search field: \(names.first ?? [])")
    }

    func testLabelMatchesThePlaceholder() {
        XCTAssertEqual(StopSearchField.label, "Search a place")
    }
}
