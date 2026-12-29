import SwiftUI
import UIKit
import LoreCore

// The capped, fun ranking inside logging (mockups/rank-fun, R3 final): a gut take per stop,
// tonight's showdown, history face-offs with a live chip, the climb (auto-advance, tap to skip,
// confetti only for a new #1), and the night's face-offs. The logic is LoreCore's `LogRanker`;
// these views only draw its steps. One left edge, at most one accent action per screen, the
// serif only for names and headlines.

// MARK: - The flow

struct RankFunFlowView: View {
    @ObservedObject var session: RankSession
    var onClose: (() -> Void)? = nil
    /// Screenshots turn this off: they inject photos instead.
    var loadsPhotos: Bool = true
    /// Log a night v2: tonight's best guesses by venue id, with the other places nearby, for "Change"
    /// on the gut card.
    var guesses: [String: [DraftPlaceCandidate]] = [:]
    var onChangePlace: (String, ImportPlace) -> Void = { _, _ in }
    /// The face flying up to the ribbon after a gut take.
    @State private var flight: RankFaceFlight? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 0) {
                if let climb = session.climbs.first, let r = session.ranker {
                    let i = r.stops.firstIndex { $0.id == climb.placement.stopId }
                    header(r, label: kicker(for: r.stops.first { $0.id == climb.placement.stopId }?.id), highlight: i)
                    RankClimbView(climb: climb, images: session.stopImages, urls: session.photoURLs,
                                  onDone: { session.climbShown() })
                        .id(climb.id)
                } else if let r = session.ranker {
                    header(r, label: stepKicker(r), highlight: r.currentStopIndex)
                    stepView(r, size: geo.size)
                }
            }
            .overlay {
                if let flight {
                    FlyingFace(kind: flight.kind, from: flight.from, to: flight.to).id(flight.id)
                }
            }
        }
        .background(LN.bg)
        .task {
            guard loadsPhotos else { return }
            await session.loadPhotos()
        }
    }

    // MARK: The top: Undo, what this is, Close, and the ribbon

    private func header(_ r: LogRanker, label: String, highlight: Int?) -> some View {
        VStack(spacing: 0) {
            LNTopBar(label: label) {
                if session.canUndo {
                    LNCircleButton(systemName: "arrow.uturn.backward", label: "Undo") {
                        LNHaptics.selection()
                        session.undoCompare()
                    }
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            } right: {
                if let onClose {
                    LNCircleButton(systemName: "xmark", label: "Close", action: onClose)
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            NightRibbonView(stops: ribbonStops(r), highlight: highlight, landing: flight?.stopIndex)
        }
    }

    private func ribbonStops(_ r: LogRanker) -> [NightRibbonStop] {
        r.stops.map { s in
            let v = session.work.items[s.id]
            return NightRibbonStop(name: v?.name ?? "", minutes: v?.timeMinutes ?? 20 * 60, band: r.bands[s.id])
        }
    }

    /// The mono line in the top bar: "gut take · 9:10 pm", "tonight's spots", "employees only · drinks".
    private func stepKicker(_ r: LogRanker) -> String {
        switch r.step {
        case .gut(let i):
            return NightRibbonText.gutKicker(session.work.items[r.stops[i].id]?.timeMinutes ?? 20 * 60)
        case .showdown: return "tonight's spots"
        case .compare(let i, _): return kicker(for: r.stops[i].id)
        case .night, .nightGut: return "the night"
        case .done: return "saved"
        }
    }

    private func kicker(for id: String?) -> String {
        guard let id, let v = session.work.items[id] else { return "the night" }
        return "\(v.name.lowercased()) · \(v.category.label.lowercased())"
    }

    /// Where the tapped face starts (its button) and lands (its stop's dot on the ribbon).
    private func fly(_ kind: Bucket, column: Int, stop: Int, r: LogRanker, size: CGSize) {
        guard !reduceMotion, !MotionEnv.still else { return }
        let w = size.width - LN.edge * 2
        let cell = (w - 20) / 3
        let from = CGPoint(x: LN.edge + CGFloat(column) * (cell + 10) + cell / 2, y: size.height - 40 - 66)
        let stops = ribbonStops(r)
        let layout = NightRibbonLayout(stopMinutes: stops.map(\.minutes))
        let fraction = layout?.fraction(stops[stop].minutes) ?? 0
        let to = CGPoint(x: NightRibbonView.inset + (size.width - NightRibbonView.inset * 2) * CGFloat(fraction), y: 52 + 28)
        let f = RankFaceFlight(kind: kind, from: from, to: to, stopIndex: stop)
        flight = f
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            if flight?.id == f.id { flight = nil }
        }
    }

    @ViewBuilder
    private func stepView(_ r: LogRanker, size: CGSize) -> some View {
        switch r.step {
        case .gut(let i):
            if let v = session.work.items[r.stops[i].id] {
                let next = i + 1 < r.stops.count ? session.work.items[r.stops[i + 1].id] : nil
                RankGutView(venue: v, image: session.stopImages[v.id], isFirst: i == 0,
                            canUndo: false,
                            onUndo: { session.undoCompare() },
                            onPick: { session.logGut($0) },
                            next: next.map { (session.stopImages[$0.id], $0.category) },
                            guessAlternatives: guesses[v.id],
                            city: PlaceSearchCity.ofNight(r.stops.compactMap { session.work.items[$0.id]?.searchSpot },
                                                          replacing: v.searchSpot),
                            onChangePlace: { place in onChangePlace(v.id, place) },
                            onPickColumn: { kind, column in fly(kind, column: column, stop: i, r: r, size: size) })
                    .id("gut-\(v.id)")
            }
        case .showdown(let newId, let opp):
            if let a = session.work.items[opp], let b = session.work.items[newId] {
                // Route order left to right: the earlier stop (already in the order) on the left.
                RankShowdownView(left: a, right: b, bucket: r.bands[newId] ?? .loved,
                                 images: session.stopImages, canUndo: false,
                                 onPick: { rightWins in session.answerCompare(newIsBetter: rightWins) },
                                 onSkip: { session.skipCompare() },
                                 onTooTough: { session.tooTough() },
                                 onUndo: { session.undoCompare() })
                    .id("showdown-\(newId)-\(opp)")
            }
        case .compare(let i, let opp):
            if let v = session.work.items[r.stops[i].id], let o = session.work.items[opp] {
                RankCompareView(
                    newCard: RankCardModel(spot: v, sub: RankFunCopy.meta(["Tonight", v.category.label]),
                                           image: session.stopImages[v.id], url: nil),
                    oppCard: RankCardModel(spot: o, sub: historySub(o, list: r.lists[o.category] ?? []),
                                           image: session.stopImages[o.id], url: session.photoURLs[o.id]),
                    chip: r.liveRange.flatMap {
                        RankFunCopy.liveChip(name: v.name, range: $0, listCount: (r.lists[v.category] ?? []).count)
                    },
                    question: RankFunCopy.compareQuestion, nightChip: nil,
                    canUndo: false,
                    onPick: { session.answerCompare(newIsBetter: $0) },
                    onSkip: { session.skipCompare() }, onTooTough: { session.tooTough() },
                    onUndo: { session.undoCompare() })
                    .id("compare-\(v.id)-\(opp)")
            }
        case .night(let opp):
            if let oe = session.work.evenings[opp] {
                RankCompareView(
                    newCard: tonightCard(r),
                    oppCard: RankCardModel(title: oe.title, sub: "", category: nil,
                                           image: session.stopImages[opp], url: session.photoURLs[opp],
                                           isNight: true, stops: nightStops(opp)),
                    chip: nil, question: RankFunCopy.nightQuestion,
                    nightChip: RankNightBandChip(band: r.nightBand ?? .loved,
                                                 fromSpots: r.nightBand == r.suggestedNightBand,
                                                 onChange: { session.logGut($0) }),
                    canUndo: false,
                    onPick: { session.answerCompare(newIsBetter: $0) },
                    onSkip: { session.skipCompare() }, onTooTough: { session.tooTough() },
                    onUndo: { session.undoCompare() })
                    .id("night-\(opp)-\(r.nightBand?.rawValue ?? "")")
            }
        case .nightGut:
            RankNightGutView(title: session.flowTitle, canUndo: false,
                             onUndo: { session.undoCompare() }, onPick: { session.logGut($0) })
                .padding(.horizontal, LN.edge)
        case .done:
            EmptyView()
        }
    }

    /// "Your #2 · Dec 6" under a spot from your history.
    private func historySub(_ v: Venue, list: [RankedItem]) -> String {
        let rank = list.firstIndex { $0.id == v.id }.map { "Your #\($0 + 1)" }
        let date = session.work.evenings[v.eveningId].map { formatDateLabel($0.date) }
        return RankFunCopy.meta([rank, date])
    }

    private func nightStops(_ id: String) -> StopListPreview {
        StopListPreview(stopIds: session.work.evenings[id]?.stopIds ?? [], items: session.work.items)
    }

    private func tonightCard(_ r: LogRanker) -> RankCardModel {
        let image = r.stops.lazy.compactMap { session.stopImages[$0.id] }.first
        return RankCardModel(title: session.flowTitle.isEmpty ? "Tonight" : session.flowTitle,
                             sub: "", category: nil, image: image, url: nil, isNight: true,
                             stops: nightStops(session.eveningId))
    }
}

/// A face on its way from the gut take's button to its stop's dot on the ribbon.
struct RankFaceFlight: Equatable {
    let id = UUID()
    let kind: Bucket
    let from: CGPoint
    let to: CGPoint
    let stopIndex: Int
}

// MARK: - Header: one line over a 2 px bar (the old rank header; the wait screen keeps it)

struct RankProgressHeader: View {
    let label: String
    let fraction: Double
    var onClose: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack {
                Text(label).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let onClose = onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .frame(width: 30, height: 30).background(Theme.surface).clipShape(Circle())
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.border)
                    Rectangle().fill(Theme.accent)
                        .frame(width: geo.size.width * CGFloat(min(max(fraction, 0), 1)))
                }
            }
            .frame(height: 2)
            .animation(.easeOut(duration: 0.25), value: fraction)
            .accessibilityHidden(true)
        }
        .padding(.bottom, Theme.spaceXL)
    }
}

