import SwiftUI
import UIKit
import MapKit
import LoreCore

// The facelift on the screens (facelift-v2 mockups, Dec 19): the pieces Feed, the night page,
// Profile, Lists and Activity share. Sizes are the mockups' CSS, in points. No stickers and no
// disco ball (Ben's call): the mockups' stickers are left out, never swapped for emoji.

extension Facelift.Colors {
    /// The dark glass chips on photos (`.chip.dk`): rgba(20, 18, 16) over a blur. The same in both
    /// modes, because the photo under them doesn't flip. The mockup's 0.66 left the pastel "#1" at
    /// 3.3:1 over a white photo; 0.78 keeps every pastel stop at 4.5:1 or more over any photo
    /// (`FaceliftPhotoChip.opacity`, checked in FaceliftApplyTests).
    static let photoChip = Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255)
        .opacity(FaceliftPhotoChip.opacity)
    /// The glass circles over the night page's cover (`.circ.gl`): rgba(20, 18, 16, 0.42).
    static let photoCircle = Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(0.42)
    /// The night page's rank chip (`#nChip`): charcoal 2B2826 with F3EEE6 text, dark in light
    /// mode too.
    static let rankChip = Color(red: 0x2B / 255, green: 0x28 / 255, blue: 0x26 / 255)
    static let rankChipText = Color(red: 0xF3 / 255, green: 0xEE / 255, blue: 0xE6 / 255)
    /// The profile header's dark face (`#hAv`): ink at 0.88, initial FFF3EC.
    static let headerFace = Color(red: 26 / 255, green: 22 / 255, blue: 20 / 255).opacity(0.88)
    static let headerFaceInk = Color(red: 1, green: 0xF3 / 255, blue: 0xEC / 255)

    /// A person's pastel face tone (`PastelFace`), for a key the app already uses for faces.
    static func pastelFace(key: String) -> Color { faceliftRGB(PastelFace.tone(key: key)) }
    static func pastelFace(id: String?, name: String) -> Color { faceliftRGB(PastelFace.tone(id: id, name: name)) }
}

extension Facelift.Gradients {
    /// The profile header (`DUSK`): radial-gradient(130% 120% at 16% 22%, FFE3EC, F9A8C9 28%,
    /// FFCBA4 62%, CDB4F6).
    static let duskStops: [Gradient.Stop] = [
        .init(color: faceliftRGB(0xFFE3EC), location: 0), .init(color: faceliftRGB(0xF9A8C9), location: 0.28),
        .init(color: faceliftRGB(0xFFCBA4), location: 0.62), .init(color: faceliftRGB(0xCDB4F6), location: 1),
    ]
}

/// The profile header's gradient in the color you picked (Make it yours); Dusk is `duskStops`.
func profileAccentStops(_ accent: ProfileAccent) -> [Gradient.Stop] {
    zip(accent.colors, [0, 0.28, 0.62, 1]).map { .init(color: faceliftRGB($0), location: $1) }
}

func faceliftRGB(_ hex: UInt32) -> Color {
    Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
          blue: Double(hex & 0xFF) / 255)
}

// MARK: - Fills

extension View {
    /// The one accent as a fill: the pastel gradient with its grain, under `Facelift.Colors.ink`.
    func pastelFill<S: Shape>(_ shape: S) -> some View {
        background {
            shape.fill(Facelift.Gradients.pastel)
                .faceliftGrain()
                .clipShape(shape)
        }
    }

    /// A facelift card: `card` ground, a 1 pt glass hairline, `radius` corners (24 to 30).
    func faceliftCard(radius: CGFloat = Facelift.Radius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Facelift.Colors.card, in: shape)
            .overlay(shape.strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
    }
}

/// A control's ground: the pastel gradient (with grain) when `on`, else a plain `off` fill.
struct FaceliftAccentGround<S: Shape>: View {
    let shape: S
    var on: Bool = true
    var off: Color = Facelift.Colors.fill

    var body: some View {
        if on {
            shape.fill(Facelift.Gradients.pastel).faceliftGrain().clipShape(shape)
        } else {
            shape.fill(off)
        }
    }
}

// MARK: - Shimmer and sheen

/// Reduce Motion for the facelift's motion: the system setting, unless a preview or a test sets
/// `faceliftReduceMotion` (the system's `accessibilityReduceMotion` can't be set from outside).
private struct FaceliftReduceMotionKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    /// Overrides Reduce Motion for the facelift's shimmer, sheen and pin pop-ins; nil follows the
    /// system setting.
    var faceliftReduceMotion: Bool? {
        get { self[FaceliftReduceMotionKey.self] }
        set { self[FaceliftReduceMotionKey.self] = newValue }
    }
}

