import SwiftUI
import UIKit
import LoreCore

// The New Year's Eve group pack (when there is one and what it says: LoreCore's NewYearsPack.swift):
//
// - `NYEPackPopup`: over the top of the feed, however far down it is. It looks for a pack once per
//   feed load, only in January, and drops in when there is one. Once opened, or at accessibility text
//   sizes, it's a card at the top of the feed instead (`NYEPackSlot`), until its X.
// - `NYEPackView`: the pack, full screen. Midnight foil. Slide to open: a point of light cuts the
//   seam, the foil lifts, and the card rises, turns over once and lands in gold dust, with fireworks
//   far off (NYEPackOpening.swift). Replay does it again. Reduce Motion: a fade.
// - `NYEPackCard`: that card, on screen, on the comparison and as the image that's sent.
//
// It is always drawn on its own night sky, in light and dark mode, like the share card.

// MARK: - What's in it

struct NYEPackPerson: Identifiable, Equatable {
    let id: String
    /// "You", or a friend's first name.
    let name: String
    /// On the image, where "You" would mean whoever is reading it.
    let sentName: String
    /// "#2", or "Ranked" for a place the card keeps to itself.
    let rank: String?
    var avatarURL: String? = nil
}

struct NYEPackData: Identifiable, Equatable {
    /// The shared night (its owner's), lowercased.
    let id: String
    let pack: NewYearsPack
    /// Everyone who ranked it, you first.
    let people: [NYEPackPerson]
    let stopCount: Int
    let places: String?
    let photoURLs: [String]
}

/// The pictures, loaded before the card is drawn: `ImageRenderer` can't wait for one.
struct NYEPackImages {
    var photos: [UIImage] = []
    /// By `NYEPackPerson.id`.
    var faces: [String: UIImage] = [:]
}

enum NYEPackLoader {
    /// The pack for a night, or nil when there's none. Throws when the server couldn't be asked.
    /// `rows`: `compare_night`'s, when the screen has them already.
    @MainActor
    static func find(sourceNightId: String, nightDate: String?, now: Date = NewYearsClock.now(),
                     rows known: [SBCompareRow]? = nil) async throws -> NYEPackData? {
        guard let me = SupabaseAPI.shared.userId, let nightDate,
              nightDate == NewYearsPack.eve(now: now, calendar: .current) else { return nil }
        let rows: [SBCompareRow]
        if let known { rows = known } else { rows = try await SupabaseAPI.shared.compareNight(nightId: sourceNightId) }
        // Most of the time the answer is no: the nights are read only when it could be yes.
        let sides = compareSides(rows: compareSideRows(rows), myId: me)
        guard NewYearsPack.ready(now: now, calendar: .current, nightDate: nightDate, sides: sides) != nil else { return nil }
        var ids = [sourceNightId.lowercased()]
        for id in rows.filter(\.hasRanked).compactMap({ $0.nightId?.lowercased() }) where !ids.contains(id) { ids.append(id) }
        let nights = try await SupabaseAPI.shared.fetchFeedNights(ids: ids)
        return data(sourceNightId: sourceNightId, nightDate: nightDate, rows: rows, nights: nights, myId: me, now: now)
    }

    /// The same from the answers alone. `nights`: the shared night and the copies ranked from it, as
    /// far as the server lets you read them. No pack without the shared night itself.
    static func data(sourceNightId: String, nightDate: String, rows: [SBCompareRow], nights: [SBNight],
                     myId: String, now: Date, calendar: Calendar = .current) -> NYEPackData? {
        let source = sourceNightId.lowercased(), me = myId.lowercased()
        guard let night = nights.first(where: { $0.id.lowercased() == source }) else { return nil }
        let sideRows = compareSideRows(rows)
        let sides = compareSides(rows: sideRows, myId: myId)
        guard let pack = NewYearsPack.ready(now: now, calendar: calendar, nightDate: nightDate, sides: sides,
                                            sidesAreComplete: listsEveryone(rows, on: night)) else { return nil }
        // Who each side is: the same list with ids for names, so in the same order.
        let ids = compareSides(rows: sideRows.map { (userId: $0.userId, name: $0.userId ?? "", rankIndex: $0.rankIndex,
                                                     bucket: $0.bucket) }, myId: myId)
            .filter(\.hasRanked).map { $0.name.lowercased() }
        var friends = pack.friends.makeIterator()
        let people = zip(ids, ourNYERows(sides, forSharing: true)).map { id, row -> NYEPackPerson in
            let profile = rows.first { $0.userId?.lowercased() == id }
            let name = row.isMe ? "You" : friends.next() ?? row.name
            let mine = NewYearsPack.firstNames([profile?.shownName ?? ""]).first ?? ""
            return NYEPackPerson(id: id, name: name, sentName: row.isMe && !mine.isEmpty ? mine : name,
                                 rank: row.rank, avatarURL: profile?.avatarUrl)
        }
        // Photos: the shared night's, then your copy's, then your friends' (the ones the server let you read).
        let mine = rows.filter { $0.userId?.lowercased() == me }, others = rows.filter { $0.userId?.lowercased() != me }
        let copies = (mine + others).compactMap { $0.nightId?.lowercased() }
        let photoNights = [night] + copies.filter { $0 != source }.compactMap { id in nights.first { $0.id.lowercased() == id } }
        return NYEPackData(id: source, pack: pack, people: people, stopCount: (night.stops ?? []).count,
                           places: NewYearsPack.placesLine(stops(of: night).map { ($0.name, isPrivate($0)) }),
                           photoURLs: NewYearsPack.photos(photoNights.map(photos)))
    }

    /// Whether `rows` has everyone tagged on the night. `compare_night` can leave out someone whose
    /// copy or account is private; then it isn't "everyone", and the pack doesn't say so.
    static func listsEveryone(_ rows: [SBCompareRow], on night: SBNight) -> Bool {
        guard let tags = night.nightTags else { return false }
        let listed = Set(rows.compactMap { $0.userId?.lowercased() })
        return tags.allSatisfy { tag in tag.taggedUserId.map { listed.contains($0.lowercased()) } ?? false }
            && listed.contains(night.userId.lowercased())
    }

    private static func stops(of night: SBNight) -> [SBStopRow] {
        (night.stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }
    }

