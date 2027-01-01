import SwiftUI
import PhotosUI
import ImageIO
import LoreCore

/// Preview + customize + export the share card for a night.
struct ShareCardEditor: View {
    /// Kept as it was when the editor opened. Photos are keyed by their signed URL, and the
    /// screen behind may re-sign its photos while this is open (`signedPhotoReload`); new URLs
    /// here would no longer match the downloaded photos or the picks.
    @State private var data: ShareCardData
    @Binding var isPresented: Bool
    /// Your own night only: choosing a Main photo also makes it the night's cover.
    var cover: NightCoverControl? = nil
    /// The card's design: the app's one, unless a screenshot asks for an older one.
    let style: ShareCardStyle
    /// Your own saved night, for "Text the link" under Share. Nil leaves it out.
    let textLinkNightId: String?

    init(data: ShareCardData, isPresented: Binding<Bool>,
         cover: NightCoverControl? = nil, style: ShareCardStyle = .standard, textLinkNightId: String? = nil) {
        self.textLinkNightId = textLinkNightId
        _data = State(initialValue: data)
        _isPresented = isPresented
        self.cover = cover
        self.style = style
    }

    /// Every photo that can go on the card: night photos keyed by URL, library photos by a
    /// "library:" key. The card only draws the picked ones.
    @State private var images: [String: UIImage] = [:]
    @State private var loadingPhotos = true
    /// Set by Share; presents the share sheet with the rendered card (BB-41).
    @State private var sharing: SharedImage? = nil
    @State private var status: String?

    // Picking photos
    /// The photos on the card, in collage order.
    @State private var picks = CardPicks(cap: ShareCardView.maxPhotos)
    /// The person has changed the picks, so the starting picks must not replace them.
    @State private var picksTouched = false
    /// The photo card's one photo.
    @State private var onlyPhoto = CardPhotoPick.cover
    /// Night photos that didn't download. They show as broken and can't be picked.
    @State private var failedURLs: Set<String> = []
    /// Library photos added here, newest first. They're only drawn on the card, never uploaded
    /// as night photos.
    @State private var libraryKeys: [String] = []
    @State private var libraryItems: [PhotosPickerItem] = []
    @State private var importing = false
    /// Why the last tap or import didn't do everything it was asked to.
    @State private var pickHint: String?
    /// The card's background for each main photo it has had, keyed like `images`. Made once per
    /// main photo (off the main thread), so the preview and the export never blur anything.
    @State private var backdrops: [String: UIImage] = [:]
    /// Goes up with each "Try again" on a cover that didn't download.
    @State private var coverRetryTaps = 0
    /// A try at the cover is running, so "Try again" shows a spinner instead.
    @State private var retryingCover = false

    private static let tileSize: CGFloat = 76
    /// The photo tiles' width, for `TileCaption`.
    static var tileWidth: CGFloat { tileSize }
    /// Starts the `images` key of a library photo, so it can't collide with a night photo's URL.
    private static let libraryKeyPrefix = "library:"

    /// The night's photos in order, each once.
    private var nightURLs: [String] {
        var seen = Set<String>()
        return data.photoURLs.filter { seen.insert($0).inserted }
    }

