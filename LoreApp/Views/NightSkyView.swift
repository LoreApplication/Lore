import SwiftUI
import UIKit
import LoreCore

// The sky over your night: the real sky over the night's last stop, drawn only behind its words,
// never on its photo. The maths and the picture's geometry are LoreCore's (NightSkyAstronomy,
// NightSkyScene); this file draws them. Mockup: night-sky (V4 "the print", card C1).
//
// `NightSkyView(place:time:)` is the sky on its own, for any screen that wants it behind a name
// (the log-night reveal can use it). `NightSkyPanel` puts it behind a block of words and dims it
// behind each one marked `.onNightSky()`.

/// A fixed sky ink (0xRRGGBB). The sky is the same dark night in light and dark mode.
func skyInk(_ hex: UInt32) -> Color {
    Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
          blue: Double(hex & 0xFF) / 255)
}

/// Which part of the sky a `NightSkyView` draws. All of it in one picture when nothing moves; in
/// parts when the stars drift (`NightSkyLiveBackdrop`), so the words' pockets stay with the words.
enum NightSkyLayer {
    /// The whole sky, with the words' pockets: what every still sky is.
    case all
    /// The ground only: the gradient and the horizon's glow.
    case ground
    /// The lines, stars, planets and moon only, on nothing, with no pockets.
    case stars
    /// The soft dark pocket over each word only.
    case shade
}

/// The real sky at a place and time, aimed so its hero (the Moon, else the brightest planet) sits
/// at `slot`. Decoration only: hidden from VoiceOver and taps go through it. Nothing moves here;
/// `NightSkyLiveBackdrop` is what lets the stars drift.
struct NightSkyView: View {
    let sky: NightSkySnapshot
    var slot: NightSkySlot = NightSkyVariant.current.slot
    /// The words on the sky, in this view's points: the sky is dimmed behind each.
    var pockets: [NightSkyPocket] = []
    var layer: NightSkyLayer = .all
    /// How big the Moon is drawn, when it's up: the share card's is larger.
    var moonRadius: Double = NightSkyScene.moonRadius

    init(place: NightSkyPlace, time: Date, slot: NightSkySlot = NightSkyVariant.current.slot,
         pockets: [NightSkyPocket] = []) {
        self.sky = NightSkySnapshot(place: place, time: time)
        self.slot = slot
        self.pockets = pockets
    }

    init(sky: NightSkySnapshot, slot: NightSkySlot, pockets: [NightSkyPocket] = [], layer: NightSkyLayer = .all,
         moonRadius: Double = NightSkyScene.moonRadius) {
        self.sky = sky
        self.slot = slot
        self.pockets = pockets
        self.layer = layer
        self.moonRadius = moonRadius
    }