// MARK: - Cards

/// What a photo card shows: a photo, a saved photo's URL, or (no photo) a drawn place card.
struct RankCardModel {
    let title: String
    let sub: String
    let category: Category?
    let image: UIImage?
    let url: String?
    var isNight: Bool = false
    /// A night's stops, listed under its name on the face-off card.
    var stops: StopListPreview = .empty

    init(title: String, sub: String, category: Category?, image: UIImage?, url: String?, isNight: Bool = false,
         stops: StopListPreview = .empty) {
        self.title = title
        self.sub = sub
        self.category = category
        self.image = image
        self.url = url
        self.isNight = isNight
        self.stops = stops
    }

    /// What VoiceOver reads for the card.
    var spokenLabel: String {
        faceOffSpokenLabel(title: title, sub: sub, isNight: isNight, stops: stops)
    }

    init(spot: Venue, sub: String, image: UIImage?, url: String?) {
        self.init(title: spot.name, sub: sub, category: spot.category, image: image, url: url)
    }

    var hasPhoto: Bool { image != nil || url != nil }
}

/// Category tints for drawn place cards: a pale ground and an ink, in light and dark.
enum PlaceArtPalette {
    static func ground(_ c: Category) -> Color {
        switch c {
        case .dinner: return rfAdaptive(0xF6DED3, 0x3A2620)
        case .drinks: return rfAdaptive(0xF3E5C8, 0x3A2E1A)
        case .club: return rfAdaptive(0xE6DEF2, 0x2C2540)
        case .activity: return rfAdaptive(0xD9ECDF, 0x1F3328)
        case .coffee: return rfAdaptive(0xEDE2D6, 0x33291F)
        case .other: return rfAdaptive(0xE8E8EC, 0x2A2A30)
        }
    }

