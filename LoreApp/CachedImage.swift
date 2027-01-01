import SwiftUI
import UIKit
import ImageIO
import LoreCore

/// `AsyncImage`, from the photos already on this phone when it has them. They are kept by where the
/// photo is in Storage, not by its link: a link is signed again every hour, and the same photo used to
/// download again with each new one, and never loaded offline after a relaunch.
struct CachedImage<Content: View>: View {
    let url: URL?
    /// The frame's longer side in points, for a face or a small tile it fills: it gets a small copy of
    /// the photo. Nil anywhere the whole photo is looked at.
    let tile: CGFloat?
    var transaction: Transaction
    let content: (AsyncImagePhase) -> Content

    private struct Shown {
        let photo: String
        let step: Int?
        let image: UIImage
    }
    @State private var shown: Shown?
    @Environment(\.displayScale) private var displayScale
    /// The link that didn't load. A newly signed one for the same photo is tried again.
    @State private var failed: (url: URL, error: Error)?

    init(url: URL?, tile: CGFloat? = nil, transaction: Transaction = Transaction(),
         @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url
        self.tile = tile
        self.transaction = transaction
        self.content = content
    }

    var body: some View {
        content(phase).task(id: Wanted(url: url, step: PhotoSize.step(filling: maxPixels.map(Double.init)))) { await load() }
    }

    private struct Wanted: Equatable {
        let url: URL?
        let step: Int?
    }

    private var maxPixels: CGFloat? { tile.map { $0 * displayScale } }

    private var phase: AsyncImagePhase {
        guard let url else { return .empty }
        if let shown, shown.photo == PhotoLoader.name(of: url) { return .success(Image(uiImage: shown.image)) }
        if let image = PhotoLoader.inMemory(url, maxPixels: maxPixels) { return .success(Image(uiImage: image)) }
        if let failed, failed.url == url { return .failure(failed.error) }
        // Opened from its tile: the small copy, until the whole one is read.
        if let image = PhotoLoader.anySize(url) { return .success(Image(uiImage: image)) }
        return .empty
    }

    @MainActor
    private func load() async {
        guard let url else { return }
        let photo = PhotoLoader.name(of: url)
        let step = PhotoSize.step(filling: maxPixels.map(Double.init))
        if let shown, shown.photo == photo, PhotoSize.covers(shown.step, step) { return }
        do {
            let image = try await PhotoLoader.image(url, maxPixels: maxPixels)
            guard !Task.isCancelled else { return }
            withTransaction(transaction) { shown = Shown(photo: photo, step: step, image: image) }
        } catch {
            guard !Task.isCancelled, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
            withTransaction(transaction) { failed = (url, error) }
        }
    }
}

