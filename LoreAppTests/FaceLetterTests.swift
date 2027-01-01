import XCTest
import SwiftUI
import LoreCore
@testable import LoreApp

/// Regression (Lore Tasks, Dec 2026): "a profile's own face isn't centered". The letter is in the name
/// font you picked, which put it low and to one side of its circle.
@MainActor
final class FaceLetterTests: XCTestCase {
    private static let side: CGFloat = 46
    private static let scale: CGFloat = 4

    /// How far the middle of the light pixels is from the middle of the circle, in points.
    private func offCenter<V: View>(_ view: V) throws -> CGSize {
        let renderer = ImageRenderer(content: view)
        renderer.scale = Self.scale
        let image = try XCTUnwrap(renderer.cgImage)
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        XCTAssertTrue(drawn)
        var left = w, right = -1, top = h, bottom = -1
        for y in 0..<h {
            for x in 0..<w where pixels[(y * w + x) * 4 + 1] > 140 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            }
        }
        XCTAssertGreaterThan(right, left, "something is drawn")
        return CGSize(width: (CGFloat(left + right + 1) - CGFloat(w)) / 2 / Self.scale,
                      height: (CGFloat(top + bottom + 1) - CGFloat(h)) / 2 / Self.scale)
    }

    func testTheLetterIsInTheMiddleInEveryNameFont() throws {
        let fonts: [NameFontChoice?] = [nil] + NameFontChoice.allCases.map { $0 }
        for font in fonts {
            for letter in ["A", "B", "J", "L", "N", "Q", "R", "W"] {
                let off = try offCenter(FaceliftTileAvatar(initial: letter, photoURL: nil, nameFont: font))
                let name = "\(letter) in \(font?.label ?? "the serif")"
                XCTAssertLessThan(abs(off.width), 0.6, "\(name), sideways")
                XCTAssertLessThan(abs(off.height), 0.6, "\(name), up and down")
            }
        }
    }

    func testAPhotoThatIsNotSquareIsInTheMiddle() throws {
        // A light stripe down the middle of a wide photo, and across the middle of a tall one.
        for size in [CGSize(width: 300, height: 100), CGSize(width: 100, height: 300)] {
            let photo = UIGraphicsImageRenderer(size: size).image { context in
                UIColor.black.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.white.setFill()
                context.fill(CGRect(x: size.width / 2 - 10, y: size.height / 2 - 10, width: 20, height: 20))
            }
            let link = "https://photos.test/face-\(Int(size.width)).jpg"
            PhotoLoader.keep(photo, for: link)
            let off = try offCenter(FaceliftTileAvatar(initial: "R", photoURL: link))
            XCTAssertLessThan(abs(off.width), 0.6)
            XCTAssertLessThan(abs(off.height), 0.6)
        }
    }
}
