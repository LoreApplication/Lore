import SwiftUI
import PhotosUI
import UIKit

/// Reusable "add photos" section: shows selected photos as thumbnails plus a
/// picker button. Binds to an array of UIImages held by the parent.
/// Each picked photo is shrunk (`preparedForUpload`) before it is stored.
struct NightPhotosSection: View {
    @Binding var images: [UIImage]
    /// Most photos allowed, counting `alreadySaved`.
    var maxCount: Int = 10
    /// Photos already on the server for the same place; they count toward `maxCount`.
    var alreadySaved: Int = 0
    var thumbSize: CGFloat = 72
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var loading = false
    /// 1 at the default text size. Tiles grow with the text, up to half again, so "Add" and its
    /// icon still fit inside the Add tile at the larger sizes.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    /// How many more photos fit.
    private var room: Int { max(0, maxCount - alreadySaved - images.count) }

    private var tile: CGFloat { thumbSize * min(max(textScale, 1), 1.5) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack {
                FieldLabel(label: "Photos")
                if loading { ProgressView().scaleEffect(0.6).padding(.leading, Theme.spaceXS) }
                Spacer()
                Text("\(alreadySaved + images.count)/\(maxCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.spaceSM) {
                    // maxSelectionCount has to be at least 1; when full, the button is disabled instead.
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: max(1, room), matching: .images) {
                        VStack(spacing: Theme.spaceXS) {
                            Image(systemName: room == 0 ? "checkmark" : "plus").font(Theme.body)
                            Text(room == 0 ? "Full" : "Add").font(Theme.caption).fontWeight(.semibold)
                                .lineLimit(1)
                        }
                        // The tile stops growing before the text does; shrink the last bit to fit.
                        .minimumScaleFactor(0.5)
                        .padding(Theme.spaceXS)
                        .foregroundColor(Theme.accent)
                        .frame(width: tile, height: tile)
                        .background(Theme.accentWash)
                        .cornerRadius(Theme.radiusMD)
                        .opacity(room == 0 || loading ? 0.5 : 1)
                    }
                    .disabled(room == 0 || loading)

                    ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                        ZStack(alignment: .topTrailing) {
                            Image(uiImage: img)
                                .resizable().scaledToFill()
                                .frame(width: tile, height: tile)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
                            Button(action: { if images.indices.contains(i) { images.remove(at: i) } }) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(Theme.body)
                                    .foregroundColor(Theme.onScrim)
                                    .background(Circle().fill(Theme.scrim))
                            }
                            .accessibilityLabel("Remove photo \(i + 1)")
                            .padding(Theme.spaceXS)
                        }
                    }
                }
            }
        }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            // Set before the task starts, so Rank / Save are disabled from the moment of the pick.
            loading = true
            Task {
                for item in items {
                    // Checked on every photo, so a second picker session can't go past the cap.
                    guard room > 0 else { break }
                    // A photo that won't load (e.g. iCloud original not downloaded) is skipped.
                    // No UI for it yet (needs a design decision), so at least report it.
                    let data: Data
                    do {
                        guard let d = try await item.loadTransferable(type: Data.self) else {
                            ErrorReporter.shared.report(message: "picked photo loaded as nil",
                                                        source: "NightPhotosSection.loadTransferable")
                            continue
                        }
                        data = d
                    } catch {
                        ErrorReporter.shared.report(error, source: "NightPhotosSection.loadTransferable")
                        continue
                    }
                    // Decode and shrink off the main thread; picker data can be full resolution.
                    let shrunk = await Task.detached(priority: .userInitiated) {
                        PickedImage(image: UIImage(data: data)?.preparedForUpload())
                    }.value
                    if let img = shrunk.image, room > 0 {
                        images.append(img)
                    } else if shrunk.image == nil {
                        ErrorReporter.shared.report(message: "picked photo couldn't be decoded",
                                                    source: "NightPhotosSection.decode")
                    }
                }
                pickerItems = []
                loading = false
            }
        }
        .preference(key: PhotosLoadingKey.self, value: loading)
    }
}

/// True while any photo picker inside is still loading what was picked. Rank this night and Save
/// changes wait on it; a photo that finished loading after them would never be uploaded.
struct PhotosLoadingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Carries a finished UIImage out of the detached resize task. The image isn't mutated after it
/// is drawn.
private struct PickedImage: @unchecked Sendable {
    let image: UIImage?
}