    var body: some View {
        VStack(spacing: 0) {
            closeBar
            ScrollView {
                VStack(spacing: 18) {
                    // Live preview. One design (`ShareCardStyle.standard`), so no style picker.
                    preview
                        .scaleEffect(0.82)
                        .frame(width: 360 * 0.82, height: 640 * 0.82)
                        .overlay {
                            if photosAreComing {
                                ProgressView().tint(Theme.accent)
                            } else if mainIsWaiting {
                                waitingForMainNote
                            }
                        }
                        .padding(.top, 8)

                    // Photo picker
                    photoPicker
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)

                    if let status = status {
                        Text(status).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(spacing: 10) {
                        // Off while library photos load: they aren't on the card yet. Off while the
                        // Main photo hasn't downloaded: the card would draw another photo as Main,
                        // or none.
                        PrimaryButton(title: "Share", disabled: importing || photosAreComing || mainIsWaiting) {
                            exportAndShare()
                        }
                        if let textLinkNightId { TextNightLinkButton(nightId: textLinkNightId) }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 24)
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .task { await loadPhotos() }
        // A new main photo (or its image arriving) makes its background once.
        .task(id: backdropTaskID) { await makeBackdrop() }
        // The cover didn't download: keep trying while the editor is open, so it takes its
        // place as Main as soon as it can.
        .task(id: coverRetryTaskID) { await keepLoadingCover() }
        .onChange(of: libraryItems) { _, items in
            guard !items.isEmpty else { return }
            // Set before the task starts, so Share is off from the moment of the pick,
            // and so night photos that finish downloading mid-import can't replace these picks.
            importing = true
            // The photo card's picks stay the night's own: a library photo is its one photo.
            if !takesOnePhoto { picksTouched = true }
            Task { await importFromLibrary(items) }
        }
        .shareSheet($sharing)
        .failureHaptic(status)
    }

    /// The way out, over the scrolling page so it's always there (Noah, Dec 23).
    private var closeBar: some View {
        ZStack {
            Text("Share card")
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, Facelift.minTarget + Theme.spaceSM)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button { isPresented = false } label: { FaceliftCircle(symbol: "xmark", glass: true) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("sharecard.close")
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Theme.spaceMD)
        .padding(.top, Theme.spaceMD).padding(.bottom, Theme.spaceSM)
        .background(Theme.background)
    }

    /// The sky card's place and time (C1), or nil for the other designs.
    private var skyMoment: NightSkyMoment? { style == .sky ? data.skyMoment : nil }

    /// The photo card (`StoryCardView`): one photo, so nothing to order and no Main to star.
    private var takesOnePhoto: Bool { style == .photo }

    /// The photo the card leads with: its only one, or the Main.
    private var leadPhoto: String? { takesOnePhoto ? onlyPhoto.key(cover: picks.main) : picks.main }

    /// The night's other photos on the photo card, as small prints. One that hasn't downloaded is
    /// left off, and Share never waits for it.
    private var smallPrints: [UIImage] { data.storyPrints(main: leadPhoto, images: images) }

    /// The card as it will be shared: the photo card, or an older design (`ShareCardStyle`).
    @ViewBuilder private var preview: some View {
        if takesOnePhoto {
            StoryCardView(data: data, photo: leadPhoto.flatMap { images[$0] }, prints: smallPrints)
        } else if let moment = skyMoment {
            NightSkyCardView(data: data, moment: moment, photo: picks.main.flatMap { images[$0] }, rounded: true)
        } else {
            ShareCardView(data: data, images: images, picked: picks.ids, backdrop: backdrop)
        }
    }

    // MARK: Photo picker

    /// Its words use Theme fonts, so they grow with the text size. (The card preview above stays
    /// fixed-size on purpose: it is the image that gets shared.)
    /// The simpler editor (Noah, Dec 20): one strip where a tap puts a photo on or takes it off and
    /// a star marks the Main photo, one short helper line, and the frame order behind Options.
    private var photoPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            photoHeader
            if let hint = pickHint {
                Text(hint)
                    .font(Theme.caption)
                    .foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            photoStrip
            libraryRow
            if !takesOnePhoto { optionsSection }
        }
    }

    /// "Photos", "3 of 4" and the one helper line.
    private var photoHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            // At accessibility sizes "Photos" and "3 of 4" don't fit side by side, so the
            // count goes under the label instead of pushing the picker past the screen.
            if takesOnePhoto {
                FieldLabel(label: ShareEditorStrip.onePhotoTitle)
            } else if typeSize.isAccessibilitySize {
                FieldLabel(label: "Photos")
                pickCount
            } else {
                HStack(alignment: .firstTextBaseline) {
                    FieldLabel(label: "Photos")
                    Spacer()
                    pickCount
                }
            }
            photoHelp
                .font(Theme.caption)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(takesOnePhoto ? ShareEditorStrip.onePhotoHelp : ShareEditorStrip.helpSpoken)
        }
    }

    /// "3 of 4": how many photos are on the card.
    private var pickCount: some View {
        Text("\(picks.count) of \(picks.cap)")
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(picks.isFull ? Theme.accent : Theme.textSecondary)
            .monospacedDigit()
    }

    /// "Main" as it follows a star in a sentence. The space never breaks, so the star stays with
    /// its word at large text sizes.
    static let mainAfterStar = "\u{00A0}Main"

    /// "Tap a photo to add it or take it off. ★ is the Main photo.", the star in the accent. (It
    /// was a paragraph about the background and the arrows; the arrows are in Options now.)
    private var photoHelp: Text {
        if takesOnePhoto { return Text(ShareEditorStrip.onePhotoHelp) }
        if skyMoment != nil {
            // C1 draws the Main photo only.
            return Text("The ")
                + Text(Image(systemName: "star.fill")).foregroundColor(Theme.accent)
                + Text(" main").fontWeight(.semibold).foregroundColor(Theme.accent)
                + Text(" photo goes on the card, above the sky of your night. Tap ")
                + Text(Image(systemName: "star")).foregroundColor(Theme.accent)
                + Text(" Main").fontWeight(.semibold).foregroundColor(Theme.accent)
                + Text(" on another to swap it in.")
        }
        return Text(ShareEditorStrip.helpLead)
            + Text(Image(systemName: "star.fill")).foregroundColor(Theme.accent)
            + Text(ShareEditorStrip.helpTail)
    }

