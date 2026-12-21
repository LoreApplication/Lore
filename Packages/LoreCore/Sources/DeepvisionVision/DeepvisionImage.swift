import CoreGraphics
import Foundation
import ImageIO
import LoreCore

// MARK: - Deepvision's eyes: pictures
//
// The parts of Deepvision that look at a photo, on the device, with Apple's Vision and ImageIO.
// The app (PhotoTextReader) and the test harness (Sources/DeepvisionHarness) both call these, so a
// harness run reads a photo exactly as the phone would. Nothing here keeps, logs or sends a
// picture, its words or its faces: each call hands back plain values and forgets the rest.
//
// No UIKit and no AppKit, so it builds for the phone and for a Mac's command line alike.

public enum DeepvisionImage {
    /// The files a photo folder is read for.
    public static let photoExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "tif", "tiff"]

    /// The long side a picture is shrunk to before its sharpness is measured: enough to tell a
    /// sharp sign from a smear, and a few milliseconds' work.
    public static let sharpnessSide = 256

    /// The photo at `url`, turned upright and shrunk so its long side is at most `longSide`.
    /// Nil when it isn't a picture.
    public static func load(_ url: URL, longSide: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture in shades of gray, row by row, its long side at most `longSide`.
    public static func gray(_ image: CGImage, longSide: Int = sharpnessSide) -> (bytes: [UInt8], width: Int, height: Int)? {
        let longest = max(image.width, image.height)
        guard longest > 0, longSide > 0 else { return nil }
        let scale = min(1, Double(longSide) / Double(longest))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        var bytes = [UInt8](repeating: 0, count: width * height)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (bytes, width, height) : nil
    }

    /// How sharp the picture is (`PhotoSharpness.score`). Nil when it couldn't be measured.
    public static func sharpness(_ image: CGImage) -> Double? {
        guard let gray = gray(image) else { return nil }
        return PhotoSharpness.score(gray: gray.bytes, width: gray.width, height: gray.height)
    }

    /// When and where the photo file at `url` says it was taken. Nil when it isn't a picture.
    /// `timeZone` reads a camera clock that doesn't say its own offset.
    public static func metadata(_ url: URL, timeZone: TimeZone? = nil) -> PhotoFileMetadata? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        return PhotoFileMetadata.parse(gps: all[kCGImagePropertyGPSDictionary as String] as? [String: Any],
                                       exif: all[kCGImagePropertyExifDictionary as String] as? [String: Any],
                                       tiff: all[kCGImagePropertyTIFFDictionary as String] as? [String: Any],
                                       timeZone: timeZone)
    }
}
