import SwiftUI
import PhotosUI
import LoreCore

let TASTE_TAG_OPTIONS = [
    "Natural wine", "Dive bars", "Omakase", "Rooftops", "Live music", "Hole-in-the-wall",
    "Fine dining", "Cocktail bars", "Coffee crawls", "Late-night eats", "Outdoors", "Museums",
    "Speakeasies", "Brunch", "Tasting menus", "Street food", "Comedy", "Dancing"
]

@MainActor
final class ProfileModel: ObservableObject {
    /// Tests give it their own.
    private let ownPhoto: OwnPhoto

    init(ownPhoto: OwnPhoto = .shared) { self.ownPhoto = ownPhoto }

    @Published var displayName = ""
    @Published var bio = ""
    @Published var avatarUrl: String? = nil {
        // Profile v2: "You" in someone else's circle shows your current photo.
        didSet {
            if LaunchFlags.profileV2 { MyNightsSnapshot.shared.avatarURL = avatarUrl }
            if loaded { ownPhoto.learned(avatarUrl, owner: SupabaseAPI.shared.userId) }
        }
    }
    @Published var tasteTags: [String] = []
    /// True once the server has answered. Until then the fields are blanks, not the profile.
    @Published private(set) var loaded = false
    /// Whose profile that was. Save never sends it as anyone else's.
    private var loadedFor: String?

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
            loadedFor = SupabaseAPI.shared.userId
            loaded = true
            return
        }
        #endif
        let owner = SupabaseAPI.shared.userId
        // Last time's, until the server's is in. `loaded` stays false, so Save still waits for that.
        if editStart == nil, currentEditFields == EditFields(displayName: "", bio: "", tasteTags: [], avatarUrl: nil),
           let saved = OfflineCopies.load(SavedProfile.self, .profile) {
            displayName = saved.displayName
            bio = saved.bio
            tasteTags = saved.tasteTags
            avatarUrl = saved.avatarUrl
        }
        let photoBefore = avatarUrl
        do {
            let row = try await SupabaseAPI.shared.fetchMyProfile()
            // Profile and Edit profile both ask. The first answer counts: a second one landing later
            // would put the server's words back over an edit.
            guard !loaded else { return }
            if let p = row {
                let server = EditFields(displayName: p.displayName ?? "", bio: p.bio ?? "",
                                        tasteTags: p.tasteTags ?? [], avatarUrl: p.avatarUrl)
                // Edit profile may be open, with something typed already: that stays.
                let start = editStart
                displayName = LateLoad.field(shown: displayName, openedWith: start?.displayName,
                                             loaded: server.displayName)
                bio = LateLoad.field(shown: bio, openedWith: start?.bio, loaded: server.bio)
                tasteTags = LateLoad.tags(shown: tasteTags, openedWith: start?.tasteTags, loaded: server.tasteTags)
                // A photo changed while this was out (here or in the photo viewer) is newer.
                if avatarUrl == photoBefore, editUploadedAvatar == nil, editRemovedAvatar == nil { avatarUrl = server.avatarUrl }
                // Cancel goes back to the loaded profile, not the blanks the sheet opened with.
                if start != nil { editStart = server }
                keep(server, owner: owner)
            }
            loadedFor = owner
            loaded = true
            ownPhoto.learned(avatarUrl, owner: owner)
        } catch {
            // Fields stay as they are; `loaded` stays false so Save refuses and the next load retries.
        }
    }

    func save() async -> String? {
        // A photo picked from the photo viewer may still be uploading: wait for it, so its URL
        // is saved and not the one from before (which would undo the new photo). If that photo
        // didn't save, say so and save nothing yet: a Save that reports success would hide it.
        let waited = isChangingAvatar
        await finishAvatarChange()
        if waited, let problem = avatarChangeError { return problem }
        // Another account signed in since (while the photo was out): these aren't its name and bio.
        let owner = loadedFor
        guard loaded, isStillSignedIn(as: owner) else { return Self.notLoadedMessage }
        // A name of only spaces was saved as one, and showed as no name at all on every screen.
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let about = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await SupabaseAPI.shared.updateProfile(
                displayName: name.isEmpty ? nil : name,
                bio: about.isEmpty ? nil : about,
                tasteTags: tasteTags,
                avatarUrl: avatarUrl,
                removesAvatar: editRemovedAvatar != nil
            )
            guard isStillSignedIn(as: owner) else { return nil }
            if let gone = editRemovedAvatar, avatarUrl == nil {
                editRemovedAvatar = nil
                Task { await SupabaseAPI.shared.deleteAvatarFile(gone) }
            }
            displayName = name
            bio = about
            keep(currentEditFields, owner: owner)
            return nil
        } catch { return Self.saveErrorMessage(error) }
    }

    /// For the next time Lore opens without a connection.
    private func keep(_ f: EditFields, owner: String?) {
        OfflineCopies.save(SavedProfile(displayName: f.displayName, bio: f.bio, avatarUrl: f.avatarUrl, tasteTags: f.tasteTags),
                           .profile, owner: owner)
    }

    func uploadAvatar(_ image: UIImage) async -> String? {
        switch await uploadedAvatarURL(image) {
        case .success(let url):
            // Edit profile closed while this uploaded: don't change the photo behind it.
            guard !Task.isCancelled else { return nil }
            avatarUrl = url
            dropOwnPhoto()
            if editStart != nil { editUploadedAvatar = url }
            editRemovedAvatar = nil
            return nil
        case .failure(let problem):
            return problem.message
        }
    }

    // MARK: Edit profile's Cancel

    /// What Edit profile opened with. Its fields write straight into this model (the Profile
    /// header reads them), so Cancel or a swipe down puts these back; before, a cancelled
    /// name, bio or tag change stayed on the header and went out with the next Save.
    struct EditFields: Equatable {
        var displayName: String
        var bio: String
        var tasteTags: [String]
        var avatarUrl: String?
    }
    private var editStart: EditFields? = nil
    /// The photo Edit profile uploaded and hasn't saved yet, so Cancel can take it back.
    private var editUploadedAvatar: String? = nil
    /// The saved photo Edit profile took off and hasn't saved yet, so Cancel can put it back.
    private var editRemovedAvatar: String? = nil

    /// Remove photo: the initial shows at once, and Save makes it so. A photo uploaded in this sheet
    /// was never saved, so the one under it goes too.
    func removeAvatar() {
        let saved = editUploadedAvatar != nil && avatarUrl == editUploadedAvatar ? editStart?.avatarUrl : avatarUrl
        editUploadedAvatar = nil
        editRemovedAvatar = saved
        avatarUrl = nil
        dropOwnPhoto()
    }

    /// Edit profile took off the photo still waiting to upload (`OwnPhoto`), or picked another. It's only
    /// hidden until Save: Cancel keeps it.
    @Published private var editHidesOwnPhoto = false

    private func dropOwnPhoto() {
        if editStart != nil { editHidesOwnPhoto = true } else { ownPhoto.drop() }
    }

    /// The photo on this phone that shows in place of the saved one: just picked, or from sign-up.
    var photoOnPhone: UIImage? { pendingAvatar ?? (editHidesOwnPhoto ? nil : ownPhoto.image) }

    /// The photo from sign-up or a night's page reached the server.
    func ownPhotoArrived(_ url: String?) {
        guard avatarHasPhoto(url) else { return }
        // Hidden in Edit profile meanwhile: Save takes it off the server too, and Cancel shows it.
        if editHidesOwnPhoto {
            if !avatarHasPhoto(editStart?.avatarUrl) { editStart?.avatarUrl = url }
            if !avatarHasPhoto(avatarUrl) { editRemovedAvatar = url }
            return
        }
        if !avatarHasPhoto(avatarUrl) { avatarUrl = url }
    }

    var currentEditFields: EditFields {
        EditFields(displayName: displayName, bio: bio, tasteTags: tasteTags, avatarUrl: avatarUrl)
    }

    /// Edit profile opened.
    func beginEditing() {
        editStart = currentEditFields
        editUploadedAvatar = nil
        editRemovedAvatar = nil
        editHidesOwnPhoto = false
    }

    /// Cancel or a swipe down: the name, bio and tags go back to what the sheet opened with, and
    /// so does a photo picked in the sheet. A photo changed from the photo viewer meanwhile
    /// (saved on its own) stays.
    func cancelEditing() {
        guard let start = editStart else { return }
        displayName = start.displayName
        bio = start.bio
        tasteTags = start.tasteTags
        if let uploaded = editUploadedAvatar, avatarUrl == uploaded { avatarUrl = start.avatarUrl }
        if let removed = editRemovedAvatar, avatarUrl == nil { avatarUrl = removed }
        editStart = nil
        editUploadedAvatar = nil
        editRemovedAvatar = nil
        editHidesOwnPhoto = false
    }

    /// Saved: nothing to put back.
    func endEditing() {
        if editHidesOwnPhoto { ownPhoto.drop() }
        editHidesOwnPhoto = false
        editStart = nil
        editUploadedAvatar = nil
        editRemovedAvatar = nil
    }

    /// The avatar's upload, shared by Edit profile and Change photo: the photo is shrunk, sent
    /// to Storage, and its public URL comes back.
    private func uploadedAvatarURL(_ image: UIImage) async -> Result<String, AvatarProblem> {
        guard let data = await image.avatarJPEG() else {
            ErrorReporter.shared.report(message: "Avatar JPEG encoding returned no data", source: "profile.avatar_encode")
            return .failure(AvatarProblem(message: "Couldn't process image."))
        }
        do {
            return .success(try await SupabaseAPI.shared.uploadAvatar(data))
        } catch { return .failure(AvatarProblem(message: Self.avatarErrorMessage(error))) }
    }

    private struct AvatarProblem: Error { let message: String }

    // MARK: Change photo (from the photo viewer or a tap on the letter avatar)

    /// The photo just picked, shown in place of the avatar while it uploads and saves.
    @Published private(set) var pendingAvatar: UIImage? = nil
    /// A short line after a photo change failed and the old photo came back. Clears itself.
    @Published var avatarChangeError: String? = nil
    private var avatarChanges = AvatarChangeTracker()

    /// Change photo with the picker's choice: loads it, then `changeAvatar(_:)` with a light tap
    /// as the new photo appears.
    func changeAvatar(from item: PhotosPickerItem) async {
        await trackAvatarChange { earlier in
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                self.avatarChangeError = "Couldn't load that image."
                return
            }
            FaceliftHaptics.play(RevealHaptic.light)
            await self.applyAvatarChange(image, after: earlier)
        }
    }

    /// Changes the photo without the Edit profile sheet: it shows at once, then uploads
    /// (`uploadedAvatarURL`, as Edit profile does) and saves only `avatar_url`, so names or tags
    /// typed into a cancelled Edit profile aren't saved with it. If either step fails, the photo
    /// from before comes back and `avatarChangeError` says so.
    func changeAvatar(_ image: UIImage) async {
        await trackAvatarChange { earlier in await self.applyAvatarChange(image, after: earlier) }
    }

    // MARK: A photo change still in flight

    /// The newest photo change from the viewer (or the letter avatar) while it loads, uploads
    /// and saves. Edit profile's Save waits for it (`finishAvatarChange`).
    @Published private var avatarChangeTask: Task<Void, Never>? = nil

    /// A photo change is still loading, uploading or saving. Edit profile shows it and its
    /// Save waits.
    var isChangingAvatar: Bool { avatarChangeTask != nil }

    /// `work` gets the change before it, if that one is still out.
    private func trackAvatarChange(_ work: @escaping @MainActor (_ earlier: Task<Void, Never>?) async -> Void) async {
        let earlier = avatarChangeTask
        let task = Task { @MainActor in await work(earlier) }
        avatarChangeTask = task
        await task.value
        if avatarChangeTask == task { avatarChangeTask = nil }
    }

    /// Returns once no photo change is in flight (at once when none is).
    func finishAvatarChange() async {
        while let task = avatarChangeTask {
            await task.value
            if avatarChangeTask == task { avatarChangeTask = nil }
        }
    }

    /// Shows the photo at once, then saves it once the change before it (`after`) is done: two saves
    /// at once could land in either order and leave the older photo on the server.
    private func applyAvatarChange(_ image: UIImage, after earlier: Task<Void, Never>?) async {
        let token = avatarChanges.begin()
        pendingAvatar = image
        ownPhoto.drop()
        avatarChangeError = nil
        // Whose photo this is. Another account signed in while it is out must not get it.
        let owner = SupabaseAPI.shared.userId
        await earlier?.value
        let previous = avatarUrl
        var uploaded: String? = nil
        var problem: String? = nil
        if isStillSignedIn(as: owner) {
            switch await uploadedAvatarURL(image) {
            case .success(let url):
                guard isStillSignedIn(as: owner) else { break }
                do {
                    try await SupabaseAPI.shared.updateAvatarUrl(url)
                    uploaded = url
                } catch { problem = Self.avatarErrorMessage(error) }
            case .failure(let failure):
                problem = failure.message
            }
        }
        guard isStillSignedIn(as: owner) else {
            if avatarChanges.isLatest(token) { pendingAvatar = nil }
            return
        }
        switch avatarChanges.settle(token, previous: previous, uploadedURL: uploaded) {
        case .superseded:
            // A newer photo is showing, but this one is what the server has if that one fails.
            if let uploaded { avatarUrl = uploaded }
        case .saved(let url):
            avatarUrl = url
            pendingAvatar = nil
        case .rolledBack(let old):
            avatarUrl = old
            pendingAvatar = nil
            avatarChangeError = problem ?? "Couldn't change your photo. Try again."
        }
    }
}

