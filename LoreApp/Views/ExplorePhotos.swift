import SwiftUI
import MapKit
import UIKit
import LoreCore

// Explore's pictures. A night has its post photos (the ones the feed already loaded and signed, else
// read once after Explore is on screen: `ExplorePhotoIndex.load`), else a Look Around picture of its
// first place (`ExploreNightPhoto`). A place has its own, cached. While either loads, or when there's none, Lore's night sky stands in (`LNSkyArt`).

/// The night photos the app has, by night id: the feed records its cards' photos here as it loads
/// them, and Explore reads the rest of the nights it shows (`load`).
@MainActor
final class ExplorePhotoIndex: ObservableObject {
    static let shared = ExplorePhotoIndex()

    /// Night id (lowercased) → its photo links, cover first.
    @Published private(set) var photos: [String: [String]] = [:]

    /// How many nights one read asks about.
    static let batch = 40
    /// Nights already asked about, with photos or not: not asked again until you sign out.
    private var asked = Set<String>()
    /// Nights whose photos here are all friends'. The feed doesn't read those for an original with
    /// none of its own, so its empty card says nothing about them.
    private var borrowed = Set<String>()
    private var waiting: [String] = []
    private var loading: Task<Void, Never>?
    /// Goes up on sign-out: an answer from before it is dropped.
    private var session = 0

    init() {}

    /// Reads the photos of these nights that have none here, `batch` at a time, as a night's own page
    /// does (`fetchFeedNights`, every side), so what you may see is decided as it is there. One that
    /// fails leaves those nights as they look and they're asked about next time.
    func load(_ routes: [ExploreRoute]) async {
        for route in routes where route.kind == .friend || route.kind == .mine {
            guard let id = route.nightId?.lowercased(), SupabaseAPI.isUUID(id), photos[id] == nil,
                  asked.insert(id).inserted else { continue }
            waiting.append(id)
        }
        // Our own task: the screen changing under it cancels nothing that is out.
        if loading == nil, !waiting.isEmpty {
            let started = session
            loading = Task { await drain(started) }
        }
        await loading?.value
    }

    private func drain(_ started: Int) async {
        while started == session, !waiting.isEmpty {
            let ids = Array(waiting.prefix(Self.batch))
            waiting.removeFirst(ids.count)
            do {
                let nights = try await SupabaseAPI.shared.fetchFeedNights(ids: ids, asksForEverySide: true)
                guard started == session else { return }
                add(nights.map { $0.toFeedPost() })
            } catch {
                guard started == session else { return }
                asked.subtract(ids + waiting)
                waiting = []
            }
        }
        if started == session { loading = nil }
    }

    private func add(_ posts: [FeedPost]) {
        var next = photos
        for post in posts {
            let id = post.id.lowercased()
            var urls = post.photosCoverFirst
            // A block made while the read was out.
            urls.removeNightPhotos(addedBy: SupabaseAPI.shared.blockedIds)
            // The feed may have got there meanwhile.
            guard next[id] == nil, !urls.isEmpty else { continue }
            next[id] = urls
            if post.ownPhotosCoverFirst.isEmpty { borrowed.insert(id) }
        }
        if next != photos { withAnimation(.easeOut(duration: 0.25)) { photos = next } }
    }

    /// The feed's loaded cards: their photos, cover first (`FeedPost.photosCoverFirst`).
    func record(_ posts: [FeedPost]) {
        var next = photos
        for post in posts {
            guard let id = post.nightId ?? (SupabaseAPI.isServerNightId(post.id) ? post.id : nil) else { continue }
            let urls = post.photosCoverFirst
            if !urls.isEmpty {
                next[id.lowercased()] = urls
            } else if !borrowed.contains(id.lowercased()) {
                next.removeValue(forKey: id.lowercased())
            }
        }
        if next != photos { photos = next }
    }

    /// Someone was blocked: every photo they added goes, on nights the feed no longer has too.
    func removePhotos(addedBy blocked: Set<String>) {
        let next = photos.compactMapValues { urls -> [String]? in
            var urls = urls
            urls.removeNightPhotos(addedBy: blocked)
            return urls.isEmpty ? nil : urls
        }
        if next != photos { photos = next }
    }

    /// The first photo of a night, if the app has one.
    func cover(nightId: String?) -> String? {
        guard let nightId else { return nil }
        return photos[nightId.lowercased()]?.first
    }

    /// Signs these photos' links again before they run out, and the week sections' place photos.
    /// The feed does it for its own cards, but it isn't on screen, or built, while Explore is.
    func resignPhotos(week: WeekNightIndex) async {
        let shown: [String] = photos.values.flatMap { $0 } + Array(week.placePhotos.values)
        guard !shown.isEmpty else { return }
        let links = await SupabaseAPI.shared.refreshedPhotoLinks(shown)
        guard !Task.isCancelled else { return }
        // First: publishing `photos` below is what draws Explore again.
        week.replacePhotoURLs(links)
        // `photos` as it is now: signing out while the links were on their way emptied it.
        let next = photos.mapValues { links.links(for: $0) }.filter { !$0.value.isEmpty }
        if next != photos { photos = next }
    }