    static func ink(_ c: Category) -> Color {
        switch c {
        case .dinner: return rfAdaptive(0x7A3524, 0xF2C4B2)
        case .drinks: return rfAdaptive(0x6B4712, 0xE8CB92)
        case .club: return rfAdaptive(0x3D2B6E, 0xCDBEF0)
        case .activity: return rfAdaptive(0x22553A, 0xA9D8B9)
        case .coffee: return rfAdaptive(0x5A4230, 0xDCC5AE)
        case .other: return rfAdaptive(0x44444E, 0xC8C8D2)
        }
    }
}

func rfAdaptive(_ light: UInt32, _ dark: UInt32) -> Color {
    func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
}

/// A drawn place card for a stop with no photo: the category tint, a matchbook frame, rings,
/// the category icon. Fills its frame.
struct PlaceArt: View {
    let category: Category
    /// Thumbnails draw only the icon (no frame lines).
    var compact: Bool = false

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height)
            ZStack {
                PlaceArtPalette.ground(category)
                if !compact {
                    RoundedRectangle(cornerRadius: max(6, w * 0.06))
                        .stroke(PlaceArtPalette.ink(category).opacity(0.22), lineWidth: 1)
                        .padding(max(5, w * 0.035))
                    ForEach(0..<3, id: \.self) { k in
                        Circle()
                            .stroke(PlaceArtPalette.ink(category).opacity(0.10), lineWidth: 1)
                            .frame(width: w * (0.42 + 0.2 * CGFloat(k)), height: w * (0.42 + 0.2 * CGFloat(k)))
                            .position(x: geo.size.width / 2, y: geo.size.height * 0.42)
                    }
                }
                Image(systemName: category.icon)
                    .font(.system(size: max(14, w * (compact ? 0.42 : 0.26)), weight: .regular))
                    .foregroundColor(PlaceArtPalette.ink(category))
                    .position(x: geo.size.width / 2, y: geo.size.height * (compact ? 0.5 : 0.42))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A night with no photo: a deep rose ground with soft light spots.
struct NightArt: View {
    let seed: String

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [Color(red: 0.62, green: 0.18, blue: 0.32),
                                                             Color(red: 0.20, green: 0.06, blue: 0.10)]),
                                           startPoint: CGPoint(x: size.width * 0.3, y: 0),
                                           endPoint: CGPoint(x: size.width * 0.7, y: size.height)))
            var state = UInt64(seed.unicodeScalars.reduce(7) { ($0 &* 31) &+ UInt32($1.value) })
            func next() -> CGFloat {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((state >> 33) % 10_000) / 10_000
            }
            for _ in 0..<14 {
                let r = size.width * (0.05 + 0.10 * next())
                let rect = CGRect(x: next() * size.width - r, y: next() * size.height * 0.8 - r,
                                  width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect),
                         with: .color(Color(red: 1, green: 0.78, blue: 0.82).opacity(0.08 + 0.14 * Double(next()))))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A photo card: the photo (or a drawn place card) with the name in serif at the bottom left.
struct RankPhotoCard: View {
    let card: RankCardModel
    var corner: CGFloat = 22
    var titleFont: Font = .system(.title3, design: .serif, weight: .semibold)
    /// The showdown's loser: its picture goes grey, its text keeps full contrast.
    var faded: Bool = false

    /// What fading touches: the picture's saturation, never the text's opacity (Ben, Dec 14: a
    /// faded card's text fell to about 2:1).
    static func fade(_ faded: Bool) -> (pictureSaturation: Double, textOpacity: Double) {
        faded ? (0, 1) : (1, 1)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            background
                .saturation(Self.fade(faded).pictureSaturation)
            if card.hasPhoto || card.isNight {
                LinearGradient(colors: [.clear, .black.opacity(0.62)], startPoint: .center, endPoint: .bottom)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(card.title)
                    .font(titleFont)
                    .lineLimit(3).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                if !card.sub.isEmpty {
                    Text(card.sub).font(Theme.caption).opacity(0.9)
                        .lineLimit(2).minimumScaleFactor(0.8)
                }
            }
            .foregroundColor(textColor)
            .opacity(Self.fade(faded).textOpacity)
            .multilineTextAlignment(.leading)
            // A drawn card's text sits inside its matchbook frame, not on it.
            .padding(card.hasPhoto || card.isNight ? Theme.spaceLG : 24)
        }
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([card.title, card.sub].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private var textColor: Color {
        if card.hasPhoto || card.isNight { return .white }
        return card.category.map(PlaceArtPalette.ink) ?? Theme.text
    }

    @ViewBuilder
    private var background: some View {
        if let image = card.image {
            Color.clear.overlay(Image(uiImage: image).resizable().scaledToFill()).clipped()
        } else if let url = card.url.flatMap(URL.init(string:)) {
            Color.clear.overlay(
                CachedImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { fallback }
                }
            ).clipped()
        } else {
            fallback
        }
    }

    @ViewBuilder
    private var fallback: some View {
        if card.isNight {
            NightArt(seed: card.title)
        } else {
            PlaceArt(category: card.category ?? .other)
        }
    }
}