    var body: some View {
        Canvas { context, size in
            let scene = NightSkyScene(sky: sky, width: Double(size.width), height: Double(size.height), slot: slot,
                                      moonRadius: moonRadius)
            NightSkyPainter.paint(&context, size: size, scene: scene, pockets: pockets, layer: layer)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Draws a `NightSkyScene`, as the mockup's SVG does: the sky's gradient, the horizon's glow, then
/// the lines, halos, stars, planets and moon (cut away behind the words), then a soft shade over
/// each word's pocket.
enum NightSkyPainter {
    static func paint(_ context: inout GraphicsContext, size: CGSize, scene: NightSkyScene, pockets: [NightSkyPocket],
                      layer: NightSkyLayer = .all) {
        switch layer {
        case .all:
            paintGround(&context, size: size, scene: scene)
            paintStars(&context, scene: scene, cut: pockets)
            paintShade(&context, pockets: pockets)
        case .ground:
            paintGround(&context, size: size, scene: scene)
        case .stars:
            paintStars(&context, scene: scene, cut: [])
        case .shade:
            paintShade(&context, pockets: pockets)
        }
    }

    /// The sky's gradient about the zenith and the horizon's glow.
    private static func paintGround(_ context: inout GraphicsContext, size: CGSize, scene: NightSkyScene) {
        let rect = CGRect(origin: .zero, size: size)
        context.fill(Path(rect), with: .color(skyInk(NightSkyInk.base)))
        let z = CGPoint(x: scene.zenith.x, y: scene.zenith.y)
        let r = CGFloat(scene.horizonRadius)
        let gradient = Gradient(stops: NightSkyInk.gradient.map { Gradient.Stop(color: skyInk($0.0), location: $0.1) })
        context.fill(Path(rect), with: .radialGradient(gradient, center: z, startRadius: 0, endRadius: r))

        // The horizon, where it crosses the block: a soft pastel city glow along it.
        var horizon = context
        horizon.opacity = NightSkyInk.horizonOpacity
        horizon.addFilter(.blur(radius: NightSkyInk.horizonBlur))
        horizon.stroke(Path(ellipseIn: CGRect(x: z.x - r, y: z.y - r, width: r * 2, height: r * 2)),
                       with: .linearGradient(Gradient(colors: NightSkyInk.horizon.map(skyInk)),
                                             startPoint: CGPoint(x: z.x - r, y: z.y),
                                             endPoint: CGPoint(x: z.x + r, y: z.y)),
                       lineWidth: NightSkyInk.horizonWidth)
    }

    /// The lines, halos, stars, planets and moon, taken away behind each of `cut`.
    private static func paintStars(_ context: inout GraphicsContext, scene: NightSkyScene, cut pockets: [NightSkyPocket]) {
        context.drawLayer { layer in
            let lineInk = skyInk(NightSkyInk.line)
            for line in scene.lines {
                var p = Path()
                p.move(to: CGPoint(x: line.from.x, y: line.from.y))
                p.addLine(to: CGPoint(x: line.to.x, y: line.to.y))
                layer.stroke(p, with: .color(lineInk.opacity(line.opacity)),
                             style: StrokeStyle(lineWidth: line.width, lineCap: .round))
            }
            for disc in scene.halos + scene.dots { draw(disc, in: &layer) }
            if let moon = scene.moon { draw(moon, in: &layer) }

            // Behind every word, most of the stars, lines and moon are taken away.
            guard !pockets.isEmpty else { return }
            var cut = layer
            cut.blendMode = .destinationOut
            cut.addFilter(.blur(radius: NightSkyInk.pocketBlur))
            for pocket in pockets {
                cut.fill(roundedBox(pocket, pad: NightSkyInk.pocketCutPad),
                         with: .color(.black.opacity(NightSkyInk.pocketCut)))
            }
        }
    }

    /// A soft dark pocket over each word.
    private static func paintShade(_ context: inout GraphicsContext, pockets: [NightSkyPocket]) {
        var shade = context
        shade.addFilter(.blur(radius: NightSkyInk.pocketBlur))
        for pocket in pockets {
            shade.fill(roundedBox(pocket, pad: NightSkyInk.pocketShadePad), with: .color(.black.opacity(NightSkyInk.pocketShade)))
        }
    }

    /// What `paintStars` takes away behind the words, as a mask: solid everywhere, mostly clear
    /// behind each word. Laid over drifting stars it keeps the pockets where the words are.
    static func paintCutMask(_ context: inout GraphicsContext, size: CGSize, pockets: [NightSkyPocket]) {
        context.drawLayer { layer in
            layer.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            guard !pockets.isEmpty else { return }
            var cut = layer
            cut.blendMode = .destinationOut
            cut.addFilter(.blur(radius: NightSkyInk.pocketBlur))
            for pocket in pockets {
                cut.fill(roundedBox(pocket, pad: NightSkyInk.pocketCutPad),
                         with: .color(.black.opacity(NightSkyInk.pocketCut)))
            }
        }
    }

    static func roundedBox(_ pocket: NightSkyPocket, pad: Double) -> Path {
        let b = pocket.box(pad: pad)
        let rect = CGRect(x: b.x, y: b.y, width: b.width, height: b.height)
        let radius = min(CGFloat(b.radius), rect.height / 2, rect.width / 2)
        return Path(roundedRect: rect, cornerRadius: radius, style: .circular)
    }

    private static func draw(_ disc: NightSkyScene.Disc, in layer: inout GraphicsContext) {
        let c = CGPoint(x: disc.center.x, y: disc.center.y), r = CGFloat(disc.radius)
        let path = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        var g = layer
        g.opacity = disc.opacity
        switch disc.fill {
        case .solid(let hex):
            g.fill(path, with: .color(skyInk(hex)))
        case .soft:
            g.fill(path, with: .radialGradient(Gradient(stops: [
                .init(color: .white.opacity(0.42), location: 0),
                .init(color: .white.opacity(0.12), location: 0.25),
                .init(color: .white.opacity(0), location: 1),
            ]), center: c, startRadius: 0, endRadius: r))
        case .moonGlow:
            g.fill(path, with: .radialGradient(moonGlow, center: c, startRadius: 0, endRadius: r))
        case .moonCorona:
            g.fill(path, with: .radialGradient(moonCorona, center: c, startRadius: 0, endRadius: r))
        }
    }

    static let moonGlow = Gradient(stops: [
        .init(color: skyInk(0xFFE6D2).opacity(0.34), location: 0),
        .init(color: skyInk(0xFFCBA4).opacity(0.15), location: 0.22),
        .init(color: skyInk(0xF9A8C9).opacity(0.07), location: 0.55),
        .init(color: skyInk(0xCDB4F6).opacity(0), location: 1),
    ])
    static let moonCorona = Gradient(stops: [
        .init(color: skyInk(0xFFF1E4).opacity(0.45), location: 0.4),
        .init(color: skyInk(0xFFE6D2).opacity(0), location: 1),
    ])

    /// The Moon: its big glow, its corona, then the disc with its real phase, lit side toward the Sun.
    private static func draw(_ moon: NightSkyScene.Moon, in layer: inout GraphicsContext) {
        let c = CGPoint(x: moon.center.x, y: moon.center.y), mr = CGFloat(moon.radius)
        let glow = mr * 8, corona = mr * 2.2
        layer.fill(Path(ellipseIn: CGRect(x: c.x - glow, y: c.y - glow, width: glow * 2, height: glow * 2)),
                   with: .radialGradient(moonGlow, center: c, startRadius: 0, endRadius: glow))
        layer.fill(Path(ellipseIn: CGRect(x: c.x - corona, y: c.y - corona, width: corona * 2, height: corona * 2)),
                   with: .radialGradient(moonCorona, center: c, startRadius: 0, endRadius: corona))
        var disc = layer
        disc.translateBy(x: c.x, y: c.y)
        disc.rotate(by: .degrees(moon.limbAngle))
        disc.fill(Path(ellipseIn: CGRect(x: -mr, y: -mr, width: mr * 2, height: mr * 2)),
                  with: .color(skyInk(NightSkyInk.moonDark)))
        if let outline = NightSkyScene.moonLitOutline(radius: moon.radius, litFraction: moon.litFraction) {
            var lit = Path()
            lit.addLines(outline.map { CGPoint(x: $0.x, y: $0.y) })
            lit.closeSubpath()
            disc.fill(lit, with: .color(skyInk(NightSkyInk.moonLit)))
        }
    }
}

// MARK: - Words on the sky

/// One block of words on a `NightSkyPanel`, so the sky is dimmed behind it.
struct NightSkyTextMark {
    let bounds: Anchor<CGRect>
    /// The block's line height, to give each line its own pocket. Nil: one pocket.
    let lineHeight: CGFloat?
}

struct NightSkyTextKey: PreferenceKey {
    static let defaultValue: [NightSkyTextMark] = []
    static func reduce(value: inout [NightSkyTextMark], nextValue: () -> [NightSkyTextMark]) {
        value += nextValue()
    }
}

extension View {
    /// Marks words that sit on the sky: the sky is dimmed behind them and they get the mockup's
    /// soft shadow (0 1px 10px, 55%).
    /// The score's gradient has no shadow (`shadow: false`), as in the mockup.
    func onNightSky(lineHeight: CGFloat? = nil, shadow: Bool = true) -> some View {
        self
            .shadow(color: skyInk(NightSkyInk.textShadow).opacity(shadow ? NightSkyInk.textShadowOpacity : 0),
                    radius: 5, x: 0, y: 1)
            .anchorPreference(key: NightSkyTextKey.self, value: .bounds) {
                [NightSkyTextMark(bounds: $0, lineHeight: lineHeight)]
            }
    }
}

/// Content on the real sky: the sky fills the content's frame, aimed at `slot`, with a pocket
/// behind every word marked `.onNightSky()`. With a `drift` key (the night's id) the stars float
/// and turn a little behind the words; without one, and for the share card's image, they hold still.
struct NightSkyPanel<Content: View>: View {
    let sky: NightSkySnapshot
    let slot: NightSkySlot
    /// Live background drift: the key that starts this sky at its own point of the path. Nil: still.
    var drift: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        content
            .backgroundPreferenceValue(NightSkyTextKey.self) { marks in
                GeometryReader { geo in
                    NightSkyLiveBackdrop(sky: sky, slot: slot, pockets: Self.pockets(marks, in: geo),
                                     size: geo.size, drift: drift)
                }
            }
    }

    /// Each marked block of words as boxes in the panel's points, one per line when it gave its
    /// line height.
    private static func pockets(_ marks: [NightSkyTextMark], in geo: GeometryProxy) -> [NightSkyPocket] {
        marks.flatMap { mark -> [NightSkyPocket] in
            let r = geo[mark.bounds]
            let pocket = NightSkyPocket(x: Double(r.minX), y: Double(r.minY),
                                        width: Double(r.width), height: Double(r.height))
            guard let lh = mark.lineHeight, lh > 0 else { return [pocket] }
            return pocket.lines(max(1, Int((r.height / lh).rounded())))
        }
    }
}

// MARK: - Live background drift

/// The sky behind a panel's words. Still, it is one `NightSkyView`, exactly as before. Live
/// (Launch 1.1, item 10), the stars, lines and moon float a couple of points and turn a fraction
/// of a degree about the moon (`NightSkyDrift`), while the ground, the words' pockets and the
/// words themselves stay put. Reduce Motion and held-still screens (`MotionEnv.still`) are always
/// the still sky.
struct NightSkyLiveBackdrop: View {
    let sky: NightSkySnapshot
    let slot: NightSkySlot
    let pockets: [NightSkyPocket]
    let size: CGSize
    let drift: String?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride

    /// Whether this sky moves: only with a key, a real size, and motion allowed.
    static func isLive(drift: String?, size: CGSize, reduceMotion: Bool, still: Bool = MotionEnv.still) -> Bool {
        drift != nil && size.width > 0 && size.height > 0
            && NightSkyDrift.isLive(reduceMotion: reduceMotion, still: still)
    }

    var body: some View {
        if Self.isLive(drift: drift, size: size, reduceMotion: reduceOverride ?? systemReduceMotion) {
            NightSkyLiveLayers(sky: sky, slot: slot, pockets: pockets, size: size,
                               seed: NightSkyDrift.seed(drift ?? ""))
        } else {
            NightSkyView(sky: sky, slot: slot, pockets: pockets)
        }
    }
}

/// The sky in three layers: the ground (still), the stars drawn a little larger than the block
/// and moved by `NightSkyDriftMover` under a still mask of the words' pockets, then the pockets'
/// shade (still). Internal, not private, so tests can draw it.
struct NightSkyLiveLayers: View {
    let sky: NightSkySnapshot
    let slot: NightSkySlot
    let pockets: [NightSkyPocket]
    let size: CGSize
    let seed: Double
    /// One place on the path instead of the clock's: tests draw the sky at rest and at its
    /// furthest. Nil in the app.
    var fixed: NightSkyDriftState? = nil

    private var pivot: NightSkyPoint { slot.point(width: Double(size.width), height: Double(size.height)) }

    /// How much larger than the block the stars are drawn on every side.
    private var bleed: CGFloat {
        CGFloat(NightSkyDrift.overscan(width: Double(size.width), height: Double(size.height),
                                       pivotX: pivot.x, pivotY: pivot.y))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            NightSkyView(sky: sky, slot: slot, layer: .ground)
            stars
            NightSkyView(sky: sky, slot: slot, pockets: pockets, layer: .shade)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The same sky, `bleed` larger all round so no star pops in at an edge, turning about the moon.
    private var stars: some View {
        let b = bleed
        let wide = size.width + b * 2, tall = size.height + b * 2
        let p = pivot
        let anchor = UnitPoint(x: (CGFloat(p.x) + b) / wide, y: (CGFloat(p.y) + b) / tall)
        return NightSkyView(sky: sky, slot: NightSkySlot(x: p.x + Double(b), y: p.y + Double(b)), layer: .stars)
            .frame(width: wide, height: tall)
            .modifier(NightSkyDriftMover(seed: seed, anchor: anchor, fixed: fixed))
            .offset(x: -b, y: -b)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .mask { NightSkyPocketMask(pockets: pockets) }
    }
}

/// Moves what it's put on along `NightSkyDrift`'s path. A modifier, so the clock redraws only the
/// transform: the stars themselves are painted once.
private struct NightSkyDriftMover: ViewModifier {
    let seed: Double
    let anchor: UnitPoint
    let fixed: NightSkyDriftState?

    func body(content: Content) -> some View {
        if let fixed {
            moved(content, to: fixed)
        } else {
            TimelineView(.animation(minimumInterval: NightSkyDrift.frameInterval)) { context in
                moved(content, to: NightSkyDrift.state(at: context.date.timeIntervalSinceReferenceDate, seed: seed,
                                                       reduceMotion: false, still: false))
            }
        }
    }

    private func moved(_ content: Content, to state: NightSkyDriftState) -> some View {
        content
            .rotationEffect(.degrees(state.degrees), anchor: anchor)
            .offset(x: CGFloat(state.dx), y: CGFloat(state.dy))
    }
}

/// Solid, and mostly clear behind each word: the stars' mask while they drift.
private struct NightSkyPocketMask: View {
    let pockets: [NightSkyPocket]

    var body: some View {
        Canvas { context, size in
            NightSkyPainter.paintCutMask(&context, size: size, pockets: pockets)
        }
    }
}

/// A night's sky, worked out once: a feed of cards asks for the same few skies on every redraw.
enum NightSkyCache {
    private final class Entry {
        let sky: NightSkySnapshot
        init(_ sky: NightSkySnapshot) { self.sky = sky }
    }

    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 64
        return cache
    }()

    static func sky(_ moment: NightSkyMoment) -> NightSkySnapshot {
        let name = "\(moment.place.latitude),\(moment.place.longitude),\(moment.time.timeIntervalSinceReferenceDate)"
        let key = NSString(string: name)
        if let hit = cache.object(forKey: key) { return hit.sky }
        let sky = moment.sky
        cache.setObject(Entry(sky), forKey: key)
        return sky
    }
}

/// The score on the sky: the number in the pastel gradient, "your score" under it.
struct NightSkyScore: View {
    let text: String
    let caption: String?
    let size: CGFloat
    let captionSize: CGFloat
    var alignment: HorizontalAlignment = .leading
    /// V4 on the Feed sets these in Gelasio and DM Mono; nil keeps the system serif and mono.
    var font: Font? = nil
    var captionFont: Font? = nil

    static let gradient = LinearGradient(colors: NightSkyInk.score.map(skyInk),
                                         startPoint: UnitPoint(x: 0, y: 0.2), endPoint: UnitPoint(x: 1, y: 0.8))

    var body: some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(text)
                .font(font ?? .system(size: size, weight: .semibold, design: .serif))
                .tracking(-size * 0.02)
                .foregroundStyle(Self.gradient)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let caption {
                Text(caption)
                    .font(captionFont ?? .system(size: captionSize, design: .monospaced))
                    .foregroundColor(skyInk(NightSkyInk.date))
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - V4 on the Feed: the print and the words

/// V4's type on the sky, as the prototype sets it: the name in Gelasio semibold italic, the score
/// in Gelasio semibold, the date and captions in DM Mono (the system's serif and mono when a font
/// isn't in the bundle). Sizes are final points: the caller has already grown them with the text
/// size (`Theme.scaledSize`), so a line's height is known for its pocket.
enum NightSkyType {
    static func title(_ size: CGFloat) -> Font {
        let name = Facelift.FontName.serifSemiBoldItalic
        guard Facelift.FontName.isAvailable(name) else {
            return Font.system(size: size, weight: .semibold, design: .serif).italic()
        }
        return Font.custom(name, fixedSize: size)
    }

    /// One line of the name at `size`, for its pockets.
    static func titleLineHeight(_ size: CGFloat) -> CGFloat {
        if let font = UIFont(name: Facelift.FontName.serifSemiBoldItalic, size: size) { return font.lineHeight }
        return size * CGFloat(NightSkyV4Layout.pageTitleLine / NightSkyV4Layout.pageTitleSize)
    }

    static func score(_ size: CGFloat) -> Font {
        let name = Facelift.FontName.serifSemiBold
        guard Facelift.FontName.isAvailable(name) else {
            return Font.system(size: size, weight: .semibold, design: .serif)
        }
        return Font.custom(name, fixedSize: size)
    }

    static func mono(_ size: CGFloat) -> Font {
        let name = Facelift.FontName.mono
        guard Facelift.FontName.isAvailable(name) else { return Font.system(size: size, design: .monospaced) }
        return Font.custom(name, fixedSize: size)
    }

    /// The sky block's soft shadow in light mode, so it reads as an inset and not a hole
    /// (`0 14px 34px rgba(40,24,48,.2)`). None in dark mode.
    static func blockShadow(dark: Bool) -> Color {
        Color(red: 40 / 255, green: 24 / 255, blue: 48 / 255).opacity(dark ? 0 : 0.2)
    }
}

/// The photo as a print pinned to the night sky: its own rounded corners, a hairline of light
/// around it and a deep shadow under it. The sky is never drawn on it.
struct NightSkyPrint<Photo: View>: View {
    let radius: CGFloat
    var shadowRadius: CGFloat = 20
    var shadowY: CGFloat = 18
    @ViewBuilder let photo: Photo

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }

    var body: some View {
        Color.clear
            .aspectRatio(CGFloat(NightSkyV4Layout.printAspect), contentMode: .fit)
            .overlay { photo }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 1) }
            .contentShape(shape)
            .shadow(color: .black.opacity(0.45), radius: shadowRadius, x: 0, y: shadowY)
    }
}

/// The sky in words, for VoiceOver only: it follows the night's name.
struct NightSkySpokenLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 1))
            .foregroundColor(.clear)
            .frame(width: 1, height: 1)
            .clipped()
            .accessibilityLabel(text)
    }
}

