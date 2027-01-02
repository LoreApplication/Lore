import SwiftUI
import MapKit
import LoreCore

// The night page, abbreviated (Noah, Dec 23 2026: "a little abbreviated version of that, in the
// feed and in your nights"). One card for both, fed by LoreCore's `NightBrief`:
//
//   the photo | the route on its map      side by side on the night's own sky
//     (in the feed and in a profile's nights the photo has the whole width, and the map its own strip under it:
//     `bigPhoto`)
//     everyone's stars (`NightStars`) over the top of the first, once someone reacted
//   the name                    the score
//   who, and when
//   Dante → Bar Pisellino → Smalls
//   whatever the screen puts under it (the feed's reactions, comments and •••)
//
// A tap anywhere on the sky opens the night; one on a star says whose it is; the photo count opens the photos.
//
// It is made for a list you scroll fast: every tile's height is fixed before anything loads, the
// sky holds still, only the feed card nearest the middle moves (`NightCardStage`: its photos take
// turns and its route draws itself once), and the map is one picture (`NightBriefMapImages`) under pins drawn from the
// stops' places (`NightBriefMap`): never a live MapKit view in a list.

struct NightBriefCard<Footer: View>: View {
    let night: NightBrief
    /// The face beside the name. Nil on your own nights in your profile.
    let face: NightCardFace?
    /// Who a tap on the face and name opens.
    let ownerRef: FriendRef?
    /// Opens the night's page.
    let onOpen: (() -> Void)?
    /// Opens the photos full screen, at the one that's up. Nil: the photos are only on the night's page.
    let onPhotos: ((String) -> Void)?
    /// In the feed, with nothing open over it: it may move when it's the card nearest the middle.
    let takesTurns: Bool
    /// Who reacted, newest first: a constellation over the top of the photo. It never changes the card's height.
    let stars: [NightReaction]
    @Binding var pick: StarPick
    /// Your own night with no score: "Rank it" in the score's place.
    let rankIt: RankItOnCard.Offer?
    /// The photo fills the card's width, with nothing beside it; the map is under it (`LaunchFlags.feedCardMap`).
    let bigPhoto: Bool
    let footer: () -> Footer

    init(night: NightBrief, face: NightCardFace? = nil, ownerRef: FriendRef? = nil, onOpen: (() -> Void)? = nil,
         onPhotos: ((String) -> Void)? = nil, takesTurns: Bool = false, stars: [NightReaction] = [],
         pick: Binding<StarPick> = .constant(StarPick()), rankIt: RankItOnCard.Offer? = nil,
         bigPhoto: Bool = false, @ViewBuilder footer: @escaping () -> Footer) {
        self.night = night
        self.face = face
        self.ownerRef = ownerRef
        self.onOpen = onOpen
        self.onPhotos = onPhotos
        self.takesTurns = takesTurns
        self.stars = stars
        _pick = pick
        self.rankIt = rankIt
        self.bigPhoto = bigPhoto
        self.footer = footer
    }

