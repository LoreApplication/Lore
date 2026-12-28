import SwiftUI
import UIKit
import LoreCore

/// `AsyncImage`, from the photos already on this phone when it has them. They are kept by where the
/// photo is in Storage, not by its link: a link is signed again every hour, and the same photo used to
/// download again with each new one, and never loaded offline after a relaunch.
struct CachedImage<Content: View>: View {
    let url: URL?
    var transaction: Transaction
    let content: (AsyncImagePhase) -> Content

    private struct Shown {
        let photo: String
        let image: UIImage
    }
    @State private var shown: Shown?
    /// The link that didn't load. A newly signed one for the same photo is tried again.
    @State private var failed: (url: URL, error: Error)?

    init(url: URL?, transaction: Transaction = Transaction(),
         @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url
        self.transaction = transaction
        self.content = content
    }

    var body: some View {
        content(phase).task(id: url) { await load() }
    }

    private var phase: AsyncImagePhase {
        guard let url else { return .empty }
        if let shown, shown.photo == PhotoLoader.name(of: url) { return .success(Image(uiImage: shown.image)) }
        if let image = PhotoLoader.inMemory(url) { return .success(Image(uiImage: image)) }
        if let failed, failed.url == url { return .failure(failed.error) }
        return .empty
    }

    @MainActor
    private func load() async {
        guard let url else { return }
        let photo = PhotoLoader.name(of: url)
        if shown?.photo == photo { return }
        do {
            let image = try await PhotoLoader.image(url)
            guard !Task.isCancelled else { return }
            withTransaction(transaction) { shown = Shown(photo: photo, image: image) }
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

    static func inMemory(_ url: URL) -> UIImage? { memory.object(forKey: name(of: url) as NSString) }

    static func image(_ url: URL) async throws -> UIImage {
        if let image = inMemory(url) { return image }
        let turn = OfflineCopies.photos?.turn
        let data = try await data(url)
        guard let image = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
        // Signed out meanwhile: not for the next person.
        if turn == OfflineCopies.photos?.turn {
            let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
            memory.setObject(image, forKey: name(of: url) as NSString, cost: pixels * 4)
        }
        return image
    }

    static func data(_ url: URL) async throws -> Data {
        let account = SupabaseAPI.shared.userId
        let key = key(url)
        let cache = OfflineCopies.photos
        if let key, let account, let cache {
            if let kept = await Task.detached(priority: .userInitiated, operation: { cache.data(for: key, account: account) }).value {
                return kept
            }
            try Task.checkCancellation()
        }
        let turn = cache?.turn
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: timeout))
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 { throw URLError(.badServerResponse) }
        if let key, let account, let cache, let turn, isStillSignedIn(as: account), !OfflineCopies.isGone(key.owner),
           UIImage(data: data) != nil {
            cache.store(data, for: key, account: account, turn: turn)
        }
        return data
    }

    static func forgetAll() { memory.removeAllObjects() }

    /// Storage won't show these to this person any more.
    static func forget(_ keys: [PhotoCacheKey]) {
        for key in keys { memory.removeObject(forKey: key.path as NSString) }
        if let account = SupabaseAPI.shared.userId { OfflineCopies.photos?.remove(keys, account: account) }
    }
}