/// A small square thumbnail for list rows.
struct RankThumb: View {
    /// Its name, for a sky of its own when there's no photo.
    let name: String
    let category: Category
    let image: UIImage?
    let url: String?
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url = url.flatMap(URL.init(string:)) {
                CachedImage(url: url, tile: size) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { LNSkyArt(seed: name, category: category) }
                }
            } else {
                LNSkyArt(seed: name, category: category)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: - Quiet actions: Too tough / Skip / Undo

struct RankQuietActions: View {
    var showsPass: Bool = true
    /// Matching capsule buttons (the face-off), rather than bare text.
    var pillStyle: Bool = false
    let canUndo: Bool
    var onTooTough: () -> Void = {}
    var onSkip: () -> Void = {}
    let onUndo: () -> Void
    /// Drops the second tap of a double tap, which would also answer the next question.
    @State private var tapGate = AnswerTapGate()

    var body: some View {
        Group { actions }
            .onAppear { tapGate.shown(at: ProcessInfo.processInfo.systemUptime) }
    }

    private func pass(_ action: () -> Void) {
        guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
        LNHaptics.selection()
        action()
    }

    @ViewBuilder
    private var actions: some View {
        if pillStyle {
            // Stacked pills all take the widest one's width.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceMD) { buttons }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: Theme.spaceSM) { buttons }.fixedSize(horizontal: true, vertical: false)
            }
            .font(Theme.body.weight(.semibold))
            .foregroundColor(LN.text)
            .buttonStyle(.plain)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceXL) { buttons }
                VStack(spacing: 0) { buttons }
            }
            .font(Theme.body)
            .foregroundColor(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        if showsPass {
            Button(action: { pass(onTooTough) }) { face(Text("Too tough"), minWidth: 112) }
            Button(action: { pass(onSkip) }) { face(Text("Skip"), minWidth: 112) }
        }
        if canUndo {
            Button(action: { LNHaptics.selection(); onUndo() }) {
                face(Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(.titleAndIcon), minWidth: 44)
            }
        }
    }

    @ViewBuilder
    private func face(_ label: some View, minWidth: CGFloat) -> some View {
        if pillStyle {
            label
                .padding(.horizontal, 18).padding(.vertical, 8)
                .frame(minWidth: minWidth, maxWidth: .infinity, minHeight: 44)
                .background(Capsule().fill(LN.fill))
                .overlay(Capsule().strokeBorder(LN.glassline, lineWidth: 1))
                .contentShape(Capsule())
        } else {
            label.minTapTarget()
        }
    }
}

// MARK: - 1. Gut take

struct RankGutView: View {
    let venue: Venue
    let image: UIImage?
    let isFirst: Bool
    let canUndo: Bool
    let onUndo: () -> Void
    let onPick: (Bucket) -> Void
    /// The next stop's photo, peeking behind this one.
    var next: (UIImage?, LoreCore.Category)? = nil
    /// A best guess ("Smalls?"): the other places nearby. Nil for a sure stop.
    var guessAlternatives: [DraftPlaceCandidate]? = nil
    /// The night's city, for the search under "Somewhere else".
    var city: PlaceSearchCity? = nil
    /// Another place for this stop, of any kind.
    var onChangePlace: (ImportPlace) -> Void = { _ in }
    /// The face's column (0 Loved it, 1 Good, 2 Meh), so it can fly to the ribbon.
    var onPickColumn: (Bucket, Int) -> Void = { _, _ in }
    @State private var picked: Bucket? = nil
    /// Drops the tap that answered the question before this one, tapped twice.
    @State private var tapGate = AnswerTapGate()
    /// "Where were you?": the places nearby, then the search.
    @State private var choosingPlace = false
    /// The search over that list.
    @State private var searchingFromList = false
    /// The search by itself, on a stop with nothing nearby to offer.
    @State private var searching = false
    @State private var entered = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let bands: [Bucket] = [.loved, .fine, .meh]

