import SwiftUI
import MapKit
import UIKit
import LoreCore

// Explore v3's photo-led cards (Noah, Dec 18): a night's own post photos first; else a Look
// Around picture of its first place, cached; a soft placeholder in the place type's colour only
// while that loads or when there's none. No new server call: the photos are the ones the feed
// already loaded and signed.

/// The night photos the app already has, by night id: the feed records its cards' photos here
/// as it loads them, so Explore's card for the same night can lead with them.
@MainActor
final class ExplorePhotoIndex: ObservableObject {
    static let shared = ExplorePhotoIndex()

    /// Night id (lowercased) → its photo links, cover first.
    @Published private(set) var photos: [String: [String]] = [:]

    init() {}

    /// The feed's loaded cards: their photos, cover first (`FeedPost.photosCoverFirst`).
    func record(_ posts: [FeedPost]) {
        var next = photos
        for post in posts {
            guard let id = post.nightId ?? (SupabaseAPI.isServerNightId(post.id) ? post.id : nil) else { continue }
            let urls = post.photosCoverFirst
            if urls.isEmpty { next.removeValue(forKey: id.lowercased()) } else { next[id.lowercased()] = urls }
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
    func clear() { photos = [:] }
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

/// A place type's glyph in its colour: on cards and rows, matching the map's badges.
struct ExplorePlaceGlyph: View {
    let type: ExplorePlaceType
    var size: CGFloat = 28

    var body: some View {
        Circle().fill(Color(uiColor: ExploreInk.place(type)))
            .overlay(Image(systemName: type.symbolName)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundColor(Color(uiColor: ExploreInk.placeGlyph(type))))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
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
}

/// The soft stand-in while a picture loads, or when there's none: the type's colour and glyph.
struct ExplorePhotoPlaceholder: View {
    let type: ExplorePlaceType
    var glyphSize: CGFloat = 28

    var body: some View {
        // A place with no known type takes the map's glow: in grey it looked like a picture that
        // didn't load.
        let ink = Color(uiColor: type == .other ? ExploreInk.heat : ExploreInk.place(type))
        ZStack {
            LinearGradient(colors: [ink.opacity(0.55), ink.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: type.symbolName)
                .font(.system(size: glyphSize, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
        }
    }
}

/// A night's picture: its own photo, else a Look Around picture of its first place (tagged
/// "Apple Maps"), else the placeholder. Fills the frame it's given.
struct ExploreNightPhoto: View {
    let route: ExploreRoute
    @ObservedObject private var index = ExplorePhotoIndex.shared
    @Environment(\.colorScheme) private var scheme
    @State private var lookAround: UIImage?

    private var firstStop: ExploreStop? { route.stops.first }
    private var type: ExplorePlaceType { firstStop?.placeType ?? .other }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ExplorePhotoPlaceholder(type: type, glyphSize: min(geo.size.height * 0.28, 30))
                if let url = index.cover(nightId: route.nightId), let u = URL(string: url) {
                    AsyncImage(url: u, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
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
                } else if let lookAround {
                    Image(uiImage: lookAround).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                    if geo.size.width >= 120 { ExploreAppleMapsTag() }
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
/// tagged "Apple Maps" when it's a Look Around picture, else the placeholder.
struct ExploreRecPhoto: View {
    let rec: NightRecommendation
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ExplorePhotoPlaceholder(type: ExplorePlaceType(rec.category), glyphSize: min(geo.size.height * 0.28, 34))
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .transition(.opacity)
                    ExploreAppleMapsTag()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: "\(rec.id)@\(Int(geo.size.width))x\(Int(geo.size.height))") {
                guard ExploreLookAround.isEnabled else { return }
                let loaded = await RecommendationPlaces.shared.photo(for: rec, size: geo.size)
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
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ExplorePhotoPlaceholder(type: type, glyphSize: min(geo.size.height * 0.28, 34))
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                    ExploreAppleMapsTag()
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
                let size = geo.size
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
