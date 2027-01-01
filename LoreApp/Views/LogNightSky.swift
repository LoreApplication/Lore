import SwiftUI
import LoreCore

// The sky over the three screens of adding a night (`LaunchFlags.nightSkyBuilds`): it stays while the
// questions change under it, and fills in with the answers. Where everything goes, and how long it takes,
// is LoreCore's (`NightSkyBuild`, `NightSkyBuildMotion`). The stars are the reactions' (`StarPainter`).
// Nothing on it moves by itself, so there is nothing to hold still in Low Power Mode.

/// What's on it.
struct LogNightSkyNight: Equatable {
    struct Place: Equatable {
        let id: String
        let name: String
    }

    var date: String
    /// In the night's order.
    var places: [Place]
    var people: [WhoIcon]
    var title: String

    /// `shown`: only this many places so far, while a night's photos fill it in.
    init(_ flow: FlowState, shown: Int? = nil) {
        let night = flow.stops.sorted { nightTimelineKey($0.timeMinutes) < nightTimelineKey($1.timeMinutes) }
        date = flow.date
        places = night.prefix(shown ?? night.count).map { Place(id: $0.tmpId, name: $0.name) }
        people = flow.onlyMe ? [] : WhoPeople(person: flow.person, tagged: flow.tagged).icons()
        title = flow.title
    }

    var spoken: String {
        NightSkyBuild.spoken(places: places.map(\.name), people: people.map(\.shortName), title: title)
    }
}

struct LogNightSky: View {
    let night: LogNightSkyNight
    let height: Double
    /// A sheet is over it: what's added there lands once it's out of the way.
    var waits = false
    /// The photos are filling the night in one by one, with their own haptics (`LogNightView.dropPins`).
    var filling = false

    /// What's drawn: `night`, but for what's still waiting.
    @State private var drawn: LogNightSkyNight
    @State private var next: LogNightSkyNight? = nil
    @State private var clearing = false
    /// The places that came in with the last change, in the order they land.
    @State private var arriving: [String: Int] = [:]
    /// It has been up: what was on the night by then is simply there, as after ranking.
    @State private var live = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(night: LogNightSkyNight, height: Double, waits: Bool = false, filling: Bool = false) {
        self.night = night
        self.height = height
        self.waits = waits
        self.filling = filling
        _drawn = State(initialValue: night)
    }

    private struct Arrangement: Equatable {
        let places: [String]
        let people: [String]
        let height: Double
    }

    private var moves: Bool { live && !reduceMotion && !MotionEnv.still }

