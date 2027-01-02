import SwiftUI
import PhotosUI
import LoreCore

// Bar crawls (universe/bar-crawls, not in 1.1): the crawl's photo roll. One roll of everyone's
// photos, by bar in the route's order, each with whose it is.
//
// Its own plain grid and its own pager (`CrawlPhotoPager`): it opens nobody else's photo viewer.
// "Add yours" is the system's own photo picker (`PhotosPicker`), which asks for no permission:
// Lore only ever gets the photos that were picked. They're copied into the app's own folder
// (`CrawlPhotoFiles`) and nowhere else. Your own have "Take it back"; the host can hide one.

struct CrawlPhotoRollView: View {
    let content: CrawlRecapContent
    let files: CrawlPhotoFiles
    var working = false
    /// The photos that were picked, as the picker hands them over.
    let onAdd: ([PhotosPickerItem]) -> Void
    /// A photo was tapped: its id.
    let onOpen: (String) -> Void

    @State private var picked: [PhotosPickerItem] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Three across; two at the biggest text sizes, where a credit needs the room.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: typeSize.isAccessibilitySize ? 2 : 3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(CrawlRecapCopy.rollKicker).font(WeekType.mono(12.5)).foregroundColor(WeekDark.kicker)
                .accessibilityAddTraits(.isHeader)
            ForEach(content.sections) { section in
                header(section).padding(.top, 14)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(section.tiles) { tile in
                        Button { onOpen(tile.id) } label: {
                            CrawlPhotoTile(ref: tile.ref, files: files)
                                .aspectRatio(1, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(alignment: .bottomLeading) { credit(tile) }
                        }
                        .buttonStyle(WeekPressStyle(scale: 0.97))
                        .accessibilityLabel(tile.spoken)
                        .accessibilityHint(CrawlRecapCopy.photoHint)
                        .accessibilityIdentifier("crawl.roll.photo." + tile.id)
                    }
                }
                .padding(.top, 8)
            }
            if let empty = content.rollEmpty {
                Text(empty).scaledFont(size: 15.5).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if let add = content.add {
                PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").scaledFont(size: 14, weight: .bold).accessibilityHidden(true)
                        Text(working ? CrawlRecapCopy.adding : add).scaledFont(size: 15.5, weight: .semibold)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .frame(minHeight: 48)
                    .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .disabled(working).opacity(working ? 0.7 : 1)
                .accessibilityIdentifier("crawl.roll.add")
                .padding(.top, 14)
                .onChange(of: picked) { _, items in
                    guard !items.isEmpty else { return }
                    picked = []
                    onAdd(items)
                }
            } else if let full = content.rollFull {
                Text(full).scaledFont(size: 14).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            // Who'll see, before the first photo goes on.
            Text(content.whoSees).scaledFont(size: 13.5).foregroundColor(WeekDark.kicker)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The bar the photos are from: its pin and its name. "Along the way" has no pin.
    private func header(_ section: CrawlRecapContent.Section) -> some View {
        HStack(spacing: 10) {
            if let number = section.number { CrawlPinView(number: number, size: 24) }
            Text(section.title).scaledFont(size: 16, weight: .semibold).foregroundColor(WeekDark.text)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 28)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Whose it is, on the photo: a first name, or "Yours".
    private func credit(_ tile: CrawlRecapContent.Tile) -> some View {
        Text(tile.isMine ? CrawlRecapCopy.yours : tile.credit.components(separatedBy: " \u{00B7} ").first ?? tile.credit)
            .font(WeekType.mono(11.5, medium: true)).foregroundColor(.white)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color.black.opacity(0.55), in: Capsule())
            .padding(6)
            .accessibilityHidden(true)
    }
}

// MARK: - One photo

/// A photo from the roll: its file when it has one, or a drawn tile. The made-up world's photos
/// are names with no files, so screenshots and tests draw tiles and never a photograph.
struct CrawlPhotoTile: View {
    let ref: String
    let files: CrawlPhotoFiles
    /// How big it's drawn, in points, for how much of the file to read.
    var maxSide: CGFloat = 180
    /// Fills its frame (the grid), or fits inside it whole (the pager).
    var fills = true

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                if fills {
                    Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped()
                } else {
                    Image(uiImage: image).resizable().scaledToFit()
                }
            } else {
                CrawlDrawnTile(ref: ref)
            }
        }
        .task(id: ref) {
            guard CrawlPhotoFiles.isFile(ref) else { return }
            let files = self.files, side = maxSide
            image = await Task.detached(priority: .userInitiated) { files.image(for: ref, maxSide: side) }.value
        }
    }
}

