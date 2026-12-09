import SwiftUI
import LoreCore

let TASTE_TAG_OPTIONS = [
    "Natural wine", "Dive bars", "Omakase", "Rooftops", "Live music", "Hole-in-the-wall",
    "Fine dining", "Cocktail bars", "Coffee crawls", "Late-night eats", "Outdoors", "Museums",
    "Speakeasies", "Brunch", "Tasting menus", "Street food", "Comedy", "Dancing"
]

@MainActor
final class ProfileModel: ObservableObject {
    @Published var displayName = ""
    @Published var bio = ""
    @Published var avatarUrl: String? = nil
    @Published var tasteTags: [String] = []
    @Published var loaded = false

    func load() async {
        guard !loaded else { return }
        if let p = try? await SupabaseAPI.shared.fetchMyProfile() {
            displayName = p.displayName ?? ""
            bio = p.bio ?? ""
            avatarUrl = p.avatarUrl
            tasteTags = p.tasteTags ?? []
        }
        loaded = true
    }

    func save() async -> String? {
        do {
            try await SupabaseAPI.shared.updateProfile(
                displayName: displayName.isEmpty ? nil : displayName,
                bio: bio.isEmpty ? nil : bio,
                tasteTags: tasteTags,
                avatarUrl: avatarUrl
            )
            return nil
        } catch { return error.localizedDescription }
    }

    func uploadAvatar(_ image: UIImage) async -> String? {
        // Avatars show at 100 pt at most, so 1024 px is plenty. Full-size phone photos made
        // 5–12 MB uploads and downloads for a thumbnail.
        guard let data = image.preparedForUpload(maxPixels: SupabaseAPI.avatarMaxPixels)
            .jpegData(compressionQuality: 0.8) else {
            ErrorReporter.shared.report(message: "Avatar JPEG encoding returned no data", source: "profile.avatar_encode")
            return "Couldn't process image."
        }
        do {
            let url = try await SupabaseAPI.shared.uploadAvatar(data)
            avatarUrl = url
            return nil
        } catch { return error.localizedDescription }
    }
}

/// The badges on your own Profile. Each load asks the server to recount (cheap and
/// idempotent), then reads live progress. A failed read keeps what is already showing.
@MainActor
final class ProfileBadgesModel: ObservableObject {
    /// Launch kinds with a tier, highest first. Empty hides the section.
    @Published private(set) var earned: [BadgeProgress] = []

    func load() async {
        let api = SupabaseAPI.shared
        guard api.isLoggedIn else { return }
        // A failed recount still leaves progress readable: it is computed live.
        _ = try? await api.refreshMyBadges()
        guard let rows = try? await api.fetchMyBadgeProgress() else { return }
        earned = BadgeShelf.earned(rows)
    }
}
