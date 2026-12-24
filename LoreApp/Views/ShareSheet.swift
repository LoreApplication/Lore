import SwiftUI
import UIKit
import LinkPresentation
import LoreCore

/// Bridges UIActivityViewController (the native iOS share sheet) into SwiftUI.
/// `onFinish(true)` when the items were sent somewhere, `false` when it was closed.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    var onFinish: ((Bool) -> Void)? = nil
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let onFinish {
            vc.completionWithItemsHandler = { _, completed, _, _ in onFinish(completed) }
        }
        return vc
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// A rendered image on its way to the share sheet. Each Share tap makes a new one, and the sheet
/// is presented with `.sheet(item:)` (`shareSheet(_:)`), so the sheet is built from the image it
/// was opened for.
///
/// BB-41: the share card used `.sheet(isPresented:)` plus a separate `rendered` image, set in the
/// same tap. The sheet's content could still see the old nil image, built an empty sheet, and iOS
/// showed nothing.
struct SharedImage: Identifiable {
    let id = UUID()
    let image: UIImage

    /// Nil when there's no image (the render failed), so there's nothing to present.
    init?(_ image: UIImage?) {
        guard let image else { return nil }
        self.image = image
    }

    /// What the share sheet is given.
    var items: [Any] { [image] }
}

extension View {
    /// The share sheet for `item`, at half height first and pullable to full.
    func shareSheet(_ item: Binding<SharedImage?>) -> some View {
        sheet(item: item) { shared in
            ShareSheet(items: shared.items)
                .presentationDetents([.medium, .large])
        }
    }
}

// "Try this night" (launch version): the first item in a night's •••. A tap goes straight to the
// iOS share sheet, with no sheet of Lore's in between. It carries one line from
// `TryThisNight.message` (the title, the stops and "This, tonight? 👀") and, for a public night
// once the night page is live, the night's link, whose preview in Messages is a drawn route card:
// the stops with their times on a simple map strip.
//
// It replaces Want to try (`WantToTryFlags`). There is no plan, no "I'm in" and no list: the
// group chat does the rest.

/// What "Try this night" shares: the night's id (for the link), its title and its stops.
struct TryThisNightRoute: Equatable {
    let nightId: String
    let title: String
    let stops: [TryThisNight.Stop]
}

extension FeedPost {
    /// The route to share from a friend's (or your own) night in the feed or on a profile. Nil
    /// for a night that isn't on the server.
    var tryRoute: TryThisNightRoute? {
        guard let id = nightId ?? (SupabaseAPI.isServerNightId(self.id) ? self.id : nil),
              SupabaseAPI.isServerNightId(id) else { return nil }
        let open = tryStops
        let coords: [(lat: Double, lng: Double)?] = open.map { stop in
            guard let lat = stop.latitude, let lng = stop.longitude else { return nil }
            return (lat: lat, lng: lng)
        }
        return TryThisNightRoute(nightId: id, title: title,
                                 stops: TryThisNight.stops(names: open.map(\.name),
                                                           minutes: open.map(\.timeMinutes),
                                                           coordinates: coords))
    }

    /// The stops anyone could go to. Someone's place is never named in a message, and isn't a plan.
    private var tryStops: [FeedStop] { stops.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) } }

    /// Whether this post's ••• offers "Try this night". Your own night needs to be known public.
    func offersTryThisNight(me: String?, ownPrivate: Bool?) -> Bool {
        let own = me != nil && ownerId?.lowercased() == me?.lowercased()
        return TryThisNight.isOffered(isServerNight: tryRoute != nil, stopCount: tryStops.count,
                                      isOwnNight: own, ownNightIsPrivate: ownPrivate)
    }
}