    var body: some View {
        GeometryReader { geo in
            // The band shows only sky: what's on it keeps its shape while it fades.
            let sky = NightSkyBuild(count: drawn.places.count, width: Double(geo.size.width), height: max(height, NightSkyBuild.least))
            let points = sky.points(night: drawn.date)
            ZStack(alignment: .topLeading) {
                LogNightSkyGround(date: drawn.date).equatable()
                    .frame(width: geo.size.width, height: CGFloat(NightSkyBuild.full))
                ZStack(alignment: .topLeading) {
                    lines(points)
                    stars(points, sky)
                    faces(points.last, sky)
                    LogNightSkyName(title: drawn.title, moves: moves)
                        .frame(width: max(0, geo.size.width - 2 * CGFloat(NightSkyBuild.edge)))
                        .position(x: geo.size.width / 2, y: CGFloat(sky.titleY))
                }
                .opacity(height >= NightSkyBuild.least ? 1 : 0)
                .animation(moves ? .easeInOut(duration: 0.5) : nil,
                           value: Arrangement(places: drawn.places.map(\.id), people: drawn.people.map(\.id), height: height))
            }
            .frame(width: geo.size.width, height: CGFloat(height), alignment: .topLeading)
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 28, bottomTrailingRadius: 28, style: .continuous))
        .allowsHitTesting(false)
        // One thing to VoiceOver: what's on the night so far.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(night.spoken)
        .accessibilityIdentifier("log.sky")
        .accessibilityHidden(night.spoken.isEmpty)
        .onAppear { DispatchQueue.main.async { live = true } }
        .onChange(of: Asked(night: night, waits: waits)) { was, now in
            // The sheet often goes in the same moment as what it added comes in.
            if now.waits || clearing || (was.waits && moves) { next = now.night } else { take(now.night) }
            guard was.waits, !now.waits, moves else { return }
            clearing = true
            DispatchQueue.main.asyncAfter(deadline: .now() + NightSkyBuildMotion.sheet) {
                clearing = false
                if let found = next { take(found) }
                next = nil
            }
        }
    }

    private struct Asked: Equatable {
        let night: LogNightSkyNight
        let waits: Bool
    }

    private func take(_ now: LogNightSkyNight) {
        let before = Set(drawn.places.map(\.id))
        let new = now.places.map(\.id).filter { !before.contains($0) }
        arriving = Dictionary(uniqueKeysWithValues: new.enumerated().map { ($1, $0) })
        drawn = now
        guard live, !filling, !MotionEnv.still else { return }
        for i in new.indices.prefix(5) {
            let hasLine = now.places.first?.id != new[i]
            LNHaptics.play([.soft], after: reduceMotion ? 0 : NightSkyBuildMotion.lands(i, hasLine: hasLine))
        }
    }

    /// When a place starts to come in. Nil: it's there already.
    private func start(_ id: String) -> Double? {
        moves ? arriving[id].map { filling ? 0 : NightSkyBuildMotion.start($0) } : nil
    }

    private func lines(_ points: [NightSkyPoint]) -> some View {
        ForEach(Array(zip(drawn.places, points).enumerated().dropFirst()), id: \.element.0.id) { i, at in
            LogNightSkyLine(from: CGPoint(points[i - 1]), to: CGPoint(at.1), start: start(at.0.id))
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
        }
    }

    private func stars(_ points: [NightSkyPoint], _ sky: NightSkyBuild) -> some View {
        ForEach(Array(zip(drawn.places, points).enumerated()), id: \.element.0.id) { i, at in
            LogNightSkyStar(name: at.0.name, named: sky.namesPlaces, width: CGFloat(sky.nameWidth), scale: CGFloat(sky.starScale),
                            start: start(at.0.id).map { $0 + (i == 0 || filling ? 0 : NightSkyBuildMotion.line) })
                .position(CGPoint(at.1))
                .transition(.asymmetric(insertion: .identity, removal: .opacity))
        }
    }

    @ViewBuilder private func faces(_ star: NightSkyPoint?, _ sky: NightSkyBuild) -> some View {
        let at = sky.faces(drawn.people.count, by: star)
        let (shown, more) = NightSkyBuild.faces(of: drawn.people.count)
        Group {
            ForEach(Array(drawn.people.prefix(shown).enumerated()), id: \.element.id) { i, person in
                LogNightSkyFace(icon: person, from: moves ? CGFloat(height - at[i].y) + 40 : nil)
                    .position(CGPoint(at[i]))
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
            if more > 0, let end = at.last {
                Text("+\(more)")
                    .font(NightSkyType.mono(10.5))
                    .foregroundColor(LN.nightText)
                    .frame(width: CGFloat(NightSkyBuild.faceSize), height: CGFloat(NightSkyBuild.faceSize))
                    .background(Circle().fill(LN.fill))
                    .position(CGPoint(end))
                    .transition(.opacity)
            }
        }
        .opacity(sky.showsFaces ? 1 : 0)
    }
}

private extension CGPoint {
    init(_ p: NightSkyPoint) { self.init(x: p.x, y: p.y) }
}

/// The night's own sky, quiet: the ground, and its real stars faint behind the ones you're adding. Drawn
/// again only for another date.
private struct LogNightSkyGround: View, Equatable {
    let date: String

    nonisolated static func == (a: Self, b: Self) -> Bool { a.date == b.date }

    var body: some View {
        if let moment = NightSkyMoment.of(date: date, stops: []) {
            let sky = NightSkyCache.sky(moment)
            ZStack {
                NightSkyView(sky: sky, slot: NightSkyCardVariant.c1Slot, layer: .ground)
                NightSkyView(sky: sky, slot: NightSkyCardVariant.c1Slot, layer: .stars).opacity(0.35)
            }
        } else {
            LN.nightGround
        }
    }
}

/// The line to a place from the one before. It follows them both.
private struct LogNightSkyLine: View {
    private struct Segment: Shape {
        var from: CGPoint
        var to: CGPoint

        var animatableData: AnimatablePair<CGPoint.AnimatableData, CGPoint.AnimatableData> {
            get { AnimatablePair(from.animatableData, to.animatableData) }
            set { (from.animatableData, to.animatableData) = (newValue.first, newValue.second) }
        }

        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            return path
        }
    }

    let from: CGPoint
    let to: CGPoint
    let start: Double?
    @State private var out: Bool

    init(from: CGPoint, to: CGPoint, start: Double?) {
        self.from = from
        self.to = to
        self.start = start
        _out = State(initialValue: start == nil)
    }

    var body: some View {
        Segment(from: from, to: to)
            .trim(from: 0, to: out ? 1 : 0)
            .stroke(skyInk(0xFFF6EC).opacity(0.42), lineWidth: 1.1)
            .onAppear {
                guard !out else { return }
                withAnimation(.easeInOut(duration: NightSkyBuildMotion.line).delay(start ?? 0)) { out = true }
            }
    }
}

