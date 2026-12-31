import SwiftUI
import MapKit
import LoreCore

/// The open place's card in Explore's sheet, under its name: its picture, what it is, and the same
/// bookmark its card on the feed has: it asks which list. Drawn like the open night's card.
struct ExplorePlaceCard: View {
    let open: ExploreOpenPlace
    let saved: Bool
    let onSave: () -> Void
    let onRetry: () -> Void
    /// The place's own page.
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let rec = PlacePicture.curated(open.name, area: open.area)
        let shape = RoundedRectangle(cornerRadius: Facelift.Radius.card, style: .continuous)
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            if !typeSize.isAccessibilitySize {
                PlacePicture(name: open.name, area: open.area, coordinate: open.coordinate,
                             photoURL: WeekNightIndex.shared.placePhotos[open.place.key])
                    .frame(width: 104, height: 104)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
            }
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                let line = [open.area, rec?.category.label].compactMap { $0 }.joined(separator: " · ")
                if !line.isEmpty {
                    Text(line).font(ExploreView.smallFont).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let rec {
                    Text(rec.blurb).font(Theme.body).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if open.spot == .missing {
                    Button(action: onRetry) {
                        Text(open.missingLine)
                            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: Facelift.minTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("explore.place.retry")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                FaceliftHaptics.play(.open)
                onSave()
            } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                    .font(.body.weight(.semibold))
                    .foregroundColor(saved ? Theme.accent : Theme.text)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(saved ? "Saved \(open.name)" : "Save \(open.name)")
            .accessibilityAddTraits(saved ? .isSelected : [])
        }
        .padding(Theme.spaceMD)
        .contentShape(shape)
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("Photos and nights here"), onOpen)
        .background(Theme.surface, in: shape)
        .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
        .padding(.horizontal, Theme.spaceLG)
    }
}

/// Where a place is, from Apple Maps: a curated one by its address (`RecommendationPlaces`, looked up
/// once), any other by its name and neighborhood. Nil when it isn't there, or offline.
@MainActor
enum ExplorePlaceLookup {
    static func spot(of open: ExploreOpenPlace, near home: ExploreCoordinate,
                     curated: RecommendationPlaces? = nil,
                     search: ImportPlaceSearching? = nil) async -> ExploreCoordinate? {
        if let rec = PlacePicture.curated(open.name, area: open.place.area) {
            guard let item = await (curated ?? .shared).mapItem(for: rec) else { return nil }
            let c = ExploreCoordinate(latitude: item.placemark.coordinate.latitude,
                                      longitude: item.placemark.coordinate.longitude)
            return c.isValid ? c : nil
        }
        let found = try? await (search ?? AppleMapsImportPlaces())
            .places(named: open.name, city: open.searchCity, near: ImportSpot(latitude: home.latitude, longitude: home.longitude))
        return open.match(in: found ?? [])
    }
}
