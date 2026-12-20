import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`): the Gallery tab. Every photo from the nights
// shown on the profile, newest night first, three to a row. A tap opens that photo's night.

struct ProfileGalleryView: View {
    /// From `profileGallery`: newest night first, each URL once.
    let photos: [GalleryPhoto]
    let isOwn: Bool
    let onOpen: (GalleryPhoto) -> Void
    /// Your own empty Gallery: "Log a night" under its line. Nil on someone else's.
    var onLogNight: (() -> Void)? = nil

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

    var body: some View {
        if photos.isEmpty, isOwn, let onLogNight {
            EmptyStateBlock(copy: EmptyStates.profileGallery, onLogNight: onLogNight)
        } else if photos.isEmpty {
            Text(isOwn ? "Photos from your nights show up here." : "Photos from their nights show up here.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.pageEdge).padding(.vertical, Theme.spaceXL)
        } else {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text(ProfileV2Copy.galleryLine(photos: photos.count, nights: Set(photos.map(\.nightId)).count))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Theme.pageEdge)
                    .riseInScope("gallery")
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(photos) { photo in
                        Button {
                            // Opening a night: light (the mockup's tag).
                            FaceliftHaptics.play(.open)
                            onOpen(photo)
                        } label: {
                            ProfilePhoto(url: photo.url)
                                .aspectRatio(1, contentMode: .fit)
                                .contentShape(Rectangle())
                        }
                        // A tile dips under a finger, and the tiles on screen rise in as the
                        // Gallery opens.
                        .buttonStyle(.pressResponse)
                        .riseIn(0, scope: "gallery")
                        .accessibilityLabel(accessibilityLabel(photo))
                        .accessibilityHint("Opens the night")
                    }
                }
            }
        }
    }

    /// "Photo from WV Holiday Bar Crawl, Dec 12, 2026".
    private func accessibilityLabel(_ photo: GalleryPhoto) -> String {
        let date = photo.date.isEmpty ? "" : ", \(formatShareCardDate(photo.date))"
        return "Photo from \(photo.title.isEmpty ? "a night" : photo.title)\(date)"
    }
}
