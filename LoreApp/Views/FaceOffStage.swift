import SwiftUI
import LoreCore

// "Which was better?", drawn once for all three questions: tonight's showdown, a stop against your
// history, and the night against another night. Two cards lean toward each other like photos dropped
// on a table, "vs" lands between them, and the one you tap lifts and glows while the other slides
// back. Only the look lives here: what's asked and what an answer means are the callers'.

/// One card on the stage, and what VoiceOver and the simulator tests know it by.
struct FaceOffSide {
    let card: RankCardModel
    /// "tonight", on the photo.
    var tag: String? = nil
    let spoken: String
    var spokenValue: String = ""
    let identifier: String
}

/// What was tapped on the stage.
enum FaceOffAnswer: Equatable {
    case pick(rightWon: Bool), tooTough, skip

    /// The same answer about the new place, which is on the right in tonight's showdown and on the left
    /// against your history.
    func forRanker(newIsRight: Bool) -> LogRanker.Answer {
        switch self {
        case .pick(let rightWon): return .choose(newIsBetter: rightWon == newIsRight)
        case .tooTough: return .tooTough
        case .skip: return .skip
        }
    }
}

/// The ranks an answer settles ("#2"), by card. Empty while there's more to ask.
struct FaceOffLanding: Equatable {
    var left: String? = nil
    var right: String? = nil
    var isEmpty: Bool { left == nil && right == nil }
}

