import SwiftUI
import LoreCore

// MARK: - Card data

/// Everything the share card needs, decoupled from FeedPost / Evening so it can
/// be built from either the user's own nights or a feed post.
struct ShareCardData {
    let title: String
    let person: String
    let score: Double?
    let dateLabel: String
    let venues: [(name: String, category: Category)]
    let photoURLs: [String]
    /// The stop each photo in `photoURLs` was taken at, as an index into `venues`. Night-level
    /// photos (and every photo while `night_photos.stop_id` is missing) aren't in here.
    var photoStops: [String: Int] = [:]
    /// Shown instead of the number while night scores are still locked (score is nil then).
    var bandLabel: String? = nil
    /// The night's lore line and its byline ("— Ben · 2:14 AM"), shown as a quote on the card.
    var loreLine: String? = nil
    var loreLineByline: String? = nil
}

extension ShareCardData {
    /// The card with a night's lore line on it, written by `author` (a username). Nil `line`
    /// leaves the card as it is.
    func withLoreLine(_ line: String?, author: String, writtenAt: Date?, nightDate: String) -> ShareCardData {
        guard let line = line.flatMap(LoreLine.saved) else { return self }
        var out = self
        out.loreLine = line
        out.loreLineByline = LoreLine.byline(name: author, writtenAt: writtenAt, nightDate: nightDate)
        return out
    }
}

enum CardTheme: String, CaseIterable, Identifiable {
    case light = "Light"
    case dark  = "Dark"
    var id: String { rawValue }

    var bg: Color { self == .light ? Color(hex: "FCF8F5") : Color(hex: "211A1E") }
    var ink: Color { self == .light ? Color(hex: "1C151A") : .white }
    var muted: Color { self == .light ? Color(hex: "8A7C82") : Color(hex: "C4B8BE") }
    var accent: Color { Color(hex: "C2185B") }
    var chipBg: Color { self == .light ? Color(hex: "ECE4DC") : Color.white.opacity(0.10) }
    /// Color of the torn-paper frame around each photo.
    var frame: Color { self == .light ? .white : Color(hex: "F3EEE9") }
    /// Color of the little name label strip.
    var label: Color { self == .light ? Color(hex: "FFF8E7") : Color(hex: "FBF3E2") }
}

// MARK: - Maps link

/// A Google Maps search link for a venue name. Tappable in the live SwiftUI
/// card; in an exported image it renders as styled text (images can't carry links).
func mapsURL(_ name: String) -> URL {
    let q = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
    return URL(string: "https://www.google.com/maps/search/?api=1&query=\(q)")
        ?? URL(string: "https://maps.google.com")!
}

// MARK: - Torn paper shape

/// A rectangle whose edges are jagged, like a torn piece of paper. The jitter is
/// deterministic per `seed`, so the same tile tears the same way every render.
struct TornRect: Shape {
    var seed: Int
    var jitter: CGFloat = 4
    var step: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(seed &* 2_654_435_761)) | 1)
        func j() -> CGFloat { CGFloat(rng.nextUnit() * 2 - 1) * jitter }

        var pts: [CGPoint] = []
        var x = rect.minX
        while x < rect.maxX { pts.append(CGPoint(x: x, y: rect.minY + j())); x += step }
        var y = rect.minY
        while y < rect.maxY { pts.append(CGPoint(x: rect.maxX + j(), y: y)); y += step }
        x = rect.maxX
        while x > rect.minX { pts.append(CGPoint(x: x, y: rect.maxY + j())); x -= step }
        y = rect.maxY
        while y > rect.minY { pts.append(CGPoint(x: rect.minX + j(), y: y)); y -= step }

        var p = Path()
        if let first = pts.first {
            p.move(to: first)
            for pt in pts.dropFirst() { p.addLine(to: pt) }
            p.closeSubpath()
        }
        return p
    }
}

/// Tiny deterministic PRNG (xorshift64) so torn edges are stable across renders.
struct SeededRNG {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    /// A Double in [0, 1).
    mutating func nextUnit() -> Double { Double(next() >> 11) * (1.0 / 9_007_199_254_740_992.0) }
}

// MARK: - A single torn photo with its name label

private struct TornPhoto: View {
    let image: UIImage?
    let name: String
    let category: Category
    let theme: CardTheme
    let seed: Int
    let size: CGSize
    /// The collage draws every photo first and then every label in a second pass, so a photo
    /// never covers the caption of the photo under it. `.photo` is the paper and picture only,
    /// `.label` is the name strip only (same frame, so it lands in the same place).
    var part: Part = .both

