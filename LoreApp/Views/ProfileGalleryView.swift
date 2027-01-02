import SwiftUI
import LoreCore

// Profile v2 (behind `LaunchFlags.profileV2`): the Gallery tab, Launch 1.1 Option A. Every photo
// from the nights shown on the profile, newest night first, as one tight grid of squares under
// small month labels ("december 2026 · 14 photos"). A tap opens the photo full screen, where the
// night's name and date sit under it with "See the night", which opens that photo's night.
//
// Only photos the viewer can already see (`profileGallery` of the nights on the profile). The
// rules and the words are LoreCore's `GalleryLayout` (GalleryRevampTests).

struct ProfileGalleryView: View {
    /// From `profileGallery`: newest night first, each URL once.
    let photos: [GalleryPhoto]
    let isOwn: Bool
    /// Opens a photo's night.
    let onOpen: (GalleryPhoto) -> Void
    /// Your own empty Gallery: "Log a night" under its line. Nil on someone else's.
    var onLogNight: (() -> Void)? = nil
    /// The profile's nights are still on their way: quiet squares instead of the empty line.
    var loading: Bool = false

    /// The photo open full screen: its place in the grid's order.
    @State private var opened: PhotoPage? = nil
    /// "See the night" in the viewer: the night opens once the viewer has closed.
    @State private var pendingNight: GalleryPhoto? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(photos: [GalleryPhoto], isOwn: Bool, onOpen: @escaping (GalleryPhoto) -> Void,
         onLogNight: (() -> Void)? = nil, loading: Bool = false) {
        self.photos = photos
        self.isOwn = isOwn
        self.onOpen = onOpen
        self.onLogNight = onLogNight
        self.loading = loading
    }

    private var columns: Int { GalleryLayout.columns(accessibilitySize: typeSize.isAccessibilitySize) }
    /// The photos are simply there, with no fade: Reduce Motion, or a screenshot or a test run
    /// (`MotionEnv.still`), so a picture never catches a tile midway.
    private var still: Bool { reduceMotion || MotionEnv.still }

    var body: some View {
        content
            .fullScreenCover(item: $opened, onDismiss: openPendingNight) { page in
                GalleryViewer(photos: GalleryLayout.flattened(GalleryLayout.sections(photos)),
                              startIndex: page.index, onOpenNight: seeNight)
            }
    }

    @ViewBuilder private var content: some View {
        let sections = GalleryLayout.sections(photos)
        if !sections.isEmpty {
            grid(sections)
        } else if loading {
            GalleryLoadingGrid(columns: columns)
        } else if isOwn, let onLogNight {
            EmptyStateBlock(copy: EmptyStates.profileGallery, screen: .gallery, onLogNight: onLogNight)
        } else {
            emptyLine
        }
    }

    private var emptyLine: some View {
        ScreenEmpty(screen: .gallery,
                    line: isOwn ? "Photos from your nights show up here." : "Photos from their nights show up here.",
                    padding: Theme.spaceXL)
    }

    // MARK: The grid

    private func grid(_ sections: [GallerySection]) -> some View {
        let labels = GalleryLayout.showsSectionLabels(sections)
        return VStack(alignment: .leading, spacing: Facelift.Space.lg) {
            summaryLine(sections)
            ForEach(sections) { section in
                GalleryMonth(section: section, showsLabel: labels, columns: columns,
                             reduceMotion: still, onTap: openPhoto, onOpenNight: onOpen)
            }
        }
    }

