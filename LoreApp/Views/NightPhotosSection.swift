import SwiftUI
import PhotosUI
import UIKit
import LoreCore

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
    /// New night out's quiet stop card: one "Photos" link until a photo is picked, and no
    /// "0/6" count.
    var compact: Bool = false
    @Environment(\.photosLoadingSink) private var photosLoadingSink
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var loading = false
    /// Photos from the last pick that couldn't be loaded.
    @State private var missed = 0
    /// 1 at the default text size. Tiles grow with the text, up to half again, so "Add" and its
    /// icon still fit inside the Add tile at the larger sizes.
    @ScaledMetric(relativeTo: .body) private var textScale: CGFloat = 1

    /// How many more photos fit.
    private var room: Int { max(0, maxCount - alreadySaved - images.count) }

    private var tile: CGFloat { thumbSize * min(max(textScale, 1), 1.5) }

    /// The Add tile's text and icon: the accent, or secondary text once it says "Full".
    static func tileInk(full: Bool) -> Color { full ? Theme.textSecondary : Theme.accent }

    /// Only the "Photos" link: a quiet card with nothing picked or saved yet.
    private var linkOnly: Bool { compact && images.isEmpty && alreadySaved == 0 }

    var body: some View {
        Group {
            if linkOnly {
                VStack(alignment: .leading, spacing: 0) {
                    photosLink
                    missedLine
                }
            } else { full }
        }
        .onChange(of: pickerItems) { _, items in loadPicked(items) }
        .onChange(of: missed) { _, count in
            guard count > 0 else { return }
            UIAccessibility.post(notification: .announcement, argument: PickedPhotoCopy.missed(count))
        }
        .preference(key: PhotosLoadingKey.self, value: loading)
    }

    /// "2 photos couldn't be loaded." under the picker, until the next pick.
    @ViewBuilder private var missedLine: some View {
        if missed > 0 {
            Text(PickedPhotoCopy.missed(missed))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("photos.missed")
        }
    }

    /// One "Photos" link that opens the picker.
    private var photosLink: some View {
        PhotosPicker(selection: $pickerItems, maxSelectionCount: max(1, room), matching: .images) {
            HStack(spacing: Theme.spaceXS) {
                Image(systemName: "photo.on.rectangle")
                Text("Photos").fontWeight(.semibold)
                if loading { ProgressView().scaleEffect(0.6) }
            }
            .font(Theme.caption).foregroundColor(Theme.accent)
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .disabled(room == 0 || loading)
        .accessibilityLabel("Add photos")
        .accessibilityIdentifier("photos.add")
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack {
                FieldLabel(label: "Photos")
                if loading { ProgressView().scaleEffect(0.6).padding(.leading, Theme.spaceXS) }
                Spacer()
                if !compact {
                    Text("\(alreadySaved + images.count)/\(maxCount)")
                        .font(.caption)
                        .foregroundColor(Theme.textSecondary)
                        .monospacedDigit()
                }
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
                        // "Full" is secondary text at full strength, not the accent at half
                        // opacity (that was 2.3:1): it reads at 4.5:1 or better on the wash.
                        .foregroundColor(Self.tileInk(full: room == 0))
                        .frame(width: tile, height: tile)
                        .background(Theme.accentWash)
                        .cornerRadius(Theme.radiusMD)
                        .opacity(loading ? 0.5 : 1)
                    }
                    .disabled(room == 0 || loading)
                    .accessibilityIdentifier("photos.add")

                    ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                        ZStack(alignment: .topTrailing) {
                            Image(uiImage: img)
                                .resizable().scaledToFill()
                                .frame(width: tile, height: tile)
                                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusMD))
                            Button(action: {
                                FaceliftHaptics.answer(adds: false)
                                if images.indices.contains(i) { images.remove(at: i) }
                            }) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(Theme.body)
                                    .foregroundColor(Theme.onScrim)
                                    .background(Circle().fill(Theme.scrim))
                                    .padding(Theme.spaceXS)
                                    // Same glyph in the same corner; the target is the 44 pt
                                    // square around it (Apple HIG).
                                    .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget, alignment: .topTrailing)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Remove photo \(i + 1)")
                        }
                    }
                }
            }
            missedLine
        }
    }

    /// Loads what was picked, shrunk, under the cap.
    private func loadPicked(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        // Set before the task starts, so Rank / Save are disabled from the moment of the pick.
        loading = true
        missed = 0
        // Held by the load itself, so the screen behind hears the end even after this one closes.
        let tell = photosLoadingSink
        tell?(true)
        Task {
            var failed = 0
            for item in items {
                // Checked on every photo, so a second picker session can't go past the cap.
                guard room > 0 else { break }
                // One that won't load is skipped, and counted for the line under the picker.
                let image = await PickedPhoto.load(item)
                if let image, room > 0 { images.append(image) } else if image == nil { failed += 1 }
            }
            missed = failed
            pickerItems = []
            loading = false
            tell?(false)
        }
    }
}

/// True while any photo picker inside is still loading what was picked. Rank this night and Save
/// changes wait on it; a photo that finished loading after them would never be uploaded.
struct PhotosLoadingKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Told when a pick starts (true) and finishes (false) loading, for a picker inside a sheet: a
/// closed sheet's `PhotosLoadingKey` never changes again. Nil where the preference is enough.
private struct PhotosLoadingSinkKey: EnvironmentKey {
    static let defaultValue: ((Bool) -> Void)? = nil
}

extension EnvironmentValues {
    var photosLoadingSink: ((Bool) -> Void)? {
        get { self[PhotosLoadingSinkKey.self] }
        set { self[PhotosLoadingSinkKey.self] = newValue }
    }
}

/// One photo from the system's picker, shrunk, with its upload bytes. Drawn again, so nothing the file
/// said about where it was taken goes with it. Nil when it won't load (an iCloud original with no
/// connection).
enum PickedPhoto {
    static func load(_ item: PhotosPickerItem) async -> UIImage? {
        let data: Data
        do {
            guard let found = try await item.loadTransferable(type: Data.self) else {
                ErrorReporter.shared.report(message: "picked photo loaded as nil",
                                            source: "NightPhotosSection.loadTransferable")
                return nil
            }
            data = found
        } catch {
            ErrorReporter.shared.report(error, source: "NightPhotosSection.loadTransferable")
            return nil
        }
        // Decode and shrink off the main thread; picker data can be full resolution.
        let shrunk = await Task.detached(priority: .userInitiated) {
            // With its upload bytes, so Save has nothing left to encode.
            PickedImage(image: UIImage(data: data).map { UploadJPEGs.screenCopy(of: $0) })
        }.value
        if shrunk.image == nil {
            ErrorReporter.shared.report(message: "picked photo couldn't be decoded", source: "NightPhotosSection.decode")
        }
        return shrunk.image
    }
}

/// Carries a finished UIImage out of the detached resize task. The image isn't mutated after it
/// is drawn.
struct PickedImage: @unchecked Sendable {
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

    /// JPEG bytes for the night-photos bucket. The ones made ahead of time when there are any
    /// (`UploadJPEGs`), otherwise encoded here and kept.
    func uploadJPEG() -> Data? { UploadJPEGs.data(for: self) }

