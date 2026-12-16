import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression test: the login form's password field was `SecureField("")` with no accessibility
/// label, so VoiceOver read it with no name ("secure text field"). It is now labelled "Password",
/// and the two "Choose a new password" fields are labelled with their visible labels instead of
/// their placeholder. Before the fix `testLoginPasswordFieldIsLabelledPassword` finds no element
/// named "Password" over the field.
///
/// SwiftUI builds no accessibility tree in unit tests unless the app's accessibility runtime is
/// on, so the test switches it on (the same switch the AccessibilitySnapshot library flips) and
/// reads what VoiceOver would: the accessibility elements over each secure field.
@MainActor
final class PasswordFieldAccessibilityLabelTests: XCTestCase {

    /// Turns on the accessibility runtime so SwiftUI builds accessibility elements.
    private static func enableAccessibility() throws {
        let handle = try XCTUnwrap(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
                                   "accessibility runtime not available")
        let symbol = try XCTUnwrap(dlsym(handle, "_AXSApplicationAccessibilitySetEnabled"),
                                   "accessibility switch not available")
        typealias SetEnabled = @convention(c) (Int32) -> Void
        unsafeBitCast(symbol, to: SetEnabled.self)(1)
    }

    /// Every accessibility object under `root` (containers and leaves) with its label and frame.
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

    /// The names VoiceOver has for each secure field on `view`, top to bottom: the field's own
    /// label and the label of every accessibility element whose centre is over the field.
    private func secureFieldNames<V: View>(_ view: V) throws -> [[String]] {
        try Self.enableAccessibility()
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
        let fields = all(host.view).compactMap { $0 as? UITextField }.filter(\.isSecureTextEntry)
            .sorted { $0.convert($0.bounds, to: nil).minY < $1.convert($1.bounds, to: nil).minY }
        let objects = accessibilityObjects(host.view)
        return fields.map { field in
            // Accessibility frames are in screen coordinates.
            let frame = UIAccessibility.convertToScreenCoordinates(field.bounds, in: field).insetBy(dx: -4, dy: -4)
            let own = (field.accessibilityLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let over = objects.filter { frame.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }.map { $0.label }
            return (own.isEmpty ? [] : [own]) + over
        }
    }

    func testLoginPasswordFieldIsLabelledPassword() throws {
        let names = try secureFieldNames(LoginView(auth: AuthModel()))
        XCTAssertEqual(names.count, 1, "expected one password field on the login form")
        XCTAssertTrue(names.first?.contains("Password") == true,
                      "VoiceOver names for the password field: \(names.first ?? [])")
    }

    func testNewPasswordFieldsAreLabelledLikeTheirVisibleLabels() throws {
        let names = try secureFieldNames(SetNewPasswordView(auth: AuthModel()))
        XCTAssertEqual(names.count, 2, "expected two password fields")
        guard names.count == 2 else { return }
        XCTAssertTrue(names[0].contains("New password"), "first field: \(names[0])")
        XCTAssertTrue(names[1].contains("Confirm new password"), "second field: \(names[1])")
    }
}