    @Environment(\.colorScheme) private var scheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CGFloat(NightSkyV4Layout.cardSkyRadius), style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            front
                .clipShape(shape)
                .contentShape(shape)
                .shadow(color: NightSkyType.blockShadow(dark: scheme == .dark), radius: 9, x: 0, y: 6)
                .modifier(NightSkyOpenTap(onOpen: onOpen))
            footer()
        }
        .padding(CGFloat(SpruceCard.inset))
        .spruceNightCard()
    }

    /// The night on its own sky; on plain night ink when its date isn't known.
    @ViewBuilder private var front: some View {
        if let moment = night.moment {
            NightSkyPanel(sky: NightSkyCache.sky(moment),
                          slot: NightBriefLayout.moonSlot(leadsWithSky: night.tiles == [.sky])) { content }
        } else {
            content.background(NightBriefInk.ground)
        }
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The map under the big photo, with its names. Nil with no photo or no place: nothing is under it.
    private var strip: NightBriefMapNames? {
        guard bigPhoto, LaunchFlags.feedCardMap, !night.photos.isEmpty, !night.pins.isEmpty else { return nil }
        return NightBriefMapNames(night, measure: NightBriefNameLabel.measure(typeSize))
    }

    private var content: some View {
        let strip = strip
        // The words start this much further in than the tiles.
        let inset = CGFloat(NightSkyV4Layout.cardWordsInset - NightSkyV4Layout.cardPrintInset)
        return VStack(alignment: .leading, spacing: 0) {
            NightBriefTiles(night: night, onPhotos: onPhotos, takesTurns: takesTurns, stars: stars, bigPhoto: bigPhoto,
                            strip: strip, pick: $pick)
            NightBriefWords(night: night, face: face, ownerRef: ownerRef, onOpen: onOpen, rankIt: rankIt, strip: strip,
                            inset: inset)
                .padding(.horizontal, inset)
                .padding(.top, Theme.spaceMD)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(CGFloat(NightSkyV4Layout.cardPrintInset))
        .padding(.bottom, 2)
    }
}

extension NightBriefCard where Footer == EmptyView {
    /// The card with nothing under it.
    init(night: NightBrief, face: NightCardFace? = nil, ownerRef: FriendRef? = nil, onOpen: (() -> Void)? = nil,
         onPhotos: ((String) -> Void)? = nil) {
        self.init(night: night, face: face, ownerRef: ownerRef, onOpen: onOpen, onPhotos: onPhotos,
                  footer: { EmptyView() })
    }
}

/// The card's fixed inks: the sky is the same dark night in light and dark mode.
private enum NightBriefInk {
    /// Under a card with no stars, and under a photo until it arrives (or if it can't).
    static let ground = LinearGradient(colors: [skyInk(NightSkyInk.gradient[0].0), skyInk(NightSkyInk.gradient[3].0)],
                                       startPoint: .top, endPoint: .bottom)
    static let photoGround = LinearGradient(colors: [skyInk(0x3A2B40), skyInk(0x221A28)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)
    static let map = skyInk(0x262031)
    /// Dusk behind the stars, over a photo or a map.
    static let dusk = LinearGradient(stops: [(0.8, 0), (0.62, 0.55), (0, 1)].map {
        .init(color: skyInk(NightSkyInk.gradient[0].0).opacity($0.0), location: $0.1)
    }, startPoint: .top, endPoint: .bottom)
    static let edge = Color.white.opacity(0.08)
    static let street = Color.white.opacity(0.06)
    static let pin = Gradient(stops: FaceliftPalette.pastel.map {
        Gradient.Stop(color: faceliftRGB($0.hex), location: CGFloat($0.location))
    })
}

// MARK: - The top row

/// The photo with the map, or a second photo, beside it; the map alone; or room for the moon.
private struct NightBriefTiles: View {
    let night: NightBrief
    let onPhotos: ((String) -> Void)?
    let takesTurns: Bool
    let stars: [NightReaction]
    let bigPhoto: Bool
    /// The map under the big photo.
    let strip: NightBriefMapNames?
    @Binding var pick: StarPick

    @ObservedObject private var stage = NightCardStage.shared
    /// Which of `night.turns` is up.
    @State private var turn = 0
    /// The photo a swipe settled on, of all the night's. They stop taking turns until the card leaves the screen.
    @State private var swiped: Int?
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.tabPageHidden) private var tabPageHidden
    @Environment(\.tabSky) private var sky

    /// The photos that take turns here.
    private var turns: [String] { bigPhoto ? night.allTurns : night.turns }

    private var canSwipe: Bool { bigPhoto && LaunchFlags.feedPhotoSwipe && night.photos.count > 1 }

    /// The photo that's up, of all the night's.
    private var photoUp: Int {
        if let swiped { return NightPhotoSwipe.clamped(swiped, of: night.photos.count) }
        let turns = turns
        return turns.indices.contains(turn) ? night.photos.firstIndex(of: turns[turn]) ?? 0 : 0
    }

    private var openPhotos: (() -> Void)? {
        onPhotos.map { open in { if night.photos.indices.contains(photoUp) { open(night.photos[photoUp]) } } }
    }

    private func moves(inSight: Bool) -> Bool {
        NightTurns.moves(inSight: inSight, still: MotionEnv.still, reduceMotion: reduceMotion, lowPower: lowPower,
                         voiceOver: voiceOver)
    }

    /// It's this card's turn, and nothing is in front of it.
    private var isUp: Bool {
        moves(inSight: takesTurns && stage.active == night.id && !tabPageHidden && sky?.resting != true
              && scenePhase == .active)
    }

    /// How much of the route is drawn: all of it, unless this card still has to draw it.
    private var line: Double { moves(inSight: takesTurns) && !stage.drawn.contains(night.id) ? 0 : 1 }

    private struct Turn: Equatable {
        let isUp: Bool
        let index: Int
        let isSwiped: Bool
    }

    var body: some View {
        tiles
            .background { if takesTurns { NightCardProbe(id: night.id) } }
            .task(id: Turn(isUp: isUp, index: turn, isSwiped: swiped != nil)) { if isUp { await takeTurn() } }
            .onDisappear {
                turn = 0
                swiped = nil
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: DispatchQueue.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }

    /// Draws the route the first time, then fades to the next photo once it's on this phone and this one
    /// has had its time. One that won't load leaves this one up.
    @MainActor
    private func takeTurn() async {
        if !stage.drawn.contains(night.id) {
            withAnimation(.easeInOut(duration: NightTurns.draw)) { stage.draw(night.id) }
        }
        guard swiped == nil else { return }
        let photos = turns
        guard let next = NightTurns.next(after: turn, of: photos.count), let url = URL(string: photos[next]) else { return }
        let until = Date().addingTimeInterval(NightTurns.hold)
        guard (try? await PhotoLoader.image(url)) != nil,
              (try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))) != nil else { return }
        withAnimation(.easeInOut(duration: NightTurns.fade)) { turn = next }
    }

    @ViewBuilder private var tiles: some View {
        let tiles = night.tiles
        switch tiles.first {
        case .photo? where bigPhoto:
            VStack(spacing: CGFloat(NightBriefLayout.gap)) {
                lead.frame(height: CGFloat(NightBriefLayout.bigPhotoHeight))
                if let strip { mapStrip(strip) }
            }
        case .photo?:
            HStack(spacing: CGFloat(NightBriefLayout.gap)) {
                lead
                if tiles.count > 1 {
                    side(tiles[1]).frame(width: CGFloat(NightBriefLayout.sideWidth))
                }
            }
            .frame(height: CGFloat(NightBriefLayout.photoHeight))
        case .map?:
            NightBriefMapView(pins: night.pins, area: night.area, line: line, head: Constellation.cardHeight)
                .overlay(alignment: .top) { inSky(dusk: true) }
                .modifier(NightBriefTileShape())
                .frame(height: CGFloat(NightBriefLayout.mapHeight))
        case .sky?:
            Color.clear
                .frame(height: CGFloat(NightBriefLayout.skyHeight))
                .overlay(alignment: .top) { inSky(dusk: false).padding(.trailing, CGFloat(NightBriefLayout.moonRoom)) }
                .accessibilityHidden(true)
        case nil:
            EmptyView()
        }
    }

    /// Everyone's stars, over the top of what leads the card: they come and go without moving anything.
    private func inSky(dusk: Bool) -> some View {
        ZStack(alignment: .top) {
            if !stars.isEmpty {
                if dusk {
                    NightBriefInk.dusk
                        .frame(height: CGFloat(Constellation.cardHeight) * 1.5)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                NightStars(stars: stars, night: night.id, moves: takesTurns, pick: $pick)
                    .transition(.opacity)
            }
        }
        .animation(Facelift.Motion.crossfade, value: stars.isEmpty)
    }

    /// The photo that's up, over the ones before it, so each fades in over the last and the first is
    /// there again as they fade out.
    private var lead: some View {
        Group {
            if canSwipe {
                NightBriefSwipe(photos: night.photos, up: photoUp, swiped: $swiped) { turning }
            } else {
                turning
            }
        }
        .overlay(alignment: .top) { inSky(dusk: true) }
        .modifier(NightBriefTileShape())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(canSwipe || night.photos.count == 1 ? "Photo" : "Photos, \(night.photos.count)")
        .modifier(NightBriefPhotosAction(onPhotos: openPhotos))
        .modifier(NightBriefPhotoSteps(count: canSwipe ? night.photos.count : 0, up: photoUp, swiped: $swiped))
        .overlay(alignment: .bottomTrailing) { countChip }
    }

    private var turning: some View {
        ZStack {
            ForEach(Array(turns.prefix(turn + 1).enumerated()), id: \.offset) { i, url in
                NightBriefPhoto(url: url)
                    .zIndex(Double(i))
                    .transition(.opacity)
            }
        }
    }

    /// The photo count, under the stars, in a 44 pt tap area of its own when it opens the photos. VoiceOver opens
    /// them from the photo itself.
    @ViewBuilder private var countChip: some View {
        if let count = night.photoCount {
            let chip = FeedPhotoCountChip(count: count, at: canSwipe ? photoUp : nil).padding(Theme.spaceSM)
            if let openPhotos {
                Button(action: openPhotos) {
                    chip.frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget, alignment: .bottomTrailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            } else {
                chip.allowsHitTesting(false).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func side(_ tile: NightBrief.Tile) -> some View {
        if case .photo(let url) = tile {
            NightBriefPhoto(url: url, tile: CGFloat(max(NightBriefLayout.sideWidth, NightBriefLayout.photoHeight)))
                .modifier(NightBriefTileShape())
                .accessibilityHidden(true)
        } else {
            map
        }
    }

    /// The route across the card, under the photo. VoiceOver reads the stops here, once.
    private func mapStrip(_ strip: NightBriefMapNames) -> some View {
        NightBriefMapView(pins: night.pins, area: night.area, line: line, names: strip)
            .modifier(NightBriefTileShape())
            .frame(height: CGFloat(NightBriefLayout.stripHeight))
            .overlay {
                Color.clear
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel(night.routeSpoken ?? "")
            }
    }

    private var map: some View {
        NightBriefMapView(pins: night.pins, area: night.area, line: line)
            .modifier(NightBriefTileShape())
    }
}

/// Which feed card moves: the one nearest the middle, once the feed has rested on it. Only a new answer
/// redraws anything, never the scroll itself.
@MainActor
final class NightCardStage: ObservableObject {
    static let shared = NightCardStage()

    @Published private(set) var active: String?
    /// The nights whose route has drawn itself since the app opened.
    @Published private(set) var drawn: Set<String> = []
    private var cards: [String: Double] = [:]
    private var settling: Task<Void, Never>?

    /// How far a card is from the middle (`NightTurns.distance`). Nil: not well on the screen.
    func report(_ id: String, _ distance: Double?) {
        guard cards[id] != distance else { return }
        cards[id] = distance
        if distance == nil, active == id { active = nil }
        settling?.cancel()
        settling = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(NightTurns.settle))) != nil, let self else { return }
            let next = NightTurns.nearest(self.cards, current: self.active)
            if next != self.active { self.active = next }
        }
    }

    func draw(_ id: String) { drawn.insert(id) }
}

/// Behind a card's top row: tells the stage where it is.
private struct NightCardProbe: View {
    let id: String

    var body: some View {
        GeometryReader { geo in
            let frame = geo.frame(in: .global)
            Color.clear.onChange(of: NightTurns.distance(top: Double(frame.minY), bottom: Double(frame.maxY),
                                                         screen: Double(UIScreen.main.bounds.height)), initial: true) { _, distance in
                NightCardStage.shared.report(id, distance)
            }
        }
        .onDisappear { NightCardStage.shared.report(id, nil) }
        .accessibilityHidden(true)
    }
}

/// A tile's corners, concentric with the sky's, and its hairline of light.
private struct NightBriefTileShape: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(NightSkyV4Layout.cardPrintRadius), style: .continuous)
        content
            .clipShape(shape)
            .overlay { shape.strokeBorder(NightBriefInk.edge, lineWidth: 1) }
            .contentShape(shape)
    }
}

