import SwiftUI
import MapKit
import LoreCore

// The night page, abbreviated (Noah, Dec 23 2026: "a little abbreviated version of that, in the
// feed and in your nights"). One card for both, fed by LoreCore's `NightBrief`:
//
//   the photo | the route on its map      side by side on the night's own sky
//   the name                    the score
//   who, and when
//   Dante → Bar Pisellino → Smalls
//   whatever the screen puts under it (the feed's reactions, comments and •••)
//
// A tap anywhere on the sky opens the night; the photo count opens the photos.
//
// It is made for a list you scroll fast: every tile's height is fixed before anything loads, the
// sky holds still, and the map is one picture (`NightBriefMapImages`) under pins drawn from the
// stops' places (`NightBriefMap`): never a live MapKit view in a list.

struct NightBriefCard<Footer: View>: View {
    let night: NightBrief
    /// The face beside the name. Nil on your own nights in your profile.
    let face: NightCardFace?
    /// Who a tap on the face and name opens.
    let ownerRef: FriendRef?
    /// Opens the night's page.
    let onOpen: (() -> Void)?
    /// Opens the photos full screen. Nil: the photos are only on the night's page.
    let onPhotos: (() -> Void)?
    let footer: () -> Footer

    init(night: NightBrief, face: NightCardFace? = nil, ownerRef: FriendRef? = nil, onOpen: (() -> Void)? = nil,
         onPhotos: (() -> Void)? = nil, @ViewBuilder footer: @escaping () -> Footer) {
        self.night = night
        self.face = face
        self.ownerRef = ownerRef
        self.onOpen = onOpen
        self.onPhotos = onPhotos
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

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            NightBriefTiles(night: night, onPhotos: onPhotos)
            NightBriefWords(night: night, face: face, ownerRef: ownerRef, onOpen: onOpen)
                .padding(.horizontal, CGFloat(NightSkyV4Layout.cardWordsInset - NightSkyV4Layout.cardPrintInset))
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
         onPhotos: (() -> Void)? = nil) {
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
    let onPhotos: (() -> Void)?

    var body: some View {
        let tiles = night.tiles
        switch tiles.first {
        case .photo(let cover)?:
            HStack(spacing: CGFloat(NightBriefLayout.gap)) {
                lead(cover)
                if tiles.count > 1 {
                    side(tiles[1]).frame(width: CGFloat(NightBriefLayout.sideWidth))
                }
            }
            .frame(height: CGFloat(NightBriefLayout.photoHeight))
        case .map?:
            map.frame(height: CGFloat(NightBriefLayout.mapHeight))
        case .sky?:
            Color.clear
                .frame(height: CGFloat(NightSkyV4Layout.cardMoonRoom - NightSkyV4Layout.cardPrintInset))
                .accessibilityHidden(true)
        case nil:
            EmptyView()
        }
    }

    private func lead(_ url: String) -> some View {
        NightBriefPhoto(url: url)
            .modifier(NightBriefTileShape())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(night.photos.count == 1 ? "Photo" : "Photos, \(night.photos.count)")
            .modifier(NightBriefPhotosAction(onPhotos: onPhotos))
            .overlay(alignment: .topTrailing) { countChip }
    }

    /// The photo count, in a 44 pt tap area of its own when it opens the photos. VoiceOver opens
    /// them from the photo itself.
    @ViewBuilder private var countChip: some View {
        if let count = night.photoCount {
            let chip = FeedPhotoCountChip(count: count).padding(Theme.spaceSM)
            if let onPhotos {
                Button(action: onPhotos) {
                    chip.frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget, alignment: .topTrailing)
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
            NightBriefPhoto(url: url)
                .modifier(NightBriefTileShape())
                .accessibilityHidden(true)
        } else {
            map
        }
    }

    private var map: some View {
        NightBriefMapView(pins: night.pins, area: night.area)
            .modifier(NightBriefTileShape())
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

    var body: some View {
        NightBriefInk.photoGround
            .overlay {
                if let number = IntroPhotoAddress.number(url) {
                    IntroPhoto(number: number)
                } else {
                    AsyncImage(url: URL(string: url)) { phase in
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

    private static let pinRadius: CGFloat = 11
    private static let dotRadius: CGFloat = 4.5

    /// The picture, and the ground it's of: never under another night's pins.
    @State private var map: (of: NightBriefMapImages.Wanted, image: UIImage)?
    @Environment(\.displayScale) private var displayScale

    private var foot: Double { area == nil ? NightBriefMap.margin : NightBriefMap.foot }

    var body: some View {
        GeometryReader { geo in
            let wanted = NightBriefMapImages.Wanted(pins: pins, size: geo.size, foot: foot, scale: displayScale)
            // One already made is there on the first frame, so a card scrolled back to never blinks.
            let picture = map.flatMap { $0.of == wanted ? $0.image : nil }
                ?? wanted.flatMap { NightBriefMapImages.shared.ready($0) }
            ZStack {
                if let picture {
                    Image(uiImage: picture).resizable()
                } else {
                    Canvas { context, size in Self.drawGround(&context, size: size) }
                }
                Canvas { context, size in drawRoute(&context, size: size) }
            }
            // The map names its own streets, and Apple's mark sits at its foot.
            .overlay(alignment: .bottomLeading) { if picture == nil { areaLabel } }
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

    private func drawRoute(_ context: inout GraphicsContext, size: CGSize) {
        let at = NightBriefMap.points(pins, width: Double(size.width), height: Double(size.height), foot: foot)
            .map { CGPoint(x: $0.x, y: $0.y) }
        if at.count > 1 {
            var route = Path()
            route.addLines(at)
            context.stroke(route, with: .color(faceliftRGB(FaceliftPalette.pastel[0].hex)),
                           style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [0.5, 7]))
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

        init?(pins: [NightBriefPin], size: CGSize, foot: Double, scale: CGFloat) {
            guard size.width > 1, size.height > 1,
                  let ground = NightBriefMap.ground(pins, width: Double(size.width), height: Double(size.height), foot: foot)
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
    /// About 40 KB to 250 KB each.
    static let limit = 80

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
            if let score = night.score { scoreView(score) }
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
            mono(FeedPostCard.routeText(night.stops.map(\.name), large: large))
                .lineLimit(large ? nil : NightBriefLayout.routeLines)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(spoken)
                .padding(.top, 6)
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
                  photos: post.photosCoverFirst,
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
