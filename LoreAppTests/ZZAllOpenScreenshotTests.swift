import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of #191's profile screens after the fixes from run 49042291954,
/// drawn the same way as `claude/shots-all-open` (#202): a real window at iPhone size in light,
/// dark and accessibility XL text (a taller window). PNGs go to `Screens/` at the repo root as
/// `<screen>-<light|dark|xl>.png`; CI uploads them and publishes them to
/// `preview-screens/<run_id>`. Fake data only, nothing over the network.
@MainActor
final class ZZAllOpenScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
    ]

    func testAllOpenScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        defer { ScreenshotHarness.screen = nil }

        // #191: the profile redesign (the dark variant covers `profile-own-top-dark`).
        for name in ProfileShots.screens where !name.hasSuffix("-dark") {
            try harness(name, settle: name.contains("friend") || name.contains("scrolled") ? 2.5 : 1.5)
        }
    }

    // MARK: Drawing

    /// A `ScreenshotHarness` screen, as `-LoreShotScreen <name>` opens it.
    private func harness(_ name: String, settle: TimeInterval) throws {
        try snap(name, settle: settle, before: {
            // The made-up feed only shows while the harness says this screen is on.
            ScreenshotHarness.screen = name == "log-empty-close" ? name : nil
        }) {
            ScreenshotHarness(screen: name, auth: AuthModel())
        }
        ScreenshotHarness.screen = nil
    }

    private func snap<V: View>(_ name: String, settle: TimeInterval, before: () -> Void = {},
                               _ make: () -> V) throws {
        for v in variants {
            before()
            let view = make()
                .environment(\.dynamicTypeSize, v.size)
                .environment(\.colorScheme, v.style == .dark ? .dark : .light)
            let host = UIHostingController(rootView: AnyView(view))
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
            window.frame = CGRect(x: 0, y: 0, width: 393, height: v.height)
            window.overrideUserInterfaceStyle = v.style
            // Sheets don't inherit the SwiftUI environment above, so set XL text on the window's
            // traits too (AX3 is accessibilityExtraLarge): presented screens then draw at XL.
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