    var body: some View {
        GeometryReader { geo in
        ScrollView {
            VStack(spacing: 0) {
                if !typeSize.isAccessibilitySize {
                    cards.frame(height: 330).padding(.top, 8)
                    Spacer(minLength: 12)
                }
                VStack(spacing: 0) {
                    Text(RankFunCopy.gutQuestion(venue.name))
                        .lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .accessibilityAddTraits(.isHeader)
                    Text(isFirst ? RankFunCopy.gutHint.lowercased().replacingOccurrences(of: ".", with: "") : "one tap")
                        .lnMono(12).foregroundColor(LN.text2)
                        .padding(.top, 6).padding(.bottom, 16)
                    if typeSize.isAccessibilitySize { changeButton.padding(.bottom, 12) }
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                    layout {
                        ForEach(Array(Self.bands.enumerated()), id: \.offset) { column, b in
                            gutButton(b, column: column)
                        }
                    }
                }
                .padding(.bottom, 40)
            }
            .padding(.horizontal, LN.edge)
            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .top)
        }
        .scrollBounceBehavior(.basedOnSize)
        }
        .onAppear {
            tapGate.shown(at: ProcessInfo.processInfo.systemUptime)
            if reduceMotion || MotionEnv.still { entered = true } else {
                withAnimation(.timingCurve(0.2, 0.9, 0.3, 1, duration: 0.56)) { entered = true }
            }
        }
        .sheet(isPresented: $choosingPlace) { whereSheet }
        .sheet(isPresented: $searching) { searchSheet }
    }

    /// The stop's photo card, tilted, with the next stop's peeking behind it (`.gcard`, `.gnext`).
    private var cards: some View {
        ZStack {
            if let next {
                Group {
                    if let img = next.0 { Image(uiImage: img).resizable().scaledToFill() } else { LNSkyArt(seed: next.1.label, category: next.1) }
                }
                .frame(width: 250, height: 286)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .rotationEffect(.degrees(5))
                .opacity(0.32)
                .offset(x: 37, y: 16)
                .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                Group {
                    if let image { Image(uiImage: image).resizable().scaledToFill() } else { LNSkyArt(seed: venue.name, category: venue.category) }
                }
                .frame(width: 282, height: 262)
                .clipped()
                HStack(spacing: 8) {
                    Text(caption).lnMono(11.5).foregroundColor(LN.text2).lineLimit(1)
                    Spacer(minLength: 0)
                    changeButton
                }
                .padding(.leading, 16).padding(.trailing, 8)
                .padding(.vertical, 6)
                .frame(width: 282, alignment: .leading)
                .background(LN.card)
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
            .shadow(color: .black.opacity(0.42), radius: 23, y: 22)
            .rotationEffect(.degrees(entered ? -2.5 : 6))
            .offset(x: entered ? 0 : 70)
            .opacity(entered ? 1 : 0)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(RankFunCopy.meta([venue.name, venue.category.label, venue.area]))
        }
    }

    /// "9:10 pm · wine bar · 3 photos", or "1:20 am · best guess".
    private var caption: String {
        let time = venue.timeMinutes.map(NightRibbonText.clockLabelLower)
        if guessAlternatives != nil { return [time, BestGuess.bestGuessTag].compactMap { $0 }.joined(separator: " · ") }
        return [time, (venue.subtype ?? venue.category.label).lowercased(), venue.area?.lowercased()]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// On every stop, sure or not: this is the last look at it before it's ranked.
    private var changeButton: some View {
        Button {
            FaceliftHaptics.play(.open)
            if (guessAlternatives ?? []).isEmpty { searching = true } else { choosingPlace = true }
        } label: {
            Text(BestGuess.change).ln(13.5, .semibold).foregroundColor(LN.text).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(Capsule().fill(LN.fill))
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityLabel(StopEditSheet.changePlace)
        .accessibilityHint("Keeps the time and photos")
        .accessibilityIdentifier("rank.changePlace")
    }

    /// "Where were you?": the places near a best guess, and always a way to search for another.
    private var whereSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                LNSheetHeader(kicker: caption, title: BestGuess.sheetTitle)
                ForEach(Array((guessAlternatives ?? []).enumerated()), id: \.offset) { _, p in
                    LNPlaceCard(name: p.name, meta: p.category.label.lowercased() + (p.area.map { " · \($0.lowercased())" } ?? ""),
                                category: p.category) {
                        LNHaptics.selection()
                        choosingPlace = false
                        onChangePlace(ImportPlace(name: p.name, category: p.category, subtype: p.subtype, area: p.area,
                                                  latitude: p.latitude, longitude: p.longitude))
                    }
                }
                BestGuessSheet.sheetButton(BestGuess.somewhereElse, icon: "magnifyingglass") {
                    FaceliftHaptics.play(.open)
                    searchingFromList = true
                }
                .accessibilityIdentifier("rank.somewhereElse")
                .padding(.top, 4)
            }
            .padding(.horizontal, LN.edge).padding(.top, 24).padding(.bottom, 20)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(LN.card)
        .sheet(isPresented: $searchingFromList) { searchSheet }
    }

    private var searchSheet: some View {
        ImportPlaceSearchSheet(placeName: venue.name, time: venue.timeMinutes.map(NightRibbonText.clockLabelLower) ?? "",
                               latitude: venue.latitude ?? 0, longitude: venue.longitude ?? 0,
                               isPrivate: PrivatePlace.isPrivate(subtype: venue.subtype), city: city) { place in
            LNHaptics.selection()
            choosingPlace = false
            onChangePlace(place)
        }
    }

    /// `.gb`: a face and a word, 132 pt tall. The tapped one wears the gradient.
    private func gutButton(_ b: Bucket, column: Int) -> some View {
        let on = picked == b
        return Button {
            guard picked == nil, tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
            LNHaptics.selection()
            picked = b
            onPickColumn(b, column)
            onPick(b)
        } label: {
            VStack(spacing: 11) {
                ReactionFaceView(kind: b, size: 44, color: on ? LN.ink : nil)
                Text(RankFunCopy.spotBand(b)).ln(15.5, .bold).foregroundColor(on ? LN.ink : LN.text)
            }
            .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 88 : 132)
            .background(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(on ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(LN.card)))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(LN.glassline, lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 10, y: 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(LNPressStyle(scale: 0.95))
        .accessibilityLabel(RankFunCopy.spotBand(b))
        // Simulator tests answer the gut take by this (LoreAppUITests).
        .accessibilityIdentifier("rank.bucket.\(b.rawValue)")
    }
}

// MARK: - 2. Tonight's showdown

struct RankShowdownView: View {
    let left: Venue
    let right: Venue
    let bucket: Bucket
    let images: [String: UIImage]
    let canUndo: Bool
    /// True when the right card (the stop being placed) won.
    let onPick: (Bool) -> Void
    let onSkip: () -> Void
    let onTooTough: () -> Void
    let onUndo: () -> Void
    /// Screenshots show the tapped state.
    var initialWinnerIsRight: Bool? = nil

    var body: some View {
        FaceOffStage(left: side(left, identifier: "rank.compare.other"),
                     // The right card is the stop being placed. Simulator tests pick a side by this
                     // (LoreAppUITests).
                     right: side(right, identifier: "rank.compare.new"),
                     canUndo: canUndo, onPick: onPick, onTooTough: onTooTough, onSkip: onSkip, onUndo: onUndo,
                     initialWinnerIsRight: initialWinnerIsRight) {
            VStack(alignment: .leading, spacing: 6) {
                Text(kicker).ln(12).foregroundColor(LN.text2)
                Text(RankFunCopy.showdownTitle(left.name, right.name))
                    .lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(RankFunCopy.showdownSub(bucket)).ln(14.5).foregroundColor(LN.text2)
            }
        }
    }

    /// "tonight's showdown · both great".
    private var kicker: String {
        let both = RankFunCopy.showdownSub(bucket).split(separator: ".").first.map { String($0).lowercased() } ?? ""
        return RankFunCopy.showdownKicker.lowercased() + " · " + both
    }

    private func side(_ v: Venue, identifier: String) -> FaceOffSide {
        let sub = RankFunCopy.meta([v.category.label, v.area])
        return FaceOffSide(card: RankCardModel(spot: v, sub: sub, image: images[v.id], url: nil),
                           spoken: "\(v.name), \(sub)", identifier: identifier)
    }
}

/// The tiny ink sparkle beside a showdown win.
struct RankSparkle: View {
    var body: some View {
        Canvas { ctx, size in
            var star = Path()
            let c = CGPoint(x: size.width * 0.72, y: size.height * 0.4)
            let r: CGFloat = 8
            star.move(to: CGPoint(x: c.x, y: c.y - r))
            star.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
            star.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
            star.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
            star.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
            ctx.fill(star, with: .color(Theme.accent))
            var squiggle = Path()
            squiggle.move(to: CGPoint(x: size.width * 0.15, y: size.height * 0.85))
            squiggle.addCurve(to: CGPoint(x: size.width * 0.5, y: size.height * 0.2),
                              control1: CGPoint(x: size.width * 0.55, y: size.height * 0.95),
                              control2: CGPoint(x: size.width * 0.1, y: size.height * 0.3))
            ctx.stroke(squiggle, with: .color(Theme.text), lineWidth: 1.2)
            var plus = Path()
            plus.move(to: CGPoint(x: 2, y: size.height * 0.35)); plus.addLine(to: CGPoint(x: 10, y: size.height * 0.35))
            plus.move(to: CGPoint(x: 6, y: size.height * 0.35 - 4)); plus.addLine(to: CGPoint(x: 6, y: size.height * 0.35 + 4))
            ctx.stroke(plus, with: .color(Theme.text), lineWidth: 1.2)
        }
        .frame(width: 44, height: 34)
        .accessibilityHidden(true)
    }
}

// MARK: - 3. Face-offs (history and the night)

/// The night's band, pre-filled from the stops: "Great night · from your spots · tap to change".
struct RankNightBandChip {
    let band: Bucket
    let fromSpots: Bool
    let onChange: (Bucket) -> Void
}

struct RankCompareView: View {
    let newCard: RankCardModel
    let oppCard: RankCardModel
    /// "Dante · top 3 so far".
    let chip: String?
    let question: String
    let nightChip: RankNightBandChip?
    let canUndo: Bool
    /// Over the new card: "tonight". Nothing on a night from months ago.
    var newTag: String? = "tonight"
    let onPick: (Bool) -> Void
    let onSkip: () -> Void
    let onTooTough: () -> Void
    let onUndo: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // The new card is on the left, so it comes in from the left.
        FaceOffStage(left: side(newCard, isNew: true), right: side(oppCard, isNew: false),
                     canUndo: canUndo, onPick: { rightWon in onPick(!rightWon) },
                     onTooTough: onTooTough, onSkip: onSkip, onUndo: onUndo) {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                if let chip = chip {
                    Label(chip, systemImage: "arrow.up")
                        .ln(11.5).foregroundColor(LN.text)
                        .padding(.horizontal, 11).padding(.vertical, 3).frame(minHeight: 26)
                        .background(Capsule().fill(LN.fill))
                }
                Text(question)
                    .lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let night = nightChip { nightBandRow(night) }
            }
        }
    }

    private func side(_ card: RankCardModel, isNew: Bool) -> FaceOffSide {
        // The photo's "tonight" badge; a night's card says it nowhere else.
        let saysTonight = newTag != nil && isNew && card.isNight && card.title != "Tonight"
        return FaceOffSide(card: card, tag: isNew ? newTag : nil, spoken: card.spokenLabel,
                           spokenValue: saysTonight ? "tonight" : "",
                           // Simulator tests pick a side by this (LoreAppUITests).
                           identifier: isNew ? "rank.compare.new" : "rank.compare.other")
    }

    /// The band's pill, then where it came from; under the pill at accessibility sizes, where side
    /// by side the pill wrapped into a blob.
    private func nightBandRow(_ night: RankNightBandChip) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        return layout {
            Menu {
                ForEach([Bucket.loved, .fine, .meh], id: \.self) { b in
                    Button(RankFunCopy.nightBand(b)) { LNHaptics.selection(); night.onChange(b) }
                }
            } label: {
                Text(RankFunCopy.nightBand(night.band))
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(band(for: night.band).color)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(band(for: night.band).color.opacity(0.12)).clipShape(Capsule())
            }
            .accessibilityLabel("\(RankFunCopy.nightBand(night.band)). Change")
            // The dot stays with the word before it when the line wraps.
            Text((night.fromSpots ? RankFunCopy.fromSpots : "tap to change")
                .replacingOccurrences(of: " ·", with: "\u{00A0}·"))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A night with no stops: its band can't come from the stops, so it is asked.
struct RankNightGutView: View {
    let title: String
    let canUndo: Bool
    let onUndo: () -> Void
    let onPick: (Bucket) -> Void
    /// Drops the tap that answered the question before this one, tapped twice.
    @State private var tapGate = AnswerTapGate()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    Text(RankFunCopy.nightGutQuestion).lnSerif(31).tracking(-0.62).foregroundColor(LN.text)
                    if !title.isEmpty { Text(title).font(Theme.body).foregroundColor(Theme.textSecondary) }
                }
                VStack(spacing: Theme.spaceMD) {
                    ForEach([Bucket.loved, .fine, .meh], id: \.self) { b in
                        // A gut take, as on a stop's: a selection tap.
                        Button(action: {
                            guard tapGate.accept(at: ProcessInfo.processInfo.systemUptime) else { return }
                            LNHaptics.selection()
                            onPick(b)
                        }) {
                            HStack(spacing: Theme.spaceMD) {
                                ReactionFaceView(kind: b, size: 30)
                                Text(RankFunCopy.nightBand(b)).ln(15.5, .semibold)
                                    .foregroundColor(LN.text)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .frame(minHeight: 56)
                            .background(LN.card)
                            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(LN.glassline, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(LNPressStyle())
                        .accessibilityIdentifier("rank.bucket.\(b.rawValue)")
                    }
                }
                RankQuietActions(showsPass: false, canUndo: canUndo, onUndo: onUndo)
            }
        }
        .onAppear { tapGate.shown(at: ProcessInfo.processInfo.systemUptime) }
    }
}

