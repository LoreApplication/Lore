import SwiftUI
import PhotosUI
import ImageIO

/// Preview + customize + export the share card for a night.
struct ShareCardEditor: View {
    let nightId: String?           // nil for a feed post we don't own (share only)
    let data: ShareCardData
    @Binding var isPresented: Bool
    /// Test-only: photos to show as already downloaded, keyed by the URLs in `data.photoURLs`, so
    /// a screenshot can show the editor with photos picked without a network. Empty in the app.
    var previewImages: [String: UIImage] = [:]

    @State private var theme: CardTheme = .light
    /// Every photo that can go on the card: night photos keyed by URL, library photos by a
    /// "library:" key. The card only draws the picked ones.
    @State private var images: [String: UIImage] = [:]
    @State private var loadingPhotos = true
    @State private var rendered: UIImage? = nil
    @State private var showShare = false
    @State private var saving = false
    @State private var status: String?

    // Picking photos
    /// The photos on the card, in collage order.
    @State private var picks = CardPicks(cap: ShareCardView.maxPhotos)
    /// The person has changed the picks, so the starting picks must not replace them.
    @State private var picksTouched = false
    /// Night photos that didn't download. They show as broken and can't be picked.
    @State private var failedURLs: Set<String> = []
    /// Library photos added here, newest first. They're only drawn on the card, never uploaded
    /// as night photos.
    @State private var libraryKeys: [String] = []
    @State private var libraryItems: [PhotosPickerItem] = []
    @State private var importing = false
    /// Why the last tap or import didn't do everything it was asked to.
    @State private var pickHint: String?

    private static let tileSize: CGFloat = 76
    /// Starts the `images` key of a library photo, so it can't collide with a night photo's URL.
    private static let libraryKeyPrefix = "library:"

    /// The night's photos in order, each once.
    private var nightURLs: [String] {
        var seen = Set<String>()
        return data.photoURLs.filter { seen.insert($0).inserted }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Live preview. The card picks its own layout from the number of photos.
                    ShareCardView(data: data, theme: theme, images: images,
                                  picked: picks.ids)
                        .scaleEffect(0.82)
                        .frame(width: 360 * 0.82, height: 640 * 0.82)
                        .overlay {
                            if loadingPhotos && !data.photoURLs.isEmpty {
                                ProgressView().tint(theme.accent)
                            }
                        }
                        .padding(.top, 8)

                    // Photo picker
                    photoPicker
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)

                    // Theme picker
                    VStack(alignment: .leading, spacing: 8) {
                        FieldLabel(label: "Theme")
                        // Side by side; stacked if the chips outgrow the row at large text.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { themeChips }
                            VStack(alignment: .leading, spacing: 8) { themeChips }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)

