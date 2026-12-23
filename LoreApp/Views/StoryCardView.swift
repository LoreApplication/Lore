import SwiftUI
import UIKit
import LoreCore

/// The share card (Dec 23): the night's photo, full screen, with its name, the route as a thin line,
/// the stops and a small "lore." at the bottom. No score, rank, date or people. The rules (what it
/// says, how the name fits, the route's shape, the scrim) are LoreCore's `StoryCardSpec` and
/// `StoryCardContent`. An exported image, so its type and colours are fixed. Nothing here needs the
/// network.
struct StoryCardView: View {
    let data: ShareCardData
    /// The photo, already on the phone. Nil (or an empty image) draws the night sky.
    let photo: UIImage?

    private static let size = ShareCardCanvas.size
    private static let ink = skyInk(StoryCardSpec.ink)

    private var picture: UIImage? {
        guard let photo, photo.size.width > 0, photo.size.height > 0 else { return nil }
        return photo
    }

    var body: some View {
        let content = data.storyContent
        ZStack(alignment: .bottom) {
            if let picture {
                Self.fullScreen(picture)
            } else {
                StoryCardSky()
            }
            VStack(spacing: 0) {
                LinearGradient(stops: Self.fadeStops(veil), startPoint: .top, endPoint: .bottom)
                    .frame(height: CGFloat(StoryCardSpec.fadeHeight))
                words(content)
                    .background(LinearGradient(colors: [veil.opacity(StoryCardSpec.scrimTop),
                                                        veil.opacity(StoryCardSpec.scrimBottom)],
                                               startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .bottom)
        .clipped()
        // `.clipped()` cuts what's seen, not what takes taps: a wide photo reaches past the card and
        // would take them from the buttons around it (`ShareCardCanvas`, #385).
        .allowsHitTesting(ShareCardCanvas.takesTaps)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(content.spoken)
    }

    /// The scrim's colour: near black on a photo, the sky's own ground without one.
    private var veil: Color { picture == nil ? skyInk(NightSkyInk.base) : CardInk.shade }

    private static func fadeStops(_ color: Color) -> [Gradient.Stop] {
        StoryCardSpec.fade.map { Gradient.Stop(color: color.opacity($0.opacity), location: CGFloat($0.location)) }
    }

    /// The photo filling the card, cropped a little above its middle, where faces usually are.
    private static func fullScreen(_ image: UIImage) -> some View {
        let crop = PolaroidSpec.cropRect(imageSize: image.size, box: size, anchorY: 0.4)
        return Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: crop.width, height: crop.height)
            .offset(x: crop.minX, y: crop.minY)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
    }

    // MARK: The words

    private func words(_ content: StoryCardContent) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if content.route.count > 1 {
                StoryRouteLine(points: content.route).padding(.bottom, 16)
            }
            name(content.title)
            HStack(alignment: .bottom, spacing: 16) {
                Text(content.stopLines.joined(separator: "\n"))
                    .font(NightSkyType.mono(CGFloat(StoryCardSpec.stopsPoints)))
                    .lineSpacing(2)
                    .lineLimit(StoryCardStops.maxLines)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(LoreWordmark.imageName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(height: CGFloat(StoryCardSpec.wordmarkHeight))
            }
            .padding(.top, 12)
        }
        .foregroundStyle(Self.ink)
        .frame(width: CGFloat(StoryCardSpec.width), alignment: .leading)
        .padding(.horizontal, CGFloat(StoryCardSpec.edge))
        .padding(.top, 6)
        .padding(.bottom, CGFloat(StoryCardSpec.safeInset) + 4)
    }

    /// The name, one line at a time: the lines are already broken to fit, and set closer than the
    /// font's own spacing.
    private func name(_ title: String) -> some View {
        let fitted = Self.fittedTitle(title)
        let size = CGFloat(fitted.size)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(fitted.lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(NightSkyType.title(size))
                    .tracking(-0.015 * size)
                    .fixedSize()
                    .frame(height: size * CGFloat(StoryCardSpec.titleLine))
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 6, y: 1)
    }

    /// The name measured in the card's own font.
    static func fittedTitle(_ title: String) -> StoryCardTitle {
        let font = UIFont(name: Facelift.FontName.serifSemiBoldItalic, size: 100)
            ?? UIFont.systemFont(ofSize: 100, weight: .semibold)
        return StoryCardTitle(title) { text in
            Double((text as NSString).size(withAttributes: [.font: font]).width) / 100
        }
    }

    // MARK: Export

    /// The card as a 1080x1920 image.
    @MainActor
    static func render(data: ShareCardData, photo: UIImage?) -> UIImage? {
        let renderer = ImageRenderer(content: StoryCardView(data: data, photo: photo))
        renderer.scale = 3
        return renderer.uiImage
    }
}

/// The route: a hairline in Lore's pastels through one dot a stop.
struct StoryRouteLine: View {
    let points: [CGPoint]