// MARK: - The climb

/// Where a stop landed: its row starts at the bottom of the list and climbs past each one it beat,
/// which step down as it goes by, into its place. It waits there for a tap.
struct RankClimbView: View {
    let climb: ClimbInfo
    let images: [String: UIImage]
    let urls: [String: String]
    let onDone: () -> Void
    /// Screenshots of the Reduce Motion version (the environment value can't be set).
    var reduceMotionOverride: Bool? = nil
    /// False draws the end of the entrance at once (the row landed, the confetti out), so a
    /// screenshot never catches it mid-slide.
    var animatesIn: Bool = true
    @State private var landed = false
    /// Where the new row is on its way up; nil before it sets off.
    @State private var slot: Int? = nil
    @State private var confetti: Double = 0
    @State private var finished = false
    /// Taps count from here on: once the row has landed, so the tap that picked the last face-off
    /// can't also skip this page.
    @State private var readyAt = Double.infinity
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    private var reduceMotion: Bool { reduceMotionOverride ?? systemReduceMotion }

    private var newIndex: Int { climb.rows.firstIndex { $0.isNew } ?? 0 }
    /// How many rows it climbs past.
    private var passes: Int { ClimbMotion.passes(rowCount: climb.rows.count, newIndex: newIndex) }
    private var animates: Bool { animatesIn && !MotionEnv.still }