    private static func isPrivate(_ stop: SBStopRow) -> Bool {
        stop.placeKind == "private" || PrivatePlace.isPrivate(subtype: stop.subtype)
    }

    /// A night's own photos, the cover first (the others' come with their own nights). As on a share card that goes out as it is
    /// (`ShareCardData.sentAsItIs`): unless its owner chose a cover, one from a public stop comes
    /// before one that could be from someone's place.
    static func photos(of night: SBNight) -> [String] {
        let all = night.toFeedPost().ownPhotosCoverFirst
        let open = Set(stops(of: night).filter { !isPrivate($0) }.compactMap(\.id))
        guard night.coverPhotoId == nil, stops(of: night).contains(where: isPrivate) else { return all }
        let fromOpen = Set((night.nightPhotos ?? []).filter { $0.stopId.map(open.contains) ?? false }.map(\.url))
        return all.filter(fromOpen.contains) + all.filter { !fromOpen.contains($0) }
    }

    /// The photos and faces, each given up on after a while: a photo that doesn't come isn't on the
    /// card, and a face is its initial.
    static func images(for data: NYEPackData) async -> NYEPackImages {
        // The links may have run out since the feed loaded.
        let links = data.photoURLs.isEmpty ? SignedPhotoLinks() : await SupabaseAPI.shared.refreshedPhotoLinks(data.photoURLs)
        let photoURLs = links.links(for: data.photoURLs)
        let faces = data.people.prefix(NewYearsPack.facesShown).compactMap { person in
            person.avatarURL.map { (key: person.id, url: $0) }
        }
        let wanted = photoURLs.enumerated().map { (key: "photo-\($0.offset)", url: $0.element) } + faces
        var got: [String: UIImage] = [:]
        await withTaskGroup(of: (String, UIImage?).self) { group in
            for item in wanted { group.addTask { (item.key, await picture(item.url)) } }
            for await (key, image) in group { got[key] = image }
        }
        return NYEPackImages(photos: photoURLs.indices.compactMap { got["photo-\($0)"] },
                             faces: got.filter { !$0.key.hasPrefix("photo-") })
    }

