import SwiftUI
import UIKit
import LoreCore

// The New Year's Eve group pack (when there is one and what it says: LoreCore's NewYearsPack.swift):
//
// - `NYEPackSlot`: in the feed, where the "Log your New Year's Eve" card sits. It looks for a pack
//   once per feed load, only in January, and shows a card only when there is one.
// - `NYEPackView`: the pack, full screen. Slide to open; it tears like the January 1 pack and the
//   card comes up, to send to the group. Reduce Motion: a fade.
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

/// The nights whose pack was opened, or whose card was closed, per account. As with
/// `NewYearsEvePromptStore`, another account on this phone has its own, and deleting the account
/// clears it.
struct NYEPackStore {
    static let changed = Notification.Name("LoreNYEPackDone")
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func key(_ userId: String) -> String { "lore.nyePackDone.\(userId.lowercased())" }

    func isDone(_ nightId: String, userId: String?) -> Bool {
        guard let userId else { return false }
        return (defaults.stringArray(forKey: key(userId)) ?? []).contains(nightId.lowercased())
    }

    func markDone(_ nightId: String, userId: String?) {
        guard let userId, !isDone(nightId, userId: userId) else { return }
        defaults.set((defaults.stringArray(forKey: key(userId)) ?? []) + [nightId.lowercased()], forKey: key(userId))
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
}

// MARK: - In the feed

struct NYEPackSlot: View {
    @ObservedObject var model: AppModel
    /// Goes up each time the feed loads again.
    let visit: Int
    /// The card is there, so the feed's other cards wait their turn.
    @Binding var isShowing: Bool
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    @State private var ready: NYEPackData?
    @State private var open: NYEPackData?
    @State private var asked = 0
    /// The last answer: when it came, and for which nights.
    @State private var answered: (at: Date, nights: [String])?

    private struct Ask: Equatable {
        let visit: Int
        let nights: [String]
    }

    /// The shared nights to look at: the ones your own December 31 is part of, not opened or closed
    /// yet. One with friends on it first. Empty outside January.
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
            // Always there, so the look-up runs and the open pack stays up once its card has gone.
            Color.clear.frame(height: 0).accessibilityHidden(true)
            if let ready {
                NYEPackFeedCard(data: ready, onOpen: { open = ready }, onDismiss: { close(ready) })
                    .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM)
                    .transition(.opacity)
            }
        }
        .task(id: Ask(visit: visit, nights: nights)) { await look() }
        .onReceive(NotificationCenter.default.publisher(for: NYEPackStore.changed)) { _ in
            if let ready, NYEPackStore().isDone(ready.id, userId: SupabaseAPI.shared.userId) { show(nil) }
        }
        .onChange(of: ready != nil, initial: true) { _, showing in
            if isShowing != showing { isShowing = showing }
        }
        .fullScreenCover(item: $open) { data in
            packView(data)
        }
    }

    private func packView(_ data: NYEPackData) -> NYEPackView {
        #if DEBUG
        if NYEPackDemo.isOn { return NYEPackView(data: data, fixedImages: NYEPackDemo.images) }
        #endif
        return NYEPackView(data: data, onOpened: { opened(data) })
    }

    /// One question a load, and none for two minutes after an answer: going back and forth between
    /// tabs isn't news. Not knowing (offline) leaves things as they are.
    private func look() async {
        #if DEBUG
        if NYEPackDemo.isOn {
            if asked == 0 { show(NYEPackDemo.data) }
            asked = 1
            return
        }
        #endif
        let nights = nights, account = SupabaseAPI.shared.userId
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

    private func show(_ data: NYEPackData?) {
        guard data != ready else { return }
        withAnimation(.easeOut(duration: 0.25)) { ready = data }
    }

    private func opened(_ data: NYEPackData) {
        NYEPackStore().markDone(data.id, userId: SupabaseAPI.shared.userId)
    }

    private func close(_ data: NYEPackData) {
        #if DEBUG
        if NYEPackDemo.isOn { return show(nil) }
        #endif
        NYEPackStore().markDone(data.id, userId: SupabaseAPI.shared.userId)
        show(nil)
    }
}

