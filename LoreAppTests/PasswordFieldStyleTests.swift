import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// Regression test for preview round 11 (every login and sign-up shot): the password field was a
/// plain SecureField with the lighter `Theme.border` outline and `Theme.body`, so it didn't match
/// the email field above it (`Theme.fieldBorder`, `Theme.fieldBody(at:)`). It is now drawn in the
/// same `AppFieldBox`. Before the fix `testPasswordBorderMatchesEmailBorder` fails in light and
/// dark (E3DBD1 against 8F8882 in light), and the font check fails at accessibility sizes.
@MainActor
final class PasswordFieldStyleTests: XCTestCase {

    /// What the login form drew at `size` and `style`: its two fields, their frames in window
    /// points, and the window drawn at @2x.
    private struct Drawn {
        let email: UIView
        let emailFont: UIFont?
        let password: UITextField
        let emailFrame: CGRect
        let passwordFrame: CGRect
        let image: UIImage
    }

    private func drawLogin(size: DynamicTypeSize, style: UIUserInterfaceStyle,
                           file: StaticString = #filePath, line: UInt = #line) throws -> Drawn {
        let view = LoginView(auth: AuthModel())
        let host = UIHostingController(rootView: AnyView(view.environment(\.dynamicTypeSize, size)))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: XLLayoutProbe.phone.width, height: 1_600)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.isHidden = false
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        defer {
            window.isHidden = true
            window.rootViewController = nil
        }
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let views = all(host.view)
        let password = try XCTUnwrap(views.compactMap { $0 as? UITextField }.first { $0.isSecureTextEntry },
                                     "\(size): no secure password field", file: file, line: line)
        let email: UIView
        let emailFont: UIFont?
        if let field = views.compactMap({ $0 as? UITextField }).first(where: { !$0.isSecureTextEntry }) {
            email = field
            emailFont = field.font
        } else {
            let textView = try XCTUnwrap(views.compactMap { $0 as? UITextView }.first,
                                         "\(size): no email field", file: file, line: line)
            email = textView
            emailFont = textView.font
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return Drawn(email: email, emailFont: emailFont, password: password,
                     emailFrame: email.convert(email.bounds, to: window),
                     passwordFrame: password.convert(password.bounds, to: window), image: image)
    }

    /// The RGBA of `image` at `point` (in points), 0...255.
    private func pixel(_ image: UIImage, at point: CGPoint) -> [Int] {
        guard let cg = image.cgImage else { return [] }
        let x = Int(point.x * image.scale), y = Int(point.y * image.scale)
        var data = [UInt8](repeating: 0, count: 4)
        data.withUnsafeMutableBytes { bytes in
            guard let ctx = CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - y), width: cg.width, height: cg.height))
        }
        return data.map(Int.init)
    }

    private func rgb(_ color: Color, _ style: UIUserInterfaceStyle) -> [Int] {
        let ui = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b].map { Int(($0 * 255).rounded()) }
    }

    private func distance(_ a: [Int], _ b: [Int]) -> Int {
        guard a.count == 4, b.count == 4 else { return .max }
        return (0..<3).map { abs(a[$0] - b[$0]) }.max() ?? .max
    }

    /// The outline down each field's leading edge (the form's 24pt side padding), halfway down the
    /// field, is the same colour, and isn't the page behind it.
    func testPasswordBorderMatchesEmailBorder() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for size in [DynamicTypeSize.large, .accessibility3] {
                let drawn = try drawLogin(size: size, style: style)
                let edge = Theme.spaceXL
                let emailEdge = pixel(drawn.image, at: CGPoint(x: edge, y: drawn.emailFrame.midY))
                let passwordEdge = pixel(drawn.image, at: CGPoint(x: edge, y: drawn.passwordFrame.midY))
                let page = pixel(drawn.image, at: CGPoint(x: edge / 2, y: drawn.passwordFrame.midY))
                let what = "\(style == .dark ? "dark" : "light") \(size)"
                XCTAssertGreaterThan(distance(emailEdge, page), 20,
                                     "\(what): no outline drawn at the email field's edge (\(emailEdge) vs page \(page))")
                XCTAssertLessThanOrEqual(distance(emailEdge, passwordEdge), 6,
                                         "\(what): password outline \(passwordEdge) vs email outline \(emailEdge)")
            }
        }
    }

    /// Same text size as the email field, at every size, and the same inset from the box.
    func testPasswordFontAndPaddingMatchEmail() throws {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            let drawn = try drawLogin(size: size, style: .light)
            let emailSize = try XCTUnwrap(drawn.emailFont?.pointSize, "\(size): email font")
            let passwordSize = try XCTUnwrap(drawn.password.font?.pointSize, "\(size): password font")
            XCTAssertEqual(passwordSize, emailSize, accuracy: 0.5, "\(size): password font vs email font")
            if drawn.email is UITextView {
                XCTAssertEqual(emailSize, appFieldUIFont(at: size).pointSize, accuracy: 0.5, "\(size)")
            }
            XCTAssertEqual(drawn.passwordFrame.minX, drawn.emailFrame.minX, accuracy: 1,
                           "\(size): password text inset differs from the email field's")
        }
    }

    /// Still a secure field; the shared box is the one AppTextField uses.
    func testPasswordStaysSecureAndBoxUsesFieldBorder() throws {
        let drawn = try drawLogin(size: .large, style: .light)
        XCTAssertTrue(drawn.password.isSecureTextEntry)
        for style in [UIUserInterfaceStyle.light, .dark] {
            XCTAssertEqual(rgb(AppFieldBox.border, style), rgb(Theme.fieldBorder, style))
            XCTAssertNotEqual(rgb(AppFieldBox.border, style), rgb(Theme.border, style))
        }
    }
}