/// The photos under a sideways finger. Until the first swipe it is whatever was there; from then on only the
/// photo that's up and the one each side of it are loaded.
private struct NightBriefSwipe<Resting: View>: View {
    let photos: [String]
    let up: Int
    @Binding var swiped: Int?
    @ViewBuilder let resting: () -> Resting

    @State private var drag: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if swiped == nil {
                    resting()
                } else {
                    ForEach(NightPhotoSwipe.near(up, of: photos.count), id: \.self) { i in
                        NightBriefPhoto(url: photos[i])
                            .frame(width: geo.size.width, height: geo.size.height)
                            .offset(x: CGFloat(i - up) * geo.size.width + drag)
                            .transition(.identity)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .background { SidewaysPan { move($0, width: geo.size.width) } }
        }
        .onDisappear { drag = 0 }
    }

    private func move(_ phase: SidewaysPan.Phase, width: CGFloat) {
        switch phase {
        case .began:
            drag = 0
            swiped = up
        case .moved(let x):
            drag = CGFloat(NightPhotoSwipe.offset(Double(x), at: up, of: photos.count, width: Double(width)))
        case .ended(let x, let speed):
            settle(NightPhotoSwipe.settles(from: up, of: photos.count, moved: Double(x), speed: Double(speed), width: Double(width)))
        case .cancelled:
            settle(up)
        }
    }

