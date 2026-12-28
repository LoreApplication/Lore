import SwiftUI
import LoreCore

// The picture of a night's sky, on its own: `NightSkyView(place:time:)`, for any screen that wants it
// behind a name. The Home Screen widget (LoreWidget) builds this file too, so it uses nothing else of
// the app's.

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