    /// "128 photos from 42 nights", in the labels' mono.
    private func summaryLine(_ sections: [GallerySection]) -> some View {
        let shown = GalleryLayout.flattened(sections)
        let nights = Set(shown.map(\.nightId)).count
        return Text(ProfileV2Copy.galleryLine(photos: shown.count, nights: nights))
            .font(FaceliftSectionLabel.font).foregroundColor(Facelift.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .padding(.horizontal, GalleryMetrics.labelEdge)
            // Leaving the Gallery lets its tiles rise in again next time.
            .riseInScope("gallery")
    }

    // MARK: Opening

    /// A tile tapped: a light tap (the mockup's "open"), then the photo full screen.
    private func openPhoto(_ photo: GalleryPhoto) {
        FaceliftHaptics.play(.open)
        let shown = GalleryLayout.flattened(GalleryLayout.sections(photos))
        opened = PhotoPage(index: GalleryLayout.startIndex(of: photo, in: shown))
    }

    /// "See the night": close the viewer first, so the night's sheet has a screen to open on.
    private func seeNight(_ photo: GalleryPhoto) {
        // Opening a night: light (the mockup's tag).
        FaceliftHaptics.play(.open)
        pendingNight = photo
        opened = nil
    }

    private func openPendingNight() {
        guard let photo = pendingNight else { return }
        pendingNight = nil
        onOpen(photo)
    }
}

/// The grid's sizes, in points (LoreCore's `GalleryLayout`).
private enum GalleryMetrics {
    static let spacing = CGFloat(GalleryLayout.spacing)
    /// The grid's distance from the screen's edge: the night cards' 6 pt.
    static let edge = CGFloat(GalleryLayout.screenEdge)
    /// The labels line up with the text inside a night card: 24 pt from the screen's edge.
    static let labelEdge = CGFloat(SpruceCard.screenEdge + SpruceCard.inset + SpruceCard.textInset)
    static let radius = CGFloat(GalleryLayout.cornerRadius)

    static var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    static func gridItems(_ columns: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: spacing), count: max(1, columns))
    }
}

// MARK: - A month

/// One month of photos: "december 2026" with its count, then its squares.
private struct GalleryMonth: View {
    let section: GallerySection
    let showsLabel: Bool
    let columns: Int
    let reduceMotion: Bool
    let onTap: (GalleryPhoto) -> Void
    let onOpenNight: (GalleryPhoto) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Facelift.Space.sm) {
            if showsLabel { label }
            tiles
        }
    }

    private var label: some View {
        FaceliftSectionLabel(title: section.title, trailing: section.countLabel, onSky: true)
            .padding(.horizontal, GalleryMetrics.labelEdge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(section.spoken)
            .accessibilityAddTraits(.isHeader)
    }

    private var tiles: some View {
        LazyVGrid(columns: GalleryMetrics.gridItems(columns), spacing: GalleryMetrics.spacing) {
            ForEach(section.photos) { photo in
                tile(photo)
            }
        }
        .padding(.horizontal, GalleryMetrics.edge)
    }

    private func tile(_ photo: GalleryPhoto) -> some View {
        Button { onTap(photo) } label: {
            GalleryTile(url: photo.url, reduceMotion: reduceMotion)
        }
        // A tile dips under a finger, and the tiles on screen rise in as the Gallery opens.
        .buttonStyle(.pressResponse)
        .riseIn(0, scope: "gallery")
        .accessibilityLabel(GalleryLayout.spokenLabel(photo))
        .accessibilityHint("Opens the photo")
        .contextMenu { nightMenu(photo) }
    }

    /// A long press goes straight to the night.
    @ViewBuilder private func nightMenu(_ photo: GalleryPhoto) -> some View {
        if GalleryLayout.showsNightLink(photo) {
            Button { onOpenNight(photo) } label: {
                Label(GalleryLayout.nightLinkTitle, systemImage: "moon.stars")
            }
        }
    }
}