/// The route of one of your nights, in the order of the night (by time, then as saved), without
/// someone's place.
func tryRoute(evening ev: Evening, db: AppDatabase) -> TryThisNightRoute? {
    guard SupabaseAPI.isServerNightId(ev.id) else { return nil }
    let venues = ev.stopIds.enumerated().compactMap { i, sid in db.items[sid].map { (i, $0) } }
        .filter { !PrivatePlace.isPrivate(subtype: $0.1.subtype) }
        .sorted { a, b in
            let ka = nightTimelineKey(a.1.timeMinutes ?? 20 * 60), kb = nightTimelineKey(b.1.timeMinutes ?? 20 * 60)
            return ka != kb ? ka < kb : a.0 < b.0
        }
        .map { $0.1 }
    let coords: [(lat: Double, lng: Double)?] = venues.map { v in
        guard let lat = v.latitude, let lng = v.longitude else { return nil }
        return (lat: lat, lng: lng)
    }
    return TryThisNightRoute(nightId: ev.id, title: ev.title,
                             stops: TryThisNight.stops(names: venues.map(\.name),
                                                       minutes: venues.map(\.timeMinutes),
                                                       coordinates: coords))
}

// MARK: - Your nights' visibility

/// Which of your nights are "Only me": the lock by the date, and what a private night hides. It comes
/// with your nights (`fetchMyLibrary`), or from one read-only select (`fetchNightVisibility`) where
/// they aren't loaded. Only the server's word makes a night private here. A night not loaded yet is
/// unknown, and an unknown night of yours doesn't offer "Try this night".
final class OwnNightVisibility: ObservableObject {
    static let shared = OwnNightVisibility()

    /// Lowercased night id → private, as the server last said.
    @Published private(set) var isPrivateById: [String: Bool] = [:]
    /// Nights being switched right now: neither one nor the other until the server answers.
    @Published private(set) var switching: Set<String> = []
    /// Only me asked for on a night still waiting to save: not private yet (`NightPrivacy.onlyMePending`).
    @Published private(set) var waiting: Set<String> = []
    /// When each night was last changed here, so an answer asked for earlier can't undo it.
    private var changedAt: [String: Int] = [:]
    private var clock = 0

    var fetch: ([String]) async -> [String: Bool]? = { await SupabaseAPI.shared.fetchNightVisibility(nightIds: $0) }

    func isPrivate(_ nightId: String?) -> Bool? {
        guard let key = nightId?.lowercased(), !switching.contains(key), !waiting.contains(key) else { return nil }
        return isPrivateById[key]
    }

    func isSwitching(_ nightId: String) -> Bool { switching.contains(nightId.lowercased()) }

    /// Nothing about it may be sent to anyone: private, or on its way there or back.
    func hidesSharing(_ nightId: String?) -> Bool {
        guard let key = nightId?.lowercased() else { return false }
        return isPrivateById[key] == true || switching.contains(key) || waiting.contains(key)
    }

    @MainActor
    func beginSwitch(_ nightId: String) { switching.insert(nightId.lowercased()) }

    @MainActor
    func endSwitch(_ nightId: String) { switching.remove(nightId.lowercased()) }

    /// What the app now knows about one night (`AppModel`, on the main thread).
    func follow(_ nightId: String, _ privacy: NightPrivacy?) {
        let key = nightId.lowercased()
        clock += 1
        changedAt[key] = clock
        if isPrivateById[key] != (privacy == .onlyMe) { isPrivateById[key] = privacy == .onlyMe }
        let waits = privacy == .onlyMePending
        guard waiting.contains(key) != waits else { return }
        if waits { waiting.insert(key) } else { waiting.remove(key) }
    }

    /// Your nights just loaded, each saying who can see it. One in `notSaved` the server doesn't have
    /// yet, so shared is only what it will be: it stays unknown.
    @MainActor
    func libraryLoaded(_ nights: [String: Evening], notSaved: Set<String> = []) {
        clock += 1
        var next = isPrivateById
        var waits: Set<String> = []
        for (id, night) in nights where !isSwitching(id) && (night.privacy != nil || !notSaved.contains(id)) {
            let key = id.lowercased()
            changedAt[key] = clock
            next[key] = night.privacy == .onlyMe
            if night.privacy == .onlyMePending { waits.insert(key) }
        }
        if next != isPrivateById { isPrivateById = next }
        if waits != waiting { waiting = waits }
    }

