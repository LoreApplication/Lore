import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of "the night writes itself" (#226) for review: each
/// `AutoDraftShots.screens` screen drawn in a real window at iPhone size, in light, dark and
/// accessibility XL text (a taller window). PNGs go to `Screens/` at the repo root as
/// `<screen>-<light|dark|xl|xl-dark>.png`; CI uploads them and publishes them to `preview-screens/<run_id>`.
/// Made-up data only, nothing over the network.
@MainActor
final class ZZAutoDraftScreenshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    private let variants: [(style: UIUserInterfaceStyle, size: DynamicTypeSize, label: String, height: CGFloat)] = [
        (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
        (.dark, .accessibility3, "xl-dark", 2400),
    ]

    func testAutoDraftScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        for name in AutoDraftShots.screens {
            for v in variants {
                let view = AutoDraftShotScreen(name: name)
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
                RunLoop.main.run(until: Date().addingTimeInterval(1.0))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 2
                let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                    _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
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
}