                    if let status = status {
                        Text(status).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        // Off while library photos load: they aren't on the card yet.
                        PrimaryButton(title: saving ? "Saving…" : "Share", disabled: saving || importing) {
                            exportAndShare()
                        }
                        if nightId != nil {
                            Button(action: { saveToNight() }) {
                                Text(saving ? "Saving…" : "Save to this night")
                                    .font(.system(.subheadline, weight: .semibold))
                                    .foregroundColor(Theme.accent)
                            }
                            .disabled(saving || importing)
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 24)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Share card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.textSecondary)
                }
            }
            .task { await loadPhotos() }
            .onChange(of: libraryItems) { _, items in
                guard !items.isEmpty else { return }
                // Set before the task starts, so Share and Save are off from the moment of the pick,
                // and so night photos that finish downloading mid-import can't replace these picks.
                importing = true
                picksTouched = true
                Task { await importFromLibrary(items) }
            }
            .sheet(isPresented: $showShare) {
                if let img = rendered { ShareSheet(items: [img]) }
            }
        }
    }

    private var themeChips: some View {
        ForEach(CardTheme.allCases) { t in
            chip(t.rawValue, on: theme == t) { theme = t }
        }
    }

    /// A theme chip. Its word is Theme.caption, so it grows with the text size.
    private func chip(_ label: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(Theme.caption).fontWeight(.semibold)
                .fixedSize()
                .foregroundColor(on ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(on ? Theme.accent : Theme.surface)
                .overlay(Capsule().stroke(on ? Theme.accent : Theme.border, lineWidth: 1))
                .clipShape(Capsule())
        }
    }

    // MARK: Photo picker

    /// Its words use Theme fonts, so they grow with the text size. (The card preview above stays
    /// fixed-size on purpose: it is the image that gets shared.)
    private var photoPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    FieldLabel(label: "Photos")
                    Spacer()
                    Text("\(picks.count) of \(picks.cap)")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(picks.isFull ? Theme.accent : Theme.textSecondary)
                        .monospacedDigit()
                }
                Text("Pick up to \(picks.cap), one per frame. Use the arrows to change the order.")
                    .font(Theme.caption)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                stripTitle("On the card")
                cardSlots
            }

            if let hint = pickHint {
                Text(hint)
                    .font(Theme.caption)
                    .foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }

            nightPhotoStrip
            libraryStrip
        }
    }

    private func stripTitle(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(Theme.textSecondary)
    }

    /// Space between the card's photo slots.
    static let slotGap: CGFloat = 8

    /// How many frames sit side by side. Each picked photo has two arrow buttons under it that
    /// grow with the text size, so at accessibility sizes four across would be wider than the
    /// screen and the whole picker ran off both edges. There they sit two across instead.
    static func slotColumns(at size: DynamicTypeSize) -> Int {
        size.isAccessibilitySize ? 2 : 4
    }

    /// The frame numbers (0-based) in each row, in collage order.
    static func slotRows(cap: Int, at size: DynamicTypeSize) -> [[Int]] {
        let columns = max(1, slotColumns(at: size))
        return stride(from: 0, to: cap, by: columns).map { start in
            Array(start..<min(start + columns, cap))
        }
    }

    /// The card's frames in collage order. The arrows move a photo one frame; x takes it off.
    private var cardSlots: some View {
        VStack(alignment: .leading, spacing: Self.slotGap) {
            ForEach(Self.slotRows(cap: picks.cap, at: typeSize), id: \.self) { row in
                HStack(alignment: .top, spacing: Self.slotGap) {
                    ForEach(row, id: \.self) { i in
                        if i < picks.ids.count {
                            pickedSlot(picks.ids[i], at: i)
                        } else {
                            emptySlot(i)
                        }
                    }
                }
                // Take the height the slots need (photo, arrows, spacing) at any text size, so
                // their bottoms are never cut by the container.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 4)
    }

    private func pickedSlot(_ key: String, at i: Int) -> some View {
        VStack(spacing: 4) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = images[key] {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Theme.border
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(alignment: .topLeading) {
                    orderBadge(i + 1).padding(4)
                }
                .overlay(alignment: .topTrailing) {
                    Button { unpick(key) } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundColor(.white)
                            .background(Circle().fill(Color.black.opacity(0.4)))
                            .padding(3)
                            // Same glyph in the same corner; the target is the 44 pt square
                            // around it (Apple HIG).
                            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget, alignment: .topTrailing)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Take photo \(i + 1) off the card")
                }
            // Each arrow's target is half the slot wide plus half the gap to the next slot
            // (four slots leave about 39 pt each, so 43-45 pt in all), and 44 pt tall.
            HStack(spacing: 0) {
                moveButton("chevron.left", label: "Move photo \(i + 1) earlier", enabled: i > 0,
                           alignment: .leading) {
                    movePick(from: i, to: i - 1)
                }
                moveButton("chevron.right", label: "Move photo \(i + 1) later",
                           enabled: i < picks.count - 1, alignment: .trailing) {
                    movePick(from: i, to: i + 1)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func emptySlot(_ i: Int) -> some View {
        VStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Theme.textSecondary.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    Text("\(i + 1)")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary.opacity(0.6))
                }
            // Same height as the arrows under a picked photo, so the row keeps its height. At
            // accessibility sizes the arrows are tall, so with nothing picked there's no row to
            // match and no space is held (it left an odd gap above "From this night").
            if reservesArrowRow {
                Color.clear.frame(height: moveButtonSize)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Frame \(i + 1) is empty")
    }

    /// The arrow buttons grow with the text size, and the empty slot's spacer grows with them.
    @ScaledMetric(relativeTo: .caption) private var moveButtonSize: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Whether an empty slot holds space for the arrows a picked photo has under it.
    private var reservesArrowRow: Bool {
        Self.reservesArrowRow(picked: picks.count, at: typeSize)
    }

    /// Always at standard sizes, so the row doesn't jump on the first pick. At accessibility
    /// sizes only once something is picked: the space is tall there and looked like a gap.
    static func reservesArrowRow(picked: Int, at size: DynamicTypeSize) -> Bool {
        picked > 0 || !size.isAccessibilitySize
    }

    private func moveButton(_ symbol: String, label: String, enabled: Bool,
                            alignment: Alignment, action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(Theme.accent)
                .frame(width: moveButtonSize, height: moveButtonSize)
                .background(Theme.accentWash)
                .clipShape(Circle())
                // The circle is drawn as before, at the slot's edge; the target is 44 pt tall
                // and reaches into the gap beside the slot. Negative padding keeps the row the
                // circle's height and the slot its width, so nothing moves.
                .padding(alignment == .leading ? .leading : .trailing, Self.slotGap / 2)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: alignment)
                .contentShape(Rectangle())
                .padding(alignment == .leading ? .leading : .trailing, -Self.slotGap / 2)
                .padding(.vertical, -Theme.targetOverflow(drawnHeight: moveButtonSize))
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0)
        .accessibilityHidden(!enabled)
        .accessibilityLabel(label)
    }

    private func orderBadge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: 11, weight: .bold))
            // `onAccent`, not white: white on the dark-mode accent is 1.9:1.
            .foregroundColor(Theme.onAccent)
            .frame(width: 20, height: 20)
            .background(Circle().fill(Theme.accent))
    }

    /// Photos already on the night, each captioned with its stop when it has one.
    private var nightPhotoStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            stripTitle("From this night")
            if nightURLs.isEmpty {
                Text("No photos on this night yet.")
                    .font(Theme.caption)
                    .foregroundColor(Theme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(nightURLs, id: \.self) { url in
                            photoTile(url, caption: stopName(of: url))
                        }
                    }
                }
            }
        }
    }

    /// Photos added from the library. They're only drawn on this card; nothing is uploaded as a
    /// night photo.
    private var libraryStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            stripTitle("From your library")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 8) {
                    // maxSelectionCount has to be at least 1; when the card is full the button is
                    // disabled instead.
                    PhotosPicker(selection: $libraryItems, maxSelectionCount: max(1, picks.room),
                                 selectionBehavior: .ordered, matching: .images) {
                        addTile
                    }
                    .disabled(picks.isFull || importing)

                    ForEach(libraryKeys, id: \.self) { key in
                        photoTile(key, caption: nil)
                    }
                }
            }
            Text("Library photos only go on this card. They aren't added to the night.")
                .font(Theme.caption)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The library's add button. Its icon and word use Theme fonts so they grow with the text
    /// size, and the tile grows past the photo tiles' size when they need more room.
    private var addTile: some View {
        VStack(spacing: 4) {
            if importing {
                ProgressView()
            } else {
                Image(systemName: picks.isFull ? "checkmark" : "plus")
                    .font(Theme.body)
            }
            Text(picks.isFull ? "Full" : "Add")
                .font(Theme.caption).fontWeight(.semibold)
                .fixedSize()
        }
        .foregroundColor(Theme.accent)
        .padding(8)
        .frame(minWidth: Self.tileSize, minHeight: Self.tileSize)
        .background(Theme.accentWash)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .opacity(picks.isFull || importing ? 0.5 : 1)
    }

    /// One photo that can go on the card. A tap puts it on or takes it off; the badge is its frame.
    /// `caption` is the stop for a night photo, nil for a library photo.
    private func photoTile(_ key: String, caption: String?) -> some View {
        let position = picks.position(of: key)
        let image = images[key]
        let broken = failedURLs.contains(key)
        let kind = key.hasPrefix(Self.libraryKeyPrefix) ? "Library photo" : "Night photo"
        let name: String = caption.map { "Photo from \($0)" } ?? kind
        let spokenName: String = broken ? "\(name), couldn't load" : name
        let spokenState: String = position.map { "On the card, frame \($0 + 1)" } ?? "Not on the card"
        return Button { togglePick(key) } label: {
            VStack(alignment: .leading, spacing: 3) {
                ZStack {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Theme.border
                        if broken {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 16))
                                .foregroundColor(Theme.textSecondary)
                        } else {
                            ProgressView()
                        }
                    }
                }
                .frame(width: Self.tileSize, height: Self.tileSize)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(position == nil ? Color.clear : Theme.accent, lineWidth: 3)
                }
                .overlay(alignment: .topTrailing) {
                    if let position {
                        orderBadge(position + 1).padding(4)
                    }
                }
                // Dim what can't go on right now: the card is full, or the photo isn't loaded.
                .opacity(position == nil && (picks.isFull || image == nil) ? 0.45 : 1)

                if let caption {
                    Text(caption)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Theme.textSecondary)
                        .lineLimit(1)
                        .frame(width: Self.tileSize, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(image == nil)
        .accessibilityLabel(spokenName)
        .accessibilityValue(spokenState)
    }

    private func stopName(of url: String) -> String? {
        guard let i = data.photoStops[url], data.venues.indices.contains(i) else { return nil }
        return data.venues[i].name
    }

    private func togglePick(_ key: String) {
        guard images[key] != nil else { return }
        if picks.toggle(key) {
            picksTouched = true
            pickHint = nil
        } else {
            pickHint = "The card holds \(picks.cap) photos. Take one off first."
        }
    }

    private func unpick(_ key: String) {
        picks.remove(key)
        picksTouched = true
        pickHint = nil
    }

    private func movePick(from: Int, to: Int) {
        picks.move(from: from, to: to)
        picksTouched = true
    }

    // MARK: Photos

    /// Downloads the night's photos, then starts the card with some of them unless the person has
    /// already changed the picks.
    @MainActor
    private func loadPhotos() async {
        let urls = nightURLs
        guard !urls.isEmpty else { loadingPhotos = false; return }
        if !previewImages.isEmpty {
            images.merge(previewImages) { _, preset in preset }
            failedURLs = []
            loadingPhotos = false
            let loaded = urls.filter { previewImages[$0] != nil }
            picks = CardPicks.starting(with: loaded.map { (id: $0, stop: data.photoStops[$0]) },
                                       cap: ShareCardView.maxPhotos)
            return
        }
        var out: [String: UIImage] = [:]
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for url in urls {
                group.addTask {
                    // Shrunk while decoding: the picker draws every night photo, so a big original
                    // shouldn't sit in memory at full size.
                    guard let u = URL(string: url),
                          let (d, _) = try? await URLSession.shared.data(from: u),
                          let img = downsampledImage(d, maxPixels: cardPhotoMaxPixels) else { return (url, nil) }
                    return (url, img)
                }
            }
            for await (url, img) in group { if let img = img { out[url] = img } }
        }
        // Merge rather than replace: library photos may have been added while these downloaded.
        images.merge(out) { _, downloaded in downloaded }
        failedURLs = Set(urls.filter { out[$0] == nil })
        loadingPhotos = false
        if !picksTouched {
            let loaded = urls.filter { out[$0] != nil }
            picks = CardPicks.starting(with: loaded.map { (id: $0, stop: data.photoStops[$0]) },
                                       cap: ShareCardView.maxPhotos)
        }
    }

    /// Brings in what was chosen in the library. Each photo is shrunk so its longest side is about
    /// 1600 pixels (renderer scale 1), kept as JPEG at 0.8, and put on the card while there's room.
    @MainActor
    private func importFromLibrary(_ items: [PhotosPickerItem]) async {
        var added = 0, unreadable = 0, offCard = 0
        for item in items {
            guard let raw = try? await item.loadTransferable(type: Data.self) else {
                unreadable += 1
                continue
            }
            // Decode and shrink off the main thread; picker data can be full resolution.
            let jpeg = await Task.detached(priority: .userInitiated) {
                UIImage(data: raw)?.preparedForUpload().jpegData(compressionQuality: 0.8)
            }.value
            guard let jpeg, let image = UIImage(data: jpeg) else {
                unreadable += 1
                continue
            }
            let key = Self.libraryKeyPrefix + UUID().uuidString
            images[key] = image
            // Newest batch first, in the order it was picked.
            libraryKeys.insert(key, at: added)
            added += 1
            if !picks.add(key) { offCard += 1 }
        }
        libraryItems = []
        importing = false
        if unreadable > 0 {
            pickHint = "\(photoCountLabel(unreadable)) couldn't be loaded."
        } else if offCard > 0 {
            pickHint = "The card is full, so \(photoCountLabel(offCard)) stayed off it. Take one off to swap."
        } else if added > 0 {
            pickHint = nil
        }
    }

    // MARK: Render

    @MainActor
    private func renderCard() -> UIImage? {
        let view = ShareCardView(data: data, theme: theme, images: images,
                                 picked: picks.ids)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3   // ~1080x1920
        return renderer.uiImage
    }

    private func exportAndShare() {
        if let img = renderCard() {
            rendered = img
            showShare = true
        } else {
            ErrorReporter.shared.report(message: "Share card render returned no image", source: "share_card.render")
            status = "Couldn't build the card. Try again."
        }
    }

    private func saveToNight() {
        guard let nightId = nightId, let img = renderCard(),
              let jpeg = img.jpegData(compressionQuality: 0.9) else { return }
        saving = true; status = nil
        Task {
            do {
                _ = try await SupabaseAPI.shared.saveNightCard(jpeg, nightId: nightId)
                status = "Saved to your night."
            } catch {
                status = plainMessage(error, fallback: "Couldn't save the card to your night. Try again.")
            }
            saving = false
        }
    }
}

