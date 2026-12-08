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
    case grid = "Grid"
    case hero = "Hero"
    case stack = "Stack"
    var id: String { rawValue }
}

enum CardTheme: String, CaseIterable, Identifiable {
    case light = "Light"
    case dark = "Dark"
    var id: String { rawValue }

    var bg: Color { self == .light ? Theme.paper : Theme.ink }
    var ink: Color { self == .light ? Theme.ink : .white }
    var muted: Color { self == .light ? Theme.muted : Color(hex: "B9AEB4") }
    var accent: Color { Theme.rose }
    var chipBg: Color { self == .light ? .white : Color.white.opacity(0.10) }
    var chipBorder: Color { self == .light ? Theme.line : Color.white.opacity(0.18) }
}

// MARK: - The rendered card (fixed 1080x1920-ish aspect for Stories)

struct ShareCardView: View {
    let data: ShareCardData
    let layout: CardLayout
    let theme: CardTheme
    /// Pre-fetched images keyed by URL (so the renderer is synchronous).
    let images: [String: UIImage]

    private var scoreBand: Band { bandForScore(data.score) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(data.dateLabel.uppercased())
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.muted)
                        .tracking(1.5)
                    Text(data.title)
                        .font(.system(size: 30, weight: .semibold, design: .serif))
                        .foregroundColor(theme.ink)
                        .lineLimit(2)
                    Text("with \(data.person)")
                        .font(.system(size: 15))
                        .foregroundColor(theme.muted)
                }
                Spacer()
                if let s = data.score {
                    VStack(spacing: 0) {
                        Text(String(format: "%.1f", s))
                            .font(.system(size: 44, weight: .semibold, design: .serif))
                            .foregroundColor(theme.accent)
                    }
                } else if let label = data.bandLabel {
                    Text(label)
                        .font(.system(size: 18, weight: .semibold, design: .serif))
                        .foregroundColor(theme.accent)
                }
            }
            .padding(.bottom, 18)

            collage
                .frame(maxWidth: .infinity)
                .frame(height: 360)
                .clipShape(RoundedRectangle(cornerRadius: 20))

            // Venue chips
            WrapHStack(spacing: 7) {
                ForEach(Array(data.venues.enumerated()), id: \.offset) { _, v in
                    HStack(spacing: 5) {
                        Image(systemName: v.category.icon).font(.system(size: 11))
                        Text(v.name).font(.system(size: 13, weight: .medium))
                    }
                    .foregroundColor(theme.ink)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(theme.chipBg)
                    .overlay(Capsule().stroke(theme.chipBorder, lineWidth: 1))
                    .clipShape(Capsule())
                }
            }
            .padding(.top, 16)

            Spacer(minLength: 16)

            // Lore wordmark
            HStack(spacing: 6) {
                Text("Lore")
                    .font(.system(size: 20, weight: .semibold, design: .serif))
                    .foregroundColor(theme.ink)
                Text("· your nights, ranked")
                    .font(.system(size: 12))
                    .foregroundColor(theme.muted)
                Spacer()
            }
        }
        .padding(28)
        .frame(width: 360, height: 640)   // 9:16 for Stories; rendered at 3x
        .background(theme.bg)
    }

    // MARK: Collage layouts

    @ViewBuilder
    private var collage: some View {
        let imgs = data.photoURLs.compactMap { images[$0] }
        if imgs.isEmpty {
            placeholderCollage
        } else {
            switch layout {
            case .grid:  gridCollage(imgs)
            case .hero:  heroCollage(imgs)
            case .stack: stackCollage(imgs)
            }
        }
    }

    private func tile(_ img: UIImage) -> some View {
        Image(uiImage: img).resizable().scaledToFill()
    }

    private func gridCollage(_ imgs: [UIImage]) -> some View {
        let four = Array(imgs.prefix(4))
        return GeometryReader { geo in
            let w = (geo.size.width - 4) / 2
            let h = (geo.size.height - 4) / 2
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    tile(four[0]).frame(width: w, height: h).clipped()
                    if four.count > 1 { tile(four[1]).frame(width: w, height: h).clipped() }
                    else { Theme.line.frame(width: w, height: h) }
                }
                HStack(spacing: 4) {
                    if four.count > 2 { tile(four[2]).frame(width: w, height: h).clipped() }
                    else { tile(four[0]).frame(width: w, height: h).clipped().opacity(0.6) }
                    if four.count > 3 { tile(four[3]).frame(width: w, height: h).clipped() }
                    else { tile(four[four.count > 1 ? 1 : 0]).frame(width: w, height: h).clipped().opacity(0.6) }
                }
            }
        }
    }

    private func heroCollage(_ imgs: [UIImage]) -> some View {
        GeometryReader { geo in
            let stripW = geo.size.width * 0.3
            HStack(spacing: 4) {
                tile(imgs[0])
                    .frame(width: geo.size.width - stripW - 4, height: geo.size.height)
                    .clipped()
                VStack(spacing: 4) {
                    ForEach(Array(imgs.dropFirst().prefix(3).enumerated()), id: \.offset) { _, im in
                        tile(im).frame(width: stripW, height: (geo.size.height - 8) / 3).clipped()
                    }
                    if imgs.count < 2 {
                        Theme.line.frame(width: stripW)
                    }
                }
            }
        }
    }

    private func stackCollage(_ imgs: [UIImage]) -> some View {
        GeometryReader { geo in
            ZStack {
                ForEach(Array(imgs.prefix(3).enumerated().reversed()), id: \.offset) { i, im in
                    tile(im)
                        .frame(width: geo.size.width * 0.72, height: geo.size.height * 0.82)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white, lineWidth: 4))
                        .rotationEffect(.degrees(Double(i - 1) * 7))
                        .offset(x: CGFloat(i - 1) * 26, y: CGFloat(i - 1) * 10)
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var placeholderCollage: some View {
        ZStack {
            theme.chipBg
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 34)).foregroundColor(theme.muted)
                Text("Add photos to your night")
                    .font(.system(size: 13)).foregroundColor(theme.muted)
            }
        }
    }
}
