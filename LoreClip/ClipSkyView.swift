import SwiftUI
import LoreCore

/// The faint real sky behind a night's name (the mockup's sky layer, skylayer.js): the stars, the
/// stick figures and the moon over the last stop at its time (NightSky in LoreCore). It fades in
/// below `top`, where it meets the photo, with a pastel haze on that seam, and a calm dark pocket sits
/// under the words. A chart held overhead: north up, east on the left.
struct ClipSkyView: View {
    struct SkyLayout {
        /// The mockup's layer width; everything below is in its points and scales with the real width.
        var width: CGFloat
        var top: CGFloat
        var fade: CGFloat
        var radiusFraction: CGFloat
        var centerY: CGFloat
        var hazeY: CGFloat
        var hazeHeight: CGFloat
        var haze: Double
        var pocket: (x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat, alpha: Double)
        var showsMoon = true

        /// The night block (`NB_SKY`): 393 wide, 230 tall.
        static let night = SkyLayout(width: 393, top: 58, fade: 34, radiusFraction: 0.62, centerY: 168, hazeY: 60,
                                  hazeHeight: 44, haze: 0.1, pocket: (150, 128, 250, 90, 0.4))
        /// The small take card (`.tk`): 349 wide, 170 tall, no moon (it sat squeezed behind the pill).
        static let card = SkyLayout(width: 349, top: 58, fade: 30, radiusFraction: 0.7, centerY: 150, hazeY: 60,
                                 hazeHeight: 40, haze: 0.1, pocket: (130, 110, 230, 80, 0.4), showsMoon: false)
    }

    let sky: NightSky.Sky
    let layout: SkyLayout

    private static let tints: [NightSky.Tint: Color] = [
        .b: Color(hex: 0xDCCFFB), .w: Color(hex: 0xF6F1EA), .y: Color(hex: 0xFFEBD0),
        .o: Color(hex: 0xFFD2B2), .r: Color(hex: 0xFBBCD4),
    ]

    var body: some View {
        Canvas(rendersAsynchronously: false) { ctx, size in
            draw(&ctx, size: size)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ ctx: inout GraphicsContext, size: CGSize) {
        let s = size.width / layout.width
        let top = layout.top * s, fade = layout.fade * s
        let radius = Double(layout.radiusFraction * size.width)
        let cx = size.width / 2, cy = layout.centerY * s
        let k = CGFloat(radius / 220)
        func at(_ h: NightSky.Horizontal) -> CGPoint {
            let p = NightSky.project(h, radius: radius)
            return CGPoint(x: cx + CGFloat(p.x), y: cy + CGFloat(p.y))
        }
        // Everything fades in below `top`.
        func fadeAt(_ y: CGFloat) -> Double { Double(max(0, min(1, (y - top) / max(1, fade)))) }

        // The pastel haze where the sky meets the photo.
        var haze = ctx
        haze.addFilter(.blur(radius: layout.hazeHeight * s / 4))
        haze.opacity = layout.haze
        haze.fill(Path(CGRect(x: 0, y: (layout.hazeY - layout.hazeHeight / 4) * s, width: size.width,
                              height: layout.hazeHeight * s / 2)),
                  with: .linearGradient(Gradient(stops: [.init(color: Color(hex: 0xF9A8C9), location: 0),
                                                         .init(color: Color(hex: 0xFFCBA4), location: 0.52),
                                                         .init(color: Color(hex: 0xCDB4F6), location: 1)]),
                                        startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))

        // The horizon ring.
        var ring = ctx
        ring.clip(to: Path(CGRect(x: 0, y: top, width: size.width, height: size.height)))
        ring.opacity = 0.13
        let r = CGFloat(radius)
        ring.stroke(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r)),
                    with: .linearGradient(Gradient(colors: [Color(hex: 0xF9A8C9), Color(hex: 0xFFCBA4), Color(hex: 0xCDB4F6)]),
                                          startPoint: CGPoint(x: cx - r, y: cy - r), endPoint: CGPoint(x: cx + r, y: cy + r)),
                    lineWidth: 0.6)

        // The stick figures, the first one up a little brighter.
        let lead = NightSky.figuresUp(sky).first
        for fig in NightSky.figures {
            let on = fig.name == lead
            for (a, b) in fig.segments {
                let A = sky.stars[a], B = sky.stars[b]
                guard A.alt > 0 || B.alt > 0, A.alt > -20, B.alt > -20 else { continue }
                let pa = at(A), pb = at(B)
                var line = Path()
                line.move(to: pa)
                line.addLine(to: pb)
                let alpha = (on ? 0.26 : 0.1) * fadeAt((pa.y + pb.y) / 2)
                guard alpha > 0.002 else { continue }
                ctx.stroke(line, with: .color(Color(hex: 0xF3EEE6, opacity: alpha)),
                           style: StrokeStyle(lineWidth: on ? 0.5 : 0.4, lineCap: .round))
            }
        }