// MARK: - Downloaded photos

/// Longest side, in pixels, kept for a downloaded night photo. It matches the size photos are
/// uploaded at and is more than any frame needs in the 3x export.
private let cardPhotoMaxPixels: CGFloat = 1600

/// Decodes downloaded bytes straight to an upright image no longer than `maxPixels` on its longest
/// side, so a large original never sits in memory at full size.
private func downsampledImage(_ data: Data, maxPixels: CGFloat) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return UIImage(cgImage: image)
}

// MARK: - Card photo picks

/// Which photos are on the share card, in collage order. A plain value with no UI so the rules can
/// be tested on their own: at most `cap` photos (each layout has four torn frames), no photo twice,
/// and the card shows them in the order of `ids`.
struct CardPicks: Equatable {
    let cap: Int
    private(set) var ids: [String] = []

    init(cap: Int, ids: [String] = []) {
        self.cap = max(0, cap)
        for id in ids { add(id) }
    }

    var count: Int { ids.count }
    var isFull: Bool { ids.count >= cap }
    /// How many more photos fit.
    var room: Int { max(0, cap - ids.count) }

    /// Where `id` sits on the card (0 is the first frame), or nil if it isn't picked.
    func position(of id: String) -> Int? { ids.firstIndex(of: id) }

    /// Puts `id` in the next free frame. False if it's already on the card or the card is full.
    @discardableResult
    mutating func add(_ id: String) -> Bool {
        guard !isFull, !ids.contains(id) else { return false }
        ids.append(id)
        return true
    }