    /// The rows as they stand right now.
    private var shownRows: [ClimbInfo.Row] {
        let start = animates && !reduceMotion ? climb.rows.count - 1 : newIndex
        return ClimbMotion.order(count: climb.rows.count, newIndex: newIndex, slot: slot ?? start)
            .map { climb.rows[$0] }
    }

    var body: some View {
        let p = climb.placement
        let shown = shownRows
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    VStack(alignment: .leading, spacing: Theme.spaceXS) {
                        // The confetti bursts in the space after the headline, never over text.
                        HStack(spacing: 0) {
                            headline(p)
                                .lnSerif(31)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        // Pinned to the headline's bottom, so it only rises into the space above.
                        .overlay(alignment: .bottomTrailing) {
                            // None at accessibility sizes, where the headline wraps into that space.
                            if p.isNewNumberOne && !reduceMotion && !typeSize.isAccessibilitySize {
                                RankInkConfetti(progress: confetti)
                                    .frame(width: 170, height: 90)
                                    .allowsHitTesting(false)
                            }
                        }
                        Text(RankFunCopy.landsSub(name: climb.name, p))
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                    }
                    VStack(spacing: 6) {
                        ForEach(shown) { row in rowView(row, number: number(of: row, in: shown), p) }
                    }
                    if p.estimated {
                        Label(RankFunCopy.sharpen, systemImage: "sparkle")
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                    }
                }
                // Inside the scroll view, so the new row's glow isn't cut.
                .padding(.horizontal, LN.edge)
                .padding(.bottom, Theme.spaceLG)
            }
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                Text(RankFunCopy.nextLine(climb.nextName))
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                Text(RankFunCopy.tapToContinue).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            }
            .padding(.top, Theme.spaceMD)
            .padding(.horizontal, LN.edge)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { advance() }
            .accessibilityIdentifier("rank.climb.continue")
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard ProcessInfo.processInfo.systemUptime >= readyAt else { return }
            advance()
        }
        .onAppear(perform: start)
        .task { await climbUp() }
    }

    @ViewBuilder
    private func headline(_ p: SpotPlacement) -> some View {
        if p.isNewNumberOne {
            Text(RankFunCopy.landsTitle(name: climb.name, p)).foregroundColor(Theme.accent)
        } else {
            Text(RankFunCopy.landsTitle(name: climb.name, p) + " ").foregroundColor(Theme.text)
                + Text(RankFunCopy.rankText(p)).foregroundColor(Theme.accent)
        }
    }

    /// A rank belongs to its place in the list, so the ones passed count down a place as it goes by.
    private func number(of row: ClimbInfo.Row, in shown: [ClimbInfo.Row]) -> Int {
        guard let at = shown.firstIndex(where: { $0.id == row.id }) else { return row.position }
        return climb.rows[at].position
    }

    private func rowView(_ row: ClimbInfo.Row, number: Int, _ p: SpotPlacement) -> some View {
        HStack(spacing: Theme.spaceMD) {
            Text("\(number)")
                .contentTransition(.numericText())
                .font(.system(.title3, design: .serif, weight: .semibold))
                .foregroundColor(row.isNew ? LN.faceColor(.loved) : LN.text2)
                .frame(minWidth: 26)
            if !typeSize.isAccessibilitySize {
                RankThumb(name: row.name, category: row.category, image: images[row.id], url: urls[row.id], size: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).ln(15.5, .semibold)
                    .foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                rowSub(row, p)
            }
            Spacer(minLength: Theme.spaceSM)
            if row.isNew, let pill = RankFunCopy.pill(p) {
                Text(pill).ln(12, .bold).foregroundColor(LN.ink)
                    .padding(.horizontal, 10).frame(minHeight: 26)
                    .background(Capsule().fill(LN.gradient))
                    .fixedSize()
                    // It's earned on landing.
                    .scaleEffect(landed || reduceMotion ? 1 : 0.6)
                    .opacity(landed ? 1 : 0)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, Theme.spaceSM)
        .frame(minHeight: 56)
        .background(row.isNew ? LN.card : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(row.isNew ? AnyShapeStyle(LN.gradient) : AnyShapeStyle(Color.clear), lineWidth: 1.5))
        .shadow(color: row.isNew ? LN.g1.opacity(landed ? 0.22 : 0.45) : .clear, radius: landed ? 10 : 18)
        .offset(y: row.isNew && !landed ? startOffset : 0)
        .opacity(row.isNew && !landed ? startOpacity : 1)
        .zIndex(row.isNew ? 1 : 0)
        .accessibilityElement(children: .combine)
    }

    /// With nobody to pass, the row still rises into its place from below.
    private var startOffset: CGFloat {
        passes == 0 ? CGFloat(ClimbMotion.startOffset(reduceMotion: reduceMotion)) : 0
    }

    private var startOpacity: Double {
        if reduceMotion { return 0 }
        return passes == 0 ? 0.3 : 1
    }

    @ViewBuilder
    private func rowSub(_ row: ClimbInfo.Row, _ p: SpotPlacement) -> some View {
        if row.isNew {
            Text(p.estimated ? RankFunCopy.placedLine(faceOffs: p.faceOffs)
                 : (climb.beatLine ?? RankFunCopy.meta([RankFunCopy.spotBand(row.bucket), "tonight"])))
                .lnMono(11.5).foregroundColor(LN.text2)
        } else {
            (Text(RankFunCopy.spotBand(row.bucket)).foregroundColor(LN.faceColor(row.bucket))
             + Text(row.tonight ? RankFunCopy.dot + "tonight" : "").foregroundColor(LN.text2))
                .lnMono(11.5)
        }
    }

    private func start() {
        let landTime = ClimbMotion.landTime(passing: passes)
        if !animates {
            landed = true
            confetti = 1
        } else if reduceMotion {
            withAnimation(Facelift.Motion.crossfade) { landed = true }
        } else {
            if passes == 0 {
                // The row climbs into its place from below (the mockup's `.clr.new`), then the tap.
                withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: ClimbMotion.riseDuration)
                    .delay(ClimbMotion.riseDelay)) { landed = true }
            }
            if climb.placement.isNewNumberOne {
                withAnimation(.easeOut(duration: 0.25).delay(landTime)) { confetti = 1 }
            }
        }
        LNHaptics.play([ClimbMotion.landHaptic(isNewNumberOne: climb.placement.isNewNumberOne)],
                       after: ClimbMotion.hapticDelay(reduceMotion: reduceMotion, animatesIn: animates, passing: passes))
        // It stays until a tap (Noah, Dec 23: moving on by itself was too fast to read).
        readyAt = ProcessInfo.processInfo.systemUptime + (animates && !reduceMotion ? landTime : 0)
    }

    /// Up the list one row at a time. Each step starts before the last has settled, so the springs
    /// run together into one smooth climb.
    private func climbUp() async {
        guard animates, !reduceMotion, passes > 0, slot == nil else { return }
        try? await Task.sleep(nanoseconds: UInt64(ClimbMotion.riseDelay * 1_000_000_000))
        for step in 1...passes {
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { slot = climb.rows.count - 1 - step }
            try? await Task.sleep(nanoseconds: UInt64(ClimbMotion.passGap * 1_000_000_000))
        }
        guard !Task.isCancelled else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { landed = true }
    }

    private func advance() {
        guard !finished else { return }
        LNHaptics.selection()
        finished = true
        onDone()
    }
}

