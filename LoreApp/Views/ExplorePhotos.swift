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

    /// The cached picture, without asking Apple.
    func cached(_ c: ExploreCoordinate, size: CGSize, dark: Bool) -> UIImage? {
        let key = Self.key(c, size: size, dark: dark)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        guard let url = Self.file(key), let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key as NSString)
        return image
    }

    /// The place's Look Around picture, or nil where Apple has none (or offline).
    func image(_ c: ExploreCoordinate, size: CGSize, dark: Bool) async -> UIImage? {
        guard Self.isEnabled, c.isValid, size.width > 0, size.height > 0 else { return nil }
        let key = Self.key(c, size: size, dark: dark)
        if let hit = cached(c, size: size, dark: dark) { return hit }
        if none.contains(key) { return nil }
        if let running = inFlight[key] { return await running.value }
        let task = Task<UIImage?, Never> { @MainActor in
            do {
                let request = MKLookAroundSceneRequest(coordinate: ExploreMapView.cl(c))
                guard let scene = try await request.scene else { return nil }
                let options = MKLookAroundSnapshotter.Options()
                options.size = size
                options.traitCollection = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
                let snapshot = try await MKLookAroundSnapshotter(scene: scene, options: options).snapshot
                return snapshot.image
            } catch {
                return nil
            }
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            memory.setObject(image, forKey: key as NSString)
            if let folder = Self.folder, let url = Self.file(key), let data = image.jpegData(compressionQuality: 0.8) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        } else {
            none.insert(key)
        }
        return image
    }
}

/// A place type's glyph in its colour: on cards and rows, matching the map's badges.
struct ExplorePlaceGlyph: View {
    let kind: LoreCore.Category
    var size: CGFloat = 28
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Circle().fill(Color(uiColor: ExploreInk.place(kind, dark)))
            .overlay(Image(systemName: ExploreInk.glyph(kind))
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundColor(dark ? Color(uiColor: ExploreInk.ink) : .white))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The card's picture: the night's photo, else a Look Around picture of its first place, else a
/// soft gradient with the first place's glyph (also what shows while either loads).
struct ExploreNightPhoto: View {
    let route: ExploreRoute
    var height: CGFloat = 132
    @ObservedObject private var index = ExplorePhotoIndex.shared
    @Environment(\.colorScheme) private var scheme
    @State private var lookAround: UIImage?

    private var firstStop: ExploreStop? { route.stops.first }
    private var kind: LoreCore.Category { firstStop?.placeKind ?? .other }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                placeholder
                if let url = index.cover(nightId: route.nightId), let u = URL(string: url) {
                    AsyncImage(url: u, transaction: Transaction(animation: .easeOut(duration: 0.25))) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else if phase.error != nil {
                            lookAroundImage
                        } else {
                            Color.clear
                        }
                    }
                } else {
                    lookAroundImage
                }
            }
            .frame(width: geo.size.width, height: height)
            .clipped()
            .task(id: "\(route.id)|\(Int(geo.size.width))|\(scheme == .dark)") {
                guard index.cover(nightId: route.nightId) == nil, let stop = firstStop else { return }
                let size = CGSize(width: geo.size.width, height: height)
                if let hit = ExploreLookAround.shared.cached(stop.coordinate, size: size, dark: scheme == .dark) {
                    lookAround = hit
                    return
                }
                lookAround = nil
                let image = await ExploreLookAround.shared.image(stop.coordinate, size: size, dark: scheme == .dark)
                withAnimation(.easeOut(duration: 0.25)) { lookAround = image }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusLG, style: .continuous))
        .accessibilityHidden(true)
    }

    @ViewBuilder private var lookAroundImage: some View {
        if let lookAround {
            Image(uiImage: lookAround).resizable().scaledToFill().transition(.opacity)
        }
    }

    private var placeholder: some View {
        let ink = Color(uiColor: ExploreInk.place(kind, scheme == .dark))
        return ZStack {
            LinearGradient(colors: [ink.opacity(0.35), ink.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: ExploreInk.glyph(kind))
                .font(.system(size: 30, weight: .regular))
                .foregroundColor(ink.opacity(0.7))
        }
    }
}