    /// The photo at upload size, for the share card: read from its upload bytes when this is a
    /// `screenCopy`, and only decoded once it's drawn. Any other photo is itself.
    var uploadSized: UIImage { UploadJPEGs.uploadSized(self) }
}

/// Photos as JPEG for upload and for the draft on this phone, each encoded once.
///
/// Encoding takes tens of milliseconds a photo, and the draft, the stops' uploads and the night's
/// own each did it again on the main thread, as pins dropped and the reveal opened. Screens now have
/// it done ahead on a background queue (`encode`, `warm`); saving then only picks the bytes up.
/// The bytes are kept on the photo itself, so they go when it does.
enum UploadJPEGs {
    /// What encoding gave, kept even when it gave nothing: such a photo isn't tried forever.
    private final class Encoded: Sendable {
        let data: Data?
        /// The bytes are bigger than the photo they're on (`screenCopy`).
        let isLarger: Bool
        init(_ data: Data?, isLarger: Bool = false) {
            self.data = data
            self.isLarger = isLarger
        }
    }

    /// Its address is the associated object's key.
    private final class Key: Sendable {}
    private static let key = Key()
    /// One photo at a time: each is several megabytes decoded.
    private static let queue = DispatchQueue(label: "lore.upload-jpegs", qos: .userInitiated)

    // Associated objects are safe to read and write from any thread when atomic, as here.
    private static func kept(_ image: UIImage) -> Encoded? {
        objc_getAssociatedObject(image, Unmanaged.passUnretained(key).toOpaque()) as? Encoded
    }

    /// The photo's bytes, encoding it here and now if that hasn't been done.
    @discardableResult
    static func data(for image: UIImage) -> Data? {
        if let done = kept(image) { return done.data }
        let data = image.jpegData(compressionQuality: 0.8)
        objc_setAssociatedObject(image, Unmanaged.passUnretained(key).toOpaque(), Encoded(data),
                                 .OBJC_ASSOCIATION_RETAIN)
        return data
    }

    /// The longest side of a photo kept while a night is logged, in pixels. The biggest card shows it
    /// under 300 pt tall.
    static let screenPixels: CGFloat = 800

    /// What a night being logged keeps of a photo: small enough for the screen, with the full
    /// upload-size JPEG on it. Decoded at upload size a photo is about 8 MB, and a night can have
    /// dozens. Any thread; better not the main one.
    static func screenCopy(of image: UIImage) -> UIImage {
        autoreleasepool {
            let full = image.preparedForUpload()
            guard let jpeg = full.jpegData(compressionQuality: 0.8) else { return full }
            let small = full.preparedForUpload(maxPixels: screenPixels)
            keep(jpeg, on: small, isLarger: true)
            return small
        }
    }

    /// `screenCopy`, made off the main thread.
    static func screenCopyInBackground(of image: UIImage) async -> UIImage {
        let input = PickedImage(image: image)
        let made = await Task.detached(priority: .userInitiated) {
            PickedImage(image: input.image.map { screenCopy(of: $0) })
        }.value
        return made.image ?? image
    }

    /// The same from a photo's own upload JPEG, which stays as it is.
    static func screenCopy(ofUpload jpeg: Data) -> UIImage? {
        autoreleasepool {
            guard let small = UIImage(data: jpeg)?.preparedForUpload(maxPixels: screenPixels) else { return nil }
            keep(jpeg, on: small, isLarger: true)
            return small
        }
    }

    /// `image`'s upload bytes are known already (a draft's file).
    static func keep(_ jpeg: Data, on image: UIImage, isLarger: Bool = false) {
        objc_setAssociatedObject(image, Unmanaged.passUnretained(key).toOpaque(), Encoded(jpeg, isLarger: isLarger),
                                 .OBJC_ASSOCIATION_RETAIN)
    }

    static func uploadSized(_ image: UIImage) -> UIImage {
        guard let done = kept(image), done.isLarger, let data = done.data else { return image }
        return UIImage(data: data) ?? image
    }

    /// The photos not encoded yet.
    static func missing(_ images: [UIImage]) -> [UIImage] { images.filter { kept($0) == nil } }

    /// Encodes the ones that need it in the background, and returns when they're done.
    static func encode(_ images: [UIImage]) async {
        let waiting = missing(images)
        guard !waiting.isEmpty else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                for image in waiting { autoreleasepool { _ = data(for: image) } }
                done.resume()
            }
        }
    }

    /// The same, for photos that will be needed soon.
    static func warm(_ images: [UIImage]) {
        guard !missing(images).isEmpty else { return }
        Task { await encode(images) }
    }
}

// MARK: - Showing photos

/// A night photo or share card on screen didn't load from its link. Image views call `report`
/// from their failure state; every screen using `signedPhotoReload` then signs its links again
/// (each at most once per `SignedLinkRefresh.minGapAfterImageFailure`).
enum SignedPhotoFailure {
    static let notification = Notification.Name("LoreSignedPhotoFailed")

    /// Only our own night photo and card links count (`SignedLinkRefresh.isResignable`). A
    /// signed one is also dropped from the cache, so the reload signs it again instead of
    /// handing the same dead link back.
    @MainActor static func report(_ url: String?) {
        guard let url, SupabaseAPI.shared.signedImageFailed(url) else { return }
        NotificationCenter.default.post(name: notification, object: url)
    }
}

/// Runs a screen's photo load when `id` changes, and again every
/// `SupabaseAPI.signedURLRefreshInterval` while the screen stays open, and when the app comes
/// back to the front once that reload is due. Night photos are shown through signed links that
/// stop working after an hour, so a screen left open (or in the background) would otherwise end
/// up with links that no longer load.
///
/// Two things bring the reload forward (`SignedLinkRefresh`): signing failed during the last
/// load (offline, a server error), so it tries again after `retry` instead of the full
/// interval; and a photo on screen didn't load (`SignedPhotoFailure`), which reloads at once
/// unless the last load started less than `imageFailureGap` ago.
private struct SignedPhotoReload<Key: Equatable>: ViewModifier {
    let id: Key
    let interval: TimeInterval
    let retry: TimeInterval
    let imageFailureGap: TimeInterval
    let inFront: @MainActor () -> Bool
    let load: () async -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var round = 0
    @State private var startedAt = Date.distantPast
    /// When the next reload is due: `interval` after the last load started, or `retry` after it
    /// when signing failed.
    @State private var dueAt = Date.distantPast

    private struct Pass: Equatable {
        let id: Key
        let round: Int
    }