struct FaceOffStage<Header: View>: View {
    let left: FaceOffSide
    let right: FaceOffSide
    let canUndo: Bool
    /// True when the right card won. The win shows for a beat first.
    let onPick: (Bool) -> Void
    let onTooTough: () -> Void
    let onSkip: () -> Void
    let onUndo: () -> Void
    /// Screenshots show the tapped state, and stay on it.
    var initialWinnerIsRight: Bool? = nil
    /// The ranks an answer settles: each shows on its card as the cards slide off to the next place.
    var landing: (FaceOffAnswer) -> FaceOffLanding = { _ in FaceOffLanding() }
    @ViewBuilder let header: Header
    /// The answer being shown, before it goes in.
    @State private var answer: FaceOffAnswer? = nil
    @State private var landed = FaceOffLanding()
    /// The cards are on their way off.
    @State private var leaving = false
    /// The cards have slid in from their sides (`FaceOffMotion`).
    @State private var entered = false
    /// The winner is at its peak (1.06), before it settles at 1.03.
    @State private var swells = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize.isAccessibilitySize }
    private var holdsStill: Bool { initialWinnerIsRight != nil }
    private var winnerIsRight: Bool? {
        if case .pick(let rightWon) = answer { return rightWon }
        return nil
    }
    /// Low Power Mode holds still too.
    private var slidesOff: Bool { !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView {
                    page(photoHeight: CGFloat(FaceOffLayout.photoHeight(viewport: Double(geo.size.height))))
                        // Inside the scroll view, so a leaning card and the winner's glow aren't cut.
                        .padding(.horizontal, LN.edge)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                .fadesAtBottom()
            }
            // Always on screen; at accessibility sizes they follow the cards (`page`).
            if !stacked { actions.padding(.horizontal, LN.edge).padding(.top, 8).padding(.bottom, 12) }
        }
        .onAppear {
            if answer == nil, let won = initialWinnerIsRight {
                answer = .pick(rightWon: won)
                landed = landing(.pick(rightWon: won))
            }
            entered = true
        }
        .modifier(FaceOffAnswerTask(answer: answer, active: !holdsStill, landed: !landed.isEmpty,
                                    reduceMotion: reduceMotion, swells: $swells, leaving: $leaving, onDone: send))
    }

    private func page(photoHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Spacer(minLength: 14)
            if stacked {
                VStack(spacing: Theme.spaceLG) {
                    card(left, isRight: false, photoHeight: 120)
                    card(right, isRight: true, photoHeight: 120)
                }
                .modifier(FaceOffLeave(leaving: leaving, slides: slidesOff))
                actions.padding(.top, Theme.spaceLG)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    card(left, isRight: false, photoHeight: photoHeight)
                    card(right, isRight: true, photoHeight: photoHeight)
                }
                // Both take the taller card's height, however long a name or a list of stops is.
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .top) {
                    VsDisc(landed: entered, answered: answer != nil, holdsStill: holdsStill)
                        .padding(.top, (photoHeight - VsDisc.size) / 2)
                }
                .modifier(FaceOffLeave(leaving: leaving, slides: slidesOff))
            }
            Spacer(minLength: Theme.spaceXL)
        }
    }

    private func card(_ side: FaceOffSide, isRight: Bool, photoHeight: CGFloat) -> some View {
        let won = winnerIsRight == isRight
        let rank = isRight ? landed.right : landed.left
        // A card with its rank on it isn't dimmed: the rank is what to read.
        let lost = winnerIsRight != nil && !won && rank == nil
        return Button(action: { pick(isRight) }) {
            LNFaceOffCard(card: side.card, tag: side.tag, rank: rank, won: won, lost: lost, compact: stacked,
                          photoHeight: photoHeight, fillsHeight: !stacked)
                .modifier(FaceOffOutcome(isRight: isRight, won: won, lost: lost, swells: swells, flat: stacked,
                                         reduceMotion: reduceMotion))
        }
        // Not disabled after the tap: a disabled button fades the winner too. `pick` ignores a
        // second tap.
        .buttonStyle(LNPressStyle(scale: 0.98))
        .modifier(FaceOffEntrance(isRight: isRight, entered: entered, holdsStill: holdsStill,
                                  reduceMotion: reduceMotion))
        .zIndex(won ? 1 : 0)
        .accessibilityLabel(side.spoken)
        .accessibilityValue(side.spokenValue)
        .accessibilityHint("Tap if it was better")
        .accessibilityIdentifier(side.identifier)
    }

    /// Too tough and Skip; once a card wins, "Employees Only takes it" in their place.
    private var actions: some View {
        ZStack {
            RankQuietActions(pillStyle: true, canUndo: canUndo, onTooTough: { give(.tooTough) }, onSkip: { give(.skip) },
                             onUndo: onUndo)
                .opacity(answer == nil ? 1 : 0)
                .disabled(answer != nil)
                .accessibilityHidden(answer != nil)
            if let winnerIsRight {
                Text(RankFunCopy.takesIt(winnerIsRight ? right.card.title : left.card.title))
                    .lnSerif(19).foregroundColor(LN.text)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func pick(_ isRight: Bool) {
        guard answer == nil else { return }
        LNHaptics.play(.medium)
        give(.pick(rightWon: isRight))
    }

    /// The tap is the answer: the winner swells past its rest size and settles (1.06, then 1.03), the
    /// loser slides back, and after a beat the flow moves on (`FaceOffAnswerTask`). The answer that
    /// settles a place shows its rank on its card first. Too tough and Skip go in at once unless they
    /// settle one. Tests and the simulator journeys always answer at once.
    private func give(_ given: FaceOffAnswer) {
        guard answer == nil else { return }
        let ranks = landing(given)
        var picked = false
        if case .pick = given { picked = true }
        guard !MotionEnv.still, picked || !ranks.isEmpty else {
            send(given)
            return
        }
        withAnimation(FaceOffAnswerTask.animation(reduceMotion: reduceMotion)) {
            answer = given
            landed = ranks
            swells = picked && !reduceMotion
        }
        for (side, rank) in [(left, ranks.left), (right, ranks.right)] {
            if let rank { UIAccessibility.post(notification: .announcement, argument: "\(side.card.title), \(rank)") }
        }
    }

    private func send(_ given: FaceOffAnswer) {
        switch given {
        case .pick(let rightWon): onPick(rightWon)
        case .tooTough: onTooTough()
        case .skip: onSkip()
        }
    }
}

// MARK: - The motion

/// A card slides in from its own side and tips into its lean (`FaceOffMotion`): a fade with Reduce
/// Motion, in place at once for tests, the simulator journeys and screenshots.
private struct FaceOffEntrance: ViewModifier {
    let isRight: Bool
    let entered: Bool
    let holdsStill: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(entered ? 0 : FaceOffMotion.startTilt(isRight: isRight, reduceMotion: reduceMotion)))
            .offset(x: entered ? 0 : CGFloat(FaceOffMotion.startOffset(isRight: isRight, reduceMotion: reduceMotion)))
            .opacity(entered ? 1 : 0)
            .animation(animation, value: entered)
    }

    private var animation: Animation? {
        if MotionEnv.still || holdsStill { return nil }
        if reduceMotion { return Facelift.Motion.crossfade }
        return Animation.timingCurve(0.34, 1.25, 0.5, 1, duration: FaceOffMotion.enterDuration)
            .delay(FaceOffMotion.enterDelay(isRight: isRight))
    }
}

