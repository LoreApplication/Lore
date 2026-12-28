import SwiftUI
import LoreCore

// The sky of a night people can join (Lore 1.1): its stops are stars joined up as a constellation, and
// everyone who's in lights another one. Where the stars go is LoreCore's `PlanSky`, and the web page
// (docs/web/plan.html) draws the same sky. Night in light mode too, like the app's other night cards.

struct PlanSkyView: View {
    let look: PlanLook
    let stops: [InviteStop]
    /// Stars for the people who are in.
    var lit = 0
    var moment = PlanMoment(now: nil, next: nil)
    /// While making a plan: a tap on a stop, and the star that adds the next one.
    var onStop: ((Int) -> Void)?
    var onAdd: (() -> Void)?
    var calendar: Calendar = .current

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The making screen keeps room for the star that adds the next stop.
    private var spots: [PlanSky.Point] {
        guard onStop != nil else { return PlanSky.stops(stops.count) }
        return PlanSky.stops(min(PlanDraft.maxStops, stops.count + 1))
    }
    /// The biggest text sizes read the stops as a list under the sky instead (`PlanStopList`).
    private var showsNames: Bool { !typeSize.isAccessibilitySize }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                PlanBackdrop(look: look)
                lines(size)
                people(size)
                ForEach(Array(stops.enumerated()), id: \.offset) { i, stop in
                    if i < spots.count { star(i, stop, at: spots[i], size) }
                }
                if let onAdd, stops.count < PlanDraft.maxStops, let p = spots.last { adder(at: p, size, onAdd) }
            }
            .animation(Facelift.Motion.resolved(Facelift.Motion.settle, reduceMotion: reduceMotion), value: stops)
            .animation(Facelift.Motion.resolved(.easeOut(duration: 0.9), reduceMotion: reduceMotion), value: lit)
        }
        .clipped()
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: onStop == nil ? .ignore : .contain)
        .accessibilityLabel(onStop == nil ? PlanInviteCopy.route(stops, calendar: calendar) : "")
        .accessibilityHidden(onStop == nil && stops.isEmpty)
    }

    private func point(_ p: PlanSky.Point, _ size: CGSize) -> CGPoint { CGPoint(x: p.x * size.width, y: p.y * size.height) }

    private func line(_ a: CGPoint, _ b: CGPoint) -> Path {
        Path { p in p.move(to: a); p.addLine(to: b) }
    }

    @ViewBuilder private func lines(_ size: CGSize) -> some View {
        let at = spots.map { point($0, size) }
        ForEach(Array(at.indices.dropFirst()), id: \.self) { i in
            if i < stops.count {
                line(at[i - 1], at[i]).stroke(Color.white.opacity(0.55), lineWidth: 1.3)
            } else if onAdd != nil {
                line(at[i - 1], at[i]).stroke(Color.white.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
            }
        }
    }

    @ViewBuilder private func people(_ size: CGSize) -> some View {
        let stars = PlanSky.lit(lit, stopNames: stops.map(\.name))
        ForEach(Array(stars.enumerated()), id: \.offset) { _, s in
            let p = point(s.at, size)
            ZStack(alignment: .topLeading) {
                if let from = s.from { line(point(from, size), p).stroke(Color.white.opacity(0.22), lineWidth: 1) }
                Circle().fill(RadialGradient(colors: [Color(red: 1, green: 0.89, blue: 0.77).opacity(0.7), .clear],
                                             center: .center, startRadius: 0, endRadius: 11))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().fill(Color.white).frame(width: 5, height: 5))
                    .offset(x: p.x - 11, y: p.y - 11)
            }
            .transition(.opacity)
        }
        .accessibilityHidden(true)
    }

    private func star(_ i: Int, _ stop: InviteStop, at spot: PlanSky.Point, _ size: CGSize) -> some View {
        let p = point(spot, size), isNow = moment.now == i
        return HStack(spacing: 4) {
            Circle().fill(RadialGradient(stops: [.init(color: Color(red: 1, green: 0.89, blue: 0.77).opacity(0.85), location: 0),
                                                 .init(color: Color(red: 0.98, green: 0.73, blue: 0.78).opacity(0.3), location: 0.35),
                                                 .init(color: .clear, location: 1)],
                                         center: .center, startRadius: 0, endRadius: isNow ? 28 : 22))
                .frame(width: 44, height: 44)
                .scaleEffect(isNow ? 1.25 : 1)
                .overlay(Circle().fill(Color(red: 1, green: 0.91, blue: 0.82)).frame(width: isNow ? 13 : 10, height: isNow ? 13 : 10))
            if showsNames {
                VStack(alignment: .leading, spacing: 1) {
                    Text(stop.name).font(WeekType.sans(16, .semibold)).foregroundColor(.white).lineLimit(1)
                    if let at = stop.at {
                        Text(isNow ? "now" : PlanTime.clock(at, calendar))
                            .font(WeekType.mono(13)).foregroundColor(Color.white.opacity(0.85))
                    }
                }
                .shadow(color: .black.opacity(0.45), radius: 4)
            }
        }
        .frame(width: max(44, size.width - p.x + 22 - 12), height: 48, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { onStop?(i) }
        .offset(x: p.x - 22, y: p.y - 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PlanInviteCopy.route([stop], calendar: calendar))
        .accessibilityHint(onStop == nil ? "" : "Changes its time, or takes it off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onStop?(i) }
    }

    private func adder(at spot: PlanSky.Point, _ size: CGSize, _ add: @escaping () -> Void) -> some View {
        let p = point(spot, size)
        return Button(action: add) {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.system(size: 16, weight: .medium))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.black.opacity(0.22)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [3, 4])))
                    .frame(width: 44, height: 44)
                if stops.isEmpty && showsNames { Text(PlanInviteCopy.addStop).font(WeekType.sans(16, .semibold)) }
            }
            .foregroundColor(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(WeekPressStyle(scale: 0.94))
        .offset(x: p.x - 22, y: p.y - 22)
        .accessibilityLabel(PlanInviteCopy.addStop)
        .accessibilityIdentifier("plan.addStop")
    }
}