    private static func picture(_ url: String) async -> UIImage? {
        await withTaskGroup(of: UIImage?.self) { group in
            group.addTask { await downloadCardPhoto(url) }
            group.addTask {
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// The nights whose pack was opened, and the ones whose card was closed for good, per account. As with
/// `NewYearsEvePromptStore`, another account on this phone has its own.
struct NYEPackStore {
    static let changed = Notification.Name("LoreNYEPackDone")
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func closedKey(_ userId: String) -> String { "lore.nyePackDone.\(userId.lowercased())" }
    private func openedKey(_ userId: String) -> String { "lore.nyePackOpened.\(userId.lowercased())" }

    /// Closed: no card for it again.
    func isDone(_ nightId: String, userId: String?) -> Bool { has(nightId, userId.map(closedKey)) }
    func markDone(_ nightId: String, userId: String?) { add(nightId, userId.map(closedKey)) }

    /// Opened: its card stays, to open it again.
    func isOpened(_ nightId: String, userId: String?) -> Bool { has(nightId, userId.map(openedKey)) }
    func markOpened(_ nightId: String, userId: String?) { add(nightId, userId.map(openedKey)) }

    private func has(_ nightId: String, _ key: String?) -> Bool {
        guard let key else { return false }
        return (defaults.stringArray(forKey: key) ?? []).contains(nightId.lowercased())
    }

    private func add(_ nightId: String, _ key: String?) {
        guard let key, !has(nightId, key) else { return }
        defaults.set((defaults.stringArray(forKey: key) ?? []) + [nightId.lowercased()], forKey: key)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

// MARK: - In the feed

/// The pack the feed has now. One for the pop-up over the feed and the card in it.
@MainActor
final class NYEPackFeed: ObservableObject {
    static let shared = NYEPackFeed()

    @Published private(set) var ready: NYEPackData?
    @Published private(set) var opened = false
    /// The pack that's up, full screen.
    @Published var open: NYEPackData?
    /// How tall the pop-up is: the feed starts below it.
    @Published var popupHeight: CGFloat = 0
    private var asked = 0
    /// The last answer: when it came, and for which nights.
    private var answered: (at: Date, nights: [String])?

    private static var isDemo: Bool {
        #if DEBUG
        return NYEPackDemo.isOn
        #else
        return false
        #endif
    }

    /// One question a load, and none for two minutes after an answer: going back and forth between
    /// tabs isn't news. Not knowing (offline) leaves things as they are.
    func look(_ nights: [String]) async {
        #if DEBUG
        if NYEPackDemo.isOn {
            if asked == 0 { show(NYEPackDemo.data) }
            asked = 1
            return
        }
        #endif
        let account = SupabaseAPI.shared.userId
        guard !nights.isEmpty else { return show(nil) }
        if let answered, answered.nights == nights, Date().timeIntervalSince(answered.at) < 120 { return }
        let night = ready.flatMap { nights.contains($0.id) ? $0.id : nil } ?? nights[asked % nights.count]
        asked += 1
        let eve = NewYearsPack.eve(now: NewYearsClock.now(), calendar: .current)
        do {
            let found = try await NYEPackLoader.find(sourceNightId: night, nightDate: eve)
            guard !Task.isCancelled, account == SupabaseAPI.shared.userId else { return }
            answered = (Date(), nights)
            show(found.flatMap { NYEPackStore().isDone($0.id, userId: account) ? nil : $0 })
        } catch {
            // Silent: the next feed load asks again.
        }
    }

    /// Opened or closed, here or on the comparison.
    func storeChanged() {
        guard let ready, !Self.isDemo else { return }
        if NYEPackStore().isDone(ready.id, userId: SupabaseAPI.shared.userId) { show(nil) } else { show(ready) }
    }

    func markOpened(_ data: NYEPackData) {
        if Self.isDemo { withAnimation(.easeOut(duration: 0.25)) { opened = true } }
        else { NYEPackStore().markOpened(data.id, userId: SupabaseAPI.shared.userId) }
    }

    func close(_ data: NYEPackData) {
        if !Self.isDemo { NYEPackStore().markDone(data.id, userId: SupabaseAPI.shared.userId) }
        show(nil)
    }

    /// Signing out: the pack is this account's.
    func clear() {
        open = nil
        ready = nil
        opened = false
        popupHeight = 0
        asked = 0
        answered = nil
    }

    private func show(_ data: NYEPackData?) {
        let wasOpened = data.map { NYEPackStore().isOpened($0.id, userId: SupabaseAPI.shared.userId) } ?? false
        guard data != ready || wasOpened != opened else { return }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
            ready = data
            opened = wasOpened
        }
    }
}

/// Over the top of the feed. It also looks for the pack, and holds it while it's open.
struct NYEPackPopup: View {
    @ObservedObject var model: AppModel
    /// Goes up each time the feed loads again.
    let visit: Int
    /// The feed is the tab that's showing.
    let isFront: Bool
    /// There's a card, so the feed's other cards wait their turn.
    @Binding var isShowing: Bool
    @ObservedObject private var feed = NYEPackFeed.shared
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Ask: Equatable {
        let visit: Int
        let nights: [String]
    }

    /// The shared nights to look at: the ones your own December 31 is part of, not closed yet. One with
    /// friends on it first. Empty outside January.
    private var nights: [String] {
        guard model.serverLibraryApplied,
              let eve = NewYearsPack.eve(now: NewYearsClock.now(), calendar: .current) else { return [] }
        let store = NYEPackStore(), me = SupabaseAPI.shared.userId
        let mine = model.db.evenings.values.filter { $0.date.prefix(10) == eve && isServerUUID($0.id) }
        let found = mine.map { night -> (id: String, shared: Bool) in
            let source = RankedCopies.source(of: night.id)
            return ((source ?? night.id).lowercased(), source != nil || !night.person.isEmpty)
        }
        return found.filter { !store.isDone($0.id, userId: me) }
            .sorted { a, b in a.shared != b.shared ? a.shared : a.id < b.id }
            .map(\.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Always there, so the look-up runs and the open pack stays up once the pop-up has gone.
            Color.clear.frame(height: 0).accessibilityHidden(true)
            if isFront, let ready = feed.ready, NYEPackSlot.floats(opened: feed.opened, typeSize: typeSize) {
                NYEPackFeedCard(data: ready, onOpen: { feed.open = ready }, onDismiss: { feed.close(ready) })
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
                    .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM)
                    .background(GeometryReader { box in
                        Color.clear
                            .onAppear { feed.popupHeight = box.size.height }
                            .onChange(of: box.size.height) { _, height in feed.popupHeight = height }
                    })
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .task(id: Ask(visit: visit, nights: nights)) { await feed.look(nights) }
        .onReceive(NotificationCenter.default.publisher(for: NYEPackStore.changed)) { _ in feed.storeChanged() }
        .onChange(of: feed.ready != nil, initial: true) { _, showing in
            if isShowing != showing { isShowing = showing }
        }
        .fullScreenCover(item: $feed.open) { data in
            packView(data)
        }
    }

    private func packView(_ data: NYEPackData) -> NYEPackView {
        #if DEBUG
        if NYEPackDemo.isOn {
            return NYEPackView(data: data, fixedImages: NYEPackDemo.images, onOpened: { feed.markOpened(data) })
        }
        #endif
        return NYEPackView(data: data, onOpened: { feed.markOpened(data) })
    }
}

/// At the top of the feed's own page: room for the pop-up, or the card once the pack was opened.
struct NYEPackSlot: View {
    @ObservedObject private var feed = NYEPackFeed.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility sizes a pop-up would cover the feed, so it scrolls with it.
    static func floats(opened: Bool, typeSize: DynamicTypeSize) -> Bool { !opened && !typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            if let ready = feed.ready {
                if Self.floats(opened: feed.opened, typeSize: typeSize) {
                    Color.clear.frame(height: feed.popupHeight).accessibilityHidden(true)
                } else {
                    NYEPackFeedCard(data: ready, opened: feed.opened, onOpen: { feed.open = ready },
                                    onDismiss: { feed.close(ready) })
                        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM)
                        .transition(.opacity)
                }
            }
        }
    }
}

/// "Your New Year's Eve pack is ready", on the pack's own night sky in light and dark mode.
struct NYEPackFeedCard: View {
    let data: NYEPackData
    /// It was opened before: smaller words, and Open it again.
    var opened = false
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            HStack(alignment: .top, spacing: Theme.spaceMD) {
                if !typeSize.isAccessibilitySize {
                    NYEPackThumb(stopCount: data.stopCount, moves: !opened)
                        .padding(.top, Theme.spaceMD)
                }
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    Text(data.pack.years)
                        .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                        .foregroundColor(NYEInk.gold)
                    Text(opened ? NewYearsPack.openedTitle : NewYearsPack.cardTitle)
                        .font(Facelift.Fonts.serif(22, relativeTo: .title2))
                        .foregroundColor(NYEInk.cream)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(data.pack.line)
                        .font(Theme.meta).foregroundColor(NYEInk.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, Theme.spaceMD)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(NYEInk.muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss")
            }
            PrimaryButton(title: opened ? NewYearsPack.openAgain : NewYearsPack.openAction, action: onOpen)
                .padding(.trailing, Theme.spaceLG)
        }
        .padding(.leading, Theme.spaceLG)
        .padding(.trailing, 0)
        .padding(.bottom, Theme.spaceLG)
        .background(NYETrails(strength: 0.4))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(NYEInk.gold.opacity(0.5), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }
}

/// The sealed pack, small. Decoration.
private struct NYEPackThumb: View {
    let stopCount: Int
    /// A small shake now and then, while there's something to open.
    var moves = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if moves, !reduceMotion, !MotionEnv.still, !MotionEnv.savesPower {
            pack.phaseAnimator([0.0, -7, 6, -4, 2]) { view, degrees in
                view.rotationEffect(.degrees(degrees))
            } animation: { degrees in
                // Still for a while, then the shake.
                degrees == -7 ? .easeInOut(duration: 0.12).delay(2.2) : .easeInOut(duration: 0.12)
            }
        } else {
            pack
        }
    }

    private var pack: some View {
        VStack(spacing: 0) {
            NYECrimp().frame(height: 7)
            NYEFoilPaper()
                .overlay { NYEEmblem(stops: stopCount, showsMinutes: false).frame(width: 40, height: 40) }
            NYECrimp().frame(height: 6)
        }
        .frame(width: 58, height: 80)
        .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - Its look

/// The mockup's inks. The same in light and dark mode: it's a night sky.
enum NYEInk {
    static let gold = PermStyle.hexColor(0xF3C877)
    static let cream = PermStyle.hexColor(0xF3EEE6)
    static let muted = PermStyle.hexColor(0xCFC7BC)
    static let ink = PermStyle.hexColor(0x231F1B)
    static let page = PermStyle.hexColor(0x0A0910)
    static let sky = LinearGradient(stops: [.init(color: PermStyle.hexColor(0x1A1730), location: 0),
                                            .init(color: PermStyle.hexColor(0x13111F), location: 0.55),
                                            .init(color: PermStyle.hexColor(0x0F0D18), location: 1)],
                                    startPoint: .top, endPoint: .bottom)
}

/// The gold star trails of New Year's (`NewYearsLook`), still, on the pack's sky. Drawn here rather
/// than by the tabs' sky, which `ImageRenderer` can't draw.
struct NYETrails: View {
    /// The brightest trail's opacity.
    let strength: Double
    var arc = StarTrailsSpec.stillArc
    var turn = 0.0

    private static let trails = StarTrailsSpec.trails(count: 48)

    var body: some View {
        Canvas { ctx, size in
            let pole = CGPoint(x: size.width * 0.62, y: size.height * 0.2)
            let reach = hypot(max(pole.x, size.width - pole.x), size.height - pole.y)
            for (i, trail) in Self.trails.enumerated() {
                let start = trail.start + turn
                var path = Path()
                path.addArc(center: pole, radius: reach * CGFloat(trail.radius), startAngle: .degrees(start),
                            endAngle: .degrees(start + arc * trail.share), clockwise: false)
                ctx.stroke(path, with: .color(PermStyle.hexColor(NewYearsLook.ink(forTrail: i, dark: true))
                    .opacity(strength * trail.brightness)),
                           style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
        }
        .background(NYEInk.sky)
        .accessibilityHidden(true)
    }
}

/// The full screen's night: dark, a little lighter behind the pack, with a few faint stars.
private struct NYEBackdrop: View {
    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height * 0.38)
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .radialGradient(Gradient(colors: [PermStyle.hexColor(0x1C1830), PermStyle.hexColor(0x100E1B), NYEInk.page]),
                                               center: middle, startRadius: 0, endRadius: size.height * 0.66))
            for i in 0..<70 {
                let x = size.width * CGFloat(NYENoise.at(i, 1)), y = size.height * CGFloat(NYENoise.at(i, 2))
                let r = 0.35 + 0.75 * CGFloat(NYENoise.at(i, 3))
                context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(NYEFoil.bright.opacity(0.1 + 0.4 * NYENoise.at(i, 4))))
            }
        }
        .accessibilityHidden(true)
    }
}

private func nyeRoutePoints(_ stops: Int, in rect: CGRect, inset: CGFloat) -> [CGPoint] {
    let box = rect.insetBy(dx: inset, dy: inset)
    return NewYearsPack.route(stops: stops).map {
        CGPoint(x: box.minX + box.width * CGFloat($0.x), y: box.minY + box.height * CGFloat($0.y))
    }
}

/// The night's route, stop to stop.
private struct NYERouteLine: Shape {
    let stops: Int
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        Path { $0.addLines(nyeRoutePoints(stops, in: rect, inset: inset)) }
    }
}

/// A star for each stop: a soft dot for its glow, a four-point star on top.
private struct NYERouteDots: Shape {
    let stops: Int
    let radius: CGFloat
    let inset: CGFloat
    var pointed = false

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for at in nyeRoutePoints(stops, in: rect, inset: inset) {
            guard pointed else {
                path.addEllipse(in: CGRect(x: at.x - radius, y: at.y - radius, width: radius * 2, height: radius * 2))
                continue
            }
            for i in 0..<8 {
                let r = i.isMultiple(of: 2) ? radius : radius * 0.24
                let angle = CGFloat(i) * .pi / 4 - .pi / 2
                let point = CGPoint(x: at.x + cos(angle) * r, y: at.y + sin(angle) * r)
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
        return path
    }
}

/// The route as a gold constellation. `drawn` goes from 0 to 1 as the card opens.
private struct NYEConstellation: View {
    let stops: Int
    let starRadius: CGFloat
    var drawn: CGFloat = 1