    /// Loads these nights again (a night can be switched to public or private at any time).
    @MainActor
    func load(_ nightIds: [String]) async {
        let ids = nightIds.filter(SupabaseAPI.isServerNightId)
        let asked = clock
        guard !ids.isEmpty, let found = await fetch(ids) else { return }
        var next = isPrivateById
        for (id, value) in found where (changedAt[id] ?? 0) <= asked && !switching.contains(id) { next[id] = value }
        if next != isPrivateById { isPrivateById = next }
    }

    /// Signed out: forget everything.
    @MainActor
    func reset() {
        isPrivateById = [:]
        switching = []
        waiting = []
    }

    #if DEBUG
    /// Screenshot screens and tests only.
    @MainActor
    func setForTesting(_ values: [String: Bool]) {
        reset()
        isPrivateById = values
    }
    #endif
}

// MARK: - The share sheet

enum TryThisNightSharer {
    /// What goes to the share sheet: the text from `TryThisNight.message` ("Rooftop till sunrise:
    /// Westlight → Maison Premiere → Union Pool. This, tonight? 👀"), then, when there is one, the
    /// night's link with the route card as its preview image. Today it's the text alone: the link
    /// comes from Ben's builder (see the TODO below), only for a public night, and only once the
    /// night page (#225) is live.
    /// `isPublic`: Try this night is only offered on a public night (a friend's, which you can
    /// only see when it's public, or yours once it's known public), so a night is public unless
    /// it's known to be one of your private ones.
    @MainActor
    static func items(for route: TryThisNightRoute, now: Date = Date(), calendar: Calendar = .current,
                      image: UIImage? = nil, nightLink: String? = nil,
                      isPublic: Bool? = nil, nightPageIsLive: Bool = TryThisNight.nightPageIsLive) -> [Any] {
        let message = LaunchFlags.exploreV2 ? TryThisNight.shouldDoMessage(
            title: route.title, stops: route.stops.map(\.name), nightLink: nightLink,
            isPublic: isPublic ?? (OwnNightVisibility.shared.isPrivate(route.nightId) != true),
            nightPageIsLive: nightPageIsLive) : TryThisNight.message(
            title: route.title, stops: route.stops.map(\.name),
            // TODO(night link): Lore has one night-link format and Ben's side owns it:
            // `NightLink.url(for:blockedIds:)` on `ben/night-screen` (#245), which builds
            // `invite.html?night=<id>#title=…&with=<first name>&stop=<name>~<HH:MM>~<lat>,<lng>`
            // with first names only and no private nights or blocked people. Once it lands, pass
            // that link here when `nightLink` is nil. Don't build a second format. Until then the
            // share is the text alone.
            nightLink: nightLink,
            isPublic: isPublic ?? (OwnNightVisibility.shared.isPrivate(route.nightId) != true),
            at: now, calendar: calendar, nightPageIsLive: nightPageIsLive)
        guard let link = message.link, let url = URL(string: link) else { return [message.text] }
        return [message.text,
                TryThisNightLinkSource(url: url, title: route.title, image: image ?? previewImage(for: route))]
    }

    /// The route card, drawn with `ImageRenderer`. Nil if it couldn't be drawn; the link then
    /// shares without its picture.
    @MainActor
    static func previewImage(for route: TryThisNightRoute) -> UIImage? {
        let renderer = ImageRenderer(content: RoutePreviewCard(route: route))
        renderer.scale = 2
        return renderer.uiImage
    }

    /// Opens the iOS share sheet over whatever is showing. A short wait first, so the ••• menu
    /// (or the long-press menu) has finished closing.
    static func present(_ route: TryThisNightRoute) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard let top = topViewController() else { return }
            let sheet = UIActivityViewController(activityItems: items(for: route), applicationActivities: nil)
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = top.view
                popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY, width: 0, height: 0)
            }
            top.present(sheet, animated: true)
        }
    }

    @MainActor
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// The night's link, with the route card as the preview Messages shows.
final class TryThisNightLinkSource: NSObject, UIActivityItemSource {
    let url: URL
    let title: String
    let image: UIImage?