/// The lean, then what a tap does to it. The winner straightens, lifts and swells (1.06 while it
/// `swells`, then 1.03); the loser slides back to its own side, smaller and dimmed. With Reduce Motion
/// nothing moves: the loser only dims.
private struct FaceOffOutcome: ViewModifier {
    let isRight: Bool
    let won: Bool
    let lost: Bool
    let swells: Bool
    /// Stacked cards (accessibility sizes) don't lean.
    let flat: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        let tilt = flat ? 0 : FaceOffMotion.tilt(isRight: isRight, won: won, lost: lost, reduceMotion: reduceMotion)
        let scale = FaceOffMotion.scale(won: won, lost: lost, swells: swells && won, reduceMotion: reduceMotion)
        let slide = flat ? 0 : FaceOffMotion.slide(isRight: isRight, lost: lost, reduceMotion: reduceMotion)
        let drop = FaceOffMotion.drop(lost: lost, reduceMotion: reduceMotion)
            - FaceOffMotion.lift(won: won, reduceMotion: reduceMotion)
        content
            .scaleEffect(CGFloat(scale))
            .rotationEffect(.degrees(tilt))
            .offset(x: CGFloat(slide), y: CGFloat(drop))
            .opacity(lost ? FaceOffMotion.loserOpacity : 1)
    }
}

/// The cards going off to the left, to make way for the next place. A fade in place when nothing slides.
private struct FaceOffLeave: ViewModifier {
    let leaving: Bool
    let slides: Bool

    func body(content: Content) -> some View {
        content
            .offset(x: leaving && slides ? -CGFloat(FaceOffMotion.leaveSlide) : 0)
            .opacity(leaving ? 0 : 1)
    }
}

/// After the tap: the winner settles from its peak at `winnerSettleAfter`, a settled place's card
/// slides off, and the answer goes in once `FaceOffMotion.hold` is up. Leaving the screen first (Undo)
/// cancels it, so a late answer never lands on another question.
private struct FaceOffAnswerTask: ViewModifier {
    let answer: FaceOffAnswer?
    /// False for a screenshot of the tapped state: it stays on it.
    let active: Bool
    /// The answer settled a place, whose rank is on its card.
    let landed: Bool
    let reduceMotion: Bool
    @Binding var swells: Bool
    @Binding var leaving: Bool
    let onDone: (FaceOffAnswer) -> Void

    /// The answer's spring; a crossfade with Reduce Motion.
    static func animation(reduceMotion: Bool) -> Animation {
        reduceMotion ? Facelift.Motion.crossfade
            : .spring(response: FaceOffMotion.answerResponse, dampingFraction: FaceOffMotion.answerDamping)
    }

    func body(content: Content) -> some View {
        content.task(id: answer) {
            guard active, let answer else { return }
            let hold = FaceOffMotion.hold(landed: landed)
            let leave = landed ? FaceOffMotion.leaveDuration : 0
            guard await rest(FaceOffMotion.winnerSettleAfter) else { return }
            withAnimation(Self.animation(reduceMotion: reduceMotion)) { swells = false }
            guard await rest(hold - leave - FaceOffMotion.winnerSettleAfter) else { return }
            if landed {
                withAnimation(.easeIn(duration: leave)) { leaving = true }
                guard await rest(leave) else { return }
            }
            onDone(answer)
        }
    }

    /// False once the question is gone.
    private func rest(_ seconds: Double) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return !Task.isCancelled
    }
}

