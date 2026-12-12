import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// [DO NOT MERGE] Screenshots of the overlapping-nights screens for review: each `overlap-…`
/// screen drawn in a real window at iPhone size, light, dark and accessibility XL text (taller
/// window). PNGs go to `Screens/` at the repo root; CI uploads and publishes them. Fakes only.
@MainActor
final class OverlapSnapshotTests: XCTestCase {
    private static let outDir: URL = {
        var url = URL(fileURLWithPath: #filePath)
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        return url.appendingPathComponent("Screens", isDirectory: true)
    }()

    func testOverlapScreens() throws {
        try FileManager.default.createDirectory(at: Self.outDir, withIntermediateDirectories: true)
        let variants: [(UIUserInterfaceStyle, DynamicTypeSize, String, CGFloat)] = [
            (.light, .large, "light", 852), (.dark, .large, "dark", 852), (.light, .accessibility3, "xl", 2400),
        ]
        for name in OverlapShots.screens {
            for (style, size, label, height) in variants {
                if name == "overlap-card" && label == "xl" { continue }
                let view = OverlapShotScreen(name: name).environment(\.dynamicTypeSize, size)
                let host = UIHostingController(rootView: AnyView(view))
                let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
                window.frame = CGRect(x: 0, y: 0, width: name == "overlap-card" ? 360 : 393,
                                      height: name == "overlap-card" ? 640 : height)
                window.overrideUserInterfaceStyle = style
                window.rootViewController = host
                window.isHidden = false
                host.view.frame = window.bounds
                host.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(1.2))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 2
                let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                    _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
                }
                window.isHidden = true
                window.rootViewController = nil
                let file = "\(name)-\(label).png"
                let png = try XCTUnwrap(image.pngData(), file)
                try png.write(to: Self.outDir.appendingPathComponent(file))
            }
        }
    }
}
