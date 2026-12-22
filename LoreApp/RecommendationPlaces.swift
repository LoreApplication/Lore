import Foundation
import MapKit
import SwiftUI
import UIKit
import LoreCore

// Finds a curated recommendation (`NightRecommendationCatalog.newYork`) in Apple Maps and gets a
// street-level photo of it from Look Around. Explore's recommendation cards use this.
//
// - Lazy: nothing is looked up until a card asks. One `MKLocalSearch` per venue, ever, per launch.
// - Cached in memory: map items, misses, scenes and snapshots. Concurrent asks for the same venue
//   share one lookup.
// - Always comes back: a failed or slow lookup gives nil, and the card shows its fallback
//   (`RecommendationPhotoView`), never a spinner forever.

/// How a recommendation is found and photographed. Tests use a fake; the app uses Apple Maps.
@MainActor
protocol RecommendationPlaceLooking {
    func mapItem(for recommendation: NightRecommendation) async -> MKMapItem?
    func lookAroundScene(for item: MKMapItem) async -> MKLookAroundScene?
}

/// Apple Maps and Look Around.
@MainActor
struct AppleMapsRecommendationLookup: RecommendationPlaceLooking {
    /// Lower Manhattan to Bushwick, so a short name like "Diner" stays in town.
    static let newYorkRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 40.7230, longitude: -73.9700),
        latitudinalMeters: 20_000, longitudinalMeters: 20_000)

    /// How long one lookup may take before the card gives up and shows its fallback.
    static let timeout: TimeInterval = 8

    nonisolated init() {}

    func mapItem(for recommendation: NightRecommendation) async -> MKMapItem? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = recommendation.mapSearchQuery()
        request.resultTypes = .pointOfInterest
        request.region = Self.newYorkRegion
        let search = MKLocalSearch(request: request)
        let state = RecommendationLookupState()
        return await withCheckedContinuation { (cont: CheckedContinuation<MKMapItem?, Never>) in
            // MapKit calls back on the main thread, the same one the timeout uses.
            search.start { response, _ in
                guard !state.finished else { return }
                state.finished = true
                cont.resume(returning: response?.mapItems.first)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.timeout) {
                guard !state.finished else { return }
                state.finished = true
                search.cancel()
                cont.resume(returning: nil)
            }
        }
    }

    func lookAroundScene(for item: MKMapItem) async -> MKLookAroundScene? {
        // Not every street has Look Around imagery; nil (or an error) means "use the fallback".
        try? await MKLookAroundSceneRequest(mapItem: item).scene
    }
}

private final class RecommendationLookupState { var finished = false }

/// The in-memory cache in front of a `RecommendationPlaceLooking`. One per app (`shared`).
@MainActor
final class RecommendationPlaces {
    static let shared = RecommendationPlaces()

    private let lookup: RecommendationPlaceLooking
    private var items: [String: MKMapItem] = [:]
    private var itemMisses: Set<String> = []
    private var itemTasks: [String: Task<MKMapItem?, Never>] = [:]
    private var scenes: [String: MKLookAroundScene] = [:]
    private var sceneMisses: Set<String> = []
    private var sceneTasks: [String: Task<MKLookAroundScene?, Never>] = [:]
    private var snapshots: [String: UIImage] = [:]

    init(lookup: RecommendationPlaceLooking = AppleMapsRecommendationLookup()) {
        self.lookup = lookup
    }

    /// The venue in Apple Maps, or nil if it couldn't be found. Looked up once; a miss is
    /// remembered too, so a closed or renamed venue isn't searched again on every scroll.
    func mapItem(for recommendation: NightRecommendation) async -> MKMapItem? {
        let id = recommendation.id
        if let item = items[id] { return item }
        if itemMisses.contains(id) { return nil }
        if let task = itemTasks[id] { return await task.value }
        let lookup = self.lookup
        let task = Task { await lookup.mapItem(for: recommendation) }
        itemTasks[id] = task
        let item = await task.value
        itemTasks[id] = nil
        if let item { items[id] = item } else { itemMisses.insert(id) }
        return item
    }

    /// Look Around for the venue, or nil when the place wasn't found or the street has none.
    func lookAroundScene(for recommendation: NightRecommendation) async -> MKLookAroundScene? {
        let id = recommendation.id
        if let scene = scenes[id] { return scene }
        if sceneMisses.contains(id) { return nil }
        if let task = sceneTasks[id] { return await task.value }
        let lookup = self.lookup
        let task = Task { () -> MKLookAroundScene? in
            guard let item = await self.mapItem(for: recommendation) else { return nil }
            return await lookup.lookAroundScene(for: item)
        }
        sceneTasks[id] = task
        let scene = await task.value
        sceneTasks[id] = nil
        if let scene { scenes[id] = scene } else { sceneMisses.insert(id) }
        return scene
    }

    /// A still image of the venue's Look Around view, sized for a card. Nil means "show the
    /// fallback". Snapshots are cached per venue at the first size asked for.
    func photo(for recommendation: NightRecommendation, size: CGSize) async -> UIImage? {
        if let image = snapshots[recommendation.id] { return image }
        guard size.width > 0, size.height > 0,
              let scene = await lookAroundScene(for: recommendation) else { return nil }
        let options = MKLookAroundSnapshotter.Options()
        options.size = size
        guard let snapshot = try? await MKLookAroundSnapshotter(scene: scene, options: options).snapshot
        else { return nil }
        snapshots[recommendation.id] = snapshot.image
        return snapshot.image
    }

    /// Whether this venue is known to have no photo (lookup or Look Around came back empty).
    func hasNoPhoto(_ recommendation: NightRecommendation) -> Bool {
        itemMisses.contains(recommendation.id) || sceneMisses.contains(recommendation.id)
    }
}

extension NightRecommendation.Category {
    /// Badge and fallback tint. System colors, so they adapt to dark mode on their own.
    var tint: Color {
        switch self {
        case .cocktailBar: return .pink
        case .wineBar: return .purple
        case .pub: return .orange
        case .dive: return .brown
        case .club: return .indigo
        case .rooftop: return .teal
        case .restaurant: return .red
        case .lateNight: return .blue
        }
    }
}

/// A recommendation's photo: its Look Around snapshot, or a tinted card with the category's
/// symbol when there's none (or while it loads). Fills the frame it's given.
struct RecommendationPhotoView: View {
    let recommendation: NightRecommendation
    /// Defaults to `RecommendationPlaces.shared`; previews and tests can pass their own.
    var places: RecommendationPlaces? = nil

    @State private var image: UIImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .transition(.opacity)
                } else {
                    fallback
                }
            }
            // Keyed on size too, so a first layout pass at zero size doesn't stick.
            .task(id: "\(recommendation.id)@\(Int(proxy.size.width))x\(Int(proxy.size.height))") {
                let places = self.places ?? RecommendationPlaces.shared
                let photo = await places.photo(for: recommendation, size: proxy.size)
                // The card shows another place (or size) now: a late answer isn't its photo.
                guard !Task.isCancelled else { return }
                image = photo
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(recommendation.name), \(recommendation.category.label)"))
    }

    private var fallback: some View {
        let tint = recommendation.category.tint
        return ZStack {
            LinearGradient(colors: [tint.opacity(0.85), tint.opacity(0.45)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: recommendation.category.symbolName)
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
        }
    }
}