/// One square: the photo filling it, fading in over a quiet fill; the fill alone while it loads
/// or if it can't.
private struct GalleryTile: View {
    let url: String
    let reduceMotion: Bool
    /// Two across instead of three: too large for a small copy.
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Facelift.Colors.fill
            .aspectRatio(1, contentMode: .fit)
            .overlay { photo }
            .clipShape(GalleryMetrics.tileShape)
            .contentShape(GalleryMetrics.tileShape)
    }

    @ViewBuilder private var photo: some View {
        if let u = URL(string: url) {
            CachedImage(url: u, tile: typeSize.isAccessibilitySize ? nil : 150, transaction: Transaction(animation: reduceMotion ? nil : Facelift.Motion.quick)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    // A night photo link that ran out: the screen signs its photos again.
                    Color.clear.onAppear { SignedPhotoFailure.report(url) }
                default:
                    Color.clear
                }
            }
        }
    }
}

/// While the nights load: three rows of quiet squares, where the photos will be.
private struct GalleryLoadingGrid: View {
    let columns: Int

    var body: some View {
        LazyVGrid(columns: GalleryMetrics.gridItems(columns), spacing: GalleryMetrics.spacing) {
            ForEach(0..<GalleryLayout.placeholderCount(columns: columns), id: \.self) { _ in
                GalleryMetrics.tileShape
                    .fill(Facelift.Colors.fill)
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .padding(.horizontal, GalleryMetrics.edge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading photos")
    }
}

// MARK: - The viewer

/// The gallery full screen: swipe through every photo; the night's name and date under it, and
/// "See the night". A tap on the photo hides the words and brings them back (never with
/// VoiceOver on, so Close is always there).
private struct GalleryViewer: View {
    let photos: [GalleryPhoto]
    let onOpenNight: (GalleryPhoto) -> Void

    @State private var index: Int
    @State private var chromeShown = true
    /// Pulled down, on its way to closing.
    @State private var pull = PhotoPull()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize

    init(photos: [GalleryPhoto], startIndex: Int, onOpenNight: @escaping (GalleryPhoto) -> Void) {
        self.photos = photos
        self.onOpenNight = onOpenNight
        _index = State(initialValue: GalleryLayout.clampedIndex(startIndex, count: photos.count))
    }

    private var current: GalleryPhoto? {
        photos.indices.contains(index) ? photos[index] : nil
    }

    var body: some View {
        ZStack {
            Color.black.opacity(pull.backdrop).ignoresSafeArea()
            pager.pulled(pull)
            if chromeShown || voiceOver {
                chrome.opacity(pull.words).transition(.opacity)
            }
        }
        .environment(\.colorScheme, .dark)
        // The words stay readable without covering the photo.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityAction(.escape) { dismiss() }
        .swipeDownClosesPhotos($pull)
        // A photo link signed again, or a photo gone: stay on the photo you were on.
        .onChange(of: photos.map(\.url)) { old, new in
            index = photoPagerIndex(following: old, at: index, in: new)
        }
    }

    /// One light tick for each photo swiped to.
    private var swiped: Binding<Int> {
        Binding(get: { index }, set: { new in
            if new != index { FaceliftHaptics.selection() }
            index = new
        })
    }

    private var pager: some View {
        TabView(selection: swiped) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { i, photo in
                page(i, photo)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea()
    }

    private func page(_ i: Int, _ photo: GalleryPhoto) -> some View {
        GalleryViewerPage(photo: photo, loads: GalleryLayout.loadsPage(i, current: index),
                          spoken: GalleryLayout.spokenLabel(photo), reduceMotion: reduceMotion || MotionEnv.still)
            .onTapGesture { toggleChrome() }
            .tag(i)
    }

    private func toggleChrome() {
        guard !voiceOver else { return }
        withAnimation(Facelift.Motion.crossfade) { chromeShown.toggle() }
    }

    // MARK: The words over the photo

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 0)
            captionBar
        }
    }

    private var topBar: some View {
        HStack(spacing: Facelift.Space.sm) {
            counter
            Spacer(minLength: Facelift.Space.sm)
            closeButton
        }
        .padding(.horizontal, Facelift.Space.lg)
        .padding(.top, Facelift.Space.sm)
        .padding(.bottom, Facelift.Space.xl)
        .background(alignment: .top) { GalleryViewerShade(edge: .top) }
    }

    @ViewBuilder private var counter: some View {
        if let position = GalleryLayout.position(index: index, count: photos.count) {
            Text(position)
                .font(Facelift.Fonts.labelStrong)
                .foregroundColor(Theme.onScrim)
                .accessibilityLabel("Photo \(position)")
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            FaceliftCircle(symbol: "xmark", glass: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }

    @ViewBuilder private var captionBar: some View {
        if let photo = current, let caption = GalleryLayout.caption(at: index, in: photos) {
            captionRow(photo, caption)
                .padding(.horizontal, Facelift.Space.lg)
                .padding(.top, Facelift.Space.xxl)
                .padding(.bottom, Facelift.Space.md)
                .background(alignment: .bottom) { GalleryViewerShade(edge: .bottom) }
        }
    }

    /// The night's name and date, with "See the night" beside them; under them at the
    /// accessibility text sizes.
    private func captionRow(_ photo: GalleryPhoto, _ caption: GalleryCaption) -> some View {
        let row = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Facelift.Space.md))
            : AnyLayout(HStackLayout(alignment: .bottom, spacing: Facelift.Space.md))
        return row {
            GalleryCaptionText(caption: caption)
            if GalleryLayout.showsNightLink(photo) {
                nightLink(photo)
            }
        }
    }

    private func nightLink(_ photo: GalleryPhoto) -> some View {
        Button { onOpenNight(photo) } label: {
            HStack(spacing: 6) {
                Text(GalleryLayout.nightLinkTitle).lineLimit(1)
                Image(systemName: "arrow.up.right").accessibilityHidden(true)
            }
            .fixedSize()
        }
        .buttonStyle(.gradientPill)
        .accessibilityLabel(GalleryLayout.nightLinkTitle)
        .accessibilityHint("Opens the night this photo is from")
    }
}

/// "WV Holiday Bar Crawl" over "Sat, Dec 12, 2026 · 2 of 5", in white on the photo's shade.
private struct GalleryCaptionText: View {
    let caption: GalleryCaption