/// The mockups' shimmer (`.shim`): a pastel band with a pale highlight slides through the
/// letters every 3.4 s. With Reduce Motion it holds still at the mockup's resting place (60%).
enum FaceliftShimmer {
    static let cycle: Double = 3.4
    static let stops: [(hex: UInt32, at: Double)] = [
        (0xF9A8C9, 0), (0xFFCBA4, 0.22), (0xFFF6EA, 0.32), (0xFFCBA4, 0.42), (0xCDB4F6, 0.70), (0xF9A8C9, 1),
    ]
    /// Where the band rests with Reduce Motion on.
    static let restingPhase: Double = 0.3

    /// 0 to 1 through the cycle at `time` seconds.
    static func phase(at time: TimeInterval) -> Double {
        let t = time.truncatingRemainder(dividingBy: cycle) / cycle
        return t < 0 ? t + 1 : t
    }

    /// The band (CSS `background-size: 200%`) twice over, so it never runs out while it slides
    /// one band's width (two text widths) left per cycle.
    static func gradient(phase: Double) -> LinearGradient {
        let one = stops.map { Gradient.Stop(color: faceliftRGB($0.hex), location: $0.at / 2) }
        let two = stops.map { Gradient.Stop(color: faceliftRGB($0.hex), location: 0.5 + $0.at / 2) }
        let start = -2 * phase
        return LinearGradient(stops: one + two, startPoint: UnitPoint(x: start, y: 0.5),
                              endPoint: UnitPoint(x: start + 4, y: 0.5))
    }
}

/// Text in the moving shimmer.
struct ShimmerText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    private var reduceMotion: Bool { reduceOverride ?? (systemReduceMotion || MotionEnv.savesPower) }

    /// The band's place at `time`: moving, or at rest with Reduce Motion.
    static func phase(at time: TimeInterval, reduceMotion: Bool) -> Double {
        reduceMotion ? FaceliftShimmer.restingPhase : FaceliftShimmer.phase(at: time)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { context in
            Text(text).foregroundStyle(FaceliftShimmer.gradient(
                phase: Self.phase(at: context.date.timeIntervalSinceReferenceDate, reduceMotion: reduceMotion)))
        }
    }
}

/// The night page's rank chip sheen (`#nChip .sh`): a soft white band, skewed, that crosses the
/// chip once every 3.6 s after a 1.1 s wait. Off with Reduce Motion.
struct FaceliftSheen: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    private var reduceMotion: Bool { reduceOverride ?? (systemReduceMotion || MotionEnv.savesPower) }
    @State private var start = Date()

    /// The sheen is drawn only with motion allowed.
    static func shows(reduceMotion: Bool) -> Bool { !reduceMotion }

    var body: some View {
        if Self.shows(reduceMotion: reduceMotion) {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let x = FaceliftSheenPath.offset(seconds: context.date.timeIntervalSince(start))
                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.14), .white.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 34)
                    .padding(.vertical, -10)
                    .transformEffect(CGAffineTransform(a: 1, b: 0, c: tan(-18 * .pi / 180), d: 1, tx: 0, ty: 0))
                    .offset(x: CGFloat(x))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

// MARK: - Chips and circles

/// A dark glass chip on a photo (`.chip.dk`): 28 pt tall, 11 pt at the sides, 13 pt bold white.
struct PhotoChip<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 28

    var body: some View {
        HStack(spacing: 6) { content() }
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(.white)
            .padding(.horizontal, 11)
            .frame(minHeight: height)
            .background {
                Capsule().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                Capsule().fill(Facelift.Colors.photoChip)
            }
            .clipShape(Capsule())
            .fixedSize()
    }
}

/// "#1 · 9.6" on a feed cover, for one of the owner's top 3 nights (else only the score). The
/// "#1" shimmers (`.shim`); a #2 or #3 is plain white, as in the mockups.
struct FeedRankChip: View {
    let rank: Int?
    let scoreText: String
    let scoresVisible: Bool

