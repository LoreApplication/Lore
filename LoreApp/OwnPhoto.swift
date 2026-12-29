import SwiftUI
import PhotosUI
import LoreCore

// Your own profile photo, wherever you see yourself. One picked at sign-up or on a night's page shows
// at once and uploads by itself, however many tries that takes. Change photo and Edit profile keep
// their own path (`ProfileModel`), and a photo saved there takes this one's place.

/// The photo waiting to upload, in the phone's copies (`OfflineCopies`), so it goes at log out.
struct SavedOwnPhoto: Codable {
    let jpeg: Data?
}

@MainActor
final class OwnPhoto: ObservableObject {
    static let shared = OwnPhoto()

    private struct Picked {
        let owner: String
        let image: UIImage
    }
    /// The profile's photo as the server last had it. `url` nil: it has none.
    private struct Known {
        let owner: String
        let url: String?
    }
    @Published private var picked: Picked?
    @Published private var known: Known?
    /// Goes up with every pick and drop, so an upload that's out knows it's no longer the one.
    private var turn = 0
    private var sending = false

    // Tests replace these.
    var currentUser: () -> String? = { SupabaseAPI.shared.isLoggedIn ? SupabaseAPI.shared.userId : nil }
    var upload: (Data) async throws -> String = { try await SupabaseAPI.shared.uploadAvatar($0) }
    /// Saves the photo if the profile has none, and says which one it has now.
    var save: (String) async throws -> String = { try await SupabaseAPI.shared.setAvatarUrlIfNone($0) }
    var discard: (String) async -> Void = { await SupabaseAPI.shared.deleteAvatarFile($0) }
    var fetch: () async throws -> String? = { try await SupabaseAPI.shared.fetchMyProfile()?.avatarUrl }

    /// Picked on this phone since Lore opened, or still waiting to upload.
    var image: UIImage? { picked.flatMap { $0.owner == currentUser() ? $0.image : nil } }
    var url: String? { mine?.url }
    /// The server has said there's no photo, and none is waiting here.
    var isMissing: Bool { OwnFace.asksForPhoto(isKnown: mine != nil, url: url, hasPhotoOnPhone: image != nil) }
    private var mine: Known? { known.flatMap { $0.owner == currentUser() ? $0 : nil } }

    // MARK: What the profile has

    func learned(_ url: String?, owner: String?) {
        guard let owner, owner == currentUser() else { return }
        known = Known(owner: owner, url: url)
    }

    /// Asks once: opening your profile usually has already.
    func learn() async {
        guard mine == nil, let me = currentUser() else { return }
        do { learned(try await fetch(), owner: me) } catch {
            // Not known: nothing asks for a photo.
        }
    }

    // MARK: A photo on its way

    /// Shows `photo` now and keeps it until it's sent.
    func keep(_ photo: UIImage, for owner: String?) async {
        guard let owner, owner == currentUser() else { return }
        turn += 1
        let mine = turn
        picked = Picked(owner: owner, image: photo)
        let jpeg = await photo.avatarJPEG()
        guard mine == turn else { return }
        guard let jpeg else { return drop() }
        OfflineCopies.save(SavedOwnPhoto(jpeg: jpeg), .ownPhoto, owner: owner)
        await send()
    }

    /// A photo changed or removed another way: this one is done with.
    func drop() {
        turn += 1
        picked = nil
        forget()
    }

    /// Sends the one that's waiting, if there is one. A try that fails says nothing: the next step of
    /// sign-up, a look at your profile or opening Lore tries again.
    func send() async {
        guard !sending, let me = currentUser(),
              let jpeg = OfflineCopies.load(SavedOwnPhoto.self, .ownPhoto)?.jpeg else { return }
        sending = true
        let started = turn
        if image == nil, let kept = UIImage(data: jpeg) { picked = Picked(owner: me, image: kept) }
        do {
            let sent = try await upload(jpeg)
            if started == turn, me == currentUser() {
                let saved = try await save(sent)
                if me == currentUser() {
                    if saved != sent {
                        // The profile had one already: that's the one to show.
                        if started == turn { picked = nil }
                        await discard(sent)
                    }
                    if started == turn { forget() }
                    learned(saved, owner: me)
                }
            } else {
                await discard(sent)
            }
        } catch {
            if started == turn, let refused = error as? StorageUploadError, OwnFace.isRefusedForGood(status: refused.status) {
                drop()
            }
        }
        sending = false
        // Another was picked while this one was out.
        if started != turn { await send() }
    }

    private func forget() { OfflineCopies.save(SavedOwnPhoto(jpeg: nil), .ownPhoto, owner: currentUser()) }
}

extension UIImage {
    /// As every profile photo is sent. Off the main thread: a full-size photo takes long enough to
    /// freeze a screen.
    func avatarJPEG() async -> Data? {
        // Avatars show at 100 pt at most, so 1024 px is plenty. Full-size phone photos made
        // 5–12 MB uploads and downloads for a thumbnail.
        let maxPixels = SupabaseAPI.avatarMaxPixels
        return await Task.detached(priority: .userInitiated) {
            self.preparedForUpload(maxPixels: maxPixels).jpegData(compressionQuality: 0.8)
        }.value
    }
}