/// A place's star, with its name under it.
private struct LogNightSkyStar: View {
    let name: String
    let named: Bool
    let width: CGFloat
    let scale: CGFloat
    let start: Double?
    @State private var up: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    init(name: String, named: Bool, width: CGFloat, scale: CGFloat, start: Double?) {
        self.name = name
        self.named = named
        self.width = width
        self.scale = scale
        self.start = start
        _up = State(initialValue: start == nil)
    }

    var body: some View {
        LogNightSkyDot().equatable()
            .scaleEffect(scale * (up ? 1 : 0.2))
            .overlay {
                Text(name)
                    .font(NightSkyType.mono(Theme.scaledSize(11, relativeTo: .caption1, at: typeSize)))
                    .foregroundColor(skyInk(0xEDE4F2))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(width: width)
                    .offset(y: CGFloat(NightSkyBuild.nameDrop))
                    .opacity(named ? 1 : 0)
            }
            .opacity(up ? 1 : 0)
            .onAppear {
                guard !up else { return }
                withAnimation(.spring(duration: NightSkyBuildMotion.star, bounce: 0.35).delay(start ?? 0)) { up = true }
            }
    }
}

/// The star itself, drawn once and then only moved.
private struct LogNightSkyDot: View, Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool { true }

    var body: some View {
        Canvas { context, size in
            var c = context
            c.translateBy(x: size.width / 2, y: size.height / 2)
            StarPainter.glow(.other, in: c)
            StarPainter.draw(.other, in: c)
        }
        .frame(width: 52, height: 52)
    }
}

/// Someone on the night. Just picked, they come up from the faces below.
private struct LogNightSkyFace: View {
    let icon: WhoIcon
    let from: CGFloat?
    @State private var up: Bool

    init(icon: WhoIcon, from: CGFloat?) {
        self.icon = icon
        self.from = from
        _up = State(initialValue: from == nil)
    }

    var body: some View {
        PersonCircle(icon: icon, size: CGFloat(NightSkyBuild.faceSize), showsBadge: false)
            .scaleEffect(up ? 1 : 1.8)
            .offset(y: up ? 0 : from ?? 0)
            .onAppear {
                guard !up else { return }
                withAnimation(.timingCurve(0.2, 0.8, 0.25, 1, duration: NightSkyBuildMotion.face)) { up = true }
            }
    }
}

/// The night's name on one line. It writes itself: letter by letter as you type, or from the left when you
/// pick one.
private struct LogNightSkyName: View {
    let title: String
    let moves: Bool
    @State private var written: CGFloat = 1

    var body: some View {
        Text(title)
            .lnSerif(23)
            .foregroundColor(LN.nightText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .mask(alignment: .leading) { Rectangle().scaleEffect(x: written, anchor: .leading) }
            .onChange(of: title) { old, new in
                guard moves, !new.isEmpty, abs(new.count - old.count) > 1 else { return }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) { written = 0 }
                Task { @MainActor in
                    withAnimation(.easeInOut(duration: NightSkyBuildMotion.name)) { written = 1 }
                }
            }
    }
}

/// Rank it: the sky comes up over the whole screen, then lets go. Ranking is under it from the start and
/// takes taps, so nothing waits for this.
struct LogNightSkyHandoff: View {
    let night: LogNightSkyNight
    let height: Double
    let onDone: () -> Void
    @State private var grown = false
    @State private var gone = false

    var body: some View {
        GeometryReader { geo in
            LogNightSky(night: night, height: height)
                .frame(height: CGFloat(height))
                .scaleEffect(grown ? geo.size.height / CGFloat(max(height, 1)) * 1.1 : 1, anchor: .top)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .clipped()
        .opacity(gone ? 0 : 1)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            let grow = NightSkyBuildMotion.grow, letGo = NightSkyBuildMotion.letGo
            withAnimation(.easeIn(duration: grow)) { grown = true }
            withAnimation(.easeOut(duration: letGo).delay(grow)) { gone = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + grow + letGo) { onDone() }
        }
    }
}