    var body: some View {
        PhotoChip {
            if let r = FeedCoverChips.rank(rank) {
                if rank == 1 {
                    ShimmerText(text: r)
                } else {
                    Text(r)
                }
                Text("\u{00B7}").opacity(0.55)
            }
            Text(scoreText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FeedCoverChips.spoken(rank: rank, scoreText: scoreText, scoresVisible: scoresVisible))
    }
}

/// The photo count on a feed cover: a photo glyph and the number.
struct FeedPhotoCountChip: View {
    let count: Int
    /// Which one is up, on a card whose photos you can swipe: "2 of 5" in the count's place.
    var at: Int? = nil

    var body: some View {
        if let at {
            PhotoChip { Text(NightPhotoSwipe.place(at, of: count)).fontWeight(.semibold).monospacedDigit() }
        } else if let n = FeedCoverChips.photoCount(count) {
            PhotoChip {
                Image(systemName: "photo").font(.system(size: 12, weight: .semibold))
                Text(n).fontWeight(.semibold)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(count == 1 ? "1 photo" : "\(count) photos")
        }
    }
}

/// A 44 pt round button's face: `fill` on the page (`.circ`), or dark glass over a photo
/// (`.circ.gl`).
struct FaceliftCircle: View {
    let symbol: String
    var glass = false
    var size: CGFloat = Facelift.minTarget
    /// Tapped, and waiting: the small loader in place of the symbol, in the same circle.
    var busy = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundColor(glass ? .white : Facelift.Colors.text)
            .opacity(busy ? 0 : 1)
            .frame(width: size, height: size)
            .overlay {
                if busy {
                    if glass {
                        SmallRouteLoader(size: .inline).environment(\.colorScheme, .dark)
                    } else {
                        SmallRouteLoader(size: .inline)
                    }
                }
            }
            .background {
                if glass {
                    Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    Circle().fill(Facelift.Colors.photoCircle)
                } else {
                    Circle().fill(Facelift.Colors.fill)
                }
            }
            .clipShape(Circle())
            .contentShape(Circle())
    }
}

// MARK: - Faces

/// A face as the mockups draw it: the photo, or a pastel disc (`PastelFace`) with the initial in
/// ink, bold, at 0.42 of the size. A ring in the page color keeps overlapping faces apart.
struct PastelFaceView: View {
    let key: String
    let name: String
    var photoURL: String? = nil
    var size: CGFloat = 32
    var ring: CGFloat = 0