    enum Part: Hashable { case both, photo, label }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if part != .label { photoLayer }
            if part != .photo { labelLayer }
        }
        .frame(width: size.width, height: size.height)
    }

    @ViewBuilder
    private var photoLayer: some View {
        ZStack(alignment: .bottomLeading) {
            // White torn paper backing + shadow
            TornRect(seed: seed)
                .fill(theme.frame)
                .shadow(color: .black.opacity(0.22), radius: 9, x: 0, y: 5)

            // The photo, inset inside the paper
            Group {
                if let img = image {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    // No photo picked: an empty slot, not a stand-in photo. The paper is light in
                    // both themes, so the slot uses the light theme's colors.
                    ZStack {
                        CardTheme.light.chipBg
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(CardTheme.light.muted.opacity(0.55),
                                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                            .padding(8)
                        VStack(spacing: 8) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 28))
                            Text("No photos picked")
                                .font(.system(size: 13, weight: .semibold, design: .serif))
                        }
                        .foregroundColor(CardTheme.light.muted)
                    }
                }
            }
            .frame(width: size.width - 24, height: size.height - 24)
            .clipped()
            .padding(12)
        }
        .frame(width: size.width, height: size.height)
    }

    // Name label (its own little torn strip) — a Maps link
    @ViewBuilder
    private var labelLayer: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
            Link(destination: mapsURL(name)) {
                HStack(spacing: 4) {
                    Image(systemName: category.icon).font(.system(size: 9.5, weight: .bold))
                    Text(name)
                        .font(.system(size: 12.5, weight: .bold, design: .serif))
                        .lineLimit(1)
                }
                .foregroundColor(Color(hex: "1C151A"))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(TornRect(seed: seed &+ 7, jitter: 2.2, step: 8).fill(theme.label))
                .shadow(color: .black.opacity(0.14), radius: 3, x: 0, y: 2)
            }
            .offset(x: 8, y: 10)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Where each torn photo sits (center position within the collage box + rotation).
private struct Placement { let x: CGFloat; let y: CGFloat; let rot: Double; let w: CGFloat; let h: CGFloat }

// MARK: - The rendered card (9:16 for Stories, rendered at 3x)

struct ShareCardView: View {
    let data: ShareCardData
    let theme: CardTheme
    /// Pre-fetched images (so the renderer is synchronous): night photos keyed by URL, photos
    /// from the library by a local key.
    let images: [String: UIImage]
    /// The photos picked for the card, in collage order, as keys into `images`. nil puts the
    /// loaded `data.photoURLs` on the card in their own order, as before photos could be picked.
    var picked: [String]? = nil

    /// Each layout has four torn frames, so the card holds at most this many photos.
    static let maxPhotos = CardLayout.maxPhotos