    /// Takes `id` off the card. The photos after it move up one frame.
    mutating func remove(_ id: String) {
        ids.removeAll { $0 == id }
    }

    /// Takes `id` off if it's on the card, otherwise adds it. False only when the card was full,
    /// so nothing changed.
    @discardableResult
    mutating func toggle(_ id: String) -> Bool {
        if ids.contains(id) {
            remove(id)
            return true
        }
        return add(id)
    }

    /// Moves the photo at `from` so it ends up at `to`; the ones in between shift over one frame.
    /// An out-of-range `from` does nothing, and `to` is clamped to the card.
    mutating func move(from: Int, to: Int) {
        guard ids.indices.contains(from) else { return }
        let id = ids.remove(at: from)
        ids.insert(id, at: min(max(to, 0), ids.count))
    }

    /// The picks a card opens with: each stop's first photo in stop order, then each stop's second,
    /// and so on, so the frames show different stops. Photos with no stop come after every stop
    /// photo, in the order given, so with no stop photos this is just the first `cap`.
    static func starting(with photos: [(id: String, stop: Int?)], cap: Int) -> CardPicks {
        var byStop: [Int: [String]] = [:]
        var loose: [String] = []
        for photo in photos {
            if let stop = photo.stop {
                byStop[stop, default: []].append(photo.id)
            } else {
                loose.append(photo.id)
            }
        }
        var picks = CardPicks(cap: cap)
        let stops = byStop.keys.sorted()
        var round = 0
        var anyLeft = true
        while anyLeft && !picks.isFull {
            anyLeft = false
            for stop in stops {
                guard let list = byStop[stop], round < list.count else { continue }
                anyLeft = true
                picks.add(list[round])
            }
            round += 1
        }
        for id in loose { picks.add(id) }
        return picks
    }
}