    var body: some View {
        ZStack {
            Facelift.Colors.pastelFace(key: key)
            Text(FaceInitial.of(name))
                .font(.system(size: max(9, size * 0.42), weight: .bold))
                .foregroundColor(Facelift.Colors.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
            if let photoURL, let url = URL(string: photoURL) {
                CachedImage(url: url, tile: size) { phase in
                    if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .background { if ring > 0 { Circle().fill(Facelift.Colors.background).padding(-ring) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
    }
}

// MARK: - Labels

/// A section label in the mockups' mono (`.lbl`): DM Mono 13, `text2`, lowercase, with an
/// optional count at the trailing edge ("the stops · 3 stops").
struct FaceliftSectionLabel: View {
    let title: String
    var trailing: String? = nil
    /// Straight on a main tab's page, over its star trails: each text gets the scrim.
    var onSky = false

    static let font = Facelift.Fonts.mono(13, relativeTo: .footnote)

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(SpruceTitle.text(title))
                .tabSkyScrim(onSky)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Facelift.Space.sm)
            if let trailing { Text(trailing).tabSkyScrim(onSky) }
        }
        .font(Self.font)
        .foregroundColor(Facelift.Colors.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Ink on a face

/// The initial's color on a face of `bg`: ink on a light face (the pastels), the face's light
/// ink on a dark one, so it reads at 4.5:1 either way.
func faceInitialInk(on bg: Color, scheme: ColorScheme) -> Color {
    let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
    let resolved = UIColor(bg).resolvedColor(with: traits)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a) else { return Facelift.Colors.ink }
    func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
    let hex = byte(r) << 16 | byte(g) << 8 | byte(b)
    let onInk = ColorMath.contrastRatio(FaceliftPalette.ink, hex)
    let onLight = ColorMath.contrastRatio(FaceliftPalette.faceInk, hex)
    return onInk >= onLight ? Facelift.Colors.ink : Facelift.Colors.faceInk
}

// MARK: - The night's map

/// The night page's map card (`#nMap`): 176 pt tall, 28 pt corners, the stops as numbered
/// pastel pins with their names on glass labels and the route between them as pink dots. A stop picked
/// in the list under it is zoomed to, the others dim, and "Show all" goes back; it can't be dragged.
/// Apple's Maps logo and Legal link stay visible at its foot (MapKit's terms).
///
/// The first time a night's map comes on screen, the night draws itself (`NightReplay`): the line runs
/// from stop to stop and each pin settles in as it passes. Any touch ends it at once, the page never
/// waits for it, and the small arrow plays it again. With Reduce Motion the route is simply there.
struct NightRouteMapCard: View {
    let stops: [Venue]
    /// PR screenshots with no map tiles (Debug builds only): the pins and route on a drawn ground.
    var drawn = false
    /// The night, to draw it only the first time. Nil: it only plays when asked.
    var nightId: String? = nil
    /// A photo from each stop that has one, by `Venue.id`, for its pin.
    var photos: [String: String] = [:]
    /// Screenshots hold the replay this many seconds in.
    var heldAt: Double? = nil
    /// The stop picked in the list, by `Venue.id`. Nil: the whole route.
    @Binding var selected: String?
    @State private var camera: MapCameraPosition

    init(stops: [Venue], drawn: Bool = false, nightId: String? = nil, photos: [String: String] = [:],
         heldAt: Double? = nil, selected: Binding<String?> = .constant(nil)) {
        self.stops = stops
        self.drawn = drawn
        self.nightId = nightId
        self.photos = photos
        self.heldAt = heldAt
        _selected = selected
        _camera = State(initialValue: .region(Self.shownRegion(Self.placed(stops), selected: selected.wrappedValue)))
    }

    /// When the replay under way began. Nil: the whole route, at rest.
    @State private var started: Date?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    private var reduceMotion: Bool { reduceOverride ?? systemReduceMotion }

    static let height: CGFloat = 176
    static let radius: CGFloat = 28

    /// A stop that has a place, with its number on the night.
    struct PlacedStop: Identifiable {
        let number: Int
        let venue: Venue
        let at: CLLocationCoordinate2D
        var id: String { venue.id }
    }

    /// The stops that have a place, in night order.
    static func placed(_ stops: [Venue]) -> [PlacedStop] {
        stops.enumerated().compactMap { i, v in
            guard let lat = v.latitude, let lon = v.longitude else { return nil }
            return PlacedStop(number: i + 1, venue: v, at: CLLocationCoordinate2D(latitude: lat, longitude: lon))
        }
    }

    static func hasPlaces(_ stops: [Venue]) -> Bool { !placed(stops).isEmpty }

    /// The stops with room around them: a third more than they span, at least about 600 m.
    static func region(_ points: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        let minLat = lats.min() ?? 0, maxLat = lats.max() ?? 0, minLon = lons.min() ?? 0, maxLon = lons.max() ?? 0
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.006, (maxLat - minLat) * 1.6),
                                   longitudeDelta: max(0.006, (maxLon - minLon) * 1.4)))
    }

    /// Whether the list can show this stop here: someone's place never can.
    static func shows(_ stop: Venue) -> Bool {
        !PrivatePlace.isPrivate(subtype: stop.subtype) && !placed([stop]).isEmpty
    }

    /// The streets around the picked stop, or the whole route.
    static func shownRegion(_ placed: [PlacedStop], selected: String?) -> MKCoordinateRegion {
        guard let stop = placed.first(where: { $0.id == selected }) else { return region(placed.map(\.at)) }
        return MKCoordinateRegion(center: stop.at, span: MKCoordinateSpan(latitudeDelta: 0.0025, longitudeDelta: 0.0025))
    }

    /// The map, the pins and the page's scroll move together, slowly. At once with Reduce Motion.
    static func moving(reduceMotion: Bool) -> Animation? {
        reduceMotion || MotionEnv.still ? nil : .easeInOut(duration: 0.7)
    }

    var body: some View {
        let placed = Self.placed(stops)
        let points = placed.map(\.at)
        let replay = NightReplay(stops: placed.count)
        let waits = waitsToDraw(replay)
        GeometryReader { geo in
            // Outside the clock: each name's side is settled once and never moves during a replay.
            let at = Self.screenPoints(points, in: geo.size)
            let sides = NightMapLabels.sides(pins: at, widths: placed.map { NightMapPin.labelWidth($0.venue.name) },
                                             width: Double(geo.size.width), height: Double(geo.size.height))
            TimelineView(.animation(paused: started == nil)) { context in
                ground(placed, points: points, at: at, sides: sides, replay: replay,
                       seconds: seconds(at: context.date, waits: waits))
            }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
            .strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
        // The stops are read out in the list under it.
        .accessibilityHidden(true)
        .overlay(alignment: .topTrailing) {
            if selected != nil {
                showAllButton.transition(.opacity)
            } else if replay.plays, !reduceMotion, heldAt == nil {
                replayButton.opacity(started == nil && !waits ? 1 : 0).disabled(started != nil || waits)
            }
        }
        .background { if waits { firstLook } }
        .background { if started != nil { TouchAnywhere { started = nil } } }
        .task(id: started) {
            guard started != nil else { return }
            try? await Task.sleep(nanoseconds: UInt64(replay.duration * 1_000_000_000))
            if !Task.isCancelled { started = nil }
        }
        .onDisappear { started = nil }
        .onChange(of: selected) { _, picked in
            // The whole route, drawn: a stop picked before the night drew itself doesn't start it later.
            started = nil
            if let nightId { DrawnNightsStore.shared.add(nightId) }
            withAnimation(Self.moving(reduceMotion: reduceMotion)) {
                camera = .region(Self.shownRegion(placed, selected: picked))
            }
        }
    }

    private var showAllButton: some View {
        Button {
            FaceliftHaptics.selection()
            withAnimation(Self.moving(reduceMotion: reduceMotion)) { selected = nil }
        } label: {
            Text("Show all")
                .font(.system(.footnote, weight: .semibold))
                .foregroundColor(Facelift.Colors.text)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                .background(.ultraThinMaterial, in: Capsule())
                .background(Facelift.Colors.glass, in: Capsule())
                .padding(8)
                .frame(minWidth: Facelift.minTarget, minHeight: Facelift.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the whole route on the map")
        .accessibilityIdentifier("night.map.all")
    }

    /// Where the stops are on the card, which shows `region` whole.
    static func screenPoints(_ points: [CLLocationCoordinate2D], in size: CGSize,
                             region shown: MKCoordinateRegion? = nil) -> [CirclePoint] {
        let region = shown ?? region(points)
        return NightMapLabels.points(points.map { (latitude: $0.latitude, longitude: $0.longitude) },
                                     center: (latitude: region.center.latitude, longitude: region.center.longitude),
                                     latitudeSpan: region.span.latitudeDelta, longitudeSpan: region.span.longitudeDelta,
                                     width: Double(size.width), height: Double(size.height))
    }

    // MARK: The night draws itself

    /// It hasn't been drawn on this phone yet, and will be once it's on screen.
    @MainActor
    private func waitsToDraw(_ replay: NightReplay) -> Bool {
        guard let nightId, selected == nil, started == nil, heldAt == nil, replay.plays, !reduceMotion, !MotionEnv.still else { return false }
        return !DrawnNightsStore.shared.contains(nightId)
    }

    private func seconds(at now: Date, waits: Bool) -> Double {
        if let heldAt { return heldAt }
        if let started { return now.timeIntervalSince(started) }
        return waits ? 0 : .infinity
    }

    @MainActor
    private func play() {
        if let nightId { DrawnNightsStore.shared.add(nightId) }
        started = Date()
    }

    /// Most of the card is on the screen, so the first replay isn't spent below the fold.
    static func isSeen(_ frame: CGRect, screen: CGSize) -> Bool {
        guard frame.height > 0, frame.minX >= 0, frame.minX < screen.width / 2 else { return false }
        return min(frame.maxY, screen.height) - max(frame.minY, 0) >= frame.height * 0.7
    }

    private var firstLook: some View {
        GeometryReader { geo in
            Color.clear.onChange(of: Self.isSeen(geo.frame(in: .global), screen: UIScreen.main.bounds.size),
                                 initial: true) { _, seen in
                if seen { play() }
            }
        }
    }

    private var replayButton: some View {
        Button {
            FaceliftHaptics.selection()
            play()
        } label: {
            Image(systemName: "arrow.counterclockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Facelift.Colors.textSecondary)
                .frame(width: 28, height: 28)
                .background(.ultraThinMaterial, in: Circle())
                .background(Facelift.Colors.glass, in: Circle())
                .frame(width: Facelift.minTarget, height: Facelift.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(NightReplay.replayLabel)
        .accessibilityIdentifier("night.replay")
    }

    @ViewBuilder
    private func ground(_ placed: [PlacedStop], points: [CLLocationCoordinate2D], at: [CirclePoint],
                        sides: [NightMapLabels.Side], replay: NightReplay, seconds: Double) -> some View {
        #if DEBUG
        if drawn {
            drawnMap(placed, at: at, sides: sides, replay: replay, seconds: seconds)
        } else {
            liveMap(placed, points: points, sides: sides, replay: replay, seconds: seconds)
        }
        #else
        liveMap(placed, points: points, sides: sides, replay: replay, seconds: seconds)
        #endif
    }

    /// One stop has no route to follow: its pin pops in on its own, as before.
    private func pin(_ stop: PlacedStop, _ i: Int, side: NightMapLabels.Side, replay: NightReplay,
                     seconds: Double) -> some View {
        // Zoomed to, a pin has the card to itself, so its name always shows.
        NightMapPin(number: stop.number, name: stop.venue.name, photoURL: photos[stop.venue.id],
                    label: stop.id == selected ? .below : side,
                    settled: replay.plays ? replay.settled(i, at: seconds) : nil)
            .scaleEffect(stop.id == selected ? 1.15 : 1)
            .opacity(selected == nil || stop.id == selected ? 1 : 0.35)
            .animation(Self.moving(reduceMotion: reduceMotion), value: selected)
    }

    private var routeInk: Color { faceliftRGB(FaceliftPalette.pastel[0].hex).opacity(selected == nil ? 1 : 0.35) }

    #if DEBUG
    private func drawnMap(_ placed: [PlacedStop], at: [CirclePoint], sides: [NightMapLabels.Side],
                          replay: NightReplay, seconds: Double) -> some View {
        GeometryReader { geo in
            let at = selected == nil ? at : Self.screenPoints(placed.map(\.at), in: geo.size,
                                                              region: Self.shownRegion(placed, selected: selected))
            ZStack {
                Facelift.Colors.card
                // Streets.
                Path { path in
                    for x in stride(from: CGFloat(-60), to: geo.size.width + 60, by: 44) {
                        path.move(to: CGPoint(x: x, y: 0))
                        path.addLine(to: CGPoint(x: x + 50, y: geo.size.height))
                    }
                    for y in stride(from: CGFloat(20), to: geo.size.height, by: 36) {
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: geo.size.width, y: y - 14))
                    }
                }
                .stroke(Facelift.Colors.glassLine, lineWidth: 2)
                Path { path in
                    path.addLines(RouteTrim.points(at,
                                                   head: replay.head(at: seconds)).map { CGPoint(x: $0.x, y: $0.y) })
                }
                    .stroke(routeInk, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [0.5, 8]))
                ForEach(Array(placed.enumerated()), id: \.element.id) { i, stop in
                    pin(stop, i, side: sides[i], replay: replay, seconds: seconds)
                        .position(x: CGFloat(at[i].x), y: CGFloat(at[i].y))
                }
            }
        }
    }
    #endif

    private func liveMap(_ placed: [PlacedStop], points: [CLLocationCoordinate2D], sides: [NightMapLabels.Side],
                         replay: NightReplay, seconds: Double) -> some View {
        let line = RouteTrim.points(points.map { CirclePoint(x: $0.longitude, y: $0.latitude) },
                                    head: replay.head(at: seconds))
            .map { CLLocationCoordinate2D(latitude: $0.y, longitude: $0.x) }
        return Map(position: $camera, interactionModes: []) {
            if line.count > 1 {
                MapPolyline(coordinates: line)
                    .stroke(routeInk, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, dash: [0.5, 8]))
            }
            ForEach(Array(placed.enumerated()), id: \.element.id) { i, stop in
                Annotation("", coordinate: stop.at, anchor: .center) {
                    pin(stop, i, side: sides[i], replay: replay, seconds: seconds)
                }
                .annotationTitles(.hidden)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
    }
}

/// A stop's row in the list under the map: a tap shows it there, another goes back to the whole route.
/// The picked row has the way to the Maps app under it.
struct NightStopTap: ViewModifier {
    let isOn: Bool
    /// What VoiceOver reads for the row.
    let spoken: String
    let maps: URL
    /// Under the stop's name.
    var inset: CGFloat = 0
    /// The timeline's rail, going on past the link.
    var rail: Color = .clear
    let toggle: () -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let link = "Open in Maps"

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                FaceliftHaptics.selection()
                withAnimation(NightRouteMapCard.moving(reduceMotion: reduceMotion)) { toggle() }
            } label: { content }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
                .accessibilityHint(isOn ? "Shows the whole route on the map" : "Shows it on the map")
                .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { toggle() }
                .accessibilityAction(named: Self.link) { openURL(maps) }
            if isOn {
                Link(destination: maps) {
                    Text(Self.link)
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                        .minTapTarget(alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.leading, inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .leading) {
                    Rectangle().fill(rail)
                        .frame(width: CGFloat(NightSkyV4Stops.railWidth))
                        .frame(width: max(0, inset - 14))
                }
                .transition(.opacity)
            }
        }
    }
}

/// Scrolls a night's page to its map when a stop is picked, no further than it takes.
private struct BringsMapIntoView: ViewModifier {
    let picked: String?
    let proxy: ScrollViewProxy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.onChange(of: picked) { _, stop in
            guard stop != nil else { return }
            withAnimation(NightRouteMapCard.moving(reduceMotion: reduceMotion)) { proxy.scrollTo(NightPageAnchor.map) }
        }
    }
}

extension View {
    func bringsMapIntoView(_ picked: String?, with proxy: ScrollViewProxy) -> some View {
        modifier(BringsMapIntoView(picked: picked, proxy: proxy))
    }

    /// What the page scrolls to for its map: the map and the top bar's height above it, so it never
    /// lands under the bar.
    func nightMapAnchor(barBottom: CGFloat) -> some View {
        background(alignment: .bottom) {
            Color.clear
                .frame(height: NightRouteMapCard.height + barBottom + Theme.spaceSM)
                .id(NightPageAnchor.map)
                .accessibilityHidden(true)
        }
    }
}

/// A stop on the night's map (`.pin`): a 30 pt pastel disc with its number in ink, a 2.5 pt edge
/// in the card's color and a soft pink glow, its name on a glass label under it. With a photo from
/// the stop, the photo is the disc and the number sits on its edge. On a route, `settled` (0 to 1) is
/// how far in it is (`NightReplay`); on its own it pops in, and with Reduce Motion it's simply there.
struct NightMapPin: View {
    let number: Int
    let name: String
    var photoURL: String? = nil
    /// Where the name goes, clear of the other pins.
    var label: NightMapLabels.Side = .below
    var settled: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride
    private var reduceMotion: Bool { reduceOverride ?? systemReduceMotion }
    @State private var shown = false

    /// The pin's scale before it has popped in: full size straight away with Reduce Motion.
    static func startScale(reduceMotion: Bool) -> CGFloat { reduceMotion ? 1 : 0.01 }

    var body: some View {
        pin
            .scaleEffect(settled.map(Self.settlingScale) ?? (shown ? 1 : Self.startScale(reduceMotion: reduceMotion)))
            .opacity(settled ?? (shown || reduceMotion ? 1 : 0))
            .onAppear {
                guard settled == nil, !reduceMotion else { shown = true; return }
                withAnimation(Facelift.Motion.pop.delay(FaceliftPinPop.delay(number: number))) { shown = true }
            }
    }

    /// A pin comes down onto the map: a little large, then its own size.
    static func settlingScale(_ settled: Double) -> CGFloat { 1.35 - 0.35 * CGFloat(settled) }

    private static let photoSide: CGFloat = 34

    /// The name's label, edge to edge.
    static func labelWidth(_ name: String) -> Double {
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        return Double((name as NSString).size(withAttributes: [.font: font]).width.rounded(.up)) + 16
    }

    private var disc: some View {
        Text("\(number)")
            .font(.system(size: 13, weight: .bold))
            .foregroundColor(Facelift.Colors.ink)
            .frame(width: 30, height: 30)
            .background { FaceliftAccentGround(shape: Circle()) }
            .overlay(Circle().strokeBorder(Facelift.Colors.card, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
    }

    private func photo(_ image: Image) -> some View {
        image.resizable().scaledToFill()
            .frame(width: Self.photoSide, height: Self.photoSide)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Facelift.Colors.card, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.35), radius: 6, y: 4)
            .overlay(alignment: .topTrailing) {
                Text("\(number)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Facelift.Colors.ink)
                    .frame(width: 16, height: 16)
                    .background { FaceliftAccentGround(shape: Circle()) }
                    .offset(x: 4, y: -3)
            }
    }

    private var pin: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [faceliftRGB(0xF9A8C9).opacity(0.5), .clear], center: .center,
                                     startRadius: 0, endRadius: 32))
                .frame(width: 64, height: 64)
            if let photoURL {
                // The number until the photo is there, and if it can't be.
                CachedImage(url: URL(string: photoURL), tile: Self.photoSide) { phase in
                    if let image = phase.image { photo(image) } else { disc }
                }
            } else {
                disc
            }
        }
        .overlay {
            if label != .hidden {
                Text(name)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Facelift.Colors.text)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .frame(height: CGFloat(NightMapLabels.height))
                    .background(.ultraThinMaterial, in: Capsule())
                    .background(Facelift.Colors.glass, in: Capsule())
                    .fixedSize()
                    .offset(y: CGFloat(label == .below ? NightMapLabels.offset : -NightMapLabels.offset))
            }
        }
    }
}