// MARK: - At sign-up

/// The photo picked beside your name, before there's an account to put it on. Only in memory until then.
@MainActor
final class SignUpPhoto: ObservableObject {
    @Published private(set) var image: UIImage?
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    private var loading: Task<Void, Never>?

    init(image: UIImage? = nil) { self.image = image }

    func pick(_ load: @escaping () async -> Data?) {
        loading?.cancel()
        isLoading = true
        failed = false
        loading = Task {
            var photo: UIImage?
            if let data = await load(), let full = UIImage(data: data), let small = await full.avatarJPEG() {
                photo = UIImage(data: small)
            }
            guard !Task.isCancelled else { return }
            isLoading = false
            failed = photo == nil
            if let photo { image = photo }
        }
    }

    /// The account is made: the photo goes on its way. Sign-up doesn't wait, even for one still
    /// coming from iCloud.
    @discardableResult
    func handOver(to store: OwnPhoto = .shared) -> Task<Void, Never> {
        let owner = store.currentUser()
        return Task {
            await loading?.value
            if let image { await store.keep(image, for: owner) }
        }
    }
}

/// Your face beside "What do your friends call you?", as large as the row allows: your initial until
/// there's a photo.
struct SignUpFace: View {
    let name: String
    let image: UIImage?
    let isLoading: Bool

    private var initial: String { String(name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased() }

    var body: some View {
        ZStack {
            PermStyle.fill
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if initial.isEmpty {
                Image(systemName: "person.fill").font(.system(size: 34)).foregroundColor(PermStyle.text2)
            } else {
                Text(initial).font(Facelift.Fonts.serif(40, relativeTo: .largeTitle)).foregroundColor(PermStyle.text)
                    .dynamicTypeSize(...DynamicTypeSize.large)
            }
            if isLoading { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.scrim) }
        }
        .frame(width: 88, height: 88)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(PermStyle.line))
        .addPhotoPlus(image == nil && !isLoading, size: 88)
    }
}

// MARK: - From a night's page

/// The photo picker for your own face there, and what your profile has, asked once.
struct OwnPhotoPicker: ViewModifier {
    @Binding var isPresented: Bool
    /// False on screenshot screens.
    let saves: Bool
    @State private var item: PhotosPickerItem?

    func body(content: Content) -> some View {
        content
            .task { if saves { await OwnPhoto.shared.learn() } }
            .photosPicker(isPresented: $isPresented, selection: $item, matching: .images)
            .onChange(of: item) { _, picked in
                guard let picked else { return }
                item = nil
                if saves { Task { await add(picked) } }
            }
    }

    private func add(_ picked: PhotosPickerItem) async {
        let store = OwnPhoto.shared, owner = store.currentUser()
        guard let data = try? await picked.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
            NoticeAlert.show("Couldn't load that image.")
            return
        }
        await store.keep(image, for: owner)
    }
}

// MARK: - The plus

extension View {
    /// The small plus on your own letter circle. The circle's own button is what VoiceOver reads.
    func addPhotoPlus(_ on: Bool, size: CGFloat) -> some View {
        overlay(alignment: .bottomTrailing) {
            if on {
                let side = max(14, size * 0.3)
                Image(systemName: "plus")
                    .font(.system(size: side * 0.6, weight: .heavy)).foregroundColor(PermStyle.ink)
                    .frame(width: side, height: side)
                    .background(Circle().fill(PermStyle.gradient))
                    .overlay(Circle().strokeBorder(PermStyle.ink.opacity(0.18), lineWidth: 1))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// You, as you see yourself on your own screens. Your profile sets it for the middle of your people.
struct OwnFaceState {
    /// A photo that may not be on the server yet.
    var image: UIImage?
    var url: String? = nil
    /// Opens the photo picker. Nil with a photo.
    var add: (() -> Void)?
}

private struct OwnFaceKey: EnvironmentKey {
    static let defaultValue: OwnFaceState? = nil
}

extension EnvironmentValues {
    var ownFace: OwnFaceState? {
        get { self[OwnFaceKey.self] }
        set { self[OwnFaceKey.self] = newValue }
    }
}

struct OwnCenterFace<Face: View>: View {
    /// False on someone else's web, which can open over your profile.
    let isOwn: Bool
    let size: CGFloat
    @ViewBuilder let face: () -> Face
    @Environment(\.ownFace) private var own

    var body: some View {
        if isOwn, let add = own?.add {
            Button(action: add) {
                face().addPhotoPlus(true, size: size)
                    .frame(width: max(44, size), height: max(44, size))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(AvatarTapAction.pickPhoto.accessibilityLabel ?? "")
            .accessibilityHint(AvatarTapAction.pickPhoto.accessibilityHint ?? "")
            .accessibilityAddTraits(.isButton)
        } else {
            face()
                .overlay {
                    if isOwn, let image = own?.image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: size, height: size).clipShape(Circle())
                    }
                }
                .accessibilityHidden(true)
        }
    }
}