    // MARK: Options

    /// Options: the rarely used frame order. The card has one style (its background comes from the
    /// Main photo), so there's no theme, background, caption or frame style to choose.
    @State private var showOptions = false

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            optionsToggle
            if showOptions {
                VStack(alignment: .leading, spacing: 6) {
                    stripTitle(ShareEditorStrip.orderTitle)
                    Text(ShareEditorStrip.orderHelp)
                        .font(Theme.caption)
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    cardSlots
                }
            }
        }
    }

    private var optionsToggle: some View {
        Button { showOptions.toggle() } label: {
            HStack(spacing: 6) {
                Text(ShareEditorStrip.optionsTitle)
                    .font(Theme.body).fontWeight(.semibold)
                Image(systemName: showOptions ? "chevron.up" : "chevron.down")
                    .font(Theme.caption).fontWeight(.semibold)
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }
            .foregroundColor(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(showOptions ? "Shown" : "Hidden")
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

    /// Slot 1 is the main photo: a star badge, a ring and a "Main" band. Every other photo has a
    /// "☆ Main" button that moves it to slot 1.
    private func pickedSlot(_ key: String, at i: Int) -> some View {
        let isMain = i == 0
        return VStack(spacing: 4) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = images[key] {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        // The cover, kept as Main while it downloads again.
                        ZStack {
                            Theme.border
                            ProgressView()
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    if isMain { mainBand }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    if isMain {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent, lineWidth: 3)
                    }
                }
                .overlay(alignment: .topLeading) {
                    Group {
                        if isMain { mainBadge } else { orderBadge(i + 1) }
                    }
                    .padding(4)
                }
                .overlay(alignment: .bottomLeading) {
                    if !isMain { makeMainButton(key).padding(4) }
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
                Color.clear.frame(height: arrowSize)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Frame \(i + 1) is empty")
    }

    /// The arrow buttons grow with the text size, and the empty slot's spacer grows with them.
    @ScaledMetric(relativeTo: .caption) private var moveButtonSize: CGFloat = 28
    @Environment(\.dynamicTypeSize) private var typeSize

    /// How much the chevrons and the badges grow with the text size (1 at the standard size).
    @ScaledMetric(relativeTo: .caption) private var markScale: CGFloat = 1

    /// An arrow's chevron: 12 pt at the standard size, at most 20 inside its 44 pt circle.
    static func chevronSize(scale: CGFloat) -> CGFloat { min(12 * max(scale, 1), 20) }

    /// A star or number badge on a photo: 20 pt across at the standard size, at most 30 so it
    /// covers a corner of the 76 pt tile and not the photo.
    static func badgeSize(scale: CGFloat) -> CGFloat { min(20 * max(scale, 1), 30) }

    private var badgeSize: CGFloat { Self.badgeSize(scale: markScale) }

    /// The largest an arrow button gets: the 44 pt tap target. Uncapped the circle reached about
    /// 70 pt at AX3 and 93 at AX5, so two under a photo were wider than a slot even two across.
    static let maxMoveButtonSize: CGFloat = 44

    /// An arrow button's side: the scaled size, capped at `maxMoveButtonSize`.
    static func arrowSize(scaled: CGFloat) -> CGFloat { min(scaled, maxMoveButtonSize) }

    private var arrowSize: CGFloat { Self.arrowSize(scaled: moveButtonSize) }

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
                .font(.system(size: Self.chevronSize(scale: markScale), weight: .bold))
                .foregroundColor(Theme.accent)
                .frame(width: arrowSize, height: arrowSize)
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

    /// The main photo's "Main" band. At large text sizes, where the word won't fit across the
    /// photo, it's the star alone.
    private var mainBand: some View {
        ViewThatFits(in: .horizontal) {
            Text("Main").fixedSize()
            Image(systemName: "star.fill")
        }
        .font(Theme.caption).fontWeight(.bold)
        .foregroundColor(Theme.onAccent)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 2)
        .background(Theme.accent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Main photo")
    }

    /// "☆ Main" on a photo that isn't the main one: makes it the main photo.
    private func makeMainButton(_ key: String) -> some View {
        Button { makeMain(key) } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    Image(systemName: "star")
                    Text("Main").fixedSize()
                }
                Image(systemName: "star")
            }
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(Theme.accent)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(Capsule().fill(Theme.surface.opacity(0.92)))
            // The pill stays in its corner; the target is the 44 pt square there.
            .minTapTarget(alignment: .bottomLeading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Make main photo")
    }

    /// The star that marks the main photo, where other photos show their number.
    private var mainBadge: some View {
        Image(systemName: "star.fill")
            .font(.system(size: badgeSize * 0.5, weight: .bold))
            .foregroundColor(Theme.onAccent)
            .frame(width: badgeSize, height: badgeSize)
            .background(badgeDisc)
    }

    /// The check on the photo card's one photo.
    private var onCardBadge: some View {
        Image(systemName: "checkmark")
            .font(.system(size: badgeSize * 0.5, weight: .bold))
            .foregroundColor(Theme.onAccent)
            .frame(width: badgeSize, height: badgeSize)
            .background(badgeDisc)
    }

    private func orderBadge(_ n: Int) -> some View {
        Text("\(n)")
            .font(.system(size: badgeSize * 0.55, weight: .bold))
            // `onAccent`, not white: white on the dark-mode accent is 1.9:1.
            .foregroundColor(Theme.onAccent)
            .frame(width: badgeSize, height: badgeSize)
            .background(badgeDisc)
    }

    /// The badge's disc, ringed so it stands out on a photo as red as the accent.
    private var badgeDisc: some View {
        Circle().fill(Theme.accent)
            .overlay(Circle().strokeBorder(Theme.onAccent, lineWidth: 1.5))
    }

    /// The one strip: the night's photos (each captioned with its stop when it has one), then the
    /// library photos added here. A tap puts a photo on the card or takes it off.
    private var photoStrip: some View {
        let keys = ShareEditorStrip.order(nightPhotos: nightURLs, libraryPhotos: libraryKeys)
        let stopNames = nightURLs.compactMap { stopName(of: $0) }
        return Group {
            if keys.isEmpty {
                Text(ShareEditorStrip.noNightPhotos)
                    .font(Theme.caption)
                    .foregroundColor(Theme.textSecondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(keys, id: \.self) { key in
                            photoTile(key, caption: stopName(of: key), captions: stopNames)
                        }
                    }
                }
            }
        }
    }

    /// "Add from your library", under the strip. Library photos are only drawn on this card;
    /// nothing is uploaded as a night photo, and the note says so once one is in the strip.
    private var libraryRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            // maxSelectionCount has to be at least 1; when the card is full the button is
            // disabled instead.
            PhotosPicker(selection: $libraryItems, maxSelectionCount: takesOnePhoto ? 1 : max(1, picks.room),
                         selectionBehavior: .ordered, matching: .images) {
                libraryButtonLabel
            }
            .disabled(addTileIsOff)
            if ShareEditorStrip.showsLibraryNote(libraryCount: libraryKeys.count) {
                Text(ShareEditorStrip.libraryNote)
                    .font(Theme.caption)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var libraryButtonLabel: some View {
        HStack(spacing: 6) {
            if importing {
                ProgressView()
            } else {
                Image(systemName: "photo.on.rectangle")
                    .accessibilityHidden(true)
            }
            Text(ShareEditorStrip.addFromLibrary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(Theme.body).fontWeight(.semibold)
        // Off reads as off (grey) and stays readable.
        .foregroundColor(addTileIsOff ? Theme.textSecondary : Theme.accent)
        .frame(minHeight: Theme.minTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var addTileIsOff: Bool { importing || (!takesOnePhoto && picks.isFull) }

    /// The largest text size a photo tile's stop caption grows to. The tile stays 76 pt wide,
    /// so past this a stop name would be a few letters a line.
    static let tileCaptionTypeSizeLimit: DynamicTypeSize = .accessibility1

    /// A photo tile's stop name, under the photo (`TileCaption`).
    /// `others` are the captions in the same strip, so one long word doesn't leave the captions at
    /// different sizes.
    static func tileCaption(_ caption: String, beside others: [String] = []) -> some View {
        TileCaption(text: caption, others: others)
    }

    /// One size for every caption in a strip: the smallest any of them needs.
    static func tileCaptionPointSize(_ caption: String, beside others: [String],
                                     at typeSize: DynamicTypeSize) -> CGFloat {
        ([caption] + others).map { tileCaptionPointSize($0, at: typeSize) }.min() ?? 10.5
    }

    /// The tile caption's point size at `typeSize`: 10.5 pt at the standard size as before,
    /// growing on caption2's curve up to `tileCaptionTypeSizeLimit`, and a little smaller when
    /// the longest word wouldn't fit the tile ("Employees" at the cap), so no word breaks
    /// mid-word. It was a fixed 10.5 pt that never grew.
    static func tileCaptionPointSize(_ caption: String, at typeSize: DynamicTypeSize) -> CGFloat {
        let scaled = Theme.scaledSize(10.5, relativeTo: .caption2, at: min(typeSize, tileCaptionTypeSizeLimit))
        let word = TileCaptionSize.longestWord(caption) as NSString
        let width = word.size(withAttributes: [.font: UIFont.systemFont(ofSize: scaled, weight: .medium)]).width
        return CGFloat(TileCaptionSize.pointSize(scaled: Double(scaled), longestWordWidth: Double(width),
                                                 tileWidth: Double(tileSize), floor: 10.5))
    }

    /// One photo that can go on the card. A tap puts it on or takes it off; the badge is its frame
    /// (★ for the Main photo). A photo on the card that isn't Main has a ☆ to make it Main.
    /// `caption` is the stop for a night photo, nil for a library photo. `captions` are the whole
    /// strip's, so they're all set at one size.
    private func photoTile(_ key: String, caption: String?, captions: [String] = []) -> some View {
        let mark = ShareEditorStrip.mark(position: takesOnePhoto ? (key == leadPhoto ? 0 : nil) : picks.position(of: key))
        return VStack(alignment: .leading, spacing: 3) {
            tileButton(key, caption: caption, mark: mark)
                .overlay(alignment: .bottomLeading) {
                    if ShareEditorStrip.starMakesMain(mark) { tileStarButton(key) }
                }
            if let caption {
                // The photo's spoken name already says the stop.
                Self.tileCaption(caption, beside: captions)
                    .accessibilityHidden(true)
            }
        }
    }

    /// The photo itself: the tap that puts it on the card or takes it off.
    private func tileButton(_ key: String, caption: String?, mark: ShareEditorStrip.Mark) -> some View {
        let broken = failedURLs.contains(key)
        let kind = key.hasPrefix(Self.libraryKeyPrefix) ? "Library photo" : "Night photo"
        let name: String = caption.map { "Photo from \($0)" } ?? kind
        let spokenName: String = broken ? "\(name), couldn't load" : name
        return Button { togglePick(key) } label: {
            tileSquare(key, mark: mark, broken: broken)
        }
        .buttonStyle(.plain)
        .disabled(images[key] == nil && !canLeaveOff(key))
        .accessibilityLabel(spokenName)
        .accessibilityValue(takesOnePhoto ? ShareEditorStrip.spokenOnePhoto(on: mark != .off)
                                          : ShareEditorStrip.spokenState(mark))
    }

    private func tileSquare(_ key: String, mark: ShareEditorStrip.Mark, broken: Bool) -> some View {
        let image = images[key]
        let off = mark == .off
        return ZStack {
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
            // Inside the tile: the strip's scroll view clips anything drawn past it.
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(off ? Color.clear : Theme.accent, lineWidth: 3)
        }
        .overlay(alignment: .topTrailing) {
            tileBadge(mark).padding(4)
        }
        // Dim what can't go on right now: the card is full, or the photo isn't loaded.
        .opacity(off && ((picks.isFull && !takesOnePhoto) || image == nil) ? 0.45 : 1)
    }

    /// ★ on the Main photo, the frame number on the others, nothing off the card.
    @ViewBuilder
    private func tileBadge(_ mark: ShareEditorStrip.Mark) -> some View {
        switch mark {
        case .off: EmptyView()
        case .main:
            if takesOnePhoto { onCardBadge } else { mainBadge }
        case .frame(let n): orderBadge(n)
        }
    }

    /// ☆ in the photo's corner: makes it the Main photo (and the night's cover, on your own night).
    /// Drawn the badge's size; the tap area is 44 pt.
    private func tileStarButton(_ key: String) -> some View {
        Button { makeMain(key) } label: {
            Image(systemName: "star")
                .font(.system(size: badgeSize * 0.5, weight: .bold))
                .foregroundColor(Theme.accent)
                .frame(width: badgeSize, height: badgeSize)
                .background(Circle().fill(Theme.surface.opacity(0.92)))
                .padding(4)
                .frame(width: Theme.minTarget, height: Theme.minTarget, alignment: .bottomLeading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Make main photo")
    }

    private func stopName(of url: String) -> String? {
        guard let i = data.photoStops[url], data.venues.indices.contains(i) else { return nil }
        return data.venues[i].name
    }

    /// The photo card's photo comes off with a tap even when it never downloaded: on a night with no
    /// other photo, Share would wait for it forever.
    private func canLeaveOff(_ key: String) -> Bool { takesOnePhoto && key == leadPhoto }

    private func togglePick(_ key: String) {
        guard images[key] != nil || canLeaveOff(key) else { return }
        if takesOnePhoto {
            FaceliftHaptics.selection()
            onlyPhoto = onlyPhoto.tapping(key, cover: picks.main)
            pickHint = nil
        } else if picks.toggle(key) {
            FaceliftHaptics.selection()
            picksTouched = true
            pickHint = nil
        } else {
            pickHint = "The card holds \(picks.cap) photos. Take one off first."
        }
    }

    private func unpick(_ key: String) {
        FaceliftHaptics.answer(adds: false)
        picks.remove(key)
        picksTouched = true
        pickHint = nil
    }

    private func movePick(from: Int, to: Int) {
        FaceliftHaptics.selection()
        let moved = Self.moving(picks, from: from, to: to)
        picks = moved.picks
        picksTouched = true
        // An arrow that puts a photo in slot 1 makes it the Main, so it's the cover too, the
        // same as ☆ Main.
        if let main = moved.newMain { saveCover(forMain: main) }
    }

    /// An arrow tap: the picks after the move, and the photo that took slot 1 (nil when slot 1
    /// didn't change). Moving the Main later puts the next photo in slot 1, so that one counts too.
    static func moving(_ picks: CardPicks, from: Int, to: Int) -> (picks: CardPicks, newMain: String?) {
        var after = picks
        after.move(from: from, to: to)
        return (after, ShareCardMain.newMain(before: picks.main, after: after.main))
    }

    private func makeMain(_ key: String) {
        FaceliftHaptics.selection()
        picks.makeMain(key)
        picksTouched = true
        pickHint = nil
        saveCover(forMain: key)
    }

    /// The card's Main and the night's cover are one photo: saving it here shows everywhere at
    /// once (and is put back if the save fails). Only on your own night, for a night photo.
    private func saveCover(forMain key: String) {
        let store = NightCoverStore.shared
        if let photoId = Self.coverPhotoId(forMain: key, control: cover,
                                           chosen: cover.flatMap { store.chosen(for: $0.nightId) },
                                           available: store.available),
           let nightId = cover?.nightId {
            Task { await store.setCover(nightId: nightId, photoId: photoId) }
        }
    }

    /// The `night_photos.id` to save as the night's cover when `key` becomes the card's Main, or
    /// nil when nothing should be saved: a photo from the library (not a night photo), someone
    /// else's night, a photo with no id, the cover already, or covers not on the server yet.
    static func coverPhotoId(forMain key: String, control: NightCoverControl?, chosen: String?,
                             available: Bool) -> String? {
        guard available, !key.hasPrefix(libraryKeyPrefix), let control, control.isOwner,
              let photoId = control.photoId(for: key), !control.isCover(key, chosen: chosen) else { return nil }
        return photoId
    }

    // MARK: Background

    /// The main photo's background, once it's made.
    private var backdrop: UIImage? {
        picks.main.flatMap { backdrops[$0] }
    }

    /// Changes when the main photo does, or when its image arrives.
    private var backdropTaskID: String {
        let key = picks.main ?? ""
        return "\(key)|\(images[key] != nil)"
    }

    /// Makes the main photo's background off the main thread, once per photo.
    @MainActor
    private func makeBackdrop() async {
        // Only the polaroids sit on one.
        guard style == .polaroids || (style == .sky && skyMoment == nil),
              let key = picks.main, backdrops[key] == nil, let photo = images[key] else { return }
        let input = SendableImage(image: photo)
        let made = await Task.detached(priority: .userInitiated) {
            SendableImage(image: input.image.flatMap(NightBackdrop.make(from:)))
        }.value.image
        if let made { backdrops[key] = made }
    }

    // MARK: Photos

    /// How many of the night's photos download at the same time.
    private static let downloadsAtOnce = 4

    /// Downloads the night's photos, then starts the card with some of them unless the person has
    /// already changed the picks.
    @MainActor
    private func loadPhotos() async {
        let urls = nightURLs
        guard !urls.isEmpty else { loadingPhotos = false; return }
        // Photos already on the phone (the reveal's) need no download.
        var out: [String: UIImage] = data.localImages.filter { urls.contains($0.key) }
        // The cover leads from the start, so it can be tapped off while it's still coming.
        images.merge(out) { _, local in local }
        if !picksTouched { startPicks(loaded: Set(out.keys)) }
        // A few at a time: every one at once piled up dozens of full downloads in memory.
        let waiting = urls.filter { out[$0] == nil }
        await withTaskGroup(of: (String, UIImage?).self) { group in
            var next = 0
            while next < min(Self.downloadsAtOnce, waiting.count) {
                let url = waiting[next]
                next += 1
                group.addTask { (url, await downloadCardPhoto(url)) }
            }
            while let (url, img) = await group.next() {
                if let img {
                    out[url] = img
                    images[url] = img
                }
                guard next < waiting.count else { continue }
                let another = waiting[next]
                next += 1
                group.addTask { (another, await downloadCardPhoto(another)) }
            }
        }
        // Merge rather than replace: library photos may have been added while these downloaded.
        images.merge(out) { _, downloaded in downloaded }
        failedURLs = Set(urls.filter { out[$0] == nil })
        loadingPhotos = false
        if !picksTouched {
            // The cover keeps slot 1 even if it didn't download: the card waits for it (and keeps
            // trying) rather than quietly opening with another photo as Main.
            startPicks(loaded: Set(out.keys))
        }
    }

    private func startPicks(loaded: Set<String>) {
        picks = Self.startingPicks(urls: nightURLs, loaded: loaded, stops: data.photoStops,
                                   cover: data.coverURL, cap: ShareCardView.maxPhotos)
    }

    /// The picks the card opens with: the cover in slot 1, then the downloaded photos spread
    /// across stops. The cover is there even when it hasn't downloaded yet.
    static func startingPicks(urls: [String], loaded: Set<String>, stops: [String: Int],
                              cover: String?, cap: Int) -> CardPicks {
        let candidates = ShareCardMain.startingCandidates(urls: urls, loaded: loaded, cover: cover)
        return CardPicks.starting(with: candidates.map { (id: $0, stop: stops[$0]) }, cap: cap, main: cover)
    }

    /// The night's photos are on their way and the card's isn't here: Share waits, or it would send the
    /// card with no photo on it.
    private var photosAreComing: Bool {
        ShareCardMain.photosAreComing(loading: loadingPhotos && !data.photoURLs.isEmpty,
                                      leftOff: takesOnePhoto && onlyPhoto == CardPhotoPick.none,
                                      main: leadPhoto, loaded: Set(images.keys))
    }

    /// Slot 1 holds a photo that hasn't downloaded (the cover, after a failed download). Share
    /// waits, since the card would draw the next photo as Main.
    private var mainIsWaiting: Bool {
        !loadingPhotos && ShareCardMain.mainIsWaiting(main: leadPhoto, loaded: Set(images.keys))
    }

    /// The cover is one of the night's photos but hasn't downloaded.
    private var coverMissing: String? {
        guard !loadingPhotos, let cover = data.coverURL, nightURLs.contains(cover), images[cover] == nil else { return nil }
        return cover
    }

    private var coverRetryTaskID: String { "\(coverMissing ?? "")|\(coverRetryTaps)" }

    /// Tries the missing cover again (soon at first, then every 10 s) until it comes or the
    /// editor closes. A "Try again" tap restarts this with a try straight away.
    @MainActor
    private func keepLoadingCover() async {
        guard let cover = coverMissing else { return }
        var attempt = 0
        if coverRetryTaps > 0, await loadCover(cover, freshLink: true) { return }
        while !Task.isCancelled, images[cover] == nil {
            let delay = ShareCardMain.coverRetryDelay(attempt: attempt)
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if Task.isCancelled { return }
            // Twice on its own link, then on a freshly signed one: a link that has expired never
            // works again, however often it's tried.
            if await loadCover(cover, freshLink: attempt >= 2) { return }
            attempt += 1
        }
    }

    /// One try at the cover. True once it's here; it then shows in slot 1 (unless the person has
    /// since moved it) and Share comes back on.
    @MainActor
    private func loadCover(_ cover: String, freshLink: Bool) async -> Bool {
        retryingCover = true
        var link = cover
        if freshLink {
            let api = SupabaseAPI.shared
            if let fresh = await api.resolveNightPhotoURLs([cover])[cover] {
                link = fresh
            } else if SignedLinkRefresh.isResignable(cover, base: api.base) {
                // Storage won't sign it: its old link isn't tried either.
                retryingCover = false
                return images[cover] != nil
            }
        }
        // Kept under the link the card knows it by.
        let image = await downloadCardPhoto(link)
        retryingCover = false
        guard let image else { return images[cover] != nil }
        images[cover] = image
        failedURLs.remove(cover)
        return true
    }

    /// Over the preview while slot 1 waits for its photo: says so, with Try again. Making another
    /// photo Main (☆ Main or the arrows) shares without it; that's the person's own choice.
    private var waitingForMainNote: some View {
        VStack(spacing: 8) {
            Text(leadPhoto == data.coverURL
                 ? "The night's cover photo didn't load yet. It stays the main photo, and Share waits for it."
                 : "The main photo didn't load yet. Share waits for it.")
                .font(Theme.caption)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if retryingCover {
                ProgressView().tint(Theme.accent)
            } else {
                Button { coverRetryTaps += 1 } label: {
                    Text("Try again")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.accent)
                        .minTapTarget()
                }
                .buttonStyle(.plain)
            }
            waitingWayOut
                .font(Theme.caption)
                .foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 24)
    }

    private var waitingWayOut: Text {
        if takesOnePhoto { return Text(ShareCardMain.wayOut(hasOthers: !images.isEmpty)) }
        return Text("Or tap ") + Text(Image(systemName: "star"))
            + Text(" on another photo on the card to use that one.")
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
            if takesOnePhoto {
                onlyPhoto = .photo(key)
            } else if !picks.add(key) {
                offCard += 1
            }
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

    /// The card at 1080x1920. The main photo's background is made first if Share came before the
    /// preview's had finished; the render itself blurs nothing.
    @MainActor
    private func renderCard() -> UIImage? {
        if takesOnePhoto {
            return StoryCardView.render(data: data, photo: leadPhoto.flatMap { images[$0] }, prints: smallPrints)
        }
        var background = backdrop
        if background == nil, let key = picks.main, let photo = images[key] {
            background = NightBackdrop.make(from: photo)
            if let background { backdrops[key] = background }
        }
        if let moment = skyMoment {
            return NightSkyCardView.render(data: data, moment: moment, photo: picks.main.flatMap { images[$0] })
        }
        return ShareCardView.render(data: data, images: images, picked: picks.ids, backdrop: background)
    }

    private func exportAndShare() {
        FaceliftHaptics.answer()
        if let shared = SharedImage(renderCard()) {
            sharing = shared
        } else {
            ErrorReporter.shared.report(message: "Share card render returned no image", source: "share_card.render")
            status = "Couldn't build the card. Try again."
        }
    }
}

/// Carries an image into and out of a detached task. UIImage is immutable once made.
/// Internal, not private: the profile's #1 card (`HeroCardCache`) makes its backdrop the same way.
struct SendableImage: @unchecked Sendable {
    let image: UIImage?
}

// MARK: - Downloaded photos

/// Longest side, in pixels, kept for a downloaded night photo. It matches the size photos are
/// uploaded at and is more than any frame needs in the 3x export.
private let cardPhotoMaxPixels: CGFloat = 1600

/// Downloads one night photo for the card, shrunk while decoding: the picker draws every night
/// photo, so a big original shouldn't sit in memory at full size. Nil if it didn't come.
func downloadCardPhoto(_ url: String) async -> UIImage? {
    guard let u = URL(string: url),
          let d = try? await PhotoLoader.data(u) else { return nil }
    return downsampledImage(d, maxPixels: cardPhotoMaxPixels)
}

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

/// Which photos are on the share card, in order. A plain value with no UI so the rules can be tested
/// on their own: at most `cap` photos, no photo twice, the first is the main photo, and the card
/// shows them in the order of `ids`.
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

    /// The main photo: slot 1. The card draws it as the big polaroid and takes its background
    /// from it.
    var main: String? { ids.first }

    /// Moves `id` to slot 1, making it the main photo. The others keep their order behind it.
    /// Nothing happens if it isn't on the card.
    mutating func makeMain(_ id: String) {
        guard let i = ids.firstIndex(of: id) else { return }
        move(from: i, to: 0)
    }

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
    ///
    /// `main` (the night's cover), when it's one of `photos`, takes slot 1 and the rest follow.
    static func starting(with photos: [(id: String, stop: Int?)], cap: Int, main: String? = nil) -> CardPicks {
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
        if let main, photos.contains(where: { $0.id == main }) { picks.add(main) }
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

/// The stop name under a share-editor photo tile: up to two lines in the tile's width, sized by
/// `ShareCardEditor.tileCaptionPointSize`.
struct TileCaption: View {
    let text: String
    /// The strip's other captions: they all share one size.
    var others: [String] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Text(text)
            .font(.system(size: ShareCardEditor.tileCaptionPointSize(text, beside: others, at: typeSize),
                          weight: .medium))
            .foregroundColor(Theme.textSecondary)
            .lineLimit(2)
            .allowsTightening(true)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: ShareCardEditor.tileWidth, alignment: .leading)
    }
}

extension ShareCardEditor {
    /// The photos the card opens with when they're all on the phone (a night just logged): the cover
    /// first, then the others spread across the stops.
    static func startingPicks(_ data: ShareCardData) -> [String] {
        startingPicks(urls: data.photoURLs, loaded: Set(data.localImages.keys), stops: data.photoStops,
                      cover: data.coverURL, cap: ShareCardView.maxPhotos).ids
    }
}