/// The nights that have drawn themselves (`DrawnNights`). On this phone only, and gone at log out.
@MainActor
final class DrawnNightsStore {
    static let shared = DrawnNightsStore(defaults: .standard)
    static let key = "night.drawn"

    private let defaults: UserDefaults
    private var nights: DrawnNights

    init(defaults: UserDefaults) {
        self.defaults = defaults
        nights = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(DrawnNights.self, from: $0) }
            ?? DrawnNights()
    }

    func contains(_ nightId: String) -> Bool { nights.contains(nightId) }

    func add(_ nightId: String) {
        guard !nights.contains(nightId) else { return }
        nights.add(nightId)
        if let data = try? JSONEncoder().encode(nights) { defaults.set(data, forKey: Self.key) }
    }

    func clear() {
        nights = DrawnNights()
        defaults.removeObject(forKey: Self.key)
    }
}

/// Hears a finger land anywhere in the window and does nothing else with it: its recognizer turns every
/// touch down, so whatever was touched (a scroll, a button) works as if this weren't there.
struct TouchAnywhere: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context: Context) -> Listener { Listener(frame: .zero) }
    func updateUIView(_ view: Listener, context: Context) { view.onTouch = onTouch }
    static func dismantleUIView(_ view: Listener, coordinator: ()) { view.stop() }

    final class Listener: UIView, UIGestureRecognizerDelegate {
        var onTouch: () -> Void = {}
        private var recognizer: UITapGestureRecognizer?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            stop()
            guard let window else { return }
            let tap = UITapGestureRecognizer(target: nil, action: nil)
            tap.cancelsTouchesInView = false
            tap.delegate = self
            window.addGestureRecognizer(tap)
            recognizer = tap
        }

        func stop() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            onTouch()
            return false
        }
    }
}