/// The sizes V4's words take on the night page.
struct NightSkyV4WordsStyle {
    let titleSize: Double
    let scoreSize: Double

    static let page = NightSkyV4WordsStyle(titleSize: NightSkyV4Layout.pageTitleSize, scoreSize: NightSkyV4Layout.pageScoreSize)
}

/// V4's words on the sky, under the print: the date line in mono, the night's name in the serif
/// italic, then the score in the pastel gradient, a hairline, and whose night it was. Every size
/// grows with the text size; at accessibility sizes the score goes above the name's row.
struct NightSkyV4WordsView: View {
    let dateLine: String
    let title: String
    let score: NightSkyV4Score?
    let face: NightCardFace?
    /// Whose night it was. Empty when that isn't said: `with` is then the whole line.
    let who: String
    /// "with Sam and Ava".
    let with: String?
    /// Who a tap on the face and name opens.
    let ownerRef: FriendRef?
    /// "Sky over Smalls at 1:20 AM: waxing gibbous moon, Orion." Empty over the calm sky.
    let skySpoken: String
    let style: NightSkyV4WordsStyle
    /// For the lock by the date of your own Only me night.
    var nightId: String? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var faceBase: CGFloat = 28

    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            dateText
            titleText.padding(.top, 6)
            if score != nil || hasWho { scoreAndWho.padding(.top, 12) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var dateText: some View {
        if !dateLine.isEmpty {
            OnlyMeDated(nightId: nightId, color: skyInk(NightSkyInk.date)) { NightSkyV4DateText(line: dateLine) }
        }
    }

    private var titleText: some View {
        let size = Theme.scaledSize(CGFloat(style.titleSize), relativeTo: .title1, at: typeSize)
        return Text(title)
            .font(NightSkyType.title(size))
            .tracking(-size * 0.02)
            .foregroundColor(skyInk(NightSkyInk.title))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .onNightSky(lineHeight: NightSkyType.titleLineHeight(size))
            .accessibilityAddTraits(.isHeader)
            .overlay(alignment: .bottomLeading) {
                if !skySpoken.isEmpty { NightSkySpokenLine(text: skySpoken) }
            }
    }

    private var hasWho: Bool { !who.isEmpty || with?.isEmpty == false }

    private var scoreAndWho: some View {
        let row = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        return row {
            if let score {
                NightSkyV4ScoreView(score: score, size: style.scoreSize, divided: !large)
                    .layoutPriority(1)
            }
            whoLink
        }
    }

    @ViewBuilder private var whoLink: some View {
        if let ownerRef {
            ProfileLink(ref: ownerRef) { whoLabel }
        } else if hasWho {
            whoLabel
        }
    }

    private var whoLabel: some View {
        HStack(spacing: 10) {
            if let face {
                PastelFaceView(key: face.key, name: face.name, photoURL: face.photoURL,
                               size: min(faceBase * 34 / 28, 44))
                    // With nothing to tap, the words beside it already say the name.
                    .accessibilityHidden(ownerRef == nil)
            }
            whoWords
        }
        .frame(minHeight: Theme.minTarget, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// "maya with Sam and Ava": the name in the title's ink, the rest a step quieter.
    private var whoWords: some View {
        let size = Theme.scaledSize(CGFloat(NightSkyV4Layout.peopleSize), relativeTo: .subheadline, at: typeSize)
        return whoLine
            .font(.system(size: size))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .onNightSky()
    }

    private var whoLine: Text {
        // Nobody's night in particular: "With Maya, Leo and 1 other".
        if who.isEmpty { return Text(with ?? "").foregroundColor(skyInk(NightSkyInk.with)) }
        let name = Text(who).fontWeight(.semibold).foregroundColor(skyInk(NightSkyInk.title))
        guard let with, !with.isEmpty else { return name }
        return name + Text(" \(with)").foregroundColor(skyInk(NightSkyInk.with))
    }
}

/// "Sat, Dec 19 · West Village · 10h" in the mono. VoiceOver reads it without the dots.
private struct NightSkyV4DateText: View {
    let line: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let size = Theme.scaledSize(CGFloat(NightSkyV4Layout.dateSize), relativeTo: .caption1, at: typeSize)
        Text(line)
            .font(NightSkyType.mono(size))
            .foregroundColor(skyInk(NightSkyInk.date))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .onNightSky(lineHeight: size * CGFloat(NightSkyV4Layout.dateLine / NightSkyV4Layout.dateSize))
            .accessibilityLabel(NightSkyV4Words.spoken(line))
    }
}

/// The score in the pastel gradient over its caption, with the hairline after it when the name's
/// row sits beside it. A band's words ("Loved it") are set smaller than a number.
private struct NightSkyV4ScoreView: View {
    let score: NightSkyV4Score
    let size: Double
    let divided: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let points = Theme.scaledSize(CGFloat(score.isNumber ? size : size * 0.62), relativeTo: .title2, at: typeSize)
        let caption = Theme.scaledSize(CGFloat(NightSkyV4Layout.captionSize), relativeTo: .caption2, at: typeSize)
        NightSkyScore(text: score.text, caption: score.caption, size: points, captionSize: caption,
                      font: NightSkyType.score(points), captionFont: NightSkyType.mono(caption))
            .onNightSky(shadow: false)
            .padding(.trailing, divided ? 14 : 0)
            .overlay(alignment: .trailing) {
                Rectangle().fill(Color.white.opacity(divided ? 0.14 : 0)).frame(width: 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(score.spoken)
    }
}

/// The name is a header; on the Feed card it is also how VoiceOver opens the night.
struct NightSkyOpenTraits: ViewModifier {
    let onOpen: (() -> Void)?

    func body(content: Content) -> some View {
        if let onOpen {
            content
                .accessibilityAddTraits([.isHeader, .isButton])
                .accessibilityHint(NightSkyV4Words.openHint)
                .accessibilityAction { onOpen() }
        } else {
            content.accessibilityAddTraits(.isHeader)
        }
    }
}

/// A tap anywhere on the card's sky opens the night; the sky dips under the finger. Buttons on
/// the sky (the face and name, the photo count) keep their own taps.
struct NightSkyOpenTap: ViewModifier {
    let onOpen: (() -> Void)?

    func body(content: Content) -> some View {
        if let onOpen {
            content
                .onTapGesture(perform: onOpen)
                .pressDip()
        } else {
            content
        }
    }
}

// MARK: - Opening the card into the night

/// Marks the Feed card as where the night's page grows from (iOS 18 and later; earlier, the page
/// comes up as any full-screen cover does).
struct NightSkyZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

/// The night's page grows out of its card, and shrinks back into it, when `zooms`
/// (`NightSkyV4Expand.Style.zoom`: never with Reduce Motion or on a held-still screen).
struct NightSkyZoomDestination: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    let zooms: Bool

    func body(content: Content) -> some View {
        if zooms {
            if #available(iOS 18.0, *) {
                content.navigationTransition(.zoom(sourceID: id, in: namespace))
            } else {
                content
            }
        } else {
            content
        }
    }
}

/// A round glass button on the sky (the mockup's 44 pt circles, white at 12% over a blur).
struct NightSkyGlassButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) { NightSkyGlassCircle { label } }
            .buttonStyle(.plain)
    }
}