/// "Your New Year's Eve pack is ready", in the look of the card that asks about that night.
struct NYEPackFeedCard: View {
    let data: NYEPackData
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            HStack(alignment: .center, spacing: Theme.spaceSM) {
                Text(data.pack.years)
                    .font(Theme.caption).bold().foregroundColor(Theme.accent)
                Spacer(minLength: Theme.spaceSM)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.textSecondary)
                        .frame(width: 44, height: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Dismiss")
            }
            HStack(alignment: .top, spacing: Theme.spaceLG) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    Text(NewYearsPack.cardTitle)
                        .font(Theme.title).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(data.pack.line)
                        .font(Theme.body).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize { NYEPackThumb(stopCount: data.stopCount) }
            }
            PrimaryButton(title: NewYearsPack.openAction, action: onOpen)
                .padding(.top, Theme.spaceXS)
        }
        .padding(.horizontal, Theme.spaceLG)
        .padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceLG)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
    }
}

/// The sealed pack, small. Decoration.
private struct NYEPackThumb: View {
    let stopCount: Int

    var body: some View {
        VStack(spacing: 0) {
            PackCrimp().fill(NYEInk.paper).frame(width: 56, height: 9)
            NYERouteDots(stops: stopCount, radius: 2, inset: 3)
                .fill(NYEInk.paperStar)
                .background(NYERouteLine(stops: stopCount, inset: 3).stroke(NYEInk.paperLine, lineWidth: 1))
                .frame(width: 38, height: 26)
                .frame(width: 56, height: 62)
                .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(NYEInk.paper))
        }
        .shadow(color: .black.opacity(0.14), radius: 5, y: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - Its look

/// The mockup's inks. The same in light and dark mode: it's a night sky.
enum NYEInk {
    static let gold = PermStyle.hexColor(0xF3C877)
    static let cream = PermStyle.hexColor(0xF3EEE6)
    static let muted = PermStyle.hexColor(0xCFC7BC)
    static let paper = PermStyle.hexColor(0xF4EEE3)
    static let ink = PermStyle.hexColor(0x231F1B)
    static let inkMuted = PermStyle.hexColor(0x6B6259)
    static let paperLine = PermStyle.hexColor(0xB97F1E)
    static let paperStar = PermStyle.hexColor(0xA8650A)
    static let page = PermStyle.hexColor(0x141312)
    static let sky = LinearGradient(stops: [.init(color: PermStyle.hexColor(0x0D0B1C), location: 0),
                                            .init(color: PermStyle.hexColor(0x1B1420), location: 0.6),
                                            .init(color: page, location: 1)],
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

/// The full screen's sky, turning slowly. Reduce Motion: still.
private struct NYELiveSky: View {
    let still: Bool
    @State private var since = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: still)) { time in
            let elapsed = still ? 0 : time.date.timeIntervalSince(since)
            NYETrails(strength: 0.5, arc: StarTrailsSpec.arc(elapsed: elapsed, pulses: 0, still: still),
                      turn: StarTrailsSpec.turn(elapsed: elapsed, still: still))
        }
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

/// A star for each stop: a dot on the paper, a four-point star in the sky.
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
                .stroke(NYEInk.gold.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            NYERouteDots(stops: stops, radius: radius * 0.9, inset: starRadius)
                .fill(NYEInk.gold.opacity(0.5))
                .blur(radius: radius * 0.55)
                .opacity(Double(drawn))
            NYERouteDots(stops: stops, radius: radius, inset: starRadius, pointed: true)
                .fill(NYEInk.gold)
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
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shown: [NYEPackPerson] { Array(data.people.prefix(NewYearsPack.facesShown)) }
    private var photos: [UIImage] { Array(images.photos.prefix(3)) }

    var body: some View {
        VStack(spacing: 0) {
            NYEConstellation(stops: data.stopCount, starRadius: photos.isEmpty ? 17 : 13, drawn: drawn)
                .frame(height: photos.isEmpty ? 170 : 64)
                .padding(.horizontal, photos.isEmpty ? 30 : 34)
                .padding(.top, photos.isEmpty ? 34 : 24)
                .padding(.bottom, photos.isEmpty ? 14 : 18)
            if !photos.isEmpty {
                NYEPackPhotos(photos: photos).padding(.horizontal, 18)
            }
            words
                .padding(.horizontal, 20)
                .padding(.top, 20)
            people
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 26)
        }
        .frame(maxWidth: .infinity)
        .background(NYETrails(strength: 0.24))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(NYEInk.gold.opacity(0.5), lineWidth: 1))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXS) {
            Text(data.pack.years)
                .font(Facelift.Fonts.mono(13, relativeTo: .caption))
                .foregroundColor(NYEInk.gold)
            Text(NewYearsPack.title)
                .font(Facelift.Fonts.serif(32, relativeTo: .largeTitle))
                .foregroundColor(NYEInk.cream)
                .fixedSize(horizontal: false, vertical: true)
            if let places = data.places {
                Text(places)
                    .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                    .foregroundColor(NYEInk.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // Past this, a place's longest word is wider than the card.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .frame(maxWidth: .infinity, alignment: .leading)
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
                        ForEach(indexes, id: \.self) { column(shown[$0]) }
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
            .font(isPlace ? Facelift.Fonts.serif(24, relativeTo: .title2) : Facelift.Fonts.serif(16, relativeTo: .body))
            .foregroundColor(rank == "#1" ? NYEInk.gold : NYEInk.cream)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private func column(_ person: NYEPackPerson) -> some View {
        VStack(spacing: Theme.spaceXS) {
            NYEFace(person: person, image: images.faces[person.id])
            // "Ranked" sits where a number would, so the names line up.
            if let rank = person.rank { rankText(rank).frame(minHeight: 30) }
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
        let content = VStack(spacing: Theme.spaceLG) {
            NYEPackCard(data: data, images: images, sent: true)
            Image(LoreWordmark.imageName)
                .renderingMode(.template).resizable().scaledToFit()
                .frame(height: 24)
                .foregroundStyle(NYEInk.cream)
        }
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

/// One wide, two side by side, or a big one and two small.
private struct NYEPackPhotos: View {
    let photos: [UIImage]

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            tile(photos[0])
            if photos.count == 2 { tile(photos[1]) }
            if photos.count > 2 {
                VStack(spacing: Theme.spaceSM) {
                    tile(photos[1])
                    tile(photos[2])
                }
                .frame(width: 108)
            }
        }
        .frame(height: photos.count == 2 ? 190 : 214)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photos.count == 1 ? "A photo from the night" : "\(photos.count) photos from the night")
        .accessibilityAddTraits(.isImage)
    }

    private func tile(_ photo: UIImage) -> some View {
        Color.clear
            .overlay(Image(uiImage: photo).resizable().scaledToFill())
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
    @State private var torn = false
    @State private var opened = false
    /// The torn paper has gone, and no longer takes any room.
    @State private var cleared = false
    @State private var drawn: CGFloat = 0
    @State private var sharing: SharedImage?

    /// Your side of it is Only me: nothing about it is sent to anyone (as on the comparison).
    private var canSend: Bool {
        !visibility.hidesSharing(data.id) && !visibility.hidesSharing(RankedCopies.copy(of: data.id))
    }

    /// At accessibility sizes the buttons follow the card, as everywhere (`ScreenWithActions`).
    private var actionsScroll: Bool { opened && typeSize.isAccessibilitySize }

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                if !cleared { sealed }
                if opened { inside }
            }
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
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
                NYELiveSky(still: reduceMotion || MotionEnv.still).opacity(opened ? 0.35 : 1)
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
        }
        .shareSheet($sharing)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(NYEInk.cream)
                .frame(width: Theme.minTarget, height: Theme.minTarget)
                .background(Circle().fill(PermStyle.hexColor(0x2B2826, 0.85)))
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
                    .font(Facelift.Fonts.mono(13, relativeTo: .caption))
                    .foregroundColor(NYEInk.gold)
                Text(data.pack.headline)
                    .font(Facelift.Fonts.serif(36, relativeTo: .largeTitle))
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
            NYESealedPack(data: data, images: images, torn: torn, reduceMotion: reduceMotion)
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
            NYEPackCard(data: data, images: images ?? NYEPackImages(), drawn: drawn)
                .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                .frame(maxWidth: 420)
            if actionsScroll { actions }
        }
        .padding(.horizontal, Theme.spaceXL)
        .padding(.top, 60)
        .padding(.bottom, Theme.spaceXL)
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92)))
    }

    @ViewBuilder private var actions: some View {
        if opened {
            VStack(spacing: Theme.spaceXS) {
                if canSend {
                    PrimaryButton(title: NewYearsPack.send, disabled: images == nil, busy: images == nil, action: send)
                }
                Button { dismiss() } label: {
                    Text(NewYearsPack.done)
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(NYEInk.cream)
                        .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                        .contentShape(Rectangle())
                }
            }
            .transition(.opacity)
        } else {
            SlideToOpen(onOpen: openPack)
        }
    }

    private func openPack() {
        guard !torn else { return }
        HallOfFameHaptics.marked()
        if reduceMotion {
            drawn = 1
            withAnimation(.easeInOut(duration: 0.35)) {
                torn = true
                opened = true
            }
        } else {
            withAnimation(.easeIn(duration: 0.32)) { torn = true }
            withAnimation(.spring(response: 0.62, dampingFraction: 0.82).delay(0.22)) { opened = true }
            withAnimation(.easeInOut(duration: 1.3).delay(0.55)) { drawn = 1 }
        }
        onOpened()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            cleared = true
            UIAccessibility.post(notification: .screenChanged, argument: NewYearsPack.title)
        }
    }

    private func send() {
        // Looked at again: the night can have become Only me since.
        guard canSend, let images else { return }
        sharing = SharedImage(NYEPackCard.image(data: data, images: images, scale: displayScale))
    }
}