/// The badges on your own Profile. Each load reads live progress; the first of a session, and the
/// first after something that may earn one, asks the server to recount before it (`BadgeRecount`).
/// A failed read keeps what is already showing.
@MainActor
final class ProfileBadgesModel: ObservableObject {
    /// Launch kinds with a tier, highest first. Empty hides the section.
    @Published private(set) var earned: [BadgeProgress] = []

    /// The session's last recount, whichever Profile asked for it.
    private static var lastRecount: BadgeRecount?

    /// Logged out, or another account signed in: the next load recounts.
    static func forgetSession() { lastRecount = nil }

    /// Tests swap this, so a request another test left behind can't count as something you did.
    var recountNow: () -> BadgeRecount = { SupabaseAPI.shared.badgeRecount() }

    func load() async {
        let api = SupabaseAPI.shared
        guard api.isLoggedIn else { return }
        let owner = api.userId
        let recount = recountNow()
        if Self.lastRecount?.stillDoes(for: recount) != true {
            // Noted before the answer, so a second load right behind this one only reads.
            Self.lastRecount = recount
            do {
                try await api.refreshMyBadges()
            } catch {
                // The next load tries again. Progress is still readable: it is computed live.
                if Self.lastRecount == recount { Self.lastRecount = nil }
            }
        }
        guard isStillSignedIn(as: owner), let rows = try? await api.fetchMyBadgeProgress(),
              isStillSignedIn(as: owner) else { return }
        earned = BadgeShelf.earned(rows)
    }
}