/// Photos from memory, then this phone (`PhotoDiskCache`), then the network.
enum PhotoLoader {
    nonisolated(unsafe) private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 60 * 1024 * 1024
        return cache
    }()
    /// How long one may go without an answer before its place shows as empty.
    static let timeout: TimeInterval = 20

    static func key(_ url: URL) -> PhotoCacheKey? {
        PhotoCacheKey(url: url.absoluteString, base: SupabaseAPI.shared.base)
    }

    /// The photo a link is for: the same for every link to it.
    static func name(of url: URL) -> String { key(url)?.path ?? url.absoluteString }

    /// One download, and one decode for each size, however many places show the photo at once.
    private static let downloads = SharedWork<Data>()
    private static let decodes = SharedWork<UIImage>()

    /// `maxPixels`: the longer side of the small frame it fills. The whole photo does for any.
    static func inMemory(_ url: URL, maxPixels: CGFloat? = nil) -> UIImage? {
        let name = name(of: url)
        if let step = step(maxPixels), let small = memory.object(forKey: PhotoSize.key(name, step: step) as NSString) { return small }
        return memory.object(forKey: name as NSString)
    }

    /// Whichever copy is in memory, the largest first.
    static func anySize(_ url: URL) -> UIImage? {
        let name = name(of: url)
        for step in PhotoSize.steps.reversed() {
            if let image = memory.object(forKey: PhotoSize.key(name, step: step) as NSString) { return image }
        }
        return nil
    }

    private static func step(_ maxPixels: CGFloat?) -> Int? { PhotoSize.step(filling: maxPixels.map(Double.init)) }

    static func image(_ url: URL, maxPixels: CGFloat? = nil) async throws -> UIImage {
        if let image = inMemory(url, maxPixels: maxPixels) { return image }
        let name = name(of: url), step = step(maxPixels)
        return try await decodes.value(PhotoSize.key(run(url), step: step), subject: name) { keep in
            let data = try await data(url)
            guard let image = await decoded(data, step: step) else { throw URLError(.cannotDecodeContentData) }
            // Not when it was dropped meanwhile: signed out, blocked, or taken back.
            keep {
                let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
                memory.setObject(image, forKey: PhotoSize.key(name, step: step) as NSString, cost: pixels * 4)
            }
            return image
        }
    }

    /// Ready to draw: left to the first draw, a photo is decoded on the main thread.
    private static func decoded(_ data: Data, step: Int?) async -> UIImage? {
        if let step, let small = small(data, step: step) { return small }
        guard let image = UIImage(data: data) else { return nil }
        return await image.byPreparingForDisplay() ?? image
    }

    /// Nil when the photo is no bigger than that, or can't be read this way.
    static func small(_ data: Data, step: Int) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              let longer = PhotoSize.longerSide(width: width, height: height, step: step) else { return nil }
        let wanted: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longer,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, wanted as CFDictionary).map { UIImage(cgImage: $0) }
    }

    /// Shared by link, not by photo: one that ran out must not answer for one just signed. And never
    /// with another account's.
    private static func run(_ url: URL) -> String { "\(SupabaseAPI.shared.userId ?? "")|\(url.absoluteString)" }

    static func data(_ url: URL) async throws -> Data {
        try await downloads.value(run(url), subject: name(of: url)) { keep in try await load(url, keep: keep) }
    }

    private static func load(_ url: URL, keep: (() -> Void) -> Void) async throws -> Data {
        // Not dropped, and somebody still waits.
        func isWanted() -> Bool {
            var wanted = false
            keep { wanted = true }
            return wanted
        }
        let account = SupabaseAPI.shared.userId
        let key = key(url)
        let cache = OfflineCopies.photos
        if let key, let account, let cache {
            if let kept = await Task.detached(priority: .userInitiated, operation: { cache.data(for: key, account: account) }).value {
                return kept
            }
            try Task.checkCancellation()
        }
        // Not on this phone, and no signed link for it: the server would only refuse. It fails here, so
        // its placeholder shows and the screen signs it again (`SignedPhotoFailure`).
        let api = SupabaseAPI.shared
        guard ![api.base, SupabaseAPI.liveBase].contains(where: { StorageObjectRef.isUnsignedPrivate(url, base: $0) }) else {
            throw URLError(.userAuthenticationRequired)
        }
        let turn = cache?.turn
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: timeout))
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 { throw URLError(.badServerResponse) }
        if let key, let account, let cache, let turn, isStillSignedIn(as: account), !OfflineCopies.isGone(key.owner),
           UIImage(data: data) != nil, isWanted() {
            cache.store(data, for: key, account: account, turn: turn)
            if !isWanted() { cache.remove([key], account: account) }
        }
        return data
    }

    /// A photo that was on this phone before its link was.
    static func keep(_ image: UIImage, for link: String) {
        guard let url = URL(string: link) else { return }
        let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
        memory.setObject(image, forKey: name(of: url) as NSString, cost: pixels * 4)
    }

    static func forgetAll() {
        downloads.dropAll()
        decodes.dropAll()
        memory.removeAllObjects()
    }

    private static let deletedLock = NSLock()
    nonisolated(unsafe) private static var deleted: Set<String> = []

    /// Night photos deleted on this phone, by their stored URL or path: gone from every copy, though a
    /// screen behind may still have them on its list.
    static func delete(nightPhotos stored: [String]) {
        let keys = stored.compactMap { url in
            StorageObjectRef.path(url, bucket: "night-photos").flatMap { PhotoCacheKey(bucket: "night-photos", path: $0) }
        }
        deletedLock.withLock { deleted.formUnion(keys.map(\.path)) }
        forget(keys)
    }

    static func isDeleted(_ link: String) -> Bool {
        guard let url = URL(string: link), let key = key(url) else { return false }
        return deletedLock.withLock { deleted.contains(key.path) }
    }

    /// Storage won't show these to this person any more.
    static func forget(_ keys: [PhotoCacheKey]) {
        let names = Set(keys.map(\.path))
        downloads.drop(names)
        decodes.drop(names)
        for name in names.flatMap(PhotoSize.allKeys) { memory.removeObject(forKey: name as NSString) }
        if let account = SupabaseAPI.shared.userId { OfflineCopies.photos?.remove(keys, account: account) }
    }
}
