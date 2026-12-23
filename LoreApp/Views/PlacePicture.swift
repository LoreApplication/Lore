import SwiftUI
import LoreCore

/// A place's picture, the same everywhere: a photo from a night you can already see, else Apple's
/// Look Around view of its front door (tagged "Apple Maps"), else its kind's colour and glyph
/// (`ExplorePhotoPlaceholder`), which also stands in while a picture loads and offline. Never an
/// empty grey box, and never a stock photo. Fills the frame it's given.
struct PlacePicture: View {
    let name: String
    var area: String? = nil
    var coordinate: ExploreCoordinate? = nil
    /// A photo from a night already on this phone (`WeekNightIndex.placePhotos`).
    var photoURL: String? = nil

    /// A photo link that ran out: the picture falls back as if there were none.
    @State private var failedURL: String?

    /// The curated place with this name: it knows its kind, and is looked up in Apple Maps once.
    static func curated(_ name: String, area: String?) -> NightRecommendation? {
        ExplorePlaceFinder.recommendation(name: name, area: area, in: NightRecommendationCatalog.newYork.all)
    }

    var body: some View {
        let rec = Self.curated(name, area: area)
        if let photoURL, photoURL != failedURL, let url = URL(string: photoURL) {
            ZStack {
                ExplorePhotoPlaceholder(type: rec.map { ExplorePlaceType($0.category) } ?? .other)
                Color.clear.overlay {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        case .failure:
                            Color.clear.onAppear {
                                SignedPhotoFailure.report(photoURL)
                                failedURL = photoURL
                            }
                        default:
                            Color.clear
                        }
                    }
                }
            }
            .clipped()
            .accessibilityHidden(true)
        } else if let rec {
            ExploreRecPhoto(rec: rec)
        } else {
            ExplorePlacePhoto(coordinate: coordinate, type: .other)
        }
    }
}

#if DEBUG
/// `feed-picks`: the feed's Lore picks as someone new sees them. The first has a photo from a night
/// that's loaded; the rest have no picture to load (the shots are offline).
struct PicksShelfShot: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WeekBandLabel(text: WeekCopy.labelPicks).padding(.horizontal, Theme.pageEdge)
            WeekPlaceShelf(places: FeedView.weekCatalog.filter { $0.area == "West Village" }.prefix(6).enumerated().map { i, p in
                WeekShelfPlace(name: p.name, area: p.area, why: WeekCopy.pickLine, whyIsPersonal: false,
                               photoURL: i == 0 ? WeekShots.photoFiles["neon"] : nil)
            }, saved: [])
            Spacer(minLength: 0)
        }
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Facelift.Colors.background.ignoresSafeArea())
    }
}
#endif
