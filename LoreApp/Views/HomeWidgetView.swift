import SwiftUI
import LoreCore

// The Home Screen widget's picture (`WidgetContent` in LoreCore). LoreWidget puts it in WidgetKit; the
// app builds this file too, for the screenshots. It uses nothing else of the app's but
// NightSkyPainter.swift, and nothing of WidgetKit's.

/// The words, with the night's constellation over them. The sky goes behind, in `HomeWidgetSky`.
struct HomeWidgetView: View {
    let content: WidgetContent
    let now: Date
    /// The medium size: the same picture, wider, with the stops' names.
    let wide: Bool
    var calendar: Calendar = .current

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HomeWidgetStars(stars: content.stars, lit: content.starsAreLit)
                .padding(.bottom, 6)
                // Clear of the moon, in the top right corner.
                .padding(.trailing, wide ? 56 : 26)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            words
        }
        // A widget can't grow or scroll: past this the name would be all that fits.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(content.spoken(now: now, calendar: calendar))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let kicker = content.kicker(now: now, calendar: calendar) {
                Text(kicker)
                    .font(.custom("DMMono-Regular", size: 10.5, relativeTo: .caption2))
                    .foregroundColor(skyInk(NightSkyInk.date))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(content.title)
                .font(.custom("Gelasio-SemiBoldItalic", size: titleSize, relativeTo: .headline))
                .tracking(-0.015 * titleSize)
                .foregroundColor(skyInk(NightSkyInk.title))
                .lineLimit(content == .quiet ? 3 : wide ? 1 : 2)
                .minimumScaleFactor(0.8)
            if wide, let stops = content.stopsLine {
                Text(stops)
                    .font(.system(.caption))
                    .foregroundColor(skyInk(NightSkyInk.with))
                    .lineLimit(1)
                    .padding(.top, 1)
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The person's own setting decides whether a locked phone shows these.
        .privacySensitive()
    }

    private var titleSize: CGFloat { wide ? 23 : 19 }
}

/// The night's stops as stars, joined in order. A plan's are open rings on a dotted line.
private struct HomeWidgetStars: View {
    let stars: [WidgetStar]
    let lit: Bool

    var body: some View {
        Canvas { context, size in
            // In from the edges by a star's glow, which a Canvas would cut off.
            let edge: CGFloat = 10
            let points = WidgetStars.points(stars, width: Double(size.width - edge * 2), height: Double(size.height - edge * 2))
                .map { CGPoint(x: $0.x + edge, y: $0.y + edge) }
            let pastel = Gradient(colors: NightSkyInk.score.map(skyInk))
            let across = GraphicsContext.Shading.linearGradient(pastel, startPoint: .zero,
                                                                endPoint: CGPoint(x: size.width, y: 0))
            // Each line stops short of its stars, so an open ring stays open.
            let gap: CGFloat = lit ? 0 : 6
            for (a, b) in zip(points, points.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y
                let length = (dx * dx + dy * dy).squareRoot()
                guard length > gap * 2 else { continue }
                let ux = dx / length * gap, uy = dy / length * gap
                var line = Path()
                line.move(to: CGPoint(x: a.x + ux, y: a.y + uy))
                line.addLine(to: CGPoint(x: b.x - ux, y: b.y - uy))
                var faint = context
                faint.opacity = 0.7
                faint.stroke(line, with: across, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: lit ? [] : [1, 4]))
            }
            for p in points {
                if lit {
                    let glow = Gradient(colors: [skyInk(NightSkyInk.planet).opacity(0.45), skyInk(NightSkyInk.planet).opacity(0)])
                    context.fill(circle(p, 10), with: .radialGradient(glow, center: p, startRadius: 0, endRadius: 10))
                    context.fill(circle(p, 3), with: .color(skyInk(NightSkyInk.title)))
                } else {
                    context.stroke(circle(p, 3.4), with: across, lineWidth: 1.4)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func circle(_ c: CGPoint, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    }
}

/// The night's own sky, edge to edge, dimmer under the words. Dark in light mode too, as every sky is.
struct HomeWidgetSky: View {
    let content: WidgetContent

    var body: some View {
        NightSkyView(sky: content.sky, slot: NightSkySlot(x: -28, y: 30), moonRadius: 8)
            .overlay {
                LinearGradient(stops: [.init(color: skyInk(NightSkyInk.textShadow).opacity(0), location: 0.4),
                                       .init(color: skyInk(NightSkyInk.textShadow).opacity(0.6), location: 0.85)],
                               startPoint: .top, endPoint: .bottom)
            }
    }
}

#if DEBUG
/// `home-widget`, `home-widget-plan`, `home-widget-quiet` (each `-dark`): both sizes on a plain ground,
/// at the sizes a 393 pt phone gives them. Made-up nights.
struct HomeWidgetShot: View {
    static let screens = ["home-widget", "home-widget-dark", "home-widget-plan", "home-widget-plan-dark",
                          "home-widget-quiet", "home-widget-quiet-dark"]
    let name: String

    /// Saturday, December 19, 2026, 6 PM in New York.
    private static let now = Date(timeIntervalSince1970: 1_797_721_200)
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return calendar
    }()

    private var content: WidgetContent {
        if name.hasPrefix("home-widget-quiet") { return .quiet }
        if name.hasPrefix("home-widget-plan") {
            return .plan(WidgetSnapshot.Plan(id: "0f0e0d0c-0000-4000-8000-000000000001", title: "Saturday in the West Village",
                                             startsAt: Self.now.addingTimeInterval(3 * 3600), expiresAt: Self.now.addingTimeInterval(86_400),
                                             stops: ["Juniper Room", "Dante", "Smalls"]), isTomorrow: false)
        }
        return WidgetSnapshot.example.nights.first.map(WidgetContent.night) ?? .quiet
    }

    var body: some View {
        VStack(spacing: 28) {
            widget(wide: false).frame(width: 158, height: 158)
            widget(wide: true).frame(width: 338, height: 158)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGray4).ignoresSafeArea())
    }

    private func widget(wide: Bool) -> some View {
        HomeWidgetView(content: content, now: Self.now, wide: wide, calendar: Self.calendar)
            .padding(16)
            .background(HomeWidgetSky(content: content))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
#endif