    func body(content: Content) -> some View {
        content
            .task(id: Pass(id: id, round: round)) {
                let started = Date()
                startedAt = started
                dueAt = started.addingTimeInterval(interval)
                // Only this load's own sign calls: another screen's failing meanwhile isn't ours.
                let signFailed = await SupabaseAPI.shared.signingFailed(during: load)
                let wait = SignedLinkRefresh.nextReload(every: interval, signFailed: signFailed, retry: retry)
                dueAt = started.addingTimeInterval(wait)
                // `sleep(for:)` keeps counting while the phone is asleep, as the links' hour does;
                // `sleep(nanoseconds:)` doesn't.
                try? await Task.sleep(for: .seconds(max(0, dueAt.timeIntervalSinceNow)))
                // iOS can wake the app in the background (a location visit). A reload there can be
                // cut off, and would restart `startedAt`, so coming back to the front would skip
                // the reload it needs. Leave it to `onChange` below instead.
                guard !Task.isCancelled, inFront() else { return }
                round &+= 1
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, Date() >= dueAt {
                    round &+= 1
                }
            }
            // One of your photos was deleted: every screen that could show it loads again.
            .onReceive(NotificationCenter.default.publisher(for: NightPhotoDeletion.deleted)) { _ in
                round &+= 1
            }
            // Yours made it onto a friend's night, so onto your copy of it.
            .onReceive(NotificationCenter.default.publisher(for: FriendNightPhotos.didLand)) { _ in
                round &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: SignedPhotoFailure.notification)) { _ in
                Task { @MainActor in
                    guard inFront(),
                          SignedLinkRefresh.reloadsForFailedImage(lastLoadStarted: startedAt, now: Date(),
                                                                  minGap: imageFailureGap) else { return }
                    round &+= 1
                }
            }
    }
}

extension View {
    /// `.task(id:)` for loading signed night photo links, which also reloads before the links
    /// expire, soon after signing failed, and when a photo didn't load. See `SignedPhotoReload`.
    /// Only tests pass `every`, `retry`, `imageFailureGap` and `inFront`.
    func signedPhotoReload<Key: Equatable>(
        id: Key,
        every interval: TimeInterval = SupabaseAPI.signedURLRefreshInterval,
        retry: TimeInterval = SignedLinkRefresh.retryAfterFailure,
        imageFailureGap: TimeInterval = SignedLinkRefresh.minGapAfterImageFailure,
        inFront: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
        _ load: @escaping () async -> Void
    ) -> some View {
        modifier(SignedPhotoReload(id: id, interval: interval, retry: retry, imageFailureGap: imageFailureGap,
                                   inFront: inFront, load: load))
    }
}

/// Horizontal strip of uploaded photos. Tapping one opens the full-screen pager on it.
/// With `cover` (your own night only), a long press offers "Set as cover", and so does the pager.
struct PhotoStrip: View {
    let urls: [String]
    var size: CGFloat = 64
    var cover: NightCoverControl? = nil
    @State private var opened: PhotoPage? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(urls.enumerated()), id: \.offset) { i, url in
                    Button { FaceliftHaptics.play(.open); opened = PhotoPage(index: i) } label: {
                        CachedImage(url: URL(string: url), tile: size) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFill()
                            case .failure:
                                // A link that ran out: the screen signs its photos again.
                                Color(uiColor: .secondarySystemFill)
                                    .onAppear { SignedPhotoFailure.report(url) }
                            default:
                                Color(uiColor: .secondarySystemFill)
                            }
                        }
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo \(i + 1) of \(urls.count)")
                    .modifier(CoverContextMenu(cover: cover, url: url))
                }
            }
        }
        .fullScreenCover(item: $opened) { page in
            PhotoPagerView(urls: urls, startIndex: page.index, cover: cover)
        }
    }
}

/// The photo at the top of a night's page: up to three take turns, each fading into the next, with dots
/// under them. A swipe picks one and it stays; a tap opens the photos on it. The dots sit in the page's
/// gap, so nothing moves when the photos arrive.
struct NightTopPhotos: View {
    let urls: [String]
    var radius = CGFloat(NightSkyV4Layout.pagePrintRadius)
    var aspect = CGFloat(NightSkyV4Layout.printAspect)
    /// The photos are open over the page.
    var paused = false
    /// "Cover photo", or "Photo" while that isn't known.
    var firstLabel = "Cover photo"
    let onOpen: (String) -> Void

    @State private var index = 0
    /// The one the clock turned to. Any other `index` is a swipe, and ends the turns.
    @State private var turned = 0
    /// The photo that just left, fading out over the one that took its place.
    @State private var leaving: String?
    @State private var fade = 0.0
    @State private var inSight = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase

    private var isUp: Bool {
        index == turned && NightTurns.moves(inSight: inSight && !paused && scenePhase == .active, still: MotionEnv.still,
                                            reduceMotion: reduceMotion, lowPower: lowPower, voiceOver: voiceOver)
    }

    private struct Turn: Equatable {
        let isUp: Bool
        let index: Int
        let count: Int
    }