    var body: some View {
        // A long night's stars sit closer together, so they're smaller.
        let radius = stops > 8 ? starRadius * 0.7 : starRadius
        ZStack {
            NYERouteLine(stops: stops, inset: starRadius)
                .trim(from: 0, to: drawn)
                .stroke(NYEFoil.bright.opacity(0.85), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            NYERouteDots(stops: stops, radius: radius * 0.9, inset: starRadius)
                .fill(NYEInk.gold.opacity(0.55))
                .blur(radius: radius * 0.6)
                .opacity(Double(drawn))
            NYERouteDots(stops: stops, radius: radius, inset: starRadius, pointed: true)
                .fill(NYEFoil.bright)
                .opacity(Double(drawn))
        }
        .accessibilityHidden(true)
    }
}

private struct NYEFace: View {
    let person: NYEPackPerson
    var image: UIImage?
    var size: CGFloat = 38

    var body: some View {
        ZStack {
            personFaceColor(person.id)
            // Your face says N, not Y.
            Text(String(person.sentName.prefix(1)).uppercased())
                .font(.system(size: (size * 0.4).rounded(), weight: .bold))
                .foregroundColor(NYEInk.ink)
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - The card

struct NYEPackCard: View {
    let data: NYEPackData
    let images: NYEPackImages
    /// The image that's sent: your own name instead of "You".
    var sent = false
    var drawn: CGFloat = 1
    /// How many people have come up, as it opens.
    var revealed = Int.max
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shown: [NYEPackPerson] { Array(data.people.prefix(NewYearsPack.facesShown)) }
    private var photos: [UIImage] { Array(images.photos.prefix(3)) }

    var body: some View {
        VStack(spacing: 0) {
            top
            words
                .padding(.horizontal, 20)
                .padding(.top, photos.isEmpty ? 6 : -42)
            Rectangle()
                .fill(LinearGradient(colors: [NYEFoil.mid.opacity(0), NYEFoil.mid.opacity(0.55), NYEFoil.mid.opacity(0)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(height: 1)
                .padding(.horizontal, 34)
                .padding(.top, 24)
            people
                .padding(.horizontal, 16)
                .padding(.top, 26)
            Image(LoreWordmark.imageName)
                .renderingMode(.template).resizable().scaledToFit()
                .frame(height: 17)
                .foregroundStyle(NYEFoil.mid.opacity(0.8))
                .padding(.top, 24)
                .padding(.bottom, 20)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
        .background { if photos.isEmpty { NYETrails(strength: 0.2) } else { NYEInk.sky } }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(NYEFoil.rim, lineWidth: 1))
    }

    /// The night's photos fading into the night, with its stops drawn over them in gold.
    @ViewBuilder private var top: some View {
        if photos.isEmpty {
            NYEConstellation(stops: data.stopCount, starRadius: 15, drawn: drawn)
                .frame(height: 150)
                .padding(.horizontal, 44)
                .padding(.top, 38)
                .padding(.bottom, 20)
        } else {
            NYEPackPhotos(photos: photos)
                .frame(height: 270)
                .overlay(alignment: .top) {
                    NYEConstellation(stops: data.stopCount, starRadius: 10, drawn: drawn)
                        .frame(height: 92)
                        .padding(.horizontal, 50)
                        .padding(.top, 48)
                }
        }
    }

    private var words: some View {
        VStack(spacing: 9) {
            Text(data.pack.years)
                .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .kerning(2.6)
                .foregroundColor(NYEFoil.mid)
            Text(NewYearsPack.title)
                .font(Facelift.Fonts.serif(37, relativeTo: .largeTitle))
                .foregroundColor(NYEInk.cream)
                .fixedSize(horizontal: false, vertical: true)
            if let places = data.places {
                Text(places)
                    .font(Facelift.Fonts.mono(11, relativeTo: .caption))
                    .kerning(0.4)
                    .foregroundColor(NYEInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
        // Past this, a place's longest word is wider than the card.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .frame(maxWidth: .infinity)
        .shadow(color: .black.opacity(photos.isEmpty ? 0 : 0.45), radius: 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var people: some View {
        let more = data.people.count - shown.count
        VStack(spacing: 16) {
            if typeSize.isAccessibilitySize {
                ForEach(shown) { row($0) }
            } else {
                let perRow = NewYearsPack.facesPerRow(shown.count)
                ForEach(Array(compareRows(shown.count, perRow: perRow).enumerated()), id: \.offset) { _, indexes in
                    HStack(alignment: .top, spacing: Theme.spaceXS) {
                        ForEach(indexes, id: \.self) { i in
                            column(shown[i])
                                .offset(y: i < revealed ? 0 : 12)
                                .blur(radius: i < revealed ? 0 : 6)
                                .opacity(i < revealed ? 1 : 0)
                        }
                    }
                }
            }
            if more > 0 {
                Text("and \(more) more")
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(NYEInk.muted)
            }
        }
    }

    private func name(_ person: NYEPackPerson) -> String { sent ? person.sentName : person.name }

    private func rankText(_ rank: String) -> some View {
        let isPlace = rank.hasPrefix("#")
        return Text(rank)
            .font(isPlace ? Facelift.Fonts.serif(28, relativeTo: .title2) : Facelift.Fonts.serif(16, relativeTo: .body))
            .foregroundStyle(rank == "#1" ? AnyShapeStyle(NYEFoil.gold) : AnyShapeStyle(NYEInk.cream))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private func column(_ person: NYEPackPerson) -> some View {
        VStack(spacing: Theme.spaceXS) {
            NYEFace(person: person, image: images.faces[person.id], size: shown.count > 8 ? 38 : 46)
                // The night's favorite, in gold.
                .overlay { if person.rank == "#1" { Circle().stroke(NYEFoil.gold, lineWidth: 1).padding(-3.5) } }
                .padding(.bottom, 3)
            // "Ranked" sits where a number would, so the names line up.
            if let rank = person.rank { rankText(rank).frame(minHeight: 34) }
            Text(name(person))
                .font(Theme.caption)
                .foregroundColor(NYEInk.muted)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// At accessibility sizes, one person to a line.
    private func row(_ person: NYEPackPerson) -> some View {
        HStack(alignment: .center, spacing: Theme.spaceMD) {
            NYEFace(person: person, image: images.faces[person.id], size: 44)
            VStack(alignment: .leading, spacing: 0) {
                Text(name(person)).font(Theme.body).foregroundColor(NYEInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let rank = person.rank { rankText(rank) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    /// The card as an image, always at the standard text size.
    @MainActor
    static func image(data: NYEPackData, images: NYEPackImages, scale: CGFloat) -> UIImage? {
        let content = NYEPackCard(data: data, images: images, sent: true)
        .frame(width: 342)
        .padding(Theme.spaceXL)
        .background(NYEInk.page)
        .environment(\.colorScheme, .dark)
        .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: content)
        renderer.scale = scale
        return renderer.uiImage
    }
}

/// One wide, or two or three side by side, the middle one widest, fading into the card.
private struct NYEPackPhotos: View {
    let photos: [UIImage]

    var body: some View {
        GeometryReader { box in
            HStack(spacing: 2) {
                ForEach(Array(photos.enumerated()), id: \.offset) { i, photo in
                    Color.clear
                        .overlay(Image(uiImage: photo).resizable().scaledToFill())
                        .clipped()
                        .frame(width: width(i, of: box.size.width))
                }
            }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photos.count == 1 ? "A photo from the night" : "\(photos.count) photos from the night")
        .accessibilityAddTraits(.isImage)
    }

    private func width(_ i: Int, of total: CGFloat) -> CGFloat {
        let shares: [CGFloat] = photos.count == 3 ? [1, 1.5, 1] : Array(repeating: 1, count: photos.count)
        let room = max(0, total - 2 * CGFloat(photos.count - 1))
        return room * shares[i] / shares.reduce(0, +)
    }
}

// MARK: - The pack, full screen

struct NYEPackView: View {
    let data: NYEPackData
    /// Screenshots and tests bring their own pictures and can start with it open.
    var fixedImages: NYEPackImages? = nil
    var startsOpen = false
    var onOpened: () -> Void = {}
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    @State private var images: NYEPackImages?
    /// It's being opened, or it's open.
    @State private var torn = false
    /// It's all there: the card, and the buttons.
    @State private var opened = false
    /// The torn paper has gone, and no longer takes any room.
    @State private var cleared = false
    @State private var drawn: CGFloat = 0
    @State private var revealed = 0
    @State private var motion = NYEPackMotion()
    @State private var opening: Task<Void, Never>?
    /// Goes up with each replay, so the page starts at its top.
    @State private var run = 0
    @State private var sharing: SharedImage?
    /// Where the pack and the card sit, before anything moves: the card starts inside the pack.
    @State private var packFrame = CGRect.zero
    @State private var cardFrame = CGRect.zero

    private var still: Bool { reduceMotion || MotionEnv.still }

    /// Your side of it is Only me: nothing about it is sent to anyone (as on the comparison).
    private var canSend: Bool {
        !visibility.hidesSharing(data.id) && !visibility.hidesSharing(RankedCopies.copy(of: data.id))
    }

    /// At accessibility sizes the buttons follow the card, as everywhere (`ScreenWithActions`).
    private var actionsScroll: Bool { opened && typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                if torn { inside }
                if !cleared { sealed }
            }
            .frame(maxWidth: .infinity)
        }
        .id(run)
        .scrollBounceBehavior(.basedOnSize)
        .scrollClipDisabled(!opened)
        .coordinateSpace(name: Self.space)
        .backgroundPreferenceValue(NYESeamKey.self) { seam in fireworks(seam, inFront: false) }
        .overlayPreferenceValue(NYESeamKey.self) { seam in fireworks(seam, inFront: true) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !actionsScroll {
                actions
                    .padding(.horizontal, Theme.spaceXL)
                    .padding(.top, Theme.spaceLG)
                    .padding(.bottom, Theme.spaceLG)
                    // What scrolls under the buttons fades out first.
                    .background(LinearGradient(colors: [NYEInk.page.opacity(0), NYEInk.page.opacity(0.92)],
                                               startPoint: .top, endPoint: .center).ignoresSafeArea())
            }
        }
        .overlay(alignment: .topTrailing) { closeButton }
        .background {
            ZStack {
                NYEInk.page
                NYEBackdrop()
            }
            .ignoresSafeArea()
        }
        // Its own night sky, whatever the phone is set to.
        .environment(\.colorScheme, .dark)
        .statusBarHidden()
        .task {
            if let fixedImages { images = fixedImages } else if images == nil {
                let loaded = await NYEPackLoader.images(for: data)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.35)) { images = loaded }
            }
        }
        .onAppear {
            guard startsOpen else { return }
            torn = true
            opened = true
            cleared = true
            drawn = 1
            revealed = .max
            motion = .landed
        }
        .onDisappear { opening?.cancel() }
        .shareSheet($sharing)
    }

    @ViewBuilder private func fireworks(_ seam: Anchor<CGRect>?, inFront: Bool) -> some View {
        if let since = motion.startedAt, !still {
            GeometryReader { box in
                NYELight(since: since, inFront: inFront,
                             seam: seam.map { box[$0] } ?? CGRect(x: box.size.width / 2 - 122, y: box.size.height * 0.3,
                                                                 width: 244, height: 26))
            }
        }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(NYEInk.cream)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Circle().fill(PermStyle.hexColor(0x2A2740, 0.75)))
        }
        .accessibilityLabel("Close")
        .padding(.trailing, Theme.spaceLG)
        .padding(.top, Theme.spaceSM)
    }

    // MARK: Sealed

    private var sealed: some View {
        VStack(spacing: 30) {
            VStack(spacing: 6) {
                Text(data.pack.years)
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .kerning(2.6)
                    .foregroundColor(NYEFoil.mid)
                Text(data.pack.headline)
                    .font(Facelift.Fonts.serif(34, relativeTo: .largeTitle))
                    // Past this, "Everyone's" is wider than a small phone.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                    .foregroundColor(NYEInk.cream)
                    .fixedSize(horizontal: false, vertical: true)
                Text(data.pack.line)
                    .font(Theme.meta)
                    .foregroundColor(NYEInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.center)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .opacity(torn ? 0 : 1)
            .animation(still ? nil : .easeOut(duration: 0.4), value: torn)
            NYESealedPack(data: data, torn: torn, still: still, motion: motion)
                .background(place($packFrame))
                .onTapGesture { openPack() }
        }
        .padding(.horizontal, Theme.spaceXL)
        // Clear of the X.
        .padding(.top, 56)
        .padding(.bottom, Theme.spaceXL)
        .allowsHitTesting(!torn)
        .accessibilityHidden(torn)
    }

    // MARK: Open

    private var inside: some View {
        VStack(spacing: Theme.spaceXL) {
            NYEPackCard(data: data, images: images ?? NYEPackImages(), drawn: drawn, revealed: revealed)
                .overlay { if !still { NYEGlint(across: motion.glint) } }
                .modifier(NYECardFlip(angle: motion.angle, stops: data.stopCount))
                .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                .scaleEffect(cardScale)
                .offset(y: cardY)
                .opacity(motion.pose == .inside ? 0 : 1)
                .frame(maxWidth: 420)
                .background(place($cardFrame))
            if actionsScroll { actions }
        }
        .padding(.horizontal, Theme.spaceXL)
        .padding(.top, 60)
        .padding(.bottom, Theme.spaceXL)
        .accessibilityHidden(!opened)
        .transition(still ? .opacity : .identity)
    }

    private static let space = "nyePack"

    private func place(_ frame: Binding<CGRect>) -> some View {
        GeometryReader { box in
            let now = box.frame(in: .named(Self.space))
            Color.clear
                .onAppear { frame.wrappedValue = now }
                .onChange(of: now) { _, new in if !torn || frame.wrappedValue.height != new.height { frame.wrappedValue = new } }
        }
    }

    /// Inside the pack it's small enough to fit, however long the list of people.
    private var cardScale: CGFloat {
        guard motion.pose != .landed, cardFrame.height > 0, packFrame.width > 0 else { return 1 }
        return min(0.6, 330 / cardFrame.height, (packFrame.width - 40) / cardFrame.width)
    }

    private var cardY: CGFloat {
        guard motion.pose != .landed else { return 0 }
        let waiting = packFrame.midY + 16 - cardFrame.midY
        // Up until about half of it shows over the seam.
        return motion.pose == .rising(started: true) ? waiting - packFrame.height * 0.5 : waiting
    }

    @ViewBuilder private var actions: some View {
        if opened {
            VStack(spacing: Theme.spaceXS) {
                if canSend {
                    PrimaryButton(title: NewYearsPack.send, disabled: images == nil, busy: images == nil, action: send)
                }
                HStack(spacing: Theme.spaceSM) {
                    if !still { quietButton(NewYearsPack.replay, action: replay) }
                    quietButton(NewYearsPack.done) { dismiss() }
                }
            }
            .transition(.opacity)
        } else {
            SlideToOpen(onOpen: openPack)
                .id(run)
                .opacity(torn ? 0 : 1)
                .allowsHitTesting(!torn)
                .animation(.easeOut(duration: 0.25), value: torn)
        }
    }

    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(NYEInk.cream)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
    }

    private func openPack() {
        guard !torn else { return }
        // A tap while Replay waits to start: one opening, not two over each other.
        opening?.cancel()
        opening = Task { @MainActor in
            if still { await fadeOpen() } else { await playOpen() }
        }
    }

    /// The same opening once more, from the sealed pack.
    private func replay() {
        opening?.cancel()
        var cut = Transaction()
        cut.disablesAnimations = true
        withTransaction(cut) {
            motion = NYEPackMotion()
            opened = false
            cleared = false
            torn = false
            drawn = 0
            revealed = 0
            run += 1
        }
        opening = Task { @MainActor in
            guard await wait(0.6) else { return }
            await playOpen()
        }
    }

    @MainActor private func fadeOpen() async {
        HallOfFameHaptics.marked()
        drawn = 1
        revealed = .max
        motion = .landed
        withAnimation(.easeInOut(duration: 0.35)) {
            torn = true
            opened = true
        }
        landed()
        guard await wait(0.4) else { return }
        cleared = true
    }

    /// The light cuts the seam, the foil lifts, the card rises, turns over and lands, and the names come
    /// up one by one (`NYEOpening` has the times). Closing the screen stops it.
    @MainActor private func playOpen() async {
        torn = true
        motion.startedAt = Date()
        FaceliftHaptics.play(RevealHaptic.soft)
        withAnimation(NYEOpening.smooth(0.5)) { motion.press = 1 }
        guard await wait(NYEOpening.cut) else { return }
        withAnimation(NYEOpening.smooth(NYEOpening.cutting)) { motion.cut = 1 }
        // A fine tick now and then as the light runs along.
        for _ in 0..<4 {
            FaceliftHaptics.play(RevealHaptic.light)
            guard await wait(NYEOpening.cutting / 4) else { return }
        }
        FaceliftHaptics.play(RevealHaptic.medium)
        withAnimation(.easeOut(duration: 0.8)) { motion.lifted = true }
        guard await wait(NYEOpening.rise - NYEOpening.cut - NYEOpening.cutting) else { return }
        motion.pose = .rising(started: false)
        withAnimation(NYEOpening.smooth(0.95)) { motion.pose = .rising(started: true) }
        guard await wait(NYEOpening.turn - NYEOpening.rise) else { return }
        FaceliftHaptics.play(RevealHaptic.soft)
        withAnimation(.easeIn(duration: 0.95)) { motion.falls = true }
        withAnimation(NYEOpening.smooth(NYEOpening.turning)) {
            motion.pose = .landed
            motion.angle = 0
        }
        guard await wait(NYEOpening.turning * 0.6) else { return }
        withAnimation(.easeInOut(duration: 1.2)) { motion.glint = 1 }
        guard await wait(NYEOpening.turning * 0.2) else { return }
        withAnimation(NYEOpening.smooth(1.2)) { drawn = 1 }
        guard await wait(NYEOpening.turning * 0.2) else { return }
        FaceliftHaptics.play(RevealHaptic.heavy(intensity: 0.6))
        guard await wait(0.2) else { return }
        let count = min(data.people.count, NewYearsPack.facesShown)
        for i in 0..<count {
            withAnimation(.easeOut(duration: 0.55)) { revealed = i + 1 }
            FaceliftHaptics.play(RevealHaptic.light)
            guard await wait(NYEOpening.betweenPeople(count)) else { return }
        }
        revealed = .max
        guard await wait(0.35) else { return }
        withAnimation(.easeOut(duration: 0.5)) { opened = true }
        FaceliftHaptics.success()
        landed()
        guard await wait(NYEOpening.lastLight) else { return }
        cleared = true
        motion.startedAt = nil
    }

    private func landed() {
        onOpened()
        UIAccessibility.post(notification: .screenChanged, argument: NewYearsPack.title)
    }

    /// False when the screen was closed meanwhile.
    private func wait(_ seconds: Double) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return !Task.isCancelled
    }

    private func send() {
        // Looked at again: the night can have become Only me since.
        guard canSend, let images else { return }
        sharing = SharedImage(NYEPackCard.image(data: data, images: images, scale: displayScale))
    }
}

/// The pack: midnight foil, sealed at both ends, with the clock face and the night's stops in gold.
private struct NYESealedPack: View {
    let data: NYEPackData
    let torn: Bool
    let still: Bool
    let motion: NYEPackMotion

    var body: some View {
        VStack(spacing: 0) {
            NYECrimp()
                .frame(height: 26)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3))
                .rotationEffect(.degrees(motion.lifted ? 24 : 0), anchor: .bottomTrailing)
                .offset(x: motion.lifted ? 46 : 0, y: motion.lifted ? -150 : 0)
                .opacity(motion.lifted ? 0 : 1)
                .anchorPreference(key: NYESeamKey.self, value: .bounds) { $0 }
                .zIndex(1)
            VStack(spacing: 0) {
                front
                NYECrimp()
                    .frame(height: 22)
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 3, bottomTrailingRadius: 3))
            }
            .overlay { if !still, !torn { NYEFoilSheen() } }
            .overlay(alignment: .topLeading) { cutLine }
            .shadow(color: .black.opacity(0.45), radius: 22, y: 16)
        }
        .frame(width: 244, height: 372)
        .scaleEffect(1 + 0.05 * motion.press)
        .modifier(NYEFloat(on: !still && !torn))
        .rotationEffect(.degrees(motion.falls ? 3 : 0))
        .offset(y: motion.falls ? 820 : 0)
        .opacity(still && torn ? 0 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(NewYearsPack.front). \(data.pack.countLine)")
    }

    /// What the light leaves behind it: the gold inside, showing along the cut.
    private var cutLine: some View {
        Capsule()
            .fill(PermStyle.hexColor(0xFFE7B0))
            .frame(width: 244 * motion.cut, height: motion.lifted ? 7 : 2)
            .blur(radius: motion.lifted ? 4 : 1.5)
            .opacity(motion.falls ? 0 : (motion.cut > 0 ? 0.95 : 0))
            .blendMode(.plusLighter)
            .offset(y: motion.lifted ? -4 : -1)
            .allowsHitTesting(false)
    }

    private var front: some View {
        VStack(spacing: 0) {
            NYEEmblem(stops: data.stopCount).frame(width: 136, height: 136)
            Spacer(minLength: 0)
            Text(NewYearsPack.front)
                .font(Facelift.Fonts.serif(24.5, relativeTo: .title2))
                .foregroundStyle(NYEFoil.gold)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(data.pack.countLine)
                .font(Facelift.Fonts.mono(11, relativeTo: .caption))
                .foregroundColor(PermStyle.hexColor(0xC8B88F))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.top, 10)
        }
        // It's a picture of a pack: the words above it grow with your text size.
        .dynamicTypeSize(.large)
        .padding(.horizontal, 24)
        .padding(.top, 44)
        .padding(.bottom, 48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NYEFoilPaper())
        .overlay {
            RoundedRectangle(cornerRadius: 2).strokeBorder(NYEFoil.pale.opacity(0.45), lineWidth: 1).padding(14)
        }
    }
}

#if DEBUG
// MARK: - Trying it (`-LoreNYEPackDemo YES`)

/// Debug builds only: the card at the top of the feed and its pack, on made-up people and drawn
/// pictures, any day of the year and offline. Nothing is asked of the server or remembered.
enum NYEPackDemo {
    /// Kept once Xcode has opened Lore with it, so it's still on from the Home Screen icon. `NO` ends it.
    static let isOn: Bool = {
        let on = UserDefaults.standard.bool(forKey: "LoreNYEPackDemo")
        if ProcessInfo.processInfo.arguments.contains("-LoreNYEPackDemo") {
            UserDefaults.standard.set(on, forKey: "LoreNYEPackDemo")
        }
        return on
    }()

    static let data = make(["Sam": 1, "Ava": 3, "Jo": 5], order: ["Sam", "Ava", "Jo"])

    static func make(_ ranks: [String: Int], order: [String], everyone: Bool = true) -> NYEPackData {
        let sides = [CompareSide(name: "Noah", position: 2, bucket: .loved, isMe: true)]
            + order.map { CompareSide(name: $0, position: ranks[$0], bucket: .loved, isMe: false) }
        var day = DateComponents(year: 2027, month: 1, day: everyone ? 2 : 9, hour: 12)
        day.timeZone = Calendar.current.timeZone
        let now = Calendar(identifier: .gregorian).date(from: day) ?? Date()
        guard let pack = NewYearsPack.ready(now: now, calendar: .current, nightDate: "2026-12-31", sides: sides,
                                            sidesAreComplete: everyone) else { preconditionFailure("The demo's own night") }
        let people = zip(sides, ourNYERows(sides, forSharing: true)).map { side, row in
            NYEPackPerson(id: "demo-\(side.name)", name: row.name, sentName: side.name, rank: row.rank)
        }
        let places = NewYearsPack.placesLine([("Dante", false), ("Employees Only", false), ("Smalls", false)])
        return NYEPackData(id: "nye-pack-demo", pack: pack, people: people, stopCount: 3, places: places, photoURLs: [])
    }

    /// Drawn, so they need no network: fireworks over rooftops, and two rooms of lights.
    static let images = NYEPackImages(photos: [
        picture(top: 0x141030, bottom: 0x3A2140, bursts: 3), picture(top: 0x3A2A3C, bottom: 0x1B1420, bursts: 0),
        picture(top: 0x452A22, bottom: 0x1B1410, bursts: 0),
    ])

    static func picture(top: UInt32, bottom: UInt32, bursts: Int) -> UIImage {
        let size = CGSize(width: 600, height: 700)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let ends = [UIColor(PermStyle.hexColor(top)).cgColor, UIColor(PermStyle.hexColor(bottom)).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: ends as CFArray, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let inks: [UInt32] = [0xF3C877, 0xF9A8C9, 0xCDB4F6, 0xFFCBA4]
            if bursts == 0 {
                for i in 0..<16 {
                    let r = CGFloat(18 + (i * 37) % 44)
                    cg.setFillColor(UIColor(PermStyle.hexColor(inks[i % 4], 0.35)).cgColor)
                    cg.fillEllipse(in: CGRect(x: CGFloat((i * 211) % 600) - r, y: CGFloat((i * 149) % 700) - r,
                                              width: r * 2, height: r * 2))
                }
                return
            }
            for (i, at) in [CGPoint(x: 220, y: 200), CGPoint(x: 430, y: 150), CGPoint(x: 410, y: 370)].prefix(bursts).enumerated() {
                cg.setStrokeColor(UIColor(PermStyle.hexColor(inks[i])).cgColor)
                cg.setLineWidth(6)
                cg.setLineCap(.round)
                for spoke in 0..<16 {
                    let angle = CGFloat(spoke) * .pi / 8
                    cg.move(to: CGPoint(x: at.x + cos(angle) * 34, y: at.y + sin(angle) * 34))
                    cg.addLine(to: CGPoint(x: at.x + cos(angle) * 112, y: at.y + sin(angle) * 112))
                }
                cg.strokePath()
            }
            cg.setFillColor(UIColor(PermStyle.hexColor(0x0B0914)).cgColor)
            for (i, height) in [110, 180, 80, 230, 120, 170, 90, 130].enumerated() {
                cg.fill(CGRect(x: CGFloat(i) * 75, y: size.height - CGFloat(height), width: 76, height: CGFloat(height)))
            }
        }
    }
}
#endif