    private func settle(_ index: Int) {
        withAnimation(reduceMotion ? nil : Facelift.Motion.quick) {
            swiped = index
            drag = 0
        }
    }
}

/// Sideways drags that start over the view it's behind. Its recognizer is on the list around it, so taps, the
/// stars and the chip over the photo are never in its way; an up or down drag fails it at once and the list
/// scrolls; and the swipe back from the screen's edge still wins.
struct SidewaysPan: UIViewRepresentable {
    enum Phase {
        case began
        case moved(CGFloat)
        /// How far, and how fast in points a second.
        case ended(CGFloat, CGFloat)
        case cancelled
    }

    let onDrag: (Phase) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.onDrag = onDrag
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.onDrag = onDrag }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) { view.detach() }

    @MainActor
    final class ProbeView: UIView, UIGestureRecognizerDelegate {
        var onDrag: ((Phase) -> Void)?
        private(set) var pan: UIPanGestureRecognizer?

        /// Taps and stars go through it: the drag is on the list.
        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let list = ancestor else { return }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            list.addGestureRecognizer(pan)
            self.pan = pan
        }

        func detach() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            pan = nil
        }

        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began:
                // From where it was recognized, so the photo doesn't jump to the finger.
                pan.setTranslation(.zero, in: self)
                onDrag?(.began)
            case .changed: onDrag?(.moved(pan.translation(in: self).x))
            case .ended: onDrag?(.ended(pan.translation(in: self).x, pan.velocity(in: self).x))
            case .cancelled, .failed: onDrag?(.cancelled)
            default: break
            }
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            bounds.contains(touch.location(in: self))
        }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === pan, let pan else { return true }
            let moved = pan.translation(in: self)
            return NightPhotoSwipe.begins(x: Double(moved.x), y: Double(moved.y))
        }

        /// The list waits for this to say it isn't sideways.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other is UIScreenEdgePanGestureRecognizer
        }
    }
}

/// VoiceOver on photos you can swipe: "Photo, 2 of 5", and a swipe up or down goes to another.
private struct NightBriefPhotoSteps: ViewModifier {
    /// 0: they can't be.
    let count: Int
    let up: Int
    @Binding var swiped: Int?

    func body(content: Content) -> some View {
        if count > 1 {
            content
                .accessibilityValue(NightPhotoSwipe.place(up, of: count))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: swiped = NightPhotoSwipe.clamped(up + 1, of: count)
                    case .decrement: swiped = NightPhotoSwipe.clamped(up - 1, of: count)
                    @unknown default: break
                    }
                }
        } else {
            content
        }
    }
}

/// VoiceOver on the photo: "Photos, 3", and its action opens them.
private struct NightBriefPhotosAction: ViewModifier {
    let onPhotos: (() -> Void)?

    func body(content: Content) -> some View {
        if let onPhotos {
            content
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the photos")
                .accessibilityAction { onPhotos() }
        } else {
            content.accessibilityAddTraits(.isImage)
        }
    }
}

/// A photo filling its tile, over dusk while it loads or if it can't: never a grey box.
private struct NightBriefPhoto: View {
    let url: String
    /// Its longer side, beside the lead photo.
    var tile: CGFloat? = nil

    var body: some View {
        NightBriefInk.photoGround
            .overlay {
                CachedImage(url: URL(string: url), tile: tile) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        // A link that ran out: the screen signs its photos again.
                        Color.clear.onAppear { SignedPhotoFailure.report(url) }
                    default:
                        Color.clear
                    }
                }
            }
            .clipped()
    }
}

/// The night's route, small: its stops at their real places joined in order by the night page's
/// pink dots, over Apple's map of those streets. One stop is a pin. Until the map comes, and
/// offline, the pins are on a drawn ground with the neighbourhood's name.
struct NightBriefMapView: View {
    let pins: [NightBriefPin]
    let area: String?
    /// How much of the route is drawn, 0 to 1. The rest of it is there, faint.
    var line: Double = 1
    /// Kept clear of pins at the top.
    var head = NightBriefMap.margin
    /// The feed's strip: the places' names, when they all fit.
    var names: NightBriefMapNames? = nil