    var body: some View {
        NightSkyPrint(radius: radius, aspect: aspect) {
            if urls.count > 1 {
                TabView(selection: $index) {
                    ForEach(urls.indices, id: \.self) { i in photo(i).tag(i) }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .overlay {
                    if let leaving {
                        ProfilePhoto(url: leaving).opacity(fade).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
            } else if !urls.isEmpty {
                photo(0)
            }
        }
        .overlay(alignment: .bottom) { dots }
        .background {
            GeometryReader { geo in
                let frame = geo.frame(in: .global)
                Color.clear.onChange(of: NightTurns.distance(top: Double(frame.minY), bottom: Double(frame.maxY),
                                                             screen: Double(UIScreen.main.bounds.height)) != nil,
                                     initial: true) { _, seen in inSight = seen }
            }
        }
        .task(id: Turn(isUp: isUp, index: index, count: urls.count)) { if isUp { await takeTurn() } }
        .onChange(of: urls.count) { _, count in
            if index >= count { (index, turned) = (0, 0) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: DispatchQueue.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func photo(_ i: Int) -> some View {
        Button { onOpen(urls[i]) } label: {
            ProfilePhoto(url: urls[i]).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(i == 0 ? firstLabel : "Photo \(i + 1) of \(urls.count)")
        .accessibilityHint("Opens the photos")
    }

    @ViewBuilder private var dots: some View {
        if urls.count > 1 {
            HStack(spacing: 7) {
                ForEach(urls.indices, id: \.self) { i in
                    Circle().fill(Color.white.opacity(i == index ? 0.95 : 0.35)).frame(width: 6, height: 6)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: index)
            .offset(y: 13)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The next photo, once it's on this phone and this one has had its time. The one leaving is laid
    /// over the pages first, so they change out of sight under it and only a fade shows.
    @MainActor
    private func takeTurn() async {
        let until = Date().addingTimeInterval(NightTurns.hold)
        guard let next = NightTurns.next(after: index, of: urls.count), let url = URL(string: urls[next]),
              (try? await PhotoLoader.image(url)) != nil,
              (try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))) != nil else { return }
        leaving = urls[index]
        fade = 1
        guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { fade = 0; return }
        turned = next
        index = next
        withAnimation(.easeInOut(duration: NightTurns.fade)) { fade = 0 }
    }
}

/// "Pick your top 3" on your own night: a tap numbers a photo, in the order they take turns at the top.
struct NightTopPicker: View {
    let nightId: String
    /// The night's own photos that can be picked.
    let photos: [NightPhotoRef]
    @ObservedObject var store = NightCoverStore.shared
    /// Photo ids, in order.
    @State var picks: [String]
    @State private var saving = false
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    static let title = "Pick your top 3"
    static let sub = "They take turns at the top of your night."
    private static let pink = faceliftRGB(FaceliftPalette.pastel[0].hex)

    var body: some View {
        ScreenWithActions {
            VStack(alignment: .leading, spacing: 0) {
                StepHeader(title: Self.title, sub: Self.sub, onClose: { dismiss() })
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.spaceMD), count: 2),
                          spacing: Theme.spaceMD) {
                    ForEach(Array(photos.enumerated()), id: \.offset) { i, photo in
                        if let id = photo.id { tile(id, photo.url, number: i + 1) }
                    }
                }
                .padding(.bottom, Theme.spaceLG)
            }
        } actions: {
            VStack(spacing: Theme.spaceSM) {
                if failed {
                    Text(SupabaseAPI.topPhotosNotSaved)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PrimaryButton(title: "Done", disabled: picks.isEmpty || saving, busy: saving, action: save)
            }
        }
        .padding(18)
        .background(Theme.background.ignoresSafeArea())
        .failureHaptic(failed ? SupabaseAPI.topPhotosNotSaved : nil)
    }

    private func tile(_ id: String, _ url: String, number: Int) -> some View {
        let at = picks.firstIndex(of: id)
        let full = at == nil && picks.count >= NightTurns.most
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button {
            FaceliftHaptics.selection()
            failed = false
            picks = NightTurns.toggled(id, in: picks)
        } label: {
            Color.clear
                .aspectRatio(5.0 / 6.0, contentMode: .fit)
                .overlay { ProfilePhoto(url: url, tile: 220) }
                .clipShape(shape)
                .overlay { if at != nil { shape.strokeBorder(Self.pink, lineWidth: 3) } }
                .overlay(alignment: .topTrailing) { badge(at).padding(Theme.spaceSM) }
                .opacity(full ? 0.5 : 1)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(full || saving)
        .accessibilityLabel("Photo \(number) of \(photos.count)")
        .accessibilityValue(at.map { "Number \($0 + 1)" } ?? "")
        .accessibilityAddTraits(at == nil ? [] : .isSelected)
    }

    @ViewBuilder private func badge(_ at: Int?) -> some View {
        if let at {
            Text("\(at + 1)")
                .font(.system(size: 15, weight: .bold)).foregroundColor(Facelift.Colors.ink)
                .frame(width: 28, height: 28)
                .background(Self.pink, in: Circle())
        } else {
            Circle().strokeBorder(.white, lineWidth: 2).frame(width: 26, height: 26)
                .shadow(color: .black.opacity(0.4), radius: 2)
        }
    }

    private func save() {
        FaceliftHaptics.answer()
        saving = true
        failed = false
        Task {
            let saved = await store.setPicks(nightId: nightId, photoIds: picks)
            saving = false
            if saved { return dismiss() }
            failed = true
            // Said here, so the photos don't say it again later.
            if let notice = store.notice { store.dismiss(notice) }
        }
    }
}

/// Someone whose photos are on a night, as the page already knows them.
struct NightPhotoPerson: Identifiable, Equatable {
    let id: String
    let name: String
    let avatarURL: String?

    /// The people who added `photos`, in the photos' order. Someone the page has no name for is left out:
    /// nothing is asked for it.
    static func of(_ photos: [String], known: [NightPhotoPerson]) -> [NightPhotoPerson] {
        let byId = Dictionary(known.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        return photos.nightPhotoAdders.compactMap { byId[$0] }
    }
}

/// The night's photos on its page, two across: the first six, then all of them. Under them, who added
/// them, when some are from someone else's side of the night.
struct NightPhotosGrid: View {
    let urls: [String]
    /// Some are from someone else's side of the night.
    let includesOthers: Bool
    /// Everyone the page can name.
    var known: [NightPhotoPerson] = []
    /// "Add yours", on your own night and on a friend's you're tagged on.
    var onAdd: (() -> Void)?
    /// Yours on their way to a friend's night.
    var adding: [FriendNightPhotos.Item] = []
    let onOpen: (String) -> Void
    @State private var showsAll = false
    @ScaledMetric(relativeTo: .footnote) private var face: CGFloat = 26

    static let first = 6

    static func title(includesOthers: Bool) -> String { includesOthers ? "Everyone's photos" : "Photos" }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceMD) {
                FaceliftSectionLabel(title: Self.title(includesOthers: includesOthers),
                                     trailing: onAdd == nil && !urls.isEmpty ? "\(urls.count)" : nil)
                if let onAdd { TextLinkButton(title: NightAddPhotos.addYours, action: onAdd) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.spaceSM), count: 2),
                      spacing: Theme.spaceSM) {
                ForEach(Array(urls.prefix(showsAll ? urls.count : Self.first).enumerated()), id: \.offset) { i, url in
                    tile(i, url)
                }
                ForEach(adding) { addingTile($0) }
            }
            if urls.count > Self.first, !showsAll {
                TextLinkButton(title: "See all \(urls.count)") { showsAll = true }
            }
            if includesOthers { addedBy }
        }
        // Yours come last, so they stay in sight once they're in.
        .onChange(of: adding.isEmpty, initial: true) { _, none in if !none { showsAll = true } }
    }

    private func addingTile(_ item: FriendNightPhotos.Item) -> some View {
        Color.clear
            .aspectRatio(5.0 / 6.0, contentMode: .fit)
            .overlay { Image(uiImage: item.image).resizable().scaledToFill() }
            .overlay { Color.black.opacity(0.35) }
            .overlay {
                if item.problem == nil {
                    LineLoader()
                } else {
                    Image(systemName: "exclamationmark.circle").font(.title2).foregroundColor(.white)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(item.problem == nil ? "Your photo, being added" : "Your photo, not added")
    }

    private func tile(_ i: Int, _ url: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button { onOpen(url) } label: {
            Color.clear
                .aspectRatio(5.0 / 6.0, contentMode: .fit)
                .overlay { ProfilePhoto(url: url, tile: 220) }
                .clipShape(shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo \(i + 1) of \(urls.count)")
    }

    @ViewBuilder private var addedBy: some View {
        let people = NightPhotoPerson.of(urls, known: known)
        if !people.isEmpty {
            WrapHStack(spacing: Theme.spaceMD) {
                ForEach(people) { person in
                    HStack(spacing: Theme.spaceSM) {
                        PastelFaceView(key: person.id, name: person.name, photoURL: person.avatarURL, size: min(face, 44))
                        Text(person.name).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Added by " + people.map(\.name).joined(separator: ", "))
        }
        // Someone here can't be named.
        if people.count < urls.nightPhotoAdders.count || people.isEmpty { OthersPhotosNote() }
    }
}

struct PhotoPage: Identifiable {
    let index: Int
    var id: Int { index }
}

/// Full-screen, swipeable viewer for a set of photos: uploaded ones by URL, or any other pages
/// (the photos on the phone that "Add past nights" shows). With `cover` (your own night's
/// uploaded photos only) it has "Set as cover" under the photo, or "Cover ★" on the photo that
/// already is the cover, and "Delete photo" beside it; the page dots give way to a strip of the
/// night's photos, so any of them is one slide of a thumb away.
struct PhotoPagerView: View {
    let count: Int
    private let page: (Int) -> AnyView
    /// The pages' URLs when they are uploaded photos; empty for other pages (no cover controls).
    private let urls: [String]
    private let cover: NightCoverControl?
    /// A friend's night, or the one yours was made from: the ones you added to it have "Delete photo".
    private let friendsNightId: String?
    /// On your own night: friends' photos can be taken off.
    private let friends: FriendsPhotosControl?
    @State private var index: Int
    /// Photos deleted here, gone at once: the screen behind takes a moment to load its list again.
    @State private var deleted: Set<String> = []
    /// Pulled down, on its way to closing.
    @State private var pull = PhotoPull()
    @Environment(\.dismiss) private var dismiss
    /// The close circle grows with its glyph so the xmark never spills out of it.
    @ScaledMetric(relativeTo: .body) private var closeSize: CGFloat = 36

    init(urls: [String], startIndex: Int, cover: NightCoverControl? = nil, friendsNightId: String? = nil,
         friends: FriendsPhotosControl? = nil) {
        self.init(count: urls.count, startIndex: startIndex, urls: urls, cover: cover, friendsNightId: friendsNightId,
                  friends: friends) { i in
            AnyView(CachedImage(url: URL(string: urls[i])) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    PhotoPagerView.couldNotLoad
                        // A link that ran out: the screen behind signs its photos again.
                        .onAppear { SignedPhotoFailure.report(urls[i]) }
                default:
                    LineLoader()
                }
            })
        }
    }

    init(count: Int, startIndex: Int, urls: [String] = [], cover: NightCoverControl? = nil, friendsNightId: String? = nil,
         friends: FriendsPhotosControl? = nil, page: @escaping (Int) -> AnyView) {
        self.count = count
        self.page = page
        self.urls = urls
        self.cover = cover
        self.friendsNightId = friendsNightId
        self.friends = friends
        _index = State(initialValue: min(max(startIndex, 0), max(count - 1, 0)))
    }

    /// One light tick for each photo swiped to. "Set as cover" moves `index` itself, and stays quiet.
    private var swiped: Binding<Int> {
        Binding(get: { index }, set: { new in
            if new != index { FaceliftHaptics.selection() }
            index = new
        })
    }

    /// The positions still shown.
    private var pages: [Int] {
        (0..<count).filter { !urls.indices.contains($0) || !deleted.contains(urls[$0]) }
    }

    private func photoDeleted(_ url: String) {
        guard let at = urls.firstIndex(of: url) else { return }
        guard let next = photoPagerIndex(afterDeleting: at, from: pages) else { return dismiss() }
        if index == at { index = next }
        deleted.insert(url)
    }

    /// You added it to that friend's night.
    private func isMine(_ url: String, on nightId: String) -> Bool {
        SupabaseAPI.shared.userId.map { SupabaseAPI.ownNightPhotoPath(url, uid: $0, nightId: nightId) != nil } ?? false
    }

    /// Your own night's photos, when there's more than one.
    private var showsStrip: Bool { cover?.isOwner == true && !urls.isEmpty && pages.count > 1 }

    static var couldNotLoad: some View {
        Label("Couldn't load this photo", systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(pull.backdrop).ignoresSafeArea()

            TabView(selection: swiped) {
                ForEach(pages, id: \.self) { i in
                    page(i)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: pages.count > 1 && !showsStrip ? .always : .never))
            .pulled(pull)

            HStack {
                Text("\((pages.firstIndex(of: index) ?? 0) + 1) of \(pages.count)")
                    .font(.subheadline)
                    .monospacedDigit()
                    // Plain white, like the close X: secondary grey was dim on the black.
                    .foregroundStyle(.white)
                Spacer(minLength: Theme.spaceSM)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: closeSize, height: closeSize)
                        .background(.ultraThinMaterial, in: Circle())
                        .minTapTarget()
                }
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .opacity(pull.words)

            if cover != nil || friends != nil, urls.indices.contains(index) {
                VStack(spacing: Theme.spaceLG) {
                    if friends?.failed == true { pagerNotice(NightAddPhotos.theirsNotRemoved).padding(.horizontal, Theme.spaceLG) }
                    if let friends, friends.canRemove(urls[index]) {
                        FriendsPhotoBar(control: friends, url: urls[index], onBlocked: { dismiss() })
                    } else if let friendsNightId, isMine(urls[index], on: friendsNightId) {
                        AddedPhotoBar(url: urls[index], nightId: friendsNightId, onDeleted: photoDeleted)
                    } else if let cover {
                        CoverPagerBar(cover: cover, url: urls[index], onDeleted: photoDeleted)
                    }
                    if showsStrip {
                        PhotoScrubStrip(urls: pages.map { urls[$0] },
                                        index: Binding(get: { pages.firstIndex(of: index) ?? 0 },
                                                       set: { if pages.indices.contains($0) { swiped.wrappedValue = pages[$0] } }))
                            .padding(.horizontal, Theme.spaceLG)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                // Above the page dots, when they show.
                .padding(.bottom, showsStrip || pages.count < 2 ? Theme.spaceLG : Theme.spaceXL * 2)
                .opacity(pull.words)
            } else if let friendsNightId, urls.indices.contains(index), isMine(urls[index], on: friendsNightId) {
                AddedPhotoBar(url: urls[index], nightId: friendsNightId, onDeleted: photoDeleted)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    // Above the page dots.
                    .padding(.bottom, Theme.spaceXL * 2)
                    .opacity(pull.words)
            }
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .swipeDownClosesPhotos($pull)
        // "Set as cover" moves that photo to the front of the night page's list: stay on it
        // rather than jumping to whichever photo now sits at the old position.
        .onChange(of: urls) { old, new in
            // The only one was taken off.
            if new.isEmpty, !old.isEmpty { return dismiss() }
            index = photoPagerIndex(following: old, at: index, in: new)
        }
    }
}

/// The night's photos side by side across the screen. A thumb slid along it (or a tap) shows the photo
/// under it, with a light tick for each; "Set as cover" stays its own tap, so a slide never changes
/// anything. VoiceOver swipes up and down through them.
struct PhotoScrubStrip: View {
    let urls: [String]
    @Binding var index: Int

    static let height: CGFloat = 52
    /// Wide enough to read as photos when there are only two or three.
    static let maxThumb: CGFloat = 52

    var body: some View {
        GeometryReader { geo in
            let width = min(geo.size.width, Self.maxThumb * CGFloat(urls.count))
            HStack(spacing: 0) {
                ForEach(Array(urls.enumerated()), id: \.element) { i, url in
                    thumb(url, on: i == index).frame(width: width / CGFloat(max(1, urls.count)))
                }
            }
            .frame(width: width, height: Self.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                guard let i = PhotoScrub.index(at: Double(drag.location.x), width: Double(width), count: urls.count),
                      i != index else { return }
                index = i
            })
            .frame(maxWidth: .infinity)
        }
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The night's photos")
        .accessibilityValue(PhotoScrub.spoken(index, of: urls.count))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if index + 1 < urls.count { index += 1 }
            case .decrement: if index > 0 { index -= 1 }
            @unknown default: break
            }
        }
        .accessibilityIdentifier("photo.strip")
    }

    /// The photo that's up stands a little taller, with a white edge.
    private func thumb(_ url: String, on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Color.white.opacity(0.12)
            .overlay {
                CachedImage(url: URL(string: url), tile: max(Self.height, Self.maxThumb)) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() }
                }
            }
            .clipShape(shape)
            .overlay { if on { shape.strokeBorder(.white, lineWidth: 2) } }
            .opacity(on ? 1 : 0.6)
            .padding(.horizontal, 1.5)
            .frame(height: on ? Self.height : Self.height - 12)
    }
}

// MARK: - Cover photo

/// What a photo view needs to offer "Set as cover" for one night. Only views of your own night
/// make one (Profile's night cards, Edit night); a friend's photos never get one.
struct NightCoverControl {
    let nightId: String
    /// The signed-in user and the night's owner. The controls show only when they match.
    let viewerId: String?
    let ownerId: String?
    /// Every photo of the night with its id and stop, oldest first.
    let photos: [NightPhotoRef]
    /// `stops.id` of the starred stops, in night order (the default cover's stop).
    let starredStopIds: [String]

    /// Your own night, from this phone's library.
    static func own(nightId: String, photos: [NightPhotoRef], starredStopIds: [String]) -> NightCoverControl {
        let me = SupabaseAPI.shared.userId
        return NightCoverControl(nightId: nightId, viewerId: me, ownerId: me, photos: photos,
                                 starredStopIds: starredStopIds)
    }

    var isOwner: Bool { NightCover.canSetCover(viewerId: viewerId, ownerId: ownerId) }

    /// The `night_photos.id` of the photo at `url`, if known.
    func photoId(for url: String) -> String? { photos.first { $0.url == url }?.id }

    func isCover(_ url: String, chosen: String?) -> Bool {
        NightCover.isCover(photoId(for: url), in: photos, chosen: chosen, starredStopIds: starredStopIds)
    }
}

// MARK: - The share card's Main photo is the cover

/// A night's share-card photos with its cover first, so the card opens with the cover as Main.
struct ShareCardCoverPhotos: Equatable {
    var urls: [String]
    /// Each photo's stop, as an index into the card's stops (as `NightPhotoIndex.shareCardPhotos`).
    var stops: [String: Int]
    /// The cover, when it's one of `urls`: the card's Main to start with.
    var cover: String?
}

extension NightPhotoIndex {
    /// `shareCardPhotos` with the night's cover (the chosen one, else the starred stop's first
    /// photo, else the first) moved to the front. Needs `photoIndex(…, covers: true)`: without its
    /// refs the order stays as it was and there's no cover.
    func shareCardPhotosCoverFirst(nightId: String, stopIds: [String], chosen: String?) -> ShareCardCoverPhotos {
        let card = shareCardPhotos(nightId: nightId, stopIds: stopIds)
        let cover = NightCover.cover(in: refsByNight[nightId] ?? [], chosen: chosen,
                                     starredStopIds: starredStopIds[nightId] ?? [])?.url
        let shown = cover.flatMap { card.urls.contains($0) ? $0 : nil }
        return ShareCardCoverPhotos(urls: NightCover.leading(shown, in: card.urls), stops: card.stops, cover: shown)
    }

    /// "Set as cover" for the share card's Main on your own night, or nil when no photo has an id.
    /// `url` maps a stored photo URL to the key the card uses for it (a signed URL, say).
    func shareCoverControl(nightId: String, url: (String) -> String = { $0 }) -> NightCoverControl? {
        let refs = refsByNight[nightId] ?? []
        guard refs.contains(where: { $0.id != nil }) else { return nil }
        return NightCoverControl.own(nightId: nightId,
                                     photos: refs.map { NightPhotoRef(id: $0.id, url: url($0.url), stopId: $0.stopId) },
                                     starredStopIds: starredStopIds[nightId] ?? [])
    }
}

/// A failed "Set as cover", said briefly and then gone.
struct CoverNotice: Identifiable, Equatable {
    let id = UUID()
    let nightId: String
    let text: String
}

/// Every night's chosen cover as this phone knows it. A tap shows at once (`CoverChoices`); a
/// failed save puts the old cover back and leaves a short notice. The covers the server confirmed
/// are kept on the phone (`SavedCovers`), so Share and the cards know the chosen cover offline
/// and before Profile has loaded. Cleared on log out.
@MainActor
final class NightCoverStore: ObservableObject {
    static let shared = NightCoverStore(
        fetchPicks: { night in await SupabaseAPI.shared.fetchTopPhotoIds(nightIds: [night]).map { $0[night] ?? [] } },
        savePicks: { try await SupabaseAPI.shared.setTopPhotos(nightId: $0, photoIds: $1) },
        defaults: .standard, userId: { SupabaseAPI.shared.userId })

    @Published private(set) var choices = CoverChoices()
    @Published private(set) var notice: CoverNotice? = nil
    /// False once the server said `nights.cover_photo_id` isn't there yet (its migration isn't
    /// applied): the controls hide and every night keeps the default cover.
    @Published private(set) var available = true

    /// The picks for the top of each night (`nights.top_photo_ids`), by lowercased night id.
    @Published private(set) var picks: [String: [String]] = [:]
    /// True once the server has answered about them. Until its column is there, only the cover is offered.
    @Published private(set) var picksAvailable = false

    private let fetchPicks: (String) async -> [String]?
    private let savePicks: (String, [String]) async throws -> Void
    private let save: (String, String) async throws -> Void
    private let fetch: ([String]) async -> [String: String]?
    private let columnMissing: () -> Bool
    /// Where the confirmed covers are kept. Nil keeps nothing (tests that don't ask for it).
    private let defaults: UserDefaults?
    private let userId: () -> String?
    /// The account whose kept covers are in `choices`, so a later sign-in reads its own.
    private var restoredFor: String?
    /// The newest write of each night, by night id. The next one waits for it, so the photo tapped
    /// last is the one the server ends up with.
    private var writes: [String: Task<Bool, Never>] = [:]

    static let savedCoversKey = "lore.nightCovers.v1"

    init(save: @escaping (String, String) async throws -> Void = { try await SupabaseAPI.shared.setCoverPhoto(nightId: $0, photoId: $1) },
         fetch: @escaping ([String]) async -> [String: String]? = { await SupabaseAPI.shared.fetchCoverPhotoIds(nightIds: $0) },
         columnMissing: @escaping () -> Bool = { SupabaseAPI.shared.coverColumnMissing },
         fetchPicks: @escaping (String) async -> [String]? = { _ in nil },
         savePicks: @escaping (String, [String]) async throws -> Void = { _, _ in },
         defaults: UserDefaults? = nil,
         userId: @escaping () -> String? = { nil }) {
        self.save = save
        self.fetch = fetch
        self.columnMissing = columnMissing
        self.fetchPicks = fetchPicks
        self.savePicks = savePicks
        self.defaults = defaults
        self.userId = userId
        restoreIfNeeded()
    }

    func chosen(for nightId: String) -> String? { choices.chosen(for: nightId) }

    /// Loads the chosen covers of these nights. Any failure (offline) keeps what was known: this
    /// session's, else what the phone kept from the last launch, else the default.
    func load(nightIds: [String]) async {
        restoreIfNeeded()
        let ids = nightIds.filter { isServerUUID($0) }
        guard !ids.isEmpty else { return }
        let loaded = await fetch(ids)
        available = !columnMissing()
        guard let loaded else { return }
        choices.merge(loaded, for: ids)
        persist()
    }

    /// Reads the signed-in account's kept covers, once per account. Never in a view's body: it
    /// can publish.
    private func restoreIfNeeded() {
        guard let defaults, let me = signedInKey, restoredFor != me else { return }
        restoredFor = me
        let kept = SavedCovers.decode(defaults.data(forKey: Self.savedCoversKey))?.covers(for: me) ?? [:]
        guard !kept.isEmpty else { return }
        var restored = CoverChoices(saved: kept)
        // Anything this session already knows (a load, a tap) is newer than what was kept.
        restored.merge(choices.confirmed, for: Array(choices.confirmed.keys))
        choices = restored
    }

    /// Keeps the confirmed covers for the signed-in account.
    private func persist() {
        guard let defaults, let me = signedInKey,
              let data = SavedCovers(userId: me, covers: choices.confirmed).encoded() else { return }
        defaults.set(data, forKey: Self.savedCoversKey)
    }

    /// The signed-in user's id, lowercased; nil when signed out.
    private var signedInKey: String? {
        guard let id = userId()?.trimmingCharacters(in: .whitespaces), !id.isEmpty else { return nil }
        return id.lowercased()
    }

    /// Makes `photoId` the night's cover. It shows at once; if the save fails the old cover comes
    /// back with a notice. One write per night at a time; a tap with a newer one behind it isn't
    /// sent. Returns whether it saved.
    @discardableResult
    func setCover(nightId: String, photoId: String) async -> Bool {
        await choose(nightId: nightId, photoId: photoId) { try await self.save(nightId, photoId) }
    }

    /// One night's picks, for its own page. A tap still on its way keeps showing.
    func loadPicks(nightId: String) async {
        guard isServerUUID(nightId), let found = await fetchPicks(nightId.lowercased()) else { return }
        picksAvailable = true
        if !choices.isSaving(nightId) { picks[nightId.lowercased()] = found }
    }

    func picks(for nightId: String) -> [String] { picks[nightId.lowercased()] ?? [] }

    /// Puts these photos, in order, at the top of the night, the first as its cover. Shows at once and
    /// goes back if the save fails, as `setCover` does.
    func setPicks(nightId: String, photoIds: [String]) async -> Bool {
        guard picksAvailable, let first = photoIds.first else { return false }
        let night = nightId.lowercased(), before = picks[night]
        picks[night] = photoIds
        let saved = await choose(nightId: nightId, photoId: first) { try await self.savePicks(nightId, photoIds) }
        if !saved, picks[night] == photoIds { picks[night] = before }
        return saved
    }

    private func choose(nightId: String, photoId: String, send: @escaping () async throws -> Void) async -> Bool {
        guard let edit = choices.begin(nightId: nightId, photoId: photoId) else { return false }
        notice = nil
        let earlier = writes[edit.nightId]
        let me = signedInKey
        let write = Task { @MainActor () -> Bool in
            _ = await earlier?.value
            // A newer tap, or a log out, while it waited.
            guard self.choices.isLatest(edit), self.signedInKey == me else { return false }
            do {
                try await send()
                return true
            } catch {
                // A failed request is already reported by `SupabaseAPI.send`.
                return false
            }
        }
        writes[edit.nightId] = write
        let saved = await write.value
        if writes[edit.nightId] == write { writes[edit.nightId] = nil }
        available = !columnMissing()
        let rolledBack = choices.finish(edit, saved: saved)
        if saved { persist() }
        if rolledBack {
            notice = CoverNotice(nightId: edit.nightId,
                                 text: available ? SupabaseAPI.coverNotSaved : SupabaseAPI.coverUnavailable)
        }
        return saved
    }

    func dismiss(_ shown: CoverNotice) {
        if notice?.id == shown.id { notice = nil }
    }

    /// Log out: the next account starts with no covers known, and nothing is kept on the phone.
    func removeAll() {
        choices = CoverChoices()
        picks = [:]
        picksAvailable = false
        notice = nil
        available = true
        restoredFor = nil
        defaults?.removeObject(forKey: Self.savedCoversKey)
    }
}

/// Deletes a photo from your own night. Only once the server has: until then, and if it fails, the
/// photo stays, with a line saying so.
@MainActor
final class NightPhotoDeletion: ObservableObject {
    /// Posted once a photo is gone from the server.
    static let deleted = Notification.Name("LoreNightPhotoDeleted")

    /// The photo being deleted.
    @Published private(set) var deleting: String? = nil
    /// The photo that couldn't be.
    @Published private(set) var failed: String? = nil
    private let send: (String, String) async throws -> Void

    init(send: @escaping (String, String) async throws -> Void = {
        try await SupabaseAPI.shared.deleteNightPhoto(nightId: $0, photoId: $1)
    }) {
        self.send = send
    }

    /// Returns whether the photo is gone. One at a time.
    func delete(photoId: String, nightId: String) async -> Bool {
        guard deleting == nil else { return false }
        deleting = photoId
        failed = nil
        defer { deleting = nil }
        do {
            try await send(nightId, photoId)
        } catch {
            // A failed request is already reported by `SupabaseAPI.send`.
            failed = photoId
            UIAccessibility.post(notification: .announcement, argument: SupabaseAPI.photoNotDeleted)
            return false
        }
        NotificationCenter.default.post(name: Self.deleted, object: nil)
        UIAccessibility.post(notification: .announcement, argument: DeletePhotoCopy.done)
        return true
    }
}

enum DeletePhotoCopy {
    static let action = "Delete photo"
    static let deleting = "Deleting…"
    static let title = "Delete this photo?"
    static let message = "It comes off this night for good."
    static let done = "Photo deleted"
}

/// The pager's bar: "Set as cover", or "Cover ★" on the cover, with "Delete photo" beside it, and
/// the notice after either fails.
private struct CoverPagerBar: View {
    let cover: NightCoverControl
    let url: String
    let onDeleted: (String) -> Void
    @ObservedObject private var store = NightCoverStore.shared
    @StateObject private var deletion = NightPhotoDeletion()
    @State private var confirming = false

    var body: some View {
        if cover.isOwner, let photoId = cover.photoId(for: url) {
            let isCover = cover.isCover(url, chosen: store.chosen(for: cover.nightId))
            VStack(spacing: Theme.spaceSM) {
                if deletion.failed == photoId {
                    pagerNotice(SupabaseAPI.photoNotDeleted)
                } else if let notice = store.notice, notice.nightId == cover.nightId.lowercased() {
                    pagerNotice(notice.text)
                        .task(id: notice.id) {
                            try? await Task.sleep(nanoseconds: 2_500_000_000)
                            store.dismiss(notice)
                        }
                }
                // Side by side, or one under the other when both don't fit at a large text size.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.spaceSM) { buttons(photoId, isCover: isCover) }
                    VStack(spacing: Theme.spaceSM) { buttons(photoId, isCover: isCover) }
                }
            }
            .padding(.horizontal, Theme.spaceLG)
            .animation(.easeOut(duration: 0.15), value: isCover)
            .confirmationDialog(DeletePhotoCopy.title, isPresented: $confirming, titleVisibility: .visible) {
                Button(DeletePhotoCopy.action, role: .destructive) { delete(photoId) }
            } message: {
                Text(DeletePhotoCopy.message)
            }
        }
    }

    private func delete(_ photoId: String) {
        let gone = url
        FaceliftHaptics.answer(adds: false)
        Task { if await deletion.delete(photoId: photoId, nightId: cover.nightId) { onDeleted(gone) } }
    }

    @ViewBuilder
    private func buttons(_ photoId: String, isCover: Bool) -> some View {
        if store.available {
            if isCover {
                Text("Cover ★")
                    .font(Theme.body).fontWeight(.semibold)
                    .padding(.horizontal, Theme.spaceLG)
                    .minTapTarget()
                    .background(.ultraThinMaterial, in: Capsule())
                    .accessibilityLabel("Cover photo")
            } else {
                Button {
                    FaceliftHaptics.play(RevealHaptic.light)
                    Task { await store.setCover(nightId: cover.nightId, photoId: photoId) }
                } label: {
                    pagerCapsule("Set as cover")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows this photo first on your profile and night card")
            }
        }
        Button { confirming = true } label: {
            pagerCapsule(deletion.deleting == nil ? DeletePhotoCopy.action : DeletePhotoCopy.deleting)
        }
        .buttonStyle(.plain)
        .disabled(deletion.deleting != nil)
        .accessibilityIdentifier("photo.delete")
    }
}

/// Friends' photos on your own night, for the viewer: each can be taken off, and who added it reported.
/// Only your own night's page makes one.
struct FriendsPhotosControl {
    let nightId: String
    let me: String
    let tagged: [SBFriend]
    /// The last one couldn't be taken off, and is back.
    let failed: Bool
    let remove: (String) -> Void

    func canRemove(_ url: String) -> Bool { SupabaseAPI.friendsPhotoPath(url, me: me, nightId: nightId) != nil }

    /// Whoever added it, when they're among the people the page knows.
    func friend(_ url: String) -> SBFriend? {
        let adder = StorageObjectRef.nightPhotoAdder(url)
        return tagged.first { $0.id.lowercased() == adder }
    }
}

/// The pager's bar on a friend's photo on your own night.
private struct FriendsPhotoBar: View {
    let control: FriendsPhotosControl
    let url: String
    let onBlocked: () -> Void
    /// The one asked about: the photo can be swiped on under the question.
    @State private var asking: String?

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            Button { asking = url } label: { pagerCapsule(NightAddPhotos.removeTheirs) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("photo.removeTheirs")
            if let adder = StorageObjectRef.nightPhotoAdder(url) {
                ModerationMenu(target: .user(id: adder, name: control.friend(url)?.username ?? ""), onGlass: true,
                               onBlocked: onBlocked)
            }
        }
        .padding(.horizontal, Theme.spaceLG)
        .confirmationDialog(NightAddPhotos.removeTheirsTitle,
                            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            titleVisibility: .visible, presenting: asking) { photo in
            Button(NightAddPhotos.removeTheirs, role: .destructive) {
                FaceliftHaptics.answer(adds: false)
                control.remove(photo)
            }
        } message: { photo in
            Text(NightAddPhotos.removeTheirsMessage(control.friend(photo).map(firstNameOrUsername)))
        }
    }
}

/// The pager's bar on a photo you added to a friend's night.
private struct AddedPhotoBar: View {
    let url: String
    let nightId: String
    let onDeleted: (String) -> Void
    @StateObject private var deletion = NightPhotoDeletion(send: {
        try await SupabaseAPI.shared.removePhotoFromFriendsNight($1, nightId: $0)
        // It may have made it without this phone hearing so: it isn't added again.
        FriendNightPhotos.shared.removed($1)
    })
    @State private var confirming = false

    var body: some View {
        VStack(spacing: Theme.spaceSM) {
            if deletion.failed == url { pagerNotice(SupabaseAPI.photoNotDeleted) }
            Button { confirming = true } label: {
                pagerCapsule(deletion.deleting == nil ? DeletePhotoCopy.action : DeletePhotoCopy.deleting)
            }
            .buttonStyle(.plain)
            .disabled(deletion.deleting != nil)
            .accessibilityIdentifier("photo.delete")
        }
        .padding(.horizontal, Theme.spaceLG)
        .confirmationDialog(DeletePhotoCopy.title, isPresented: $confirming, titleVisibility: .visible) {
            Button(DeletePhotoCopy.action, role: .destructive) {
                let gone = url
                FaceliftHaptics.answer(adds: false)
                Task { if await deletion.delete(photoId: gone, nightId: nightId) { onDeleted(gone) } }
            }
        } message: {
            Text(DeletePhotoCopy.message)
        }
    }
}

private func pagerNotice(_ text: String) -> some View {
    Text(text)
        .font(Theme.caption)
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, Theme.spaceMD).padding(.vertical, Theme.spaceSM)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityAddTraits(.isStaticText)
}

private func pagerCapsule(_ title: String) -> some View {
    Text(title)
        .font(Theme.body).fontWeight(.semibold)
        .multilineTextAlignment(.center)
        .padding(.horizontal, Theme.spaceLG)
        .minTapTarget()
        .background(.ultraThinMaterial, in: Capsule())
}

/// Long press on a thumb of your own night: "Set as cover" (or a dimmed "Cover ★" on the cover).
private struct CoverContextMenu: ViewModifier {
    let cover: NightCoverControl?
    let url: String

    @ViewBuilder
    func body(content: Content) -> some View {
        if let cover, cover.isOwner, let photoId = cover.photoId(for: url) {
            content.contextMenu { CoverMenuItem(cover: cover, url: url, photoId: photoId) }
        } else {
            content
        }
    }
}

private struct CoverMenuItem: View {
    let cover: NightCoverControl
    let url: String
    let photoId: String
    @ObservedObject private var store = NightCoverStore.shared

    var body: some View {
        if store.available {
            if cover.isCover(url, chosen: store.chosen(for: cover.nightId)) {
                Button {} label: { Label("Cover ★", systemImage: "star.fill") }
                    .disabled(true)
            } else {
                Button {
                    FaceliftHaptics.play(RevealHaptic.light)
                    Task { await store.setCover(nightId: cover.nightId, photoId: photoId) }
                } label: {
                    Label("Set as cover", systemImage: "star")
                }
            }
        }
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
                    // Not `.orange`: 2.0:1 on this light card. `warning` is 4.9:1 (dark is unchanged).
                    .foregroundStyle(Theme.warning)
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
