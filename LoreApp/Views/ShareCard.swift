import SwiftUI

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
    /// Shown instead of the number while night scores are still locked (score is nil then).
    var bandLabel: String? = nil
}

enum CardLayout: String, CaseIterable, Identifiable {
    case scatter = "Scatter"
    case stack   = "Stack"
    case column  = "Column"
    var id: String { rawValue }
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

    var body: some View {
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
                    ZStack {
                        theme.chipBg
                        Image(systemName: category.icon)
                            .font(.system(size: 26))
                            .foregroundColor(theme.muted)
                    }
                }
            }
            .frame(width: size.width - 24, height: size.height - 24)
            .clipped()
            .padding(12)

            // Name label (its own little torn strip) — a Maps link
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
    let layout: CardLayout
    let theme: CardTheme
    /// Pre-fetched images keyed by URL (so the renderer is synchronous).
    let images: [String: UIImage]

    // Collage box size inside the card padding.
    private let box = CGSize(width: 304, height: 404)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, 14)

            collage
                .frame(width: box.width, height: box.height)

            Spacer(minLength: 10)

            wordmark
        }
        .padding(28)
        .frame(width: 360, height: 640)
        .background(theme.bg)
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
                Text("with \(data.person)")
                    .font(.system(size: 14))
                    .foregroundColor(theme.muted)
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

    private var imgs: [UIImage] { data.photoURLs.compactMap { images[$0] } }

    private func placements(_ count: Int) -> [Placement] {
        let all: [Placement]
        switch layout {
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
        let photos = imgs
        let n = min(max(photos.count, photos.isEmpty ? 1 : photos.count), 4)
        let spots = placements(n)
        ZStack {
            // Decorative stickers behind the photos
            decoration

            ForEach(Array(spots.enumerated()), id: \.offset) { i, p in
                let venue = i < data.venues.count ? data.venues[i] : (name: "Add a stop", category: Category.dinner)
                TornPhoto(
                    image: photos.isEmpty ? nil : photos[i % photos.count],
                    name: venue.name,
                    category: venue.category,
                    theme: theme,
                    seed: i * 101 + 17,
                    size: CGSize(width: p.w, height: p.h)
                )
                .rotationEffect(.degrees(p.rot))
                .position(x: p.x, y: p.y)
            }

            if photos.isEmpty {
                Text("Add photos to your night")
                    .font(.system(size: 12.5))
                    .foregroundColor(theme.muted)
                    .position(x: box.width / 2, y: box.height - 8)
            }
        }
        .frame(width: box.width, height: box.height)
        .clipped()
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