/// A tile drawn from a photo's name: the same name is always the same tile.
struct CrawlDrawnTile: View {
    let ref: String

    private static let skies: [[Color]] = [
        [Color(red: 0.36, green: 0.19, blue: 0.42), Color(red: 0.93, green: 0.52, blue: 0.44)],
        [Color(red: 0.10, green: 0.16, blue: 0.36), Color(red: 0.42, green: 0.36, blue: 0.68)],
        [Color(red: 0.42, green: 0.16, blue: 0.20), Color(red: 0.96, green: 0.70, blue: 0.47)],
        [Color(red: 0.07, green: 0.24, blue: 0.27), Color(red: 0.35, green: 0.62, blue: 0.58)],
        [Color(red: 0.25, green: 0.13, blue: 0.11), Color(red: 0.80, green: 0.47, blue: 0.29)],
        [Color(red: 0.16, green: 0.12, blue: 0.30), Color(red: 0.86, green: 0.45, blue: 0.62)],
    ]
    private static let marks = ["wineglass", "music.note", "moon.stars", "sparkles", "building.2", "camera"]

    /// A number from the name that's the same on every launch (`hashValue` isn't).
    static func pick(_ ref: String) -> Int { ref.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } }

    var body: some View {
        let n = Self.pick(ref)
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: Self.skies[n % Self.skies.count], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: Self.marks[(n / 7) % Self.marks.count])
                    .font(.system(size: min(geo.size.width, geo.size.height) * 0.34, weight: .semibold))
                    .foregroundColor(.white.opacity(0.78))
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - The pager

/// The roll, one photo at a time: swipe between them, in the order the roll shows them. Under each,
/// whose it is and where. Your own has "Take it back"; the host has "Hide from the roll" on
/// someone else's. The roll's own: it isn't any other screen's photo viewer.
struct CrawlPhotoPager: View {
    let tiles: [CrawlRecapContent.Tile]
    let files: CrawlPhotoFiles
    @State var showing: String
    var working = false
    let onTakeBack: (String) -> Void
    let onHide: (String) -> Void
    let onClose: () -> Void

    @State private var asksToHide = false

    init(tiles: [CrawlRecapContent.Tile], files: CrawlPhotoFiles, start: String, working: Bool = false,
         onTakeBack: @escaping (String) -> Void, onHide: @escaping (String) -> Void, onClose: @escaping () -> Void) {
        self.tiles = tiles
        self.files = files
        _showing = State(initialValue: start)
        self.working = working
        self.onTakeBack = onTakeBack
        self.onHide = onHide
        self.onClose = onClose
    }

    private var current: CrawlRecapContent.Tile? { tiles.first { $0.id == showing } ?? tiles.first }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(action: onClose) { PlanSkyButton(systemImage: "xmark") }
                    .buttonStyle(WeekPressStyle(scale: 0.92)).accessibilityLabel(CrawlRecapCopy.close)
                    .accessibilityIdentifier("crawl.roll.close")
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 14)
            TabView(selection: $showing) {
                ForEach(tiles) { tile in
                    CrawlPhotoTile(ref: tile.ref, files: files, maxSide: 900, fills: false)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(tile.spoken)
                        .tag(tile.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if let tile = current { foot(tile) }
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .confirmationDialog(CrawlRecapCopy.hideTitle, isPresented: $asksToHide, titleVisibility: .visible) {
            Button(CrawlRecapCopy.hide, role: .destructive) { if let tile = current { onHide(tile.id) } }
            Button(CrawlRecapCopy.keep, role: .cancel) {}
        } message: {
            Text(CrawlRecapCopy.hideMessage)
        }
    }

    private func foot(_ tile: CrawlRecapContent.Tile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tile.credit).scaledFont(size: 16, weight: .semibold).foregroundColor(WeekDark.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(tile.spoken)
            if let note = tile.note {
                Text(note).scaledFont(size: 14).foregroundColor(WeekDark.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            if tile.isMine {
                WeekPill(title: CrawlRecapCopy.takeBack, fill: Color.white.opacity(0.14), ink: .white) { onTakeBack(tile.id) }
                    .padding(.top, 14)
                    .accessibilityIdentifier("crawl.roll.takeBack")
            } else if tile.canHide {
                WeekPill(title: CrawlRecapCopy.hide, fill: Color.white.opacity(0.14), ink: .white) { asksToHide = true }
                    .padding(.top, 14)
                    .accessibilityIdentifier("crawl.roll.hide")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 24).padding(.top, 6).padding(.bottom, 22)
        .disabled(working).opacity(working ? 0.7 : 1)
    }
}