/// "vs" in the pastel gradient. It lands between the cards once they're down, and makes way for the
/// winner.
struct VsDisc: View {
    static let size: CGFloat = 54
    let landed: Bool
    let answered: Bool
    var holdsStill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = landed && !answered
        Text("vs")
            .lnSerif(22)
            .foregroundColor(LN.ink)
            .padding(.bottom, 3)
            .frame(width: Self.size, height: Self.size)
            .background(Circle().fill(LN.gradient))
            .overlay(Circle().strokeBorder(LN.bg, lineWidth: 3))
            .shadow(color: LN.g1.opacity(0.5), radius: 14)
            .scaleEffect(shown || reduceMotion ? 1 : (answered ? 0.7 : 0.3))
            .opacity(shown ? 1 : 0)
            .animation(landing, value: landed)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var landing: Animation? {
        if MotionEnv.still || holdsStill { return nil }
        if reduceMotion { return Facelift.Motion.crossfade }
        return Animation.spring(response: 0.4, dampingFraction: 0.62).delay(FaceOffMotion.vsDelay)
    }
}

// MARK: - No photo: Lore's night sky

/// What stands in for a missing photo, while ranking, on Explore, the lists and a profile: a night sky with the kind of place glowing on the
/// horizon, stars and faint star trails, the same every time for the same name. A place shows its icon;
/// a night shows its stops as a little constellation, and glows in one of three colours that are its own.
/// Drawn for the size it's given, from a 36 pt thumbnail to a whole card. A picture, so it's dark in light mode too.
struct LNSkyArt: View {
    let seed: String
    /// Nil for a night.
    let category: LoreCore.Category?
    /// A night's stops, drawn as points on its route.
    var stopCount: Int = 0
    /// Off under a photo that's still coming.
    var showsIcon = true

    private static let cream = Color(red: 1, green: 0xF1 / 255, blue: 0xE4 / 255)
    private static let top = Color(red: 0.07, green: 0.06, blue: 0.15)
    private static let middle = Color(red: 0.18, green: 0.12, blue: 0.28)

    private var tint: Color {
        switch category {
        case .dinner: return Color(red: 0.93, green: 0.50, blue: 0.42)
        case .drinks: return Color(red: 0.96, green: 0.64, blue: 0.40)
        case .club: return Color(red: 0.66, green: 0.52, blue: 0.96)
        case .activity: return Color(red: 0.38, green: 0.72, blue: 0.66)
        case .coffee: return Color(red: 0.86, green: 0.64, blue: 0.48)
        case .other: return Color(red: 0.78, green: 0.60, blue: 0.86)
        case nil: return Self.nightTints[Int(look % 3)]
        }
    }

    private static let nightTints = [Color(red: 0.95, green: 0.50, blue: 0.66), Color(red: 0.96, green: 0.62, blue: 0.42),
                                     Color(red: 0.66, green: 0.54, blue: 0.96)]

    /// The night's own number: its colour, and which way its constellation leans, so a row of nights isn't
    /// one picture over and over.
    private var look: UInt32 { seed.unicodeScalars.reduce(UInt32(7)) { ($0 &* 33) ^ $1.value } >> 3 }

    /// 1 on a card, down to under a half on a thumbnail.
    private static func scale(_ size: CGSize) -> CGFloat { min(1, max(0.42, min(size.width, size.height) / 110)) }

