import SwiftUI
import LoreCore

/// The gold of New Year's Eve: a fine foil, brighter where the light falls.
enum NYEFoil {
    static let deep = PermStyle.hexColor(0xB98A3E)
    static let mid = PermStyle.hexColor(0xD9AE5F)
    static let pale = PermStyle.hexColor(0xF6DFA8)
    static let bright = PermStyle.hexColor(0xFFF0C9)

    static let gold = LinearGradient(stops: [.init(color: deep, location: 0), .init(color: pale, location: 0.28),
                                             .init(color: mid, location: 0.5), .init(color: bright, location: 0.66),
                                             .init(color: deep, location: 1)],
                                     startPoint: UnitPoint(x: 0, y: 0.35), endPoint: UnitPoint(x: 1, y: 0.65))
    static let rim = LinearGradient(stops: [.init(color: bright, location: 0), .init(color: deep, location: 0.22),
                                            .init(color: deep.opacity(0.25), location: 0.48),
                                            .init(color: mid, location: 0.78), .init(color: bright, location: 1)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// A clock face at midnight, with the night's stops as stars inside it. On the pack, the back of its
/// card, and the New Year's Eve badge. Decoration: whoever shows it says what it is.
struct NYEEmblem: View {
    var stops = 3
    /// Small ones (a badge) keep the hours and drop the minutes.
    var showsMinutes = true

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height), center = CGPoint(x: size.width / 2, y: size.height / 2)
            let ring = side / 2 - 1
            let gold = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [NYEFoil.bright, NYEFoil.deep, NYEFoil.pale, NYEFoil.deep]),
                startPoint: CGPoint(x: center.x - ring, y: center.y - ring),
                endPoint: CGPoint(x: center.x + ring, y: center.y + ring))
            func circle(_ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            }
            let hair = max(0.7, side / 170)
            context.stroke(circle(ring), with: gold, lineWidth: hair)
            var inner = context
            inner.opacity = 0.4
            inner.stroke(circle(ring * 0.86), with: gold, lineWidth: hair)
            for i in 0..<60 where showsMinutes || i % 5 == 0 {
                let angle = Double(i) * .pi / 30, isHour = i % 5 == 0
                let from = ring * 0.985, to = ring * (isHour ? 0.875 : 0.94)
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + from * CGFloat(sin(angle)), y: center.y - from * CGFloat(cos(angle))))
                tick.addLine(to: CGPoint(x: center.x + to * CGFloat(sin(angle)), y: center.y - to * CGFloat(cos(angle))))
                context.stroke(tick, with: gold, lineWidth: isHour ? hair * 1.6 : hair * 0.8)
            }
            let points = Self.points(stops).map {
                CGPoint(x: center.x + ($0.x - 0.5) * ring * 1.15, y: center.y + ($0.y - 0.45) * ring * 1.15)
            }
            if points.count > 1 {
                var line = Path()
                line.addLines(points)
                context.stroke(line, with: gold, style: StrokeStyle(lineWidth: hair * 1.1, lineJoin: .round))
            }
            let star = ring * (points.count > 6 ? 0.09 : 0.135)
            for (i, point) in points.enumerated() {
                NYEStar.draw(in: context, at: point, radius: i == points.count / 2 ? star * 1.2 : star)
            }
        }
        .accessibilityHidden(true)
    }

    /// Where the stars sit, 0 to 1: a gentle zigzag, as many as the night had stops (12 at most).
    static func points(_ stops: Int) -> [CGPoint] {
        let count = max(1, min(12, stops))
        guard count > 1 else { return [CGPoint(x: 0.5, y: 0.45)] }
        guard count != 3 else { return [CGPoint(x: 0.14, y: 0.62), CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.86, y: 0.5)] }
        return (0..<count).map { i in
            CGPoint(x: 0.12 + 0.76 * CGFloat(i) / CGFloat(count - 1), y: i.isMultiple(of: 2) ? 0.6 : 0.28)
        }
    }
}

/// A small four-pointed star with a soft glow.
enum NYEStar {
    static func draw(in context: GraphicsContext, at center: CGPoint, radius: CGFloat, opacity: Double = 1) {
        guard radius > 0, opacity > 0 else { return }
        var context = context
        context.opacity = opacity
        let glow = radius * 2.2
        context.fill(Path(ellipseIn: CGRect(x: center.x - glow, y: center.y - glow, width: glow * 2, height: glow * 2)),
                     with: .radialGradient(Gradient(colors: [NYEFoil.mid.opacity(0.34), NYEFoil.mid.opacity(0)]),
                                           center: center, startRadius: 0, endRadius: glow))
        var path = Path()
        for i in 0..<8 {
            let reach = i.isMultiple(of: 2) ? radius : radius * 0.22, angle = Double(i) * .pi / 4
            let point = CGPoint(x: center.x + reach * CGFloat(sin(angle)), y: center.y - reach * CGFloat(cos(angle)))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        context.fill(path, with: .color(NYEFoil.bright))
    }
}