// MARK: - Profile header

/// The profile's header (`#phead`): the dusk gradient with its grain and two soft white blobs,
/// 36 pt bottom corners, your face, your name in big Playfair italic and your @handle in ink. It
/// runs edge to edge; no disco ball.
struct FaceliftProfileHeader: View {
    let avatar: AnyView
    let name: String
    let username: String
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The mockups' name font (`glam`): Playfair Display Bold Italic, 50 pt.
    static let nameFont = Facelift.Fonts.name(50, relativeTo: .largeTitle)
    static let handleFont = Font.system(.subheadline, weight: .semibold)
    static let radius: CGFloat = 36

    var body: some View {
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: Self.radius, bottomTrailingRadius: Self.radius,
                                           style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            avatar
            Text(name)
                .font(Self.nameFont).kerning(-0.5)
                .foregroundColor(Facelift.Colors.ink)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.45)
                .fixedSize(horizontal: false, vertical: true)
                // The italic's last letter leans past its advance.
                .padding(.trailing, 6)
                .padding(.top, 14)
                .accessibilityAddTraits(.isHeader)
            if !username.isEmpty {
                WrappingText("@\(username)")
                    .font(Self.handleFont)
                    .foregroundColor(Facelift.Colors.ink.opacity(0.72))
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 30)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The same ground as the profile tile, lights drifting and all (`ProfileTileGround`).
        .background { ProfileTileGround().clipShape(shape) }
    }
}

/// Your numbers under the header (`#pstats`): each a Gelasio number over a DM Mono label, 24 pt
/// apart, wrapping when they don't fit.
struct FaceliftProfileStats: View {
    let stats: [FaceliftProfileStat]

    static let valueFont = Facelift.Fonts.card(24, relativeTo: .title2)
    static let labelFont = Facelift.Fonts.mono(12, relativeTo: .caption)
    /// "Top 8% in NYC" under the numbers (`#ptop`).
    static let rankFont = Facelift.Fonts.mono(12.5, relativeTo: .caption)

    var body: some View {
        if !stats.isEmpty {
            WrapHStack(spacing: Facelift.Space.xl) {
                ForEach(stats) { stat in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stat.value).font(Self.valueFont).foregroundColor(Facelift.Colors.text)
                        Text(stat.label).font(Self.labelFont).foregroundColor(Facelift.Colors.textSecondary)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(stat.spoken)
                }
            }
        }
    }
}
