import XCTest
import SwiftUI
import UIKit
import LoreCore
@testable import LoreApp

/// [DO NOT MERGE] CI-check branch only: screenshots of the round 3 Profile, friend profile and
/// feed cards, drawn in a real window at iPhone size in light, dark and accessibility XL text (a
/// taller window), the same way as #202. PNGs go to `Screens/` at the repo root as
/// `<screen>-<light|dark|xl>.png`; CI publishes them to `preview-screens/<run_id>`. Fake data
/// only, nothing over the network (the drawn photos are files).
@MainActor
final class ZZProfileSimpleScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
    ]

    func testProfileSimpleScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        for name in ProfileShots.screens where !name.hasSuffix("-dark") {
            try snap(name, settle: name.contains("friend") || name.contains("scrolled") ? 3.5 : 2.5)
        }
        try snap("feed-cards", settle: 2.0)
        // Try this night (the ••• and long-press menus, the route card) and Settings → Hidden
        // from your people.
        for name in ProfileShots.tryScreens {
            try snap(name, settle: 2.0)
        }
    }

    private func snap(_ name: String, settle: TimeInterval) throws {
        for v in variants {
            let view = ScreenshotHarness(screen: name, auth: AuthModel())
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
        }
    }
}