/// About 250 ms of ink-line confetti for a new #1: short strokes, squiggles and sparkles that
/// burst out from just after the headline and stay put, never over text. Only a new #1 gets it; Reduce Motion gets none.
struct RankInkConfetti: View, Animatable {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { ctx, size in
            let t = CGFloat(min(max(progress, 0), 1))
            // Bursts from the left edge of its frame (just after the headline) out to the right.
            let origin = CGPoint(x: size.width * 0.08, y: size.height * 0.75)
            var state: UInt64 = 0x9E3779B97F4A7C15
            func next() -> CGFloat {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return CGFloat((state >> 33) % 10_000) / 10_000
            }
            for k in 0..<26 {
                // Out to the right and up (never down onto the line below the headline).
                let angle = -0.55 * .pi + next() * 0.65 * .pi
                let dist = (14 + next() * size.width * 0.78) * t
                let p = CGPoint(x: origin.x + cos(angle) * dist, y: origin.y + sin(angle) * dist * 0.75)
                guard p.x > 0, p.x < size.width, p.y > 0, p.y < size.height else { continue }
                let color = k % 3 == 0 ? Theme.accent : Theme.text
                var path = Path()
                switch k % 4 {
                case 0:   // a short line
                    path.move(to: p)
                    path.addLine(to: CGPoint(x: p.x + cos(angle) * 9, y: p.y + sin(angle) * 9))
                    ctx.stroke(path, with: .color(color), lineWidth: 1.5)
                case 1:   // a squiggle
                    path.move(to: p)
                    path.addCurve(to: CGPoint(x: p.x + 14, y: p.y - 3),
                                  control1: CGPoint(x: p.x + 4, y: p.y - 10), control2: CGPoint(x: p.x + 10, y: p.y + 7))
                    ctx.stroke(path, with: .color(color), lineWidth: 1.4)
                case 2:   // a plus
                    path.move(to: CGPoint(x: p.x - 4, y: p.y)); path.addLine(to: CGPoint(x: p.x + 4, y: p.y))
                    path.move(to: CGPoint(x: p.x, y: p.y - 4)); path.addLine(to: CGPoint(x: p.x, y: p.y + 4))
                    ctx.stroke(path, with: .color(color), lineWidth: 1.4)
                default:  // a dot ring
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)),
                               with: .color(color), lineWidth: 1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