    /// The picture, and the ground it's of: never under another night's pins.
    @State private var map: (of: NightBriefMapImages.Wanted, image: UIImage)?
    @Environment(\.displayScale) private var displayScale

    private var foot: Double { area == nil && names == nil ? NightBriefMap.margin : NightBriefMap.foot }

    var body: some View {
        GeometryReader { geo in
            let wanted = NightBriefMapImages.Wanted(pins: pins, size: geo.size, head: head, foot: foot, scale: displayScale)
            // One already made is there on the first frame, so a card scrolled back to never blinks.
            let picture = map.flatMap { $0.of == wanted ? $0.image : nil }
                ?? wanted.flatMap { NightBriefMapImages.shared.ready($0) }
            let labels = names?.labels(width: Double(geo.size.width), height: Double(geo.size.height)) ?? []
            ZStack {
                if let picture {
                    Image(uiImage: picture).resizable()
                } else {
                    Canvas { context, size in Self.drawGround(&context, size: size) }
                }
                NightBriefRoute(pins: pins, head: head, foot: foot, line: line)
                ForEach(Array(labels.enumerated()), id: \.offset) { _, label in
                    NightBriefNameLabel(name: label.name)
                        .frame(width: CGFloat(label.width), height: CGFloat(label.height))
                        .position(x: CGFloat(label.left + label.width / 2), y: CGFloat(label.top + label.height / 2))
                }
            }
            // The map names its own streets, and Apple's mark sits at its foot.
            .overlay(alignment: .bottomLeading) { if picture == nil, labels.isEmpty { areaLabel } }
            .task(id: wanted) {
                guard let wanted else { map = nil; return }
                let image = await NightBriefMapImages.shared.image(wanted)
                guard !Task.isCancelled else { return }
                map = image.map { (of: wanted, image: $0) }
            }
            // A lazy list keeps the state of every card it has shown, so a long scroll held every map
            // it passed. `NightBriefMapImages` keeps the latest.
            .onDisappear { map = nil }
        }
        .background(NightBriefInk.map)
        // The stops are read out in the route under it.
        .accessibilityHidden(true)
    }

    @ViewBuilder private var areaLabel: some View {
        if let area {
            Text(area)
                .font(NightSkyType.mono(CGFloat(NightSkyV4Layout.captionSize)))
                .foregroundColor(skyInk(NightSkyInk.date))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.bottom, 8)
        }
    }

    /// Faint slanted lines, as on the night page's drawn map.
    private static func drawGround(_ context: inout GraphicsContext, size: CGSize) {
        var lines = Path()
        for x in stride(from: -size.height * 0.36, to: size.width, by: 26) {
            lines.move(to: CGPoint(x: x, y: 0))
            lines.addLine(to: CGPoint(x: x + size.height * 0.36, y: size.height))
        }
        for y in stride(from: CGFloat(10), to: size.height + size.width * 0.28, by: 22) {
            lines.move(to: CGPoint(x: 0, y: y))
            lines.addLine(to: CGPoint(x: size.width, y: y - size.width * 0.28))
        }
        context.stroke(lines, with: .color(NightBriefInk.street), lineWidth: 1.5)
    }
}

/// A place's name on the feed card's map, on a little of the map's own dark so streets never run through it.
private struct NightBriefNameLabel: View {
    let name: String

    @Environment(\.dynamicTypeSize) private var typeSize

    private static let padding = CGSize(width: 5, height: 1)

    private static func font(_ typeSize: DynamicTypeSize) -> UIFont {
        .systemFont(ofSize: Theme.scaledSize(12, relativeTo: .caption1, at: typeSize), weight: .semibold)
    }

    /// Nil at the accessibility sizes: those names are only ever in the words, which grow with them.
    static func measure(_ typeSize: DynamicTypeSize) -> ((String) -> (width: Double, height: Double))? {
        guard !typeSize.isAccessibilitySize else { return nil }
        let font = font(typeSize)
        return { name in
            let size = (name as NSString).size(withAttributes: [.font: font])
            return (Double((size.width + 2 * padding.width).rounded(.up)) + 1,
                    Double((size.height + 2 * padding.height).rounded(.up)))
        }
    }

    var body: some View {
        Text(name)
            .font(Font(Self.font(typeSize)))
            .foregroundColor(skyInk(NightSkyInk.title))
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(NightBriefInk.map.opacity(0.78), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// The route in words, which takes no room when the map above it names every place (`NightBriefMapNames`).
/// A layout, so it is settled with the card's width and nothing moves after.
private struct NightBriefRouteLine: Layout {
    let strip: NightBriefMapNames?
    /// How much further in than the map it is, each side.
    let inset: CGFloat

    private func isOnMap(_ width: CGFloat?) -> Bool {
        guard let strip, let width else { return false }
        return strip.labels(width: Double(width + 2 * inset)) != nil
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let line = subviews.first, !isOnMap(proposal.width) else { return .zero }
        return line.sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: proposal.width, height: nil))
    }
}

/// The pins and the dots between them. Animatable, so the dots run from stop to stop as `line` grows.
private struct NightBriefRoute: View, Animatable {
    let pins: [NightBriefPin]
    let head: Double
    let foot: Double
    var line: Double

    var animatableData: Double {
        get { line }
        set { line = newValue }
    }

    private static let pinRadius: CGFloat = 11
    private static let dotRadius: CGFloat = 4.5

    var body: some View {
        Canvas { context, size in drawRoute(&context, size: size) }
    }