extension UIImage {
    /// Upright copy whose longest side is at most `maxPixels` real pixels (`size * scale`), drawn at
    /// renderer scale 1 so a @3x image doesn't stay three times too large.
    func preparedForUpload(maxPixels: CGFloat = 1600) -> UIImage {
        let pixelWidth = size.width * scale
        let pixelHeight = size.height * scale
        let longest = max(pixelWidth, pixelHeight)
        guard longest > 0 else { return self }
        let factor = min(1, maxPixels / longest)
        let target = CGSize(width: max(1, (pixelWidth * factor).rounded()),
                            height: max(1, (pixelHeight * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            self.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// JPEG bytes for the night-photos bucket.
    func uploadJPEG() -> Data? { jpegData(compressionQuality: 0.8) }
}

// MARK: - Showing photos

/// Runs a screen's photo load when `id` changes, and again every
/// `SupabaseAPI.signedURLRefreshInterval` while the screen stays open, and when the app comes
/// back to the front after at least that long. Night photos are shown through signed links that
/// stop working after an hour, so a screen left open (or in the background) would otherwise end
/// up with links that no longer load.
private struct SignedPhotoReload<Key: Equatable>: ViewModifier {
    let id: Key
    let interval: TimeInterval
    let inFront: @MainActor () -> Bool
    let load: () async -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var round = 0
    @State private var startedAt = Date.distantPast

    private struct Pass: Equatable {
        let id: Key
        let round: Int
    }

    func body(content: Content) -> some View {
        content
            .task(id: Pass(id: id, round: round)) {
                startedAt = Date()
                await load()
                // `sleep(for:)` keeps counting while the phone is asleep, as the links' hour does;
                // `sleep(nanoseconds:)` doesn't.
                try? await Task.sleep(for: .seconds(interval))
                // iOS can wake the app in the background (a location visit). A reload there can be
                // cut off, and would restart `startedAt`, so coming back to the front would skip
                // the reload it needs. Leave it to `onChange` below instead.
                guard !Task.isCancelled, inFront() else { return }
                round &+= 1
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, Date().timeIntervalSince(startedAt) >= interval {
                    round &+= 1
                }
            }
    }
}

extension View {
    /// `.task(id:)` for loading signed night photo links, which also reloads before the links
    /// expire. See `SignedPhotoReload`. Only tests pass `every` and `inFront`.
    func signedPhotoReload<Key: Equatable>(
        id: Key,
        every interval: TimeInterval = SupabaseAPI.signedURLRefreshInterval,
        inFront: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        _ load: @escaping () async -> Void
    ) -> some View {
        modifier(SignedPhotoReload(id: id, interval: interval, inFront: inFront, load: load))
    }
}

/// Horizontal strip of uploaded photos. Tapping one opens the full-screen pager on it.
struct PhotoStrip: View {
    let urls: [String]
    var size: CGFloat = 64
    @State private var opened: PhotoPage? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
                    Button { opened = PhotoPage(index: i) } label: {
                        AsyncImage(url: URL(string: url)) { phase in
                            if let image = phase.image {
                                image.resizable().scaledToFill()
                            } else {
                                Color(uiColor: .secondarySystemFill)
                            }
                        }
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo \(i + 1) of \(urls.count)")
                }
            }
        }
        .fullScreenCover(item: $opened) { page in
            PhotoPagerView(urls: urls, startIndex: page.index)
        }
    }
}

struct PhotoPage: Identifiable {
    let index: Int
    var id: Int { index }
}

/// Full-screen, swipeable viewer for a set of photos.
struct PhotoPagerView: View {
    let urls: [String]
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss
    /// The close circle grows with its glyph so the xmark never spills out of it.
    @ScaledMetric(relativeTo: .body) private var closeSize: CGFloat = 36

    init(urls: [String], startIndex: Int) {
        self.urls = urls
        _index = State(initialValue: min(max(startIndex, 0), max(urls.count - 1, 0)))
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            TabView(selection: $index) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
                    AsyncImage(url: URL(string: url)) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit()
                        case .failure:
                            Label("Couldn't load this photo", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        default:
                            ProgressView()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: urls.count > 1 ? .always : .never))

            HStack {
                Text("\(index + 1) of \(urls.count)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer(minLength: Theme.spaceSM)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: closeSize, height: closeSize)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Upload status

func photoCountLabel(_ n: Int) -> String { n == 1 ? "1 photo" : "\(n) photos" }

/// Stop photos of one night that are still uploading or need a retry. Shows nothing otherwise.
/// Lives on Nights and Edit night because the reveal screen may be gone by the time a photo fails.
struct StopPhotoRetryBanner: View {
    let nightId: String
    @ObservedObject private var uploads = StopPhotoUploads.shared
    @State private var confirmDiscard = false

    var body: some View {
        let waiting = uploads.pending(for: nightId)
        let failed = waiting.filter { $0.problem != nil }
        if waiting.isEmpty {
            EmptyView()
        } else if uploads.isBusy(nightId) || failed.isEmpty {
            HStack(spacing: 8) {
                ProgressView()
                Text("Uploading \(photoCountLabel(waiting.count))…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("\(photoCountLabel(failed.count)) didn't upload", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                if let reason = failed.first?.problem {
                    Text(reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Side by side, or one under the other if both don't fit at a large text size.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { retryButtons }
                    VStack(alignment: .leading, spacing: 10) { retryButtons }
                }
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            .confirmationDialog("Discard \(photoCountLabel(failed.count))?", isPresented: $confirmDiscard,
                                titleVisibility: .visible) {
                Button("Discard", role: .destructive) { uploads.discard(nightId: nightId) }
            } message: {
                Text("They didn't upload and will be removed from this phone.")
            }
        }
    }

    @ViewBuilder
    private var retryButtons: some View {
        Button("Retry") { uploads.retry(nightId: nightId) }
            .buttonStyle(.borderedProminent)
        Button("Discard", role: .destructive) { confirmDiscard = true }
            .buttonStyle(.bordered)
    }
}