    init(url: URL, title: String, image: UIImage?) {
        self.url = url
        self.title = title
        self.image = image
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { url }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { url }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String { title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        linkMetadata
    }

    var linkMetadata: LPLinkMetadata {
        let metadata = LPLinkMetadata()
        metadata.originalURL = url
        metadata.url = url
        metadata.title = title
        if let image {
            metadata.imageProvider = NSItemProvider(object: image)
            metadata.iconProvider = NSItemProvider(object: image)
        }
        return metadata
    }
}

// MARK: - Route card

/// The link's preview: the night's title, a simple drawn map strip with numbered stops, and the
/// stops with their times. Always on the dark night palette, so it looks the same in any chat.
struct RoutePreviewCard: View {
    let route: TryThisNightRoute

    static let size = CGSize(width: 600, height: 400)
    /// Stops listed under the strip; the rest are "+N more".
    static let listedStops = 4

    private let ground = Color(hex: "15110F")
    private let strip = Color(hex: "221C19")
    private let street = Color(hex: "302824")
    private let ink = Color(hex: "F3EEE6")
    private let soft = Color(hex: "A69C92")
    private let pin = Color(hex: "F2A8B4")

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            mapStrip
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            Text(route.title)
                .font(.system(size: 30, weight: .semibold, design: .serif))
                .foregroundColor(ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 18)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(route.stops.prefix(Self.listedStops).enumerated()), id: \.offset) { i, stop in
                    HStack(spacing: 10) {
                        number(i + 1, size: 22)
                        Text(stop.name)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundColor(ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let time = stop.time {
                            Text(time).font(.system(size: 17)).foregroundColor(soft).lineLimit(1).fixedSize()
                        }
                    }
                }
                if route.stops.count > Self.listedStops {
                    Text("+\(route.stops.count - Self.listedStops) more")
                        .font(.system(size: 16)).foregroundColor(soft)
                }
            }
            .padding(.top, 10)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .background(ground)
    }

    private var mapStrip: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let points: [StripPin] = route.stops.enumerated().compactMap { i, stop in
                stop.point.map { StripPin(number: i + 1, at: CGPoint(x: $0.x * w, y: $0.y * h)) }
            }
            ZStack {
                strip
                // A few streets, so it reads as a map.
                Canvas { context, size in
                    var streets = Path()
                    for i in 1..<6 {
                        let x = size.width * CGFloat(i) / 6 + CGFloat(i % 2) * 14
                        streets.move(to: CGPoint(x: x, y: 0))
                        streets.addLine(to: CGPoint(x: x - 30, y: size.height))
                    }
                    for i in 1..<3 {
                        let y = size.height * CGFloat(i) / 3
                        streets.move(to: CGPoint(x: 0, y: y - 8))
                        streets.addLine(to: CGPoint(x: size.width, y: y + 8))
                    }
                    context.stroke(streets, with: .color(street), lineWidth: 6)
                    // The route, stop to stop.
                    var path = Path()
                    for (n, pin) in points.enumerated() {
                        if n == 0 { path.move(to: pin.at) } else { path.addLine(to: pin.at) }
                    }
                    context.stroke(path, with: .color(pin.opacity(0.8)),
                                   style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 7]))
                }
                ForEach(points) { pin in
                    number(pin.number, size: 30).position(pin.at)
                }
            }
        }
    }

    private struct StripPin: Identifiable {
        let number: Int
        let at: CGPoint
        var id: Int { number }
    }

    private func number(_ n: Int, size: CGFloat) -> some View {
        Text("\(n)")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundColor(ground)
            .frame(width: size, height: size)
            .background(Circle().fill(pin))
    }
}