struct NightSkyGlassCircle<Label: View>: View {
    @ViewBuilder let label: Label

    var body: some View {
        label
            .foregroundColor(.white)
            .frame(width: Theme.minTarget, height: Theme.minTarget)
            .background(Color.white.opacity(0.12), in: Circle())
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .contentShape(Circle())
    }
}

// MARK: - The share card, C1

/// Share card C1: the photo on top, untouched, then the name, score, people and route on the
/// real sky over the last stop, with the moon low on the right and "sky over smalls · 1:20 am"
/// next to the wordmark. Laid out in the mockup's 306 x 544 points and scaled to the card's
/// 360 x 640 (rendered at 3x: 1080 x 1920).
struct NightSkyCardView: View {
    let data: ShareCardData
    let moment: NightSkyMoment
    /// The photo on the card (the Main pick), if any.
    let photo: UIImage?
    /// The editor's preview has the mockup's rounded corners; the exported image is square-cornered.
    var rounded: Bool = false

    static let design = CGSize(width: 306, height: 544)
    static var scale: CGFloat { ShareCardView.size.width / design.width }

    var body: some View {
        let sky = moment.sky
        NightSkyPanel(sky: sky, slot: NightSkyCardVariant.c1Slot) {
            ZStack(alignment: .topLeading) {
                Color.clear.frame(width: Self.design.width, height: Self.design.height)
                if let photo {
                    Color.clear
                        .frame(width: Self.design.width - 24, height: 262)
                        .overlay(Image(uiImage: photo).resizable().scaledToFill())
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .offset(x: 12, y: 12)
                }
                words
                    .frame(width: Self.design.width - 40, alignment: .leading)
                    .offset(x: 20, y: 290)
                footer
                    .frame(width: Self.design.width - 40)
                    .offset(x: 20, y: Self.design.height - 16 - 18)
            }
            .frame(width: Self.design.width, height: Self.design.height, alignment: .topLeading)
        }
        .frame(width: Self.design.width, height: Self.design.height)
        .clipShape(RoundedRectangle(cornerRadius: rounded ? 22 : 0, style: .continuous))
        .scaleEffect(Self.scale, anchor: .topLeading)
        .frame(width: ShareCardView.size.width, height: ShareCardView.size.height, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(sky))
    }

