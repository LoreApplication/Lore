import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The UI preview's `delete-account-confirm` shot opens Delete account on the confirm step with
/// "maya_f" typed (`previewConfirming`, `previewTyped`). The app's own init must still open on the
/// first step with nothing typed.
@MainActor
final class DeleteAccountPreviewTests: XCTestCase {

    /// The text inputs `view` drew in a phone-sized window (a UITextField at the default size).
    private func textFields<V: View>(_ view: V) -> [UITextField] {
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, .large)))
        let window = UIWindow(frame: CGRect(origin: .zero, size: XLLayoutProbe.phone))
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        return all(host.view).compactMap { $0 as? UITextField }
    }

    private func auth() -> AuthModel {
        let auth = AuthModel()
        auth.currentUsername = "maya_f"
        return auth
    }

    func testAppInitOpensOnTheWarningStep() {
        let fields = textFields(DeleteAccountView(auth: auth(), isPresented: .constant(true)))
        XCTAssertTrue(fields.isEmpty, "the first step has no field; got \(fields.map(\.text))")
    }

    func testPreviewInitOpensOnTheConfirmStepWithTheUsernameTyped() {
        let fields = textFields(DeleteAccountView(auth: auth(), isPresented: .constant(true),
                                                  previewConfirming: true, previewTyped: "maya_f"))
        XCTAssertEqual(fields.map(\.text), ["maya_f"])
    }
}