/// The colors, the small stars, the moon and the rooftops.
struct PlanBackdrop: View {
    let look: PlanLook
    var stars = 80

    var body: some View {
        ZStack {
            LinearGradient(stops: look.stops.map { .init(color: faceliftRGB($0.hex), location: $0.at) },
                           startPoint: UnitPoint(x: 0.42, y: 0), endPoint: UnitPoint(x: 0.58, y: 1))
            Canvas { context, size in
                var rng = WeekSeeded(11)
                for _ in 0..<stars {
                    let x = rng.next() * size.width, y = rng.next() * size.height * 0.8, r = 0.5 + rng.next() * 1.1
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                                 with: .color(.white.opacity(0.25 + rng.next() * 0.55)))
                }
                Self.moon(&context, at: CGPoint(x: size.width * 0.68, y: size.height * 0.19))
                Self.roofs(&context, size)
            }
        }
        .accessibilityHidden(true)
    }

    private static func moon(_ context: inout GraphicsContext, at c: CGPoint) {
        let cream = Color(red: 0xFC / 255, green: 0xEB / 255, blue: 0xD8 / 255)
        context.fill(Path(ellipseIn: CGRect(x: c.x - 70, y: c.y - 70, width: 140, height: 140)),
                     with: .radialGradient(Gradient(colors: [cream.opacity(0.5), .clear]), center: c, startRadius: 0, endRadius: 70))
        // A crescent: round the outside, and back along a shallower curve.
        let r: CGFloat = 20
        var crescent = Path()
        crescent.move(to: CGPoint(x: c.x + r * 0.5, y: c.y - r * 0.87))
        crescent.addArc(center: c, radius: r, startAngle: .degrees(-60), endAngle: .degrees(60), clockwise: true)
        crescent.addCurve(to: CGPoint(x: c.x + r * 0.5, y: c.y - r * 0.87),
                          control1: CGPoint(x: c.x - r * 0.85, y: c.y + r * 0.72),
                          control2: CGPoint(x: c.x - r * 0.85, y: c.y - r * 0.72))
        context.fill(crescent, with: .color(cream))
    }

    /// A low line of rooftops, a few windows lit.
    private static func roofs(_ context: inout GraphicsContext, _ size: CGSize) {
        var rng = WeekSeeded(5)
        let ground = Color(red: 0x0E / 255, green: 0x07 / 255, blue: 0x16 / 255)
        var x: CGFloat = -8
        while x < size.width + 8 {
            let w = 24 + rng.next() * 28, h = 24 + rng.next() * 62
            context.fill(Path(CGRect(x: x, y: size.height - h, width: w + 0.5, height: h)), with: .color(ground.opacity(0.72)))
            for row in 0..<Int(h / 14) {
                for col in 0..<Int((w - 8) / 9) where rng.next() < 0.14 {
                    context.fill(Path(CGRect(x: x + 6 + CGFloat(col) * 9, y: size.height - h + 8 + CGFloat(row) * 14, width: 3, height: 5)),
                                 with: .color(Color(red: 1, green: 0.81, blue: 0.56).opacity(0.7)))
                }
            }
            x += w
        }
    }
}

/// The stops as rows, for the biggest text sizes, where names don't fit beside their stars.
struct PlanStopList: View {
    let stops: [InviteStop]
    var ink: Color = Facelift.Colors.text
    var onStop: ((Int) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(stops.enumerated()), id: \.offset) { i, stop in
                Button { onStop?(i) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stop.name).font(WeekType.sans(16, .semibold))
                        if let at = stop.at { Text(PlanTime.label(at, .current)).font(WeekType.mono(13)) }
                    }
                    .foregroundColor(ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WeekPressStyle(scale: 0.99))
                .disabled(onStop == nil)
            }
        }
        // The sky says the same to VoiceOver.
        .accessibilityHidden(true)
    }
}

/// A round button over the sky.
struct PlanSkyButton: View {
    let systemImage: String
    var body: some View {
        Image(systemName: systemImage).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
            .frame(width: 44, height: 44)
            .background(Circle().fill(Color.black.opacity(0.28)))
            .contentShape(Circle())
    }
}