    private var icon: String? {
        guard showsIcon else { return nil }
        // "Other" is three dots in a circle, which reads as a menu.
        if let category { return category == .other ? "mappin" : category.icon }
        return stopCount > 0 ? nil : "moon.stars"
    }

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                var dice = Dice(seed: seed)
                drawSky(ctx, size)
                drawTrails(ctx, size)
                drawStars(ctx, size, &dice)
                if category == nil, stopCount > 0 { drawRoute(ctx, size, &dice) }
            }
            if let icon { GeometryReader { geo in mark(icon, Self.scale(geo.size), in: geo.size) } }
        }
        .accessibilityHidden(true)
    }

    private func mark(_ icon: String, _ scale: CGFloat, in size: CGSize) -> some View {
        Image(systemName: icon)
            .font(.system(size: 44 * scale, weight: scale < 0.8 ? .regular : .light))
            .foregroundColor(Self.cream)
            .shadow(color: tint, radius: 18 * scale)
            .shadow(color: tint.opacity(0.7), radius: 6 * scale)
            .position(x: size.width / 2, y: size.height / 2)
    }

    /// The same numbers for the same name.
    private struct Dice {
        private var state: UInt64
        init(seed: String) { state = UInt64(seed.unicodeScalars.reduce(UInt32(23)) { ($0 &* 31) &+ $1.value }) }
        mutating func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) % 10_000) / 10_000
        }
    }

    private func drawSky(_ ctx: GraphicsContext, _ size: CGSize) {
        let all = Path(CGRect(origin: .zero, size: size))
        ctx.fill(all, with: .linearGradient(Gradient(colors: [Self.top, Self.middle]), startPoint: .zero,
                                            endPoint: CGPoint(x: 0, y: size.height)))
        let glow = Gradient(colors: [tint.opacity(0.75), tint.opacity(0.25), tint.opacity(0)])
        ctx.fill(all, with: .radialGradient(glow, center: CGPoint(x: size.width / 2, y: size.height * 1.08),
                                            startRadius: 0, endRadius: max(size.width, size.height) * 0.72))
    }

    /// Faint circles around a point off the top right, as on the app's star trails.
    private func drawTrails(_ ctx: GraphicsContext, _ size: CGSize) {
        let center = CGPoint(x: size.width * 0.86, y: -size.height * 0.04)
        for k in 1...5 {
            let r = size.width * 0.27 * CGFloat(k)
            let ring = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.stroke(ring, with: .color(Self.cream.opacity(0.09)), lineWidth: 1)
        }
    }

    private func drawStars(_ ctx: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        // Fewer in a small sky; the rolls are the same, so the rest of the picture is too.
        let shown = Int(min(38, max(12, size.width * size.height / 500)))
        for i in 0..<38 {
            let d = 0.8 + dice.next() * dice.next() * 2.2
            let x = dice.next() * size.width
            let y = dice.next() * size.height * 0.82
            let light = 0.35 + 0.6 * Double(dice.next())
            guard i < shown else { continue }
            ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)), with: .color(Self.cream.opacity(light)))
        }
    }

    /// The night's stops from left to right, joined by a thin line.
    private func drawRoute(_ ctx: GraphicsContext, _ size: CGSize, _ dice: inout Dice) {
        let count = min(stopCount, 5)
        let scale = Self.scale(size)
        let lean: CGFloat = look % 2 == 0 ? 1 : -1
        // Above the middle on a card, clear of "vs"; nearer it on a thumbnail.
        let level: CGFloat = scale < 1 ? 0.44 : 0.33
        var points: [CGPoint] = []
        for i in 0..<count {
            let across: CGFloat = count == 1 ? 0.5 : 0.2 + 0.6 * CGFloat(i) / CGFloat(count - 1)
            let sway: CGFloat = i % 2 == 0 ? 0.10 : -0.08
            let y = level + sway * lean + (dice.next() - 0.5) * 0.08
            points.append(CGPoint(x: size.width * across, y: size.height * y))
        }
        var line = Path()
        line.addLines(points)
        ctx.stroke(line, with: .color(Self.cream.opacity(0.55)), lineWidth: max(1, 1.5 * scale))
        let halo = 11 * scale
        let dot = 4 * scale
        for p in points {
            let ring = Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2))
            ctx.fill(ring, with: .color(tint.opacity(0.35)))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - dot, y: p.y - dot, width: dot * 2, height: dot * 2)), with: .color(Self.cream))
        }
    }
}

extension LNSkyArt {
    /// A night on Explore: its stops.
    init(night: ExploreRoute) {
        self.init(seed: night.title, category: nil, stopCount: max(night.stops.count, night.stopNames.count))
    }

    /// A place: its kind's icon, and stars that are its own by its name or where it is.
    init(place type: ExplorePlaceType, name: String? = nil, at coordinate: ExploreCoordinate? = nil) {
        let spot = coordinate.map { String(format: "%.4f,%.4f", $0.latitude, $0.longitude) }
        self.init(seed: name ?? spot ?? type.rawValue, category: type.category)
    }
}
