import CoreGraphics
import Hydra
import XCTest

/// Hydra's count, on a drawn picture: no photo library, no network, nobody's real photos.
final class HydraFaceCountTests: XCTestCase {
    /// A plain picture with a dark block across it, and nobody in it.
    private func picture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1024, height: 768, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.9, green: 0.9, blue: 0.85, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 1024, height: 768))
        context.setFillColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 120, y: 340, width: 780, height: 90))
        return try XCTUnwrap(context.makeImage())
    }

    func testAPictureWithNoFacesCountsNone() throws {
        let image = try picture()
        let faces: Int
        do {
            faces = try HydraFaceCount.faces(in: image)
        } catch {
            throw XCTSkip("Vision can't look for faces on this machine: \(error)")
        }
        XCTAssertEqual(faces, 0)
    }

    func testSomeoneFarInTheBackgroundIsNotCounted() {
        XCTAssertEqual(HydraFaceCount.count(heights: []), 0)
        XCTAssertEqual(HydraFaceCount.count(heights: [0.02, 0.05]), 0)
        XCTAssertEqual(HydraFaceCount.count(heights: [0.3, 0.05, 0.06]), 2)
    }

    func testAPictureWithNoFacesHasNoPrints() throws {
        let image = try picture()
        let prints: [HydraFacePrint]
        do {
            prints = try HydraFaceReader.prints(in: image, photoId: "p")
        } catch {
            throw XCTSkip("Vision can't look for faces on this machine: \(error)")
        }
        XCTAssertEqual(prints, [])
    }
}