/// The paper pack: the strip that tears off, "New Year's Eve", the route and the faces of the people
/// who ranked it.
private struct NYESealedPack: View {
    let data: NYEPackData
    let images: NYEPackImages?
    let torn: Bool
    let reduceMotion: Bool

    private var flies: Bool { torn && !reduceMotion }

    var body: some View {
        VStack(spacing: 0) {
            PackCrimp()
                .fill(NYEInk.paper)
                .frame(width: 236, height: 22)
                .offset(x: flies ? 40 : 0, y: flies ? -140 : 0)
                .rotationEffect(.degrees(flies ? -14 : 0))
            front
                .offset(y: flies ? 300 : 0)
        }
        .opacity(torn ? 0 : 1)
        .shadow(color: NYEInk.gold.opacity(0.22), radius: 28, y: 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(NewYearsPack.front). \(data.pack.countLine)")
    }

    private var front: some View {
        VStack(spacing: 0) {
            Text(NewYearsPack.front)
                .font(Facelift.Fonts.serif(25, relativeTo: .title2))
                .foregroundColor(NYEInk.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Spacer(minLength: Theme.spaceMD)
            NYERouteDots(stops: data.stopCount, radius: data.stopCount > 8 ? 4 : 6, inset: 8)
                .fill(NYEInk.paperStar)
                .background(NYERouteLine(stops: data.stopCount, inset: 8).stroke(NYEInk.paperLine, lineWidth: 1.6))
                .frame(width: 180, height: 100)
            Spacer(minLength: Theme.spaceMD)
            faces
            Text(data.pack.countLine)
                .font(Facelift.Fonts.mono(12, relativeTo: .caption))
                .foregroundColor(NYEInk.inkMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .padding(.top, Theme.spaceXL)
        }
        .padding(.horizontal, 18).padding(.top, 30).padding(.bottom, 24)
        .frame(width: 236, height: 318)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(NYEInk.paper))
    }

    private var faces: some View {
        let shown = data.people.count > 4 ? 3 : data.people.count
        return HStack(spacing: 7) {
            ForEach(data.people.prefix(shown)) { NYEFace(person: $0, image: images?.faces[$0.id]) }
            if data.people.count > shown {
                Text("+\(data.people.count - shown)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(NYEInk.ink)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(NYEInk.ink.opacity(0.1)))
            }
        }
    }
}

#if DEBUG
// MARK: - Trying it (`-LoreNYEPackDemo YES`)

/// Debug builds only: the card at the top of the feed and its pack, on made-up people and drawn
/// pictures, any day of the year and offline. Nothing is asked of the server or remembered.
enum NYEPackDemo {
    static let isOn = UserDefaults.standard.bool(forKey: "LoreNYEPackDemo")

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