    private func drawRoute(_ context: inout GraphicsContext, size: CGSize) {
        let at = NightBriefMap.points(pins, width: Double(size.width), height: Double(size.height), head: head, foot: foot)
            .map { CGPoint(x: $0.x, y: $0.y) }
        if at.count > 1 {
            let ink = faceliftRGB(FaceliftPalette.pastel[0].hex)
            func stroke(_ points: [CGPoint], _ color: Color) {
                var route = Path()
                route.addLines(points)
                context.stroke(route, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.5, 7]))
            }
            if line < 1 { stroke(at, ink.opacity(0.35)) }
            stroke(RouteTrim.points(at.map { CirclePoint(x: Double($0.x), y: Double($0.y)) },
                                    head: line * Double(at.count - 1)).map { CGPoint(x: $0.x, y: $0.y) }, ink)
        }
        for (i, point) in at.enumerated() {
            let numbered = NightBriefMap.isNumbered(i, of: at.count)
            drawPin(&context, at: point, number: numbered ? pins[i].number : nil)
        }
    }

    private func drawPin(_ context: inout GraphicsContext, at point: CGPoint, number: Int?) {
        func disc(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
        }
        let radius = number == nil ? Self.dotRadius : Self.pinRadius
        context.fill(disc(radius + 5), with: .color(faceliftRGB(FaceliftPalette.pastel[0].hex).opacity(0.18)))
        context.fill(disc(radius + 2), with: .color(NightBriefInk.map))
        context.fill(disc(radius), with: .linearGradient(NightBriefInk.pin,
                                                         startPoint: CGPoint(x: point.x - radius, y: point.y - radius),
                                                         endPoint: CGPoint(x: point.x + radius, y: point.y + radius)))
        if let number {
            context.draw(Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundColor(Facelift.Colors.ink),
                         at: point)
        }
    }
}

/// The cards' maps, each a picture made once by MapKit and kept while the app is open: Apple's map in
/// its dark colors, cut to the ground under the pins, with Apple's mark on it.
@MainActor
final class NightBriefMapImages {
    static let shared = NightBriefMapImages()

    struct Wanted: Hashable {
        let ground: NightBriefGround
        let size: CGSize
        let scale: CGFloat

        init?(pins: [NightBriefPin], size: CGSize, head: Double = NightBriefMap.margin, foot: Double, scale: CGFloat) {
            guard size.width > 1, size.height > 1,
                  let ground = NightBriefMap.ground(pins, width: Double(size.width), height: Double(size.height), head: head, foot: foot)
            else { return nil }
            self.ground = ground
            self.size = size
            self.scale = scale
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(ground)
            hasher.combine(size.width)
            hasher.combine(size.height)
            hasher.combine(scale)
        }

        /// `ground` in MapKit's points, whose world is the same square, only bigger.
        var mapRect: MKMapRect {
            let world = MKMapSize.world
            return MKMapRect(x: ground.x * world.width, y: ground.y * world.height,
                             width: ground.width * world.width, height: ground.height * world.height)
        }
    }

    /// Makes one. Tests swap it: a test never asks Apple for a map.
    var make: (Wanted) async -> UIImage? = { await NightBriefMapImages.snapshot($0) }

    private var made: [Wanted: UIImage] = [:]
    private var order: [Wanted] = []
    private var underWay: [Wanted: Task<UIImage?, Never>] = [:]
    /// About as much memory either way: the feed's strip is twice the size of the map beside a photo.
    static let limit = LaunchFlags.feedCardMap ? 40 : 80

    func ready(_ wanted: Wanted) -> UIImage? { made[wanted] }

    /// How long a card is on screen before its map is asked for: one flicked past never is.
    static let pause: UInt64 = 150_000_000

    /// Nil when it can't be made (offline): the card keeps its drawn ground, and asks again the next
    /// time it comes on screen.
    func image(_ wanted: Wanted) async -> UIImage? {
        if let image = made[wanted] { return image }
        guard (try? await Task.sleep(nanoseconds: Self.pause)) != nil else { return nil }
        if let image = made[wanted] { return image }
        if let task = underWay[wanted] { return await task.value }
        let make = make
        let task = Task { await make(wanted) }
        underWay[wanted] = task
        let image = await task.value
        underWay[wanted] = nil
        if let image, made[wanted] == nil {
            made[wanted] = image
            order.append(wanted)
            if order.count > Self.limit { made[order.removeFirst()] = nil }
        }
        return image
    }

    private static func snapshot(_ wanted: Wanted) async -> UIImage? {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
        let options = MKMapSnapshotter.Options()
        options.mapRect = wanted.mapRect
        options.size = wanted.size
        let look = MKStandardMapConfiguration(elevationStyle: .flat)
        look.pointOfInterestFilter = .excludingAll
        options.preferredConfiguration = look
        options.traitCollection = UITraitCollection { traits in
            traits.userInterfaceStyle = .dark
            traits.displayScale = wanted.scale
        }
        return try? await MKMapSnapshotter(options: options).start().image
    }
}

// MARK: - The words

/// The name with the score, who with when, and the stops. Each grows with the text size; at
/// accessibility sizes every pair stacks and nothing is cut.
private struct NightBriefWords: View {
    let night: NightBrief
    let face: NightCardFace?
    let ownerRef: FriendRef?
    let onOpen: (() -> Void)?
    let rankIt: RankItOnCard.Offer?
    /// The map over them, and how much further in than it they start.
    let strip: NightBriefMapNames?
    let inset: CGFloat

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var faceBase: CGFloat = 26

    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            nameAndScore
            if hasWho || !night.date.isEmpty { whoAndWhen.padding(.top, Theme.spaceXS) }
            route
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: The name and the score

