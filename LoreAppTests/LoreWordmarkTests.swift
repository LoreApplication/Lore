import XCTest
import SwiftUI
import UIKit
@testable import LoreApp

/// The header and login show the app icon's wordmark ("lore.") instead of "Lore" set in
/// `Theme.display`. The mark is a vector template image in the asset catalog, tinted with
/// `Theme.text`, so it has to load from the app bundle, take the ink of each mode, and size with
/// the text size up to a cap. Offline and snapshot-free: views are drawn with `ImageRenderer`,
/// which runs no `.task` or `onAppear`.
@MainActor
final class LoreWordmarkTests: XCTestCase {

    /// The SVG's viewBox is 780.13 x 330.96.
    private let aspect: CGFloat = 780.13 / 330.96

    private func render<V: View>(_ view: V, size: DynamicTypeSize = .large,
                                 scheme: ColorScheme = .light, scale: CGFloat = 1,
                                 width: CGFloat? = nil, height: CGFloat? = nil) -> UIImage? {
        let renderer = ImageRenderer(content: view
            .environment(\.dynamicTypeSize, size)
            .environment(\.colorScheme, scheme))
        renderer.proposedSize = ProposedViewSize(width: width, height: height)
        renderer.scale = scale
        return renderer.uiImage
    }

    // MARK: The asset

    func testWordmarkAssetLoadsFromTheAppBundleAsATemplate() throws {
        let image = try XCTUnwrap(UIImage(named: LoreWordmark.imageName, in: Bundle(for: AuthModel.self),
                                          compatibleWith: nil),
                                  "LoreWordmark is missing from Assets.xcassets")
        // Template, so it takes the tint (Theme.text) rather than the SVG's own black.
        XCTAssertEqual(image.renderingMode, .alwaysTemplate)
        XCTAssertGreaterThan(image.size.height, 0)
        XCTAssertEqual(image.size.width / image.size.height, aspect, accuracy: 0.02)
    }

    func testAccessibilityLabelIsLore() {
        XCTAssertEqual(LoreWordmark.accessibilityLabel, "Lore")
    }

    // MARK: Size

    func testHeightCapsAtAccessibilitySizes() {
        XCTAssertEqual(LoreWordmark.height(scaled: LoreWordmark.baseHeight), LoreWordmark.baseHeight)
        XCTAssertEqual(LoreWordmark.height(scaled: 30), 30)
        XCTAssertEqual(LoreWordmark.height(scaled: 200), LoreWordmark.maxHeight)
    }

    func testDrawsAtTheTitleHeightAndKeepsItsShape() throws {
        let image = try XCTUnwrap(render(LoreWordmark()))
        XCTAssertEqual(image.size.height, LoreWordmark.baseHeight, accuracy: 1)
        XCTAssertEqual(image.size.width, LoreWordmark.baseHeight * aspect, accuracy: 1.5)
    }

    func testGrowsWithLargerTextUpToTheCap() throws {
        let regular = try XCTUnwrap(render(LoreWordmark(), size: .large)).size.height
        let larger = try XCTUnwrap(render(LoreWordmark(), size: .xxxLarge)).size.height
        let largest = try XCTUnwrap(render(LoreWordmark(), size: .accessibility5)).size.height
        XCTAssertGreaterThan(larger, regular)
        XCTAssertGreaterThanOrEqual(largest, larger)
        XCTAssertLessThanOrEqual(largest, LoreWordmark.maxHeight + 1)
    }

    // MARK: Ink

    /// The most opaque pixel's color: the ink the mark was drawn in.
    private func inkColor(_ image: UIImage) throws -> (r: Int, g: Int, b: Int) {
        let cg = try XCTUnwrap(image.cgImage)
        let w = cg.width, h = cg.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn)
        var best = (a: 0, r: 0, g: 0, b: 0)
        for i in stride(from: 0, to: data.count, by: 4) where Int(data[i + 3]) > best.a {
            best = (Int(data[i + 3]), Int(data[i]), Int(data[i + 1]), Int(data[i + 2]))
            if best.a == 255 { break }
        }
        XCTAssertEqual(best.a, 255, "the mark drew no solid pixel")
        return (best.r, best.g, best.b)
    }

    /// Theme.text: 0x1A1614 in light mode, 0xF3EEE6 in dark. The SVG's own fill is 0x0D0C0B, so a
    /// mark that ignored the tint would be near-black in both.
    func testTakesTheTextInkInLightAndDarkMode() throws {
        let light = try inkColor(XCTUnwrap(render(LoreWordmark(), scheme: .light, scale: 2)))
        XCTAssertEqual(light.r, 0x1A, accuracy: 6)
        XCTAssertEqual(light.g, 0x16, accuracy: 6)
        XCTAssertEqual(light.b, 0x14, accuracy: 6)

        let dark = try inkColor(XCTUnwrap(render(LoreWordmark(), scheme: .dark, scale: 2)))
        XCTAssertEqual(dark.r, 0xF3, accuracy: 6)
        XCTAssertEqual(dark.g, 0xEE, accuracy: 6)
        XCTAssertEqual(dark.b, 0xE6, accuracy: 6)
    }

    // MARK: Where it's used

    func testFeedHeaderDrawsWithTheWordmark() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let image = try XCTUnwrap(render(HeaderView(tab: .feed), size: size, width: 390), "\(size)")
            // Wordmark, date line and padding.
            XCTAssertGreaterThan(image.size.height, LoreWordmark.feedTitleBaseHeight + 9, "\(size)")
            XCTAssertLessThanOrEqual(image.size.width, 390.5, "\(size)")
        }
    }

    /// Profile has no app name over it (Ben, Dec 22): only the strip that keeps the banner off the
    /// status bar, at every text size.
    func testProfileHasNoTopBar() throws {
        XCTAssertFalse(HeaderView.showsBar(on: .profile))
        XCTAssertTrue(HeaderView.showsBar(on: .feed))
        for size in [DynamicTypeSize.large, .accessibility3] {
            let image = try XCTUnwrap(render(HeaderView(tab: .profile), size: size, width: 390), "\(size)")
            XCTAssertLessThanOrEqual(image.size.height, 5, "\(size)")
        }
        try ScreenElements.read(HeaderView(tab: .profile), height: 200) { elements in
            XCTAssertFalse(ScreenElements.labels(elements).contains(LoreWordmark.accessibilityLabel))
        }
    }

    func testLoginDrawsWithTheWordmark() throws {
        for size in [DynamicTypeSize.large, .accessibility3] {
            let image = try XCTUnwrap(render(LoginView(auth: AuthModel()), size: size, width: 393, height: 844),
                                      "\(size)")
            XCTAssertGreaterThan(image.size.height, 0, "\(size)")
        }
    }
}