    // Collage box size inside the card padding.
    private let box = CGSize(width: 304, height: 404)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 14)

            // With a lore line the collage gives up some height for the quote, scaled so every
            // frame still fits.
            collage
                .frame(width: box.width, height: box.height)
                .scaleEffect(collageScale, anchor: .top)
                .frame(width: box.width, height: box.height * collageScale)

            if let line = data.loreLine {
                loreQuote(line)
                    .padding(.top, 10)
            }

            Spacer(minLength: 10)

            wordmark
        }
        .padding(28)
        .frame(width: 360, height: 640)
        .background(theme.bg)
    }

    /// How much of its height the collage keeps: all of it without a lore line.
    private var collageScale: CGFloat { data.loreLine == nil ? 1 : 0.78 }

    /// The lore line as the card's quote: italic serif, two lines at most, then its byline.
    private func loreQuote(_ line: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LoreLine.quoted(line))
                .font(.system(size: 16, weight: .medium, design: .serif)).italic()
                .foregroundColor(theme.ink)
                .lineLimit(3)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
            if let byline = data.loreLineByline {
                Text(byline)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(theme.muted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text(data.dateLabel.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.6)
                    .foregroundColor(theme.accent)
                Text(data.title)
                    .font(.system(size: 28, weight: .bold, design: .serif))
                    .foregroundColor(theme.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = withLine(data.person) {
                    Text(line)
                        .font(.system(size: 14))
                        .foregroundColor(theme.muted)
                }
            }
            Spacer(minLength: 8)
            if let s = data.score {
                Text(String(format: "%.1f", s))
                    .font(.system(size: 42, weight: .bold, design: .serif))
                    .foregroundColor(theme.accent)
            } else if let label = data.bandLabel {
                Text(label)
                    .font(.system(size: 16, weight: .semibold, design: .serif))
                    .foregroundColor(theme.accent)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 88, alignment: .trailing)
            }
        }
    }

    // MARK: Collage

    /// The photos on the card in collage order (at most `maxPhotos`), each with its stop when
    /// known. A key whose image isn't loaded is skipped.
    private var shown: [(image: UIImage, stop: Int?)] {
        let keys = picked ?? data.photoURLs
        var out: [(image: UIImage, stop: Int?)] = []
        for key in keys where out.count < Self.maxPhotos {
            if let image = images[key] { out.append((image: image, stop: data.photoStops[key])) }
        }
        return out
    }

    /// The stop named on frame `i`: the photo's own stop when it has one, otherwise the stop at
    /// that position (the card's original rule).
    private func frameVenue(_ i: Int, stop: Int?) -> (name: String, category: Category) {
        if let stop = stop, data.venues.indices.contains(stop) { return data.venues[stop] }
        return i < data.venues.count ? data.venues[i] : (name: "Add a stop", category: Category.dinner)
    }

    /// The frames for `count` photos, in the layout the card picks for that many
    /// (`CardLayout.forPhotoCount`).
    private func placements(_ count: Int) -> [Placement] {
        let all: [Placement]
        switch CardLayout.forPhotoCount(count) {
        case .scatter:
            all = [
                Placement(x: 98,  y: 118, rot: -6, w: 168, h: 186),
                Placement(x: 212, y: 150, rot:  5, w: 160, h: 200),
                Placement(x: 92,  y: 300, rot: -4, w: 164, h: 182),
                Placement(x: 216, y: 312, rot:  7, w: 156, h: 176),
            ]
        case .stack:
            all = [
                Placement(x: 152, y: 150, rot: -8, w: 210, h: 220),
                Placement(x: 152, y: 200, rot:  2, w: 210, h: 220),
                Placement(x: 152, y: 250, rot:  9, w: 210, h: 220),
                Placement(x: 152, y: 300, rot: -3, w: 210, h: 220),
            ]
        case .column:
            all = [
                Placement(x: 120, y: 92,  rot: -4, w: 190, h: 150),
                Placement(x: 190, y: 210, rot:  4, w: 190, h: 150),
                Placement(x: 120, y: 328, rot: -3, w: 190, h: 150),
                Placement(x: 200, y: 360, rot:  6, w: 150, h: 130),
            ]
        }
        return Array(all.prefix(max(count, 1)))
    }

    @ViewBuilder
    private var collage: some View {
        let photos = shown
        ZStack {
            // Decorative stickers behind the photos
            decoration

            if photos.isEmpty {
                emptyFrame
            } else {
                // One frame per photo, in the order picked; a photo is never repeated.
                // Photos first, then every caption on top, so no photo covers another's caption.
                ForEach([TornPhoto.Part.photo, .label], id: \.self) { part in
                    ForEach(Array(placements(photos.count).enumerated()), id: \.offset) { i, p in
                        let venue = frameVenue(i, stop: photos[i].stop)
                        TornPhoto(
                            image: photos[i].image,
                            name: venue.name,
                            category: venue.category,
                            theme: theme,
                            seed: i * 101 + 17,
                            size: CGSize(width: p.w, height: p.h),
                            part: part
                        )
                        .rotationEffect(.degrees(p.rot))
                        .position(x: p.x, y: p.y)
                    }
                }
            }
        }
        .frame(width: box.width, height: box.height)
        .clipped()
    }

    /// Nothing picked: one empty torn frame in the middle (still labeled with the first stop),
    /// instead of a stand-in photo.
    private var emptyFrame: some View {
        let venue = frameVenue(0, stop: nil)
        return TornPhoto(image: nil, name: venue.name, category: venue.category, theme: theme,
                         seed: 17, size: CGSize(width: 220, height: 250))
            .rotationEffect(.degrees(-3))
            .position(x: box.width / 2, y: box.height / 2 - 6)
    }

    private var decoration: some View {
        ZStack {
            Image(systemName: "heart.fill")
                .font(.system(size: 30))
                .foregroundColor(theme.accent.opacity(0.9))
                .rotationEffect(.degrees(-12))
                .position(x: box.width - 26, y: 40)
            Image(systemName: "sparkle")
                .font(.system(size: 20))
                .foregroundColor(Color(hex: "C98A2E"))
                .position(x: 24, y: box.height - 40)
            Image(systemName: "sparkle")
                .font(.system(size: 13))
                .foregroundColor(theme.accent.opacity(0.8))
                .position(x: box.width - 40, y: box.height - 24)
        }
    }

    // MARK: Wordmark (brand lockup)

    private var wordmark: some View {
        HStack(spacing: 9) {
            HStack(spacing: 5) {
                Text("Lore")
                    .font(.system(size: 22, weight: .heavy, design: .serif))
                    .italic()
                    .foregroundColor(.white)
                Image(systemName: "heart.fill")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.92))
            }
            .padding(.horizontal, 13).padding(.vertical, 7)
            .background(theme.accent)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .rotationEffect(.degrees(-3))
            .shadow(color: theme.accent.opacity(0.3), radius: 6, y: 3)

            Text("your nights, ranked")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(theme.muted)
            Spacer()
        }
        .padding(.leading, 2)
    }
}