    private var nameAndScore: some View {
        let row = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.spaceMD))
        return row {
            name.frame(maxWidth: .infinity, alignment: .leading)
            if let score = night.score {
                scoreView(score)
            } else if let rankIt {
                // Its 44 pt target is taller than the row it takes.
                RankItOnCard(offer: rankIt)
                    .onNightSky(shadow: false)
                    .padding(.vertical, large ? 0 : -6)
            }
        }
    }

    private var name: some View {
        let size = Theme.scaledSize(CGFloat(NightBriefLayout.titleSize), relativeTo: .title1, at: typeSize)
        return Text(night.title)
            .font(NightSkyType.title(size))
            .tracking(-size * 0.02)
            .foregroundColor(skyInk(NightSkyInk.title))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .onNightSky(lineHeight: NightSkyType.titleLineHeight(size))
            .modifier(NightSkyOpenTraits(onOpen: onOpen))
    }

    private func scoreView(_ score: NightSkyV4Score) -> some View {
        let points = Theme.scaledSize(CGFloat(NightBriefLayout.scoreSize * (score.isNumber ? 1 : 0.62)),
                                      relativeTo: .title2, at: typeSize)
        let caption = Theme.scaledSize(CGFloat(NightSkyV4Layout.captionSize), relativeTo: .caption2, at: typeSize)
        return NightSkyScore(text: score.text, caption: score.caption, size: points, captionSize: caption,
                             alignment: large ? .leading : .trailing,
                             font: NightSkyType.score(points), captionFont: NightSkyType.mono(caption))
            .fixedSize(horizontal: !large, vertical: true)
            .onNightSky(shadow: false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(score.spoken)
    }

    // MARK: Who and when

    private var hasWho: Bool { !night.who.isEmpty || night.company != nil }

    private var whoAndWhen: some View {
        let row = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceXS))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceSM))
        return row {
            if hasWho { whoLink.frame(maxWidth: .infinity, alignment: .leading) }
            if !night.date.isEmpty { dateText }
        }
    }

    /// The face and name open their profile, from a 44 pt tap area taller than the row they take.
    @ViewBuilder private var whoLink: some View {
        if let ownerRef {
            ProfileLink(ref: ownerRef) {
                whoLabel
                    .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .padding(.vertical, large ? 0 : -8)
        } else {
            whoLabel
        }
    }

    private var whoLabel: some View {
        HStack(spacing: Theme.spaceSM) {
            if let face {
                PastelFaceView(key: face.key, name: face.name, photoURL: face.photoURL, size: min(faceBase, 44))
            }
            whoText
                .font(.system(size: Theme.scaledSize(CGFloat(NightSkyV4Layout.peopleSize), relativeTo: .subheadline,
                                                     at: typeSize)))
                .multilineTextAlignment(.leading)
                .lineLimit(large ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .onNightSky()
        }
    }

    private var whoText: Text {
        let company = Text(night.company ?? "").foregroundColor(skyInk(NightSkyInk.with))
        guard !night.who.isEmpty else { return company }
        let name = Text(night.who).fontWeight(.semibold).foregroundColor(skyInk(NightSkyInk.title))
        return night.company == nil ? name : name + Text(" ") + company
    }

    private var dateText: some View {
        OnlyMeDated(nightId: night.id, color: skyInk(NightSkyInk.date)) { mono(night.date) }
            .fixedSize(horizontal: !large, vertical: true)
            .layoutPriority(1)
    }

    // MARK: The route

    @ViewBuilder private var route: some View {
        if let spoken = night.routeSpoken {
            NightBriefRouteLine(strip: strip, inset: inset) {
                mono(FeedPostCard.routeText(night.stops.map(\.name), large: large))
                    .lineLimit(large ? nil : NightBriefLayout.routeLines)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(spoken)
                    .padding(.top, 6)
            }
            .clipped()
            // With a map over it, the map reads the stops out.
            .accessibilityHidden(strip != nil)
        }
    }

    /// The sky's mono, as the night page sets its date.
    private func mono(_ text: String) -> some View {
        let size = Theme.scaledSize(CGFloat(NightSkyV4Layout.dateSize), relativeTo: .caption1, at: typeSize)
        return Text(text)
            .font(NightSkyType.mono(size))
            .foregroundColor(skyInk(NightSkyInk.date))
            .multilineTextAlignment(.leading)
            .onNightSky(lineHeight: size * CGFloat(NightSkyV4Layout.dateLine / NightSkyV4Layout.dateSize))
    }
}

// MARK: - Hall of Fame, in one line

/// Hall of Fame on the short card: the orb and "Maya put this in their Hall of Fame", one line
/// tall. The night's page has it with the faces (`HallOfFameFriendsLine`).
struct HallOfFameShortLine: View {
    /// From `words(people:mine:ownerName:youToo:)`.
    let words: String

    /// "Maya and Jake put this in their Hall of Fame. You did too." Nil when nobody has.
    ///
    /// - `mine`: you marked it (your own night). `ownerName`: on a friend's night, set when the
    ///   owner put it in theirs. `youToo`: you put your side of a friend's night in yours.
    static func words(people: [HallOfFamePerson], mine: Bool, ownerName: String?, youToo: Bool) -> String? {
        var names = people.map(\.name)
        if let ownerName { names.insert(ownerName, at: 0) }
        guard let parts = HallOfFame.friendsLineParts(names) else {
            return mine ? "You put this in your Hall of Fame" : nil
        }
        let line = parts.bold + parts.rest
        return mine || youToo ? "\(line). \(HallOfFame.youToo)." : line
    }

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            HallOfFameOrb(size: 24, breathes: false, outlined: false)
            Text(words)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
        .accessibilityIdentifier("hof.friends")
    }
}