    private var height: CGFloat { points.map { $0.y }.max() ?? 0 }

    var body: some View {
        let dot = CGFloat(StoryCardSpec.dot)
        ZStack(alignment: .topLeading) {
            Self.path(points)
                .stroke(LinearGradient(colors: StoryCardSpec.line.map(skyInk), startPoint: .leading, endPoint: .trailing),
                        style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                Circle()
                    .frame(width: dot, height: dot)
                    .offset(x: point.x - dot / 2, y: point.y - dot / 2)
            }
        }
        .frame(width: CGFloat(StoryCardSpec.width), height: height, alignment: .topLeading)
    }

    /// A gentle curve through every point.
    static func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        let pull: CGFloat = 1.0 / 7.0
        for i in 0..<(points.count - 1) {
            let before = points[max(0, i - 1)], from = points[i]
            let to = points[i + 1], after = points[min(points.count - 1, i + 2)]
            let c1 = CGPoint(x: from.x + (to.x - before.x) * pull, y: from.y + (to.y - before.y) * pull)
            let c2 = CGPoint(x: to.x - (after.x - from.x) * pull, y: to.y - (after.y - from.y) * pull)
            path.addCurve(to: to, control1: c1, control2: c2)
        }
        return path
    }
}

/// The card with no photo: the app's dark sky with its pink, peach and lilac glowing in it, and the
/// star trails from first run and the tabs, held still.
private struct StoryCardSky: View {
    private static let trails = StarTrailsSpec.trails()
    private static let pole = UnitPoint(x: 0.5, y: 0.3)

    var body: some View {
        ZStack {
            skyInk(NightSkyInk.base)
            glow(LN.g3, 0.44, at: UnitPoint(x: 0.85, y: 0.04))
            glow(LN.g1, 0.38, at: UnitPoint(x: 0.05, y: 0.4))
            glow(LN.g2, 0.27, at: UnitPoint(x: 0.95, y: 0.58))
            Canvas { context, size in Self.drawTrails(context, size: size) }
        }
        .frame(width: ShareCardCanvas.size.width, height: ShareCardCanvas.size.height)
        .clipped()
    }

    private static func drawTrails(_ context: GraphicsContext, size: CGSize) {
        let center = CGPoint(x: size.width * pole.x, y: size.height * pole.y)
        let dx = size.width - center.x, dy = size.height - center.y
        let reach = (dx * dx + dy * dy).squareRoot()
        let pastels: [Color] = [LN.g1, LN.g2, LN.g3]
        for (i, trail) in trails.enumerated() {
            let tinted = i % 4 == 0
            let color: Color = tinted ? pastels[(i / 4) % pastels.count] : skyInk(StoryCardSpec.ink)
            let ink = color.opacity(trail.brightness * (tinted ? 1.0 : 0.75))
            let head = trail.start + StarTrailsSpec.stillArc * trail.share
            let radius = CGFloat(trail.radius) * reach
            var arc = Path()
            arc.addArc(center: center, radius: radius, startAngle: .degrees(trail.start), endAngle: .degrees(head),
                       clockwise: false)
            context.stroke(arc, with: .color(ink), style: StrokeStyle(lineWidth: CGFloat(trail.width), lineCap: .round))
            let angle = head * Double.pi / 180
            let x = center.x + radius * CGFloat(cos(angle)), y = center.y + radius * CGFloat(sin(angle))
            let r = CGFloat(trail.width) * 0.95
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), with: .color(ink))
        }
    }

    private func glow(_ color: Color, _ opacity: Double, at center: UnitPoint) -> some View {
        RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: center,
                       startRadius: 0, endRadius: 270)
    }
}

