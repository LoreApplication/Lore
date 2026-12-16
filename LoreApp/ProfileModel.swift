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
    /// True once the server has answered. Until then the fields are blanks, not the profile.
    @Published private(set) var loaded = false

    /// What Save shows while the profile hasn't loaded. Saving then would replace the real name,
    /// bio and tags with the blank fields.
    static let notLoadedMessage =
        "Your profile hasn't loaded yet, so saving now could erase it. Check your connection, then close this and open it again."

    /// What Save shows when the profile write failed. Pure, so it can be tested.
    nonisolated static func saveErrorMessage(_ error: Error) -> String {
        plainMessage(error, fallback: "Couldn't save your profile. Try again.")
    }

    /// What the photo picker shows when the new avatar didn't save. A Storage refusal keeps its
    /// own plain sentence (`StorageUploadError`); anything else goes through `plainMessage`.
    nonisolated static func avatarErrorMessage(_ error: Error) -> String {
        if let e = error as? StorageUploadError { return e.localizedDescription }
        return plainMessage(error, fallback: "Couldn't change your photo. Try again.")
    }

    /// Tries again on the next call when it fails (offline, a timeout), instead of leaving blanks
    /// that a Save would write over the real profile.
    func load() async {
        guard !loaded else { return }
        #if DEBUG
        // PR screenshots only (`ProfileShotScreen`); nil on every other run.
        if let shot = ProfileShotData.current {
            displayName = shot.displayName
            bio = shot.bio
            tasteTags = shot.tasteTags
            loaded = true
            return
        }
        #endif
        do {
            if let p = try await SupabaseAPI.shared.fetchMyProfile() {
                displayName = p.displayName ?? ""
                bio = p.bio ?? ""
                avatarUrl = p.avatarUrl
                tasteTags = p.tasteTags ?? []
            }
            loaded = true
        } catch {
            // Fields stay as they are; `loaded` stays false so Save refuses and the next load retries.
        }
    }

    func save() async -> String? {
        guard loaded else { return Self.notLoadedMessage }
        do {
            try await SupabaseAPI.shared.updateProfile(
                displayName: displayName.isEmpty ? nil : displayName,
                bio: bio.isEmpty ? nil : bio,
                tasteTags: tasteTags,
                avatarUrl: avatarUrl
            )
            return nil
        } catch { return Self.saveErrorMessage(error) }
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
        } catch { return Self.avatarErrorMessage(error) }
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