    private var stopTime: String { clockLabel(moment.minutes) }

    private func accessibilityText(_ sky: NightSkySnapshot) -> String {
        var parts = ["Share card: \(data.title)", data.dayLine]
        if case .number(let s) = data.scoreDisplay { parts.append("scored \(s)") }
        if let with = withLine(data.person) { parts.append(with) }
        return parts.joined(separator: ", ") + ". "
            + NightSkyWords.voiceOver(sky, stopName: moment.stopName, time: stopTime)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(NightSkyWords.cardDateLine(date: data.nightDate, area: data.area))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(skyInk(NightSkyInk.date))
                .lineLimit(1)
                .onNightSky()
            HStack(alignment: .top, spacing: 12) {
                Text(data.title)
                    .font(.system(size: 27, weight: .semibold, design: .serif)).italic()
                    .tracking(-0.54)
                    .foregroundColor(skyInk(NightSkyInk.title))
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                    .onNightSky(lineHeight: 31)
                    .frame(maxWidth: .infinity, alignment: .leading)
                score
            }
            .padding(.top, 4)
            if let who = withLine(data.person) {
                (Text("with ").foregroundColor(skyInk(NightSkyInk.cardWith))
                 + Text(String(who.dropFirst(5))).fontWeight(.semibold).foregroundColor(skyInk(NightSkyInk.title)))
                    .font(.system(size: 13))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .onNightSky()
                    .padding(.top, 8)
            }
            if let route = NightSkyWords.cardRoute(data.venues.map { (name: $0.name, minutes: $0.timeMinutes) }) {
                Text(route)
                    .font(.system(size: 12))
                    .foregroundColor(skyInk(NightSkyInk.route))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                    .onNightSky(lineHeight: 17)
                    .padding(.top, 5)
            }
        }
    }

    @ViewBuilder private var score: some View {
        switch data.scoreDisplay {
        case .number(let s):
            NightSkyScore(text: s, caption: "score", size: 38, captionSize: 9.5, alignment: .trailing)
                .onNightSky(shadow: false)
        case .label(let s):
            NightSkyScore(text: s, caption: nil, size: 20, captionSize: 9.5, alignment: .trailing)
                .frame(maxWidth: 110, alignment: .trailing)
                .onNightSky(shadow: false)
        case .missing:
            EmptyView()
        }
    }

    private var footer: some View {
        HStack(alignment: .center) {
            Image(LoreWordmark.imageName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(height: 15)
                .foregroundStyle(skyInk(0xF6F1EA))
            Spacer(minLength: 8)
            Text(NightSkyWords.caption(stopName: moment.stopName, time: stopTime))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(skyInk(NightSkyInk.caption))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .onNightSky()
        }
        .frame(height: 18)
    }

    /// The card as a 1080 x 1920 image.
    @MainActor
    static func render(data: ShareCardData, moment: NightSkyMoment, photo: UIImage?) -> UIImage? {
        let renderer = ImageRenderer(content: NightSkyCardView(data: data, moment: moment, photo: photo))
        renderer.scale = 3
        return renderer.uiImage
    }
}

extension ShareCardData {
    /// The place and time of the card's sky: the last stop with a place, at its time. Nil when
    /// the night's date isn't known (the card is then the classic one).
    var skyMoment: NightSkyMoment? {
        let stops = venues.enumerated().map { i, v in
            (name: v.name, minutes: v.timeMinutes,
             latitude: venuePlaces.indices.contains(i) ? venuePlaces[i]?.latitude : nil,
             longitude: venuePlaces.indices.contains(i) ? venuePlaces[i]?.longitude : nil)
        }
        return NightSkyMoment.of(date: nightDate, stops: stops)
    }
}