// MARK: - From the app's nights

extension NightBrief {
    /// A night as the feed and friends' profiles have it.
    init(post: FeedPost, showScore: Bool) {
        let chip = FeedPostCard.cardContent(post, showScore: showScore, photoCount: 0).chip
        self.init(id: post.id, title: post.title, who: post.who, person: post.person, nightDate: post.nightDate,
                  dateLabel: post.dateLabel, posted: post.when,
                  stops: post.stops.map {
                      NightBriefStop(name: $0.name, subtype: $0.subtype, minutes: $0.timeMinutes, area: $0.area,
                                     latitude: $0.latitude, longitude: $0.longitude)
                  },
                  photos: post.photosCoverFirst, picked: post.topPicks,
                  score: NightSkyV4Words.score(chip, isOwn: FeedPostCard.isOwn(post)))
    }

    /// One of your own nights, for your profile: no name on it, since every night there is yours.
    /// `stops` in the night's saved order, `photos` cover first, `pill` as the night page's
    /// (`NightRecapView.pill`).
    init(own ev: Evening, stops: [Venue], photos: [String], pill: ScorePillContent) {
        // The night page's order (`NightRecapView.orderedStops`).
        let ordered = stops.sorted {
            nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60)
        }
        let chip: NightCardContent.Chip = pill.score == nil ? .none : .score(text: pill.text, visible: !pill.hidden)
        self.init(id: ev.id, title: ev.title, person: ev.person, nightDate: ev.date,
                  dateLabel: formatNightDate(ev.date),
                  stops: ordered.map {
                      NightBriefStop(name: $0.name, subtype: $0.subtype, minutes: $0.timeMinutes, area: $0.area,
                                     latitude: $0.latitude, longitude: $0.longitude)
                  },
                  photos: photos, score: NightSkyV4Words.score(chip, isOwn: true))
    }
}

#if DEBUG
/// The short night card on its own, for PR screenshots: `night-card` (a photo with a route, a
/// photo with one stop, and photos with no places) and `night-card-plain` (no photos: a route, one
/// stop, then no places at all), each also `-dark`. Made-up nights at real New York places.
struct NightBriefShot: View {
    let name: String
    static let screens = ["night-card", "night-card-dark", "night-card-plain", "night-card-plain-dark"]

    private static let dante = NightBriefStop(name: "Dante", minutes: 20 * 60, area: "Greenwich Village",
                                              latitude: 40.7290, longitude: -74.0006)
    private static let pisellino = NightBriefStop(name: "Bar Pisellino", minutes: 21 * 60 + 30, area: "West Village",
                                                  latitude: 40.7330, longitude: -74.0033)
    private static let employeesOnly = NightBriefStop(name: "Employees Only", minutes: 23 * 60, area: "West Village",
                                                      latitude: 40.7334, longitude: -74.0061)
    private static let smalls = NightBriefStop(name: "Smalls", minutes: 80, area: "West Village",
                                               latitude: 40.7344, longitude: -74.0027)
    /// Someone's place: named, never on the map.
    private static let friends = NightBriefStop(name: "Sam's place", subtype: PrivatePlace.subtype, minutes: 60)

    static func nights(photos: Bool) -> [NightBrief] {
        func urls(_ looks: [String]) -> [String] { photos ? looks.compactMap { ProfileShots.photos[$0] } : [] }
        return [
            NightBrief(id: "crawl", title: "WV Holiday Bar Crawl", who: "maya", person: "Sam and Ava",
                       nightDate: "2026-12-19", stops: [dante, pisellino, employeesOnly, smalls],
                       photos: urls(["pisellino", "neon", "dante"]),
                       score: NightSkyV4Score(text: "9.1", caption: "their #4", isNumber: true,
                                              spoken: "Their number 4, score 9.1")),
            NightBrief(id: "smalls", title: "Last call at Smalls", who: "ben", nightDate: "2026-12-17",
                       stops: [smalls], photos: urls(["lucien"]),
                       score: NightSkyV4Score(text: "8.4", caption: "score", isNumber: true, spoken: "Score 8.4")),
            NightBrief(id: "party", title: "Sam's birthday", person: "Sam, Nia and 2 more", nightDate: "2026-12-12",
                       stops: [friends], photos: urls(["karaoke", "roof"]),
                       score: NightSkyV4Score(text: "Loved it", caption: nil, isNumber: false, spoken: "Loved it")),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(spacing: FeedView.postSpacing) {
                ForEach(Self.nights(photos: !name.hasPrefix("night-card-plain"))) { night in
                    NightBriefCard(night: night,
                                   face: night.who.isEmpty ? nil : NightCardFace(key: night.who, name: night.who),
                                   onOpen: {})
                        .spruceCardBleed()
                }
            }
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        }
        .shotStatusBarCover()
        .background(Theme.background.ignoresSafeArea())
    }
}
#endif