        // The stars: size and brightness by magnitude; only the brightest few carry a tint and a halo.
        for (i, star) in NightSky.catalog.enumerated() {
            let h = sky.stars[i]
            guard h.alt > 0 else { continue }
            let p = at(h)
            let f = fadeAt(p.y)
            guard f > 0 else { continue }
            let sr = max(CGFloat(0.42), CGFloat(0.34 + (4.4 - star.mag) * 0.27) * k)
            let opacity = star.mag <= 1 ? 0.95 : star.mag <= 2 ? 0.82 : star.mag <= 3 ? 0.58 : 0.38
            let color = star.mag <= 1.2 ? (Self.tints[star.tint] ?? .white) : (Self.tints[.w] ?? .white)
            if star.mag <= 1.2 {
                let hr = sr * 3.4
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - hr, y: p.y - hr, width: 2 * hr, height: 2 * hr)),
                         with: .color(color.opacity(0.26 * f)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - sr, y: p.y - sr, width: 2 * sr, height: 2 * sr)),
                     with: .color(color.opacity(opacity * f)))
        }

        // The moon, its glow, and its real phase turned toward the sun.
        if layout.showsMoon, sky.moon.position.alt > -1 {
            let p = at(sky.moon.position)
            let mr = 9.5 * k
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - mr * 8, y: p.y - mr * 8, width: mr * 16, height: mr * 16)),
                     with: .radialGradient(Gradient(stops: [
                        .init(color: Color(hex: 0xFFE6D2, opacity: 0.34), location: 0),
                        .init(color: Color(hex: 0xFFCBA4, opacity: 0.16), location: 0.22),
                        .init(color: Color(hex: 0xF9A8C9, opacity: 0.07), location: 0.55),
                        .init(color: Color(hex: 0xCDB4F6, opacity: 0), location: 1)]),
                        center: p, startRadius: 0, endRadius: mr * 8))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - mr * 2.2, y: p.y - mr * 2.2, width: mr * 4.4, height: mr * 4.4)),
                     with: .radialGradient(Gradient(stops: [
                        .init(color: Color(hex: 0xFFF1E4, opacity: 0.45), location: 0.4),
                        .init(color: Color(hex: 0xFFE6D2, opacity: 0), location: 1)]),
                        center: p, startRadius: 0, endRadius: mr * 2.2))
            var moon = ctx
            moon.translateBy(x: p.x, y: p.y)
            moon.rotate(by: .degrees(NightSky.limbAngle(sky, radius: radius)))
            moon.fill(Path(ellipseIn: CGRect(x: -mr, y: -mr, width: 2 * mr, height: 2 * mr)),
                      with: .color(Color(hex: 0x2A2430, opacity: 0.55)))
            moon.fill(Self.litShape(radius: mr, fraction: sky.moon.fraction), with: .color(Color(hex: 0xFCEBDC)))
        }

        // A calm dark pocket under the words.
        let pk = layout.pocket
        var pocket = ctx
        pocket.translateBy(x: pk.x * s, y: pk.y * s)
        pocket.scaleBy(x: pk.rx * s, y: pk.ry * s)
        pocket.fill(Path(ellipseIn: CGRect(x: -1, y: -1, width: 2, height: 2)),
                    with: .radialGradient(Gradient(stops: [
                        .init(color: Color(hex: 0x0E0C0B, opacity: pk.alpha), location: 0),
                        .init(color: Color(hex: 0x0E0C0B, opacity: pk.alpha * 0.55), location: 0.55),
                        .init(color: Color(hex: 0x0E0C0B, opacity: 0), location: 1)]),
                        center: .zero, startRadius: 0, endRadius: 1))
    }

    /// The lit part of the moon with its lit edge toward +x: the right half of the disc, then the
    /// terminator, half an ellipse of half-width |1 - 2k| r, bulging left past the middle when it's
    /// more than half lit.
    static func litShape(radius r: CGFloat, fraction: Double) -> Path {
        let k = max(0, min(1, fraction))
        var path = Path()
        guard k > 0.005 else { return path }
        if k >= 0.995 { return Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r)) }
        let rx = abs(1 - 2 * CGFloat(k)) * r
        path.move(to: CGPoint(x: 0, y: -r))
        path.addArc(center: .zero, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        let side: CGFloat = k > 0.5 ? -1 : 1
        let steps = 24
        for i in 1...steps {
            let t = Double.pi * Double(i) / Double(steps)
            path.addLine(to: CGPoint(x: side * rx * CGFloat(sin(t)), y: r * CGFloat(cos(t))))
        }
        path.closeSubpath()
        return path
    }
}

extension ClipNight {
    /// The sky over this night's last stop, or nil without a date.
    var sky: (sky: NightSky.Sky, line: String)? {
        guard let m = skyMoment else { return nil }
        let sky = NightSky.sky(at: m.date, latitude: m.latitude, longitude: m.longitude)
        let line = NightSky.spokenLine(sky, stopName: m.stopName ?? title, time: m.time.map(ClipDates.clock))
        return (sky, line)
    }
}