    static let titleFont = Facelift.Fonts.card(20, relativeTo: .title3)

    var body: some View {
        VStack(alignment: .leading, spacing: Facelift.Space.xs) {
            Text(caption.title)
                .font(Self.titleFont)
                .foregroundColor(Theme.onScrim)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if !caption.detail.isEmpty {
                Text(caption.detail)
                    .font(Facelift.Fonts.label)
                    .foregroundColor(Theme.onScrim.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption.spoken)
    }
}

/// A soft black shade behind the viewer's words, so they read over any photo. It runs under the
/// status bar at the top and the home indicator at the bottom.
private struct GalleryViewerShade: View {
    let edge: VerticalEdge

    var body: some View {
        LinearGradient(colors: [Color.black.opacity(0.72), Color.black.opacity(0)],
                       startPoint: edge == .top ? .top : .bottom,
                       endPoint: edge == .top ? .bottom : .top)
            .ignoresSafeArea(edges: edge == .top ? .top : .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One page: the whole photo, fitted. Only the page on screen and its neighbours load theirs.
private struct GalleryViewerPage: View {
    let photo: GalleryPhoto
    let loads: Bool
    let spoken: String
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            // The black is the viewer's, so it stays put when the photo is pulled.
            Color.clear
            image
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isImage)
    }

    @ViewBuilder private var image: some View {
        if loads, let url = URL(string: photo.url) {
            CachedImage(url: url, transaction: Transaction(animation: reduceMotion ? nil : Facelift.Motion.quick)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    PhotoPagerView.couldNotLoad
                        // A link that ran out: the screen behind signs its photos again.
                        .onAppear { SignedPhotoFailure.report(photo.url) }
                default:
                    LineLoader()
                }
            }
        }
    }
}