extension ShareCardData {
    /// What the photo card says and draws. A private stop isn't on it at all.
    var storyContent: StoryCardContent {
        let stops = venues.indices.map { i -> StoryCardStop in
            let place = venuePlaces.indices.contains(i) ? venuePlaces[i] : nil
            return StoryCardStop(name: venues[i].name, latitude: place?.latitude, longitude: place?.longitude,
                                 isPrivate: privateStops.contains(i))
        }
        return StoryCardContent(title: title, stops: stops)
    }

    /// The card with someone's place kept off it, whatever its style: the stop is "A private place"
    /// with no spot, and the photo card leaves it out. `subtypes` are the stops', in `venues` order.
    func hidingPrivatePlaces(_ subtypes: [String?]) -> ShareCardData {
        var out = self
        for i in venues.indices where subtypes.indices.contains(i) && PrivatePlace.isPrivate(subtype: subtypes[i]) {
            out.venues[i].name = privatePlaceLabel(area: nil)
            if out.venuePlaces.indices.contains(i) { out.venuePlaces[i] = nil }
            out.privateStops.insert(i)
        }
        return out
    }
}

#if DEBUG
/// `story-card…`: the share card full size, made-up data. `story-card` (a dark photo, the walk's
/// real shape), `-bright` (a white photo), `-none` (no photo), `-many` and `-long`. The card is one
/// image, the same in Light and Dark mode.
struct StoryCardShotScreen: View {
    static let screens = ["story-card", "story-card-bright", "story-card-none", "story-card-many", "story-card-long"]
    let name: String

    var body: some View {
        GeometryReader { geo in
            let scale = min(geo.size.width / ShareCardCanvas.size.width, geo.size.height / ShareCardCanvas.size.height)
            StoryCardView(data: Self.data(name), photo: Self.photo(name))
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black.ignoresSafeArea())
    }

    static func data(_ name: String) -> ShareCardData {
        var title = "WV Holiday Bar Crawl"
        var names = ["Dante", "Smalls", "Bar Pisellino", "Employees Only"]
        var places: [NightSkyPlace?] = [NightSkyPlace(latitude: 40.7289, longitude: -74.0016),
                                        NightSkyPlace(latitude: 40.7344, longitude: -74.0027),
                                        NightSkyPlace(latitude: 40.7330, longitude: -74.0033),
                                        NightSkyPlace(latitude: 40.7335, longitude: -74.0061)]
        if name == "story-card-many" {
            title = "Ade's 30th"
            names += ["Katana Kitten", "Little Branch", "The Up & Up", "Joe's Pub", "Bar Goto"]
            places = []
        } else if name == "story-card-long" {
            title = "The night we started at Dante and somehow ended up on a rooftop until the sun came up"
        }
        var data = ShareCardData(title: title, person: "Sam and Ava", score: 9.1, dateLabel: "Dec 19, 2026",
                                 venues: names.map { (name: $0, category: Category.drinks, timeMinutes: Int?.none) },
                                 photoURLs: [], nightDate: "2026-12-19")
        data.venuePlaces = places
        return data
    }

    static func photo(_ name: String) -> UIImage? {
        if name == "story-card-none" { return nil }
        if name == "story-card-bright" { return whitePhoto }
        return ProfileShots.photos["neon"].flatMap(URL.init(string:)).flatMap { UIImage(contentsOfFile: $0.path) }
    }

    /// The hardest photo for the words: snow, all but white.
    private static var whitePhoto: UIImage {
        let size = CGSize(width: 540, height: 960)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.93, alpha: 1).setFill()
            for i in 0..<9 {
                context.cgContext.fillEllipse(in: CGRect(x: CGFloat(i) * 53, y: CGFloat(i) * 104, width: 150, height: 150))
            }
        }
    }
}
#endif