    /// Clears everything (signing out).
    func clear() {
        session += 1
        loading = nil
        waiting = []
        asked = []
        borrowed = []
        photos = [:]
    }
}

/// Look Around pictures of places, made once and kept: in memory, and on disk in Caches so a
/// place doesn't ask Apple again next launch. Off in tests and screenshots (no network there).
@MainActor
final class ExploreLookAround {
    static let shared = ExploreLookAround()

    private let memory = NSCache<NSString, UIImage>()
    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    /// Requests that failed rather than coming back empty (offline): asked again next time.
    private var failed = Set<String>()
    /// Pictures that came back from disk: nothing to write again.
    private var fromDisk = Set<String>()
    /// Places Apple has no Look Around for: not asked again this launch.
    private var none = Set<String>()

    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            && UserDefaults.standard.string(forKey: "LoreShotScreen") == nil
    }

    /// The cache key: the place rounded to ~10 m, the size and the appearance.
    static func key(_ c: ExploreCoordinate, size: CGSize, dark: Bool) -> String {
        String(format: "%.4f,%.4f@%dx%d%@", c.latitude, c.longitude, Int(size.width), Int(size.height), dark ? "d" : "l")
    }

    private static var folder: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("explore-lookaround", isDirectory: true)
    }

    private static func file(_ key: String) -> URL? {
        let name = key.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ",", with: "_")
        return folder?.appendingPathComponent(name + ".jpg")
    }

    /// The picture held in memory. One that's only on disk comes back from `image`.
    func cached(_ c: ExploreCoordinate, size: CGSize, dark: Bool) -> UIImage? {
        memory.object(forKey: Self.key(c, size: size, dark: dark) as NSString)
    }

    /// Off the main thread: read and decoded, ready to draw.
    private nonisolated static func readPicture(at url: URL) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
            return image.preparingForDisplay() ?? image
        }.value
    }

    /// Off the main thread: encoded and written. Nobody waits for it.
    private nonisolated static func keepPicture(_ image: UIImage, in folder: URL, at url: URL) {
        Task.detached(priority: .utility) {
            guard let data = image.jpegData(compressionQuality: 0.8) else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// The place's Look Around picture, or nil where Apple has none (or offline).
    func image(_ c: ExploreCoordinate, size: CGSize, dark: Bool) async -> UIImage? {
        guard Self.isEnabled, c.isValid, size.width > 0, size.height > 0 else { return nil }
        let key = Self.key(c, size: size, dark: dark)
        if let hit = cached(c, size: size, dark: dark) { return hit }
        if none.contains(key) { return nil }
        if let running = inFlight[key] { return await running.value }
        let task = Task<UIImage?, Never> { @MainActor in
            if let url = Self.file(key), let kept = await Self.readPicture(at: url) {
                self.fromDisk.insert(key)
                return kept
            }
            do {
                let request = MKLookAroundSceneRequest(coordinate: ExploreMapView.cl(c))
                guard let scene = try await request.scene else { return nil }
                let options = MKLookAroundSnapshotter.Options()
                options.size = size
                options.traitCollection = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
                let snapshot = try await MKLookAroundSnapshotter(scene: scene, options: options).snapshot
                return snapshot.image
            } catch {
                self.failed.insert(key)
                return nil
            }
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        let requestFailed = failed.remove(key) != nil
        if let image {
            memory.setObject(image, forKey: key as NSString)
            if fromDisk.remove(key) == nil, let folder = Self.folder, let url = Self.file(key) {
                Self.keepPicture(image, in: folder, at: url)
            }
        } else if ExplorePictureRule.remembersMissing(gotPicture: false, requestFailed: requestFailed) {
            none.insert(key)
        }
        return image
    }
}

/// "Apple Maps" on a Look Around picture (Apple's attribution).
struct ExploreAppleMapsTag: View {
    var body: some View {
        Text("Apple Maps")
            .font(.caption2.weight(.semibold)).foregroundColor(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.45), in: Capsule())
            .padding(Theme.spaceSM)
            .accessibilityHidden(true)
    }

    /// The same on a picture too small for the tag: across its foot. 10 pt at the standard text size,
    /// about what Apple sets "Legal" at on its maps, growing with the text as far as the picture is wide.
    struct Strip: View {
        /// The words are 59 pt wide at the standard text size, so 64 pt pictures leave 2 each side.
        static let inset: CGFloat = 2
        /// How far the words may shrink to stay whole. At the largest text they're about 3.7 times
        /// as wide, on an 80 pt picture (`ListsSavedCard.stackedSide`): 0.4 cut them off.
        static let minimumScale: CGFloat = 0.3

        var body: some View {
            Text("Apple Maps")
                .scaledFont(size: 10, weight: .semibold).foregroundColor(.white)
                .lineLimit(1).minimumScaleFactor(Self.minimumScale)
                .padding(.horizontal, Self.inset).padding(.vertical, 2)
                .frame(maxWidth: .infinity)
                .background(.black.opacity(0.6))
                .accessibilityHidden(true)
        }
    }

    /// The size to ask Apple for: a small picture is drawn from a bigger one. A curated place's
    /// picture is kept at the first size asked for, and Explore draws the same one large.
    static func requestSize(_ size: CGSize, isSmall: Bool) -> CGSize {
        isSmall && size.width > 0 && size.height > 0 ? CGSize(width: max(size.width, 140), height: max(size.height, 140)) : size
    }
}

/// The tag where the picture has room for it.
private struct ExploreAppleMapsMark: View {
    let isSmall: Bool

    var body: some View {
        if isSmall {
            ExploreAppleMapsTag.Strip().frame(maxHeight: .infinity, alignment: .bottom)
        } else {
            ExploreAppleMapsTag()
        }
    }
}

/// A night's picture: its own photo, else a Look Around picture of its first place (tagged
/// "Apple Maps"), else its night sky (`LNSkyArt`). Fills the frame it's given.
struct ExploreNightPhoto: View {
    let route: ExploreRoute
    @ObservedObject private var index = ExplorePhotoIndex.shared
    @Environment(\.colorScheme) private var scheme
    @State private var lookAround: UIImage?

    private var firstStop: ExploreStop? { route.stops.first }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LNSkyArt(night: route)
                if let lookAround {
                    Image(uiImage: lookAround).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                    if geo.size.width >= 120 { ExploreAppleMapsTag() }
                }
                if let url = index.cover(nightId: route.nightId), let u = URL(string: url) {
                    CachedImage(url: u, tile: max(geo.size.width, geo.size.height),
                                transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            // A link that ran out: Explore signs its photos again.
                            Color.clear.onAppear { SignedPhotoFailure.report(url) }
                        } else {
                            Color.clear
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: "\(route.id)|\(Int(geo.size.width))x\(Int(geo.size.height))|\(scheme == .dark)") {
                guard index.cover(nightId: route.nightId) == nil, let stop = firstStop else { return }
                let size = geo.size
                if let hit = ExploreLookAround.shared.cached(stop.coordinate, size: size, dark: scheme == .dark) {
                    lookAround = hit
                    return
                }
                lookAround = nil
                let image = await ExploreLookAround.shared.image(stop.coordinate, size: size, dark: scheme == .dark)
                // Another night's now: this picture isn't its.
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { lookAround = image }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A recommendation's picture through `RecommendationPlaces` (one Apple Maps lookup, cached),
/// tagged "Apple Maps" when it's a Look Around picture, else a night sky with its kind.
struct ExploreRecPhoto: View {
    let rec: NightRecommendation
    var isSmall = false
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LNSkyArt(place: ExplorePlaceType(rec.category), name: rec.name)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                    ExploreAppleMapsMark(isSmall: isSmall)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: "\(rec.id)@\(Int(geo.size.width))x\(Int(geo.size.height))") {
                guard ExploreLookAround.isEnabled else { return }
                let size = ExploreAppleMapsTag.requestSize(geo.size, isSmall: isSmall)
                let loaded = await RecommendationPlaces.shared.photo(for: rec, size: size)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A place from a server layer (`popular_spots`), pictured by its coordinate's Look Around.
struct ExplorePlacePhoto: View {
    let coordinate: ExploreCoordinate?
    let type: ExplorePlaceType
    var isSmall = false
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LNSkyArt(place: type, at: coordinate)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                    ExploreAppleMapsMark(isSmall: isSmall)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: "\(coordinate?.latitude ?? 0),\(coordinate?.longitude ?? 0)@\(Int(geo.size.width))|\(scheme == .dark)") {
                // Another place now: its own picture or the placeholder, never the last place's
                // (a place with no coordinate used to keep whatever was there).
                guard let coordinate else {
                    image = nil
                    return
                }
                let size = ExploreAppleMapsTag.requestSize(geo.size, isSmall: isSmall)
                if let hit = ExploreLookAround.shared.cached(coordinate, size: size, dark: scheme == .dark) {
                    image = hit
                    return
                }
                image = nil
                let loaded = await ExploreLookAround.shared.image(coordinate, size: size, dark: scheme == .dark)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            }
        }
        .accessibilityHidden(true)
    }
}
