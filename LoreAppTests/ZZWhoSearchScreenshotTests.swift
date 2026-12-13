import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of "Who was there?" search (#200) for review: empty (faces),
/// "je" typed (grouped results), "Theo" typed ("+ Add"), selected faces, a contact picked, and
/// "Send the night to …". Each is drawn in a real window at iPhone size in light, dark and
/// accessibility XL text (a taller window). PNGs go to `Screens/` at the repo root as
/// `<screen>-<light|dark|xl>.png`; CI uploads them and publishes them to
/// `preview-screens/<run_id>`. Made-up data only, nothing over the network.
@MainActor
final class ZZWhoSearchScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
    ]

    func testWhoSearchScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        // Signed out for the whole run, so the screens' loads (friends, your profile) never
        // leave the process.
        let keys = ["sb.access", "sb.refresh", "sb.uid"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        defer { for (k, v) in zip(keys, saved) { UserDefaults.standard.set(v, forKey: k) } }
        for name in ["who", "who-search", "who-add", "who-selected", "who-contacts", "who-invite-batch"] {
            try snap(name, settle: 1.0) { ScreenshotHarness(screen: name, auth: AuthModel()) }
        }
    }

    private func snap<V: View>(_ name: String, settle: TimeInterval, _ make: () -> V) throws {
        for v in variants {
            let view = make()
                .environment(\.dynamicTypeSize, v.size)
                .environment(\.colorScheme, v.style == .dark ? .dark : .light)
            let host = UIHostingController(rootView: AnyView(view))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: v.height)
            window.overrideUserInterfaceStyle = v.style
            if v.size.isAccessibilitySize {
                window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraLarge
            }
            window.rootViewController = host
            window.makeKeyAndVisible()
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(settle))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            host.dismiss(animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            window.isHidden = true
            window.rootViewController = nil
            let file = "\(name)-\(v.label).png"
            let png = try XCTUnwrap(image.pngData(), file)
            try png.write(to: Self.outDir.appendingPathComponent(file))
            let attachment = XCTAttachment(image: image)
            attachment.name = file
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
