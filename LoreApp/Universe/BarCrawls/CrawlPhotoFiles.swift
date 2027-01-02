import UIKit
import ImageIO
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): where the roll's photos live. On this branch a
// photo someone adds is a file in the app's own folder, Application Support/universe-bar-crawls/
// photos/, and nowhere else: nothing is uploaded (G6). docs/universe/bar-crawls.md, section 5.8.
//
// A photo's `ref` is its path inside that folder ("<crawl id>/<photo id>.jpg"). The seed's refs
// are asset names with no file behind them, and draw as tiles.

struct CrawlPhotoFiles: Sendable {
    /// Inside Application Support.
    static let folderPath = "universe-bar-crawls/photos"

    let folder: URL

    static var standard: CrawlPhotoFiles {
        // Under tests the phone's own folder is left alone.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return CrawlPhotoFiles(folder: FileManager.default.temporaryDirectory.appendingPathComponent("universe-bar-crawls-tests/photos"))
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return CrawlPhotoFiles(folder: support.appendingPathComponent(folderPath))
    }

    /// A ref that names a file here: two plain parts, "<crawl id>/<photo id>.jpg". A seed asset's
    /// name has no slash, and nothing with ".." in it is ever followed out of the folder.
    static func isFile(_ ref: String) -> Bool {
        let parts = ref.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && !$0.hasPrefix(".") } && ref.hasSuffix(".jpg")
    }

    func url(for ref: String) -> URL? {
        Self.isFile(ref) ? folder.appendingPathComponent(ref) : nil
    }

    private func name(_ id: String) -> String {
        id.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    /// Copies a photo in, and hands back its ref.
    func save(_ data: Data, crawlId: String, photoId: String) throws -> String {
        let ref = "\(name(crawlId))/\(name(photoId)).jpg"
        guard let url = url(for: ref) else { throw CocoaError(.fileWriteInvalidFileName) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return ref
    }

    func exists(_ ref: String) -> Bool {
        url(for: ref).map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// The photo, made no bigger than `maxSide` points across for where it's drawn. Nil for a
    /// seed asset, or a file that isn't there.
    func image(for ref: String, maxSide: CGFloat) -> UIImage? {
        guard let url = url(for: ref), let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CrawlPhotoImport.image(from: source, maxPixels: maxSide * 3)
    }

    func remove(_ ref: String) {
        guard let url = url(for: ref) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// The refs of one crawl's photos that are on disk.
    func refs(in crawlId: String) -> [String] {
        let crawl = name(crawlId)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(crawl).path)) ?? []
        return names.filter { $0.hasSuffix(".jpg") }.sorted().map { "\(crawl)/\($0)" }
    }

    /// Clears the photos of every crawl but these: a crawl that's gone takes its roll with it.
    func sweep(keeping crawlIds: [String]) {
        let kept = Set(crawlIds.map(name))
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for crawl in folders where !kept.contains(crawl) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(crawl))
        }
    }

    /// Signing out empties the folder.
    func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// A picked photo, made ready for the roll: smaller, turned the right way up, and with nothing
/// kept from the original but the picture and when it was taken. Where it was taken is dropped.
enum CrawlPhotoImport {
    struct Ready {
        /// A JPEG, no more than `maxPixels` on its long side, with no metadata of its own.
        let data: Data
        /// When the camera says it was taken. Nil when the picture doesn't say.
        let takenAt: Date?
    }

    static let maxPixels: CGFloat = 2048

    static func prepare(_ data: Data, timeZone: TimeZone, maxPixels: CGFloat = maxPixels) -> Ready? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = image(from: source, maxPixels: maxPixels),
              let jpeg = image.jpegData(compressionQuality: 0.85) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = properties?[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let taken = (exif?[kCGImagePropertyExifDateTimeOriginal] as? String).flatMap {
            takenAt(exif: $0, offset: exif?[kCGImagePropertyExifOffsetTimeOriginal] as? String, timeZone: timeZone)
        }
        return Ready(data: jpeg, takenAt: taken)
    }

    /// The picture drawn fresh at no more than `maxPixels` on its long side, the right way up.
    /// Drawing it fresh is what leaves the original's metadata behind.
    static func image(from source: CGImageSource, maxPixels: CGFloat) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixels))]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// A camera's own time, "2027:01:16 21:35:00", with its offset ("-05:00") when it wrote one.
    /// Without an offset it's read in the crawl's time zone: that's where the night was.
    static func takenAt(exif: String, offset: String?, timeZone: TimeZone) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        if let offset, !offset.isEmpty {
            format.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            if let date = format.date(from: exif + offset) { return date }
        }
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        format.timeZone = timeZone
        return format.date(from: exif)
    }
}
