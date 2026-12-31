import SwiftUI
import MapKit
import UIKit
import LoreCore

// The week's plans and saved places (Dec 19 mockup; behind `LaunchFlags.weekRhythm`): the places' photos
// the app already has, your saved places as dots on Explore's map, the draft night, "Send the plan"
// and your open plans. Places and neighborhoods only, never live.

// MARK: - The data

/// Places' photos from the friends' nights the app has already loaded (the feed's cards), without a
/// second fetch. Only nights you can read.
final class WeekNightIndex {
    static let shared = WeekNightIndex()
    /// The nights themselves: the feed reads a saved place's neighborhood from them.
    private(set) var nights: [WeekNight] = []
    /// A place's photo (by place key), from the loaded nights' stops.
    private(set) var placePhotos: [String: String] = [:]

    /// The feed's nights as they stand now. The index is replaced, not added to: it used to keep
    /// every night it had ever seen, so a deleted night, a blocked person's nights, another
    /// account's nights on the same phone and photo links that had run out all stayed; and
    /// nights on one date came out of a dictionary in a different order each launch
    /// (`WeekNightIndexing`).
    func record(_ posts: [FeedPost], me: String?) {
        let blocked = SupabaseAPI.shared.blockedIds
        // An Only me night never finds its way into a plan.
        let posts = posts.filter { !FeedPostCard.hidesSharing($0) }
        let kept = WeekNightIndexing.nights(posts.map { $0.weekNight(me: me) }, blocked: blocked)
        let keptIds = Set(kept.map { $0.id.lowercased() })
        var photos: [String: String] = [:]
        for p in posts where keptIds.contains(p.id.lowercased()) && !blocked.contains((p.ownerId ?? "").lowercased()) {
            for s in p.stops {
                let key = WeekPlace.key(s.name)
                if photos[key] == nil, let url = s.photoURLs.first { photos[key] = url }
            }
        }
        nights = kept
        placePhotos = photos
    }

    /// The places' photos under newly signed links; one Storage won't sign any more goes.
    func replacePhotoURLs(_ links: SignedPhotoLinks) {
        placePhotos = placePhotos.compactMapValues { links.link(for: $0) }
    }

    /// Signing out: the next account starts with none of this one's nights.
    func clear() {
        nights = []
        placePhotos = [:]
    }
}

/// Your Want to try places, for the plans, the save buttons and the map's dots. Live: the
/// `want_to_do` rows. Screenshots and tests pass rows in and never touch the network.
final class WeekSavedPlaces: ObservableObject {
    @Published private(set) var rows: [SBWantToTry]
    private let live: Bool
    /// Places with a save or a removal out, by name: a second tap waits for the first.
    private var busy: Set<String> = []
    /// Loads of the list, and taps on their way: a slow load never undoes a newer tap.
    private var loads = FreshLoads()
    /// Where the list comes from. Tests swap it.
    var fetch: () async throws -> [SBWantToTry] = { try await SupabaseAPI.shared.fetchWantToTry() }

    init(rows: [SBWantToTry] = [], live: Bool = true) {
        self.rows = rows
        self.live = live
    }

    var open: [SBWantToTry] { rows.filter { !$0.isDone } }
    /// The saved places. A saved night's row has the night's title for a name, which is no place.
    private var openPlaces: [SBWantToTry] { open.filter { UserLists.nightId($0.sourceNightId) == nil } }
    var keys: Set<String> { Set(openPlaces.map { WeekPlace.key($0.placeName) }) }
    var places: [WeekPlace] { openPlaces.map { WeekPlace(name: $0.placeName, latitude: $0.lat, longitude: $0.lng) } }
    var dots: [SavedPlaceDot] {
        SavedPlaceDot.dots(rows.map { (name: $0.placeName, latitude: $0.lat, longitude: $0.lng, done: $0.isDone) })
    }

    @MainActor
    func refresh() async {
        guard live else { return }
        while true {
            let ticket = loads.startLoad()
            guard let fresh = try? await fetch() else { return }
            let answer = loads.answer(ticket)
            if answer == .askAgain { continue }
            // Dropped: a newer load is on screen, or a tap is out and loads the list when it ends.
            if answer == .apply { rows = fresh }
            return
        }
    }

    /// Saves a place, or takes it off Want to try. Returns the toast's line: what really
    /// happened, so a save that didn't reach the server never says "Saved". Nil while the same
    /// place's last tap is still on its way.
    @MainActor
    func toggle(name: String, latitude: Double? = nil, longitude: Double? = nil) async -> String? {
        let key = WeekPlace.key(name)
        let saved = openPlaces.first { WeekPlace.key($0.placeName) == key }
        // Taking it off here would lose what was written on it, as on the place's own page.
        if let note = saved?.note, !note.isEmpty { return PlacePage.hasNoteLine }
        guard busy.insert(key).inserted else { return nil }
        loads.beginChange()
        defer {
            busy.remove(key)
            if loads.endChange() { Task { @MainActor in await self.refresh() } }
        }
        if let row = saved {
            let at = rows.firstIndex { $0.id == row.id } ?? 0
            rows.removeAll { $0.id == row.id }
            guard live else { return WeekCopy.removedToast }
            do {
                try await SupabaseAPI.shared.deleteWantToTry(id: row.id)
                return WeekCopy.removedToast
            } catch {
                // Still saved: put it back where it was.
                if !rows.contains(where: { $0.id == row.id }) { rows.insert(row, at: min(at, rows.count)) }
                return WeekCopy.removeFailedToast
            }
        }
        if live {
            guard let saved = try? await SupabaseAPI.shared.addWantToTry(placeName: name, lat: latitude, lng: longitude) else {
                return WeekCopy.saveFailedToast
            }
            if !rows.contains(where: { $0.id == saved.row.id }) { rows.insert(saved.row, at: 0) }
        } else {
            rows.insert(SBWantToTry(id: UUID().uuidString, userId: "me", placeName: name, placeId: nil, lat: latitude,
                                    lng: longitude, note: nil, sourceNightId: nil,
                                    createdAt: "2026-12-19T12:00:00Z", doneAt: nil), at: 0)
        }
        return WeekCopy.savedToast(name)
    }
}

// MARK: - Section pieces

/// A section's header (`.sh`): kicker, Gelasio title, optional line.
struct WeekSectionHeader: View {
    let kicker: String
    let title: String
    var line: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(kicker).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
            Text(title).font(WeekType.serif(26, .title2)).tracking(-0.018 * 26).foregroundColor(Facelift.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 5)
                .accessibilityAddTraits(.isHeader)
            if let line {
                Text(line).scaledFont(size: 14).lineSpacing(3).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .tabSkyScrim()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 22).padding(.horizontal, 24).padding(.bottom, 14)
    }
}

/// A name over one row inside a section of Explore's list: smaller than the section's own.
struct ExploreSubhead: View {
    let text: String
    var body: some View {
        Text(SpruceTitle.text(text))
            .font(ExploreView.nameFont).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .tabSkyScrim()
            .padding(.horizontal, Theme.spaceXL).padding(.top, Theme.spaceLG).padding(.bottom, Theme.spaceSM)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The saved places to start from (`.svchips`), read as a radio group.
struct WeekStartChips: View {
    let starts: [WeekPlace]
    let photos: [String: String]
    let selected: String?
    let onSelect: (WeekPlace) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(starts, id: \.key) { p in
                    let on = p.key == selected
                    Button { FaceliftHaptics.selection(); onSelect(p) } label: {
                        HStack(spacing: 10) {
                            WeekPhoto(url: photos[p.key], tile: 38).frame(width: 38, height: 38).clipShape(Circle())
                            Text(p.name).scaledFont(size: 14, weight: .semibold).lineLimit(1)
                        }
                        .foregroundColor(on ? Facelift.Colors.background : Facelift.Colors.text)
                        .padding(.leading, 6).padding(.trailing, 18)
                        .frame(minHeight: 50)
                        .background(Capsule().fill(on ? Facelift.Colors.text : Facelift.Colors.card))
                        .overlay(Capsule().strokeBorder(on ? Facelift.Colors.text : Facelift.Colors.line, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(WeekPressStyle(scale: 0.96))
                    .accessibilityLabel(p.name)
                    .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
                    .accessibilityHint("Starts the night here")
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Start at")
    }
}

/// The plan (`.plan`): the stops joined by a dotted line, and Add to my night
/// (or Open your draft night once it's added).
struct WeekPlanBox: View {
    let plan: NightPlan
    let favorites: [String: String]
    let photos: [String: String]
    var added = false
    let onAdd: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(plan.stops.enumerated()), id: \.offset) { i, s in
                    HStack(spacing: 14) {
                        WeekPhoto(url: photos[s.key], tile: 56).frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.name).font(WeekType.serif(18)).tracking(-0.18).foregroundColor(Facelift.Colors.text)
                            metaText(plan.listMeta(i, favorites: favorites)).font(WeekType.mono(11.5))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 74)
                    .overlay(alignment: .topLeading) {
                        if i > 0 {
                            Line().stroke(Facelift.Colors.textSecondary.opacity(0.55), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4]))
                                .frame(width: 2, height: 18).offset(x: 27, y: -9)
                        }
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    .accessibilityElement(children: .combine)
                }
            }
            if added {
                WeekCTA(title: WeekCopy.openDraft, trailingChevron: true, action: onAdd).padding(.top, 16)
                fine(WeekCopy.addedFine)
            } else {
                WeekCTA(title: WeekCopy.addToNight, systemImage: "plus", action: onAdd).padding(.top, 16)
                fine(WeekCopy.addFine)
            }
        }
        .padding(.top, 18).padding(.horizontal, 16).padding(.bottom, 16)
        .weekCard(30)
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("A night from \(plan.start.name)")
    }

    /// "saved · wine bar" with "saved" and a friend's favorite in the text color.
    private func metaText(_ line: String) -> Text {
        line.components(separatedBy: " \u{00B7} ").enumerated().reduce(Text("")) { t, part in
            let personal = part.element == WeekCopy.saved || part.element.hasSuffix("'s favorite")
            let piece = Text((part.offset > 0 ? " \u{00B7} " : "") ).foregroundColor(Facelift.Colors.textSecondary)
                + Text(part.element).foregroundColor(personal ? Facelift.Colors.text : Facelift.Colors.textSecondary)
            return t + piece
        }
    }

    private func fine(_ s: String) -> some View {
        Text(s).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 10)
    }
}

/// A vertical line, for the plan's dotted joins.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

/// "your saved places" over the map (`.mleg`).
struct WeekMapLegend: View {
    var body: some View {
        HStack(spacing: 8) {
            WeekSavedDotShape().frame(width: 9, height: 9)
            Text(WeekCopy.mapLegend).font(WeekType.mono(11)).foregroundColor(Facelift.Colors.text)
        }
        .padding(.leading, 10).padding(.trailing, 11).frame(height: 26)
        .background(Capsule().fill(.ultraThinMaterial))
        .background(Capsule().fill(Facelift.Colors.glass))
        .accessibilityElement(children: .combine)
    }
}

/// One saved-place dot, as SwiftUI draws it (the legend).
struct WeekSavedDotShape: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Circle()
            .fill(scheme == .dark ? Color(red: 0xFF / 255, green: 0xF6 / 255, blue: 0xEE / 255) : Color(red: 0x1A / 255, green: 0x16 / 255, blue: 0x14 / 255))
            .overlay(Circle().stroke(scheme == .dark ? Color(red: 249 / 255, green: 168 / 255, blue: 201 / 255).opacity(0.9) : .white, lineWidth: 2))
            .shadow(color: scheme == .dark ? Color(red: 249 / 255, green: 168 / 255, blue: 201 / 255).opacity(0.8) : Color.black.opacity(0.3),
                    radius: scheme == .dark ? 5 : 2)
    }
}

// MARK: - The map's saved-place dots

final class ExploreSavedDotPin: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let name: String
    let dark: Bool
    init(dot: SavedPlaceDot, dark: Bool) {
        coordinate = CLLocationCoordinate2D(latitude: dot.latitude, longitude: dot.longitude)
        name = dot.name
        self.dark = dark
    }
}

/// A 9 pt dot: cream with a pastel ring and glow on the dark map, ink with a white ring on the
/// light one. Not tappable; VoiceOver reads "Saved: Joe's Pub".
final class ExploreSavedDotView: MKAnnotationView {
    static let reuseId = "explore.saved"
    private let dot = UIView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 13, height: 13)
        dot.frame = CGRect(x: 2, y: 2, width: 9, height: 9)
        dot.layer.cornerRadius = 4.5
        addSubview(dot)
        isUserInteractionEnabled = false
        displayPriority = .defaultLow
        collisionMode = .circle
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(_ pin: ExploreSavedDotPin) {
        annotation = pin
        let pink = UIColor(red: 249 / 255, green: 168 / 255, blue: 201 / 255, alpha: 1)
        dot.backgroundColor = pin.dark ? UIColor(red: 1, green: 0xF6 / 255, blue: 0xEE / 255, alpha: 1)
                                       : UIColor(red: 0x1A / 255, green: 0x16 / 255, blue: 0x14 / 255, alpha: 1)
        dot.layer.borderWidth = 2
        dot.layer.borderColor = pin.dark ? pink.withAlphaComponent(0.9).cgColor : UIColor.white.cgColor
        dot.layer.shadowColor = pin.dark ? pink.cgColor : UIColor.black.cgColor
        dot.layer.shadowOpacity = pin.dark ? 0.8 : 0.3
        dot.layer.shadowRadius = pin.dark ? 5 : 2
        dot.layer.shadowOffset = pin.dark ? .zero : CGSize(width: 0, height: 1)
        accessibilityLabel = "Saved: \(pin.name)"
    }
}

// MARK: - The draft night

/// What the draft night and the plan card show.
struct WeekDraft: Identifiable, Equatable {
    var id: String { plan.start.key }
    let plan: NightPlan
    let favorites: [String: String]
    /// "Saturday".
    let weekday: String
    /// "Sat, Dec 19".
    let dateLabel: String
    let hour: Int
    let photos: [String: String]
    /// The start as a moment, for the plan's row on the server.
    var startsAt: Date? = nil
    /// It's your draft night too. False for a night being tried while you've another draft.
    var isKept = true

    var title: String { plan.title(weekday: weekday) }
    var area: String? { plan.start.area }

    static func == (a: WeekDraft, b: WeekDraft) -> Bool { a.plan == b.plan && a.dateLabel == b.dateLabel }
}

/// The draft night (`.dh`): the sky over tonight's start behind the title, Send the plan, the
/// stops, and a note that logging afterwards is a few taps.
struct WeekDraftNightView: View {
    let draft: WeekDraft
    var startsSending = false
    let onBack: () -> Void
    var backLabel = "Back to Explore"
    var onSendInMessages: (String) -> Void = { _ in }
    var onMore: (String) -> Void = { _ in }
    /// The plan link, when it's known already.
    var link: String? = nil
    /// Asks the server for the plan link, the first time the plan is sent. Nil when it can't make
    /// one (offline, or plan_joins isn't applied): the plan then goes out as text with no link.
    var makeLink: (() async -> WeekMadePlan?)? = nil
    /// Deletes a plan that was made but never handed on.
    var onDiscard: (String) -> Void = { _ in }

    @State private var sending = false
    @StateObject private var sender = WeekPlanSender()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    sendRow
                    HStack(alignment: .firstTextBaseline) {
                        Text(WeekCopy.stopsLabel)
                        Spacer()
                        if let area = draft.area { Text(area) }
                    }
                    .font(WeekType.mono(12.5)).foregroundColor(Facelift.Colors.textSecondary)
                    .padding(.top, 24).padding(.horizontal, 24).padding(.bottom, 10)
                    stops
                    PlanMapsButton(plan: draft.plan).padding(.top, 14).padding(.horizontal, 16)
                    if draft.isKept { note }
                }
                .padding(.bottom, 40)
            }
            .ignoresSafeArea(edges: .top)
            if sending {
                Color.black.opacity(0.5).ignoresSafeArea()
                    .onTapGesture { close() }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                WeekSendPlanSheet(draft: draft, preparing: sender.state.isMaking, onClose: close,
                                  onSendInMessages: {
                                      FaceliftHaptics.answer()
                                      send(onSendInMessages)
                                  },
                                  onMore: {
                                      FaceliftHaptics.answer()
                                      send(onMore)
                                  })
                    .padding(8)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Facelift.Colors.background)
        .onAppear {
            sender.state.draftOpened()
            if startsSending { sending = true }
        }
        .onDisappear { act(sender.state.draftClosed()) { _ in } }
    }

    private func shareText(link: String?) -> String {
        draft.plan.shareText(title: draft.title, dateLabel: draft.dateLabel, hour: draft.hour, link: link)
    }

    /// Hands the plan's text on, with its link when there is one. The plan is saved on the server
    /// only here, when it's really being sent, never by opening the sheet.
    private func send(_ handOff: @escaping (String) -> Void) {
        guard let makeLink, link == nil else { return handOff(shareText(link: link)) }
        let step = sender.state.tapped()
        guard step == .make else { return act(step, handOff) }
        let sender = self.sender
        Task { @MainActor in
            let made = await makeLink()
            act(sender.state.made(link: made?.link, planId: made?.newPlanId), handOff)
        }
    }

    private func act(_ step: PlanSend.Step, _ handOff: (String) -> Void) {
        switch step {
        case .handOff(let link): handOff(shareText(link: link))
        case .discard(let planId): onDiscard(planId)
        case .make, .wait: break
        }
    }

    private func close() {
        sender.state.sheetClosed()
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { sending = false }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(Facelift.Gradients.pastel).frame(width: 6, height: 6)
                Text(draft.isKept ? WeekCopy.draftTag : WeekCopy.planTag).font(WeekType.mono(11, medium: true))
                    .foregroundColor(Color(red: 0xED / 255, green: 0xE5 / 255, blue: 0xDD / 255))
            }
            .padding(.horizontal, 11).frame(minHeight: 26)
            .background(Capsule().fill(Color.white.opacity(0.09)))
            Text(draft.title)
                .font(WeekType.serif(34, .largeTitle)).tracking(-0.02 * 34)
                .foregroundColor(WeekDark.text)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
                .accessibilityAddTraits(.isHeader)
            Text(draft.plan.subtitle(dateLabel: draft.dateLabel, hour: draft.hour))
                .scaledFont(size: 14)
                .foregroundColor(Color(red: 0xD2 / 255, green: 0xC9 / 255, blue: 0xC1 / 255))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .padding(.horizontal, 24).padding(.bottom, 24)
        // Clear of Back, which ends 100 pt down.
        .padding(.top, 112)
        .frame(maxWidth: .infinity, minHeight: 330, alignment: .bottomLeading)
        .background {
            ZStack {
                WeekDark.ground
                WeekSky(seed: 31, stars: 70, moon: CGPoint(x: 0.6, y: 0.37), fadesIn: true)
            }
        }
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 34, bottomTrailingRadius: 34, style: .continuous))
        .overlay(alignment: .topLeading) {
            Button(action: onBack) {
                Image(systemName: "chevron.left").font(.system(size: 19, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(WeekPressStyle(scale: 0.92))
            .accessibilityLabel(backLabel)
            .padding(.top, 56).padding(.leading, 16)
        }
        .environment(\.colorScheme, .dark)
    }

    private var sendRow: some View {
        WeekType.row(typeSize, spacing: 12) {
            Image(systemName: "paperplane")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(Facelift.Colors.ink)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Facelift.Gradients.pastel))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(WeekCopy.sendTitle).scaledFont(size: 15, weight: .semibold).foregroundColor(Facelift.Colors.text)
                Text(WeekCopy.sendLine).scaledFont(size: 12.5).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            WeekPill(title: WeekCopy.sendButton, gradient: true, horizontal: 20) {
                FaceliftHaptics.play(.open)
                withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { sending = true }
            }
            .accessibilityLabel(WeekCopy.sendTitle)
        }
        .padding(.top, 12).padding(.bottom, 12).padding(.leading, 14).padding(.trailing, 12)
        .weekCard(26)
        .padding(.top, 16).padding(.horizontal, 16)
    }

    private var stops: some View {
        VStack(spacing: 0) {
            ForEach(Array(draft.plan.stops.enumerated()), id: \.offset) { i, s in
                HStack(spacing: 12) {
                    Text("\(i + 1)").font(WeekType.mono(12, medium: true)).foregroundColor(Facelift.Colors.text)
                        .frame(width: 28, height: 28).background(Circle().fill(Facelift.Colors.fill))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                        let meta = draft.plan.draftMeta(i, favorites: draft.favorites)
                        if !meta.isEmpty {
                            Text(meta).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if i == 0 {
                        Text(NightPlan.hourLabel(draft.hour)).font(WeekType.mono(12)).foregroundColor(Facelift.Colors.textSecondary)
                    }
                }
                .frame(minHeight: 54).padding(.vertical, 6)
                .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Facelift.Colors.line).frame(height: 1) } }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4).padding(.horizontal, 14)
        .weekCard(28)
        .padding(.horizontal, 16)
    }

    private var note: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "moon").font(.system(size: 16, weight: .medium)).foregroundColor(Facelift.Colors.textSecondary)
                .padding(.top, 1).accessibilityHidden(true)
            (Text(WeekCopy.readyTitle).fontWeight(.semibold).foregroundColor(Facelift.Colors.text)
             + Text(WeekCopy.readyLine).foregroundColor(Facelift.Colors.textSecondary))
                .scaledFont(size: 13.5).lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14).padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Facelift.Colors.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.top, 14).padding(.horizontal, 16)
    }
}

/// The plan card (`.plc`): the stops' photos on top, the sky behind the title, the stops, and
/// "tap to join". The same look as the night card, made for Messages. One image for VoiceOver.
struct WeekPlanShareCard: View {
    let draft: WeekDraft
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(Array(draft.plan.stops.enumerated()), id: \.offset) { i, s in
                    let last = i == draft.plan.stops.count - 1
                    WeekPhoto(url: draft.photos[s.key])
                        .frame(maxWidth: .infinity).frame(height: 96)
                        .background(WeekDark.tile)
                        .clipShape(UnevenRoundedRectangle(topLeadingRadius: i == 0 ? 20 : 16, bottomLeadingRadius: 16,
                                                          bottomTrailingRadius: 16, topTrailingRadius: last ? 20 : 16, style: .continuous))
                }
            }
            .padding(.top, 8).padding(.horizontal, 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(NightPlan.cardKicker(dateLabel: draft.dateLabel, hour: draft.hour))
                    .font(WeekType.mono(10.5)).foregroundColor(WeekDark.kicker)
                Text(draft.title).font(WeekType.serif(25)).tracking(-0.015 * 25).foregroundColor(WeekDark.text)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 5)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(draft.plan.stops.enumerated()), id: \.offset) { i, s in
                        HStack(spacing: 10) {
                            Text("\(i + 1)").font(WeekType.mono(10.5, medium: true)).foregroundColor(WeekDark.text)
                                .frame(width: 20, height: 20).background(Circle().fill(Color.white.opacity(0.1)))
                            Text(s.name).font(.system(size: 14, weight: .semibold))
                                .foregroundColor(Color(red: 0xEF / 255, green: 0xE7 / 255, blue: 0xDF / 255))
                        }
                        .frame(minHeight: 28)
                    }
                }
                .padding(.top, 12)
                HStack {
                    Image(LoreWordmark.imageName).renderingMode(.template).resizable().scaledToFit()
                        .frame(height: 14).foregroundStyle(WeekDark.text)
                    Spacer()
                    Text(WeekCopy.tapToJoin).font(WeekType.mono(10.5))
                        .foregroundColor(Color(red: 0xC9 / 255, green: 0xC0 / 255, blue: 0xB8 / 255))
                }
                .padding(.top, 16)
            }
            .padding(.top, 16).padding(.horizontal, 18).padding(.bottom, 14)
            .frame(minHeight: 240, alignment: .topLeading)
            .background(alignment: .top) { WeekSky(seed: 43, stars: 40, moon: CGPoint(x: 0.86, y: 0.12)).frame(height: 250) }
        }
        .frame(width: 286)
        .background(WeekDark.ground)
        .faceliftGrain(opacity: 0.35)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .weekDarkShadow(26, scheme, y: 16, blur: 36)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(draft.plan.cardLabel(title: draft.title, dateLabel: draft.dateLabel, hour: draft.hour))
        .accessibilityAddTraits(.isImage)
    }
}

/// "Send the plan" (`.ssheet`): the card, Send in Messages and More.
struct WeekSendPlanSheet: View {
    let draft: WeekDraft
    /// The plan link is on its way: the buttons wait for it.
    var preparing = false
    let onClose: () -> Void
    let onSendInMessages: () -> Void
    let onMore: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // It scrolls when large text makes it taller than the screen.
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .background(Facelift.Colors.card, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 38, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 38, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.45), radius: 15, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var content: some View {
        VStack(spacing: 0) {
            Capsule().fill(Facelift.Colors.line).frame(width: 38, height: 5).accessibilityHidden(true)
            HStack {
                Text(WeekCopy.sendSheetTitle).font(WeekType.mono(12)).foregroundColor(Facelift.Colors.textSecondary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                        .frame(width: 44, height: 44).background(Circle().fill(Facelift.Colors.fill))
                }
                .buttonStyle(WeekPressStyle(scale: 0.92))
                .accessibilityLabel("Close")
            }
            .padding(.top, 6).padding(.leading, 8).padding(.bottom, 10)
            WeekPlanShareCard(draft: draft)
            WeekType.row(typeSize, spacing: 8) {
                WeekCTA(title: WeekCopy.sendInMessages, systemImage: "paperplane", action: onSendInMessages)
                WeekPill(title: WeekCopy.sendMore, height: 54, horizontal: 22, action: onMore)
            }
            .disabled(preparing)
            .opacity(preparing ? 0.6 : 1)
            .padding(.top, 16)
            Text(WeekCopy.sendFine).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
        }
        .padding(.top, 10).padding(.horizontal, 16).padding(.bottom, 18)
    }
}

// MARK: - Adding the plan as a draft night

/// On the main actor, like `LogDraftStore`.
@MainActor
enum WeekDraftWriter {
    /// The draft a night being tried left on this phone, as it was written.
    private static var tried: LogDraft?

    /// Puts the plan on the phone as a draft night (New night out opens on it), unless a draft is
    /// already there: a half-logged night is never replaced. Only one a tried night left, untouched
    /// since, gives way. Returns whether it was written.
    @discardableResult
    static func save(_ draft: WeekDraft, date: String, store: LogDraftStore = .shared) -> Bool {
        if store.hasDraft {
            guard let tried, store.savedDraft() == tried else { return false }
        }
        var flow = FlowState()
        flow.title = draft.title
        flow.date = date
        flow.stops = draft.plan.stops.enumerated().map { i, s in
            var stop = StopDraft(tmpId: UUID().uuidString, name: s.name, category: .other)
            stop.area = s.area
            stop.latitude = s.latitude
            stop.longitude = s.longitude
            // Past midnight it's 12:45 AM, not 24:45: later than a day has, the time was left out or
            // sorted wrong.
            stop.timeMinutes = steppedTime(draft.hour * 60, by: i * 75)
            return stop
        }
        let saved = store.save(flow)
        if saved { tried = draft.plan.isCopy ? store.savedDraft() : nil }
        return saved
    }
}

// MARK: - The plan link

/// Where sending a plan is up to. A class, so an answer that arrives after the draft has closed
/// still finds it.
@MainActor
final class WeekPlanSender: ObservableObject {
    @Published var state = PlanSend()
}

/// A plan with a link. `newPlanId` is nil when the plan was already there.
struct WeekMadePlan: Equatable {
    let link: String
    let newPlanId: String?
}

@MainActor
enum WeekPlanLink {
    /// Saves the plan on the server and returns its link, or the link of this same plan when it's
    /// open already (sent before, or saved by a try whose answer never came back). Nil signed out,
    /// on the simulator's fake server, or when the server can't be asked: the plan still goes out,
    /// as text.
    static func make(for draft: WeekDraft) async -> WeekMadePlan? {
        #if DEBUG
        if FakeServer.isActive { return nil }
        #endif
        guard SupabaseAPI.shared.isLoggedIn else { return nil }
        let names = draft.plan.stops.map(\.name)
        if let open = SentPlan.link(in: WeekPlans.shared.sent, title: draft.title, startsAt: draft.startsAt,
                                    stopNames: names, now: Date()) {
            return WeekMadePlan(link: open.urlString, newPlanId: nil)
        }
        do {
            let made = try await SupabaseAPI.shared.createNightPlan(title: draft.title, startsAt: draft.startsAt,
                                                                    stopNames: names)
            return PlanLink(token: made.token).map { WeekMadePlan(link: $0.urlString, newPlanId: made.id) }
        } catch {
            // It may have been saved all the same: read the plans, so another try finds it.
            Task { await WeekPlans.shared.refresh() }
            return nil
        }
    }
}

// MARK: - Your plans

/// The server calls behind Your plans. Closures, so tests run offline.
struct WeekPlansSource {
    var sent: () async throws -> [SentPlan]
    var joined: () async throws -> [JoinedPlan]
    var remove: (_ planId: String, _ userId: String) async throws -> Void
    var leave: (_ planId: String) async throws -> Void
    var cancel: (_ planId: String) async throws -> Void
    /// Nights people can join (PlanMakerView.swift): whether the server has them, then the rest.
    var isLive: () async -> Bool = { false }
    var save: (_ draft: PlanDraft, _ planId: String?) async throws -> PlanInvite = { _, _ in throw CancellationError() }
    var invite: (_ token: String?, _ planId: String?) async throws -> PlanInvite? = { _, _ in nil }
    var join: (_ token: String) async throws -> String = { _ in "unavailable" }

    static let live = WeekPlansSource(
        sent: { try await SupabaseAPI.shared.fetchMyPlans() },
        joined: { try await SupabaseAPI.shared.fetchJoinedPlans() },
        remove: { try await SupabaseAPI.shared.removePlanJoiner(planId: $0, userId: $1) },
        leave: { try await SupabaseAPI.shared.leaveNightPlan(planId: $0) },
        cancel: { try await SupabaseAPI.shared.deleteNightPlan(planId: $0) },
        isLive: { await SupabaseAPI.shared.plansOpenToALink() },
        save: { try await SupabaseAPI.shared.savePlan($0, planId: $1) },
        invite: { try await SupabaseAPI.shared.fetchPlanInvite(token: $0, planId: $1) },
        join: { try await SupabaseAPI.shared.joinOpenPlan(token: $0) })
}

/// The open plans you sent, with who joined, and the ones you joined. Shared, so a plan joined
/// from a link shows on Explore. A change shows at once and is put back if the server didn't take
/// it.
@MainActor
final class WeekPlans: ObservableObject {
    static let shared = WeekPlans()

    @Published private var lists = PlanLists()
    var sent: [SentPlan] { lists.sent }
    var joined: [JoinedPlan] { lists.joined }
    /// Both lists have come back since sign-in, so an empty one means no plans.
    @Published private var hasRead = false
    /// The server has nights people can join. Until it says so, none of it shows.
    @Published private(set) var canMake = false
    private let source: WeekPlansSource

    init(source: WeekPlansSource = .live) { self.source = source }

    /// Reads both lists again. A list that can't be read stays as it was, minus what has expired.
    func refresh() async {
        let read = lists.beginRead()
        let source = self.source
        async let sentRead = try? await source.sent()
        async let joinedRead = try? await source.joined()
        if !canMake, await source.isLive() { canMake = true }
        let (freshSent, freshJoined) = await (sentRead, joinedRead)
        let kept = lists.finishRead(read, sent: freshSent, joined: freshJoined, now: Date())
        if kept, freshSent != nil, freshJoined != nil { hasRead = true }
    }

    func clear() {
        lists.clear()
        hasRead = false
        newPlanUnsettled = false
    }

    /// For the Home Screen widget. Nil until they've been read.
    var forWidget: [WidgetSnapshot.Plan]? {
        hasRead ? WidgetSnapshot.plans(sent: sent, joined: joined, now: Date()) : nil
    }

    /// The page of a plan of yours, or nil when it isn't one, or is over.
    func open(_ planId: String) -> WeekOpenPlan? {
        if let plan = sent.first(where: { $0.id.lowercased() == planId }) { return .sent(plan.id) }
        return joined.first { $0.id.lowercased() == planId }.map { .joined($0.id) }
    }

    /// A change dropped a read that was under way: read again, so what it would have shown isn't lost.
    private func readAgainIfMissed() {
        guard lists.takeMissedRead() else { return }
        Task { await refresh() }
    }

    /// Takes someone off a plan you sent. Returns the line to show when it didn't work.
    func remove(_ joiner: PlanJoiner, from planId: String) async -> String? {
        guard let at = lists.startRemoving(joiner, from: planId) else { return nil }
        defer { readAgainIfMissed() }
        do {
            try await source.remove(planId, joiner.userId)
            lists.removed(joiner, from: planId)
            return nil
        } catch {
            lists.putBack(joiner, on: planId, at: at)
            return plainMessage(error, fallback: PlanCopy.removeFailed)
        }
    }

    /// Cancels a plan you sent. Returns the line to show when it didn't work.
    func cancel(planId: String) async -> String? {
        do {
            try await source.cancel(planId)
            lists.cancelled(planId: planId)
            readAgainIfMissed()
            return nil
        } catch {
            return plainMessage(error, fallback: PlanCopy.cancelFailed)
        }
    }

    // MARK: Nights people can join

    /// The last try at a new plan failed without anyone knowing whether the server has it.
    private var newPlanUnsettled = false

    /// Makes the plan, or changes one (`planId`). One made by a try whose answer never came back is
    /// found again, so nobody gets two links: right away if the server can be asked, or else before the
    /// next try sends anything. Throws a line to show.
    func save(_ draft: PlanDraft, planId: String? = nil) async throws -> PlanInvite {
        if planId == nil, newPlanUnsettled {
            guard let now = try? await source.sent() else { throw PlanProblem(line: PlanInviteCopy.sendFailed) }
            if let made = alreadyMade(draft, in: now) {
                newPlanUnsettled = false
                Task { await refresh() }
                return made
            }
        }
        do {
            let made = try await source.save(draft, planId)
            if planId == nil { newPlanUnsettled = false }
            Task { await refresh() }
            return made
        } catch {
            if planId == nil {
                newPlanUnsettled = true
                await refresh()
                if let made = alreadyMade(draft, in: sent) {
                    newPlanUnsettled = false
                    return made
                }
            }
            throw PlanProblem(line: planId == nil ? PlanInviteCopy.sendFailed : PlanInviteCopy.saveFailed)
        }
    }

    private func alreadyMade(_ draft: PlanDraft, in sent: [SentPlan]) -> PlanInvite? {
        let title = draft.title(calendar: .current)
        guard let plan = sent.first(where: { p in
            p.title == title && p.places == draft.stops.map(\.place)
                && p.startsAt.map { abs($0.timeIntervalSince(draft.startsAt)) < 1 } ?? false
        }) else { return nil }
        return PlanInvite(id: plan.id, token: plan.shareToken, title: title, startsAt: draft.startsAt, stops: plan.places,
                          look: draft.look, isMine: true)
    }

    /// The invite, fresh. Throws when the server can't be asked.
    func invite(token: String? = nil, planId: String? = nil) async throws -> PlanInvite? {
        try await source.invite(token, planId)
    }

    /// "I'm in". Returns the line to show when it didn't work.
    func join(token: String) async -> String? {
        do {
            switch try await source.join(token) {
            case "joined":
                Task { await refresh() }
                return nil
            case "full": return PlanInviteCopy.full
            default: return PlanInviteCopy.gone
            }
        } catch {
            return PlanInviteCopy.joinFailed
        }
    }

    /// Leaves a plan you joined. Returns the line to show when it didn't work.
    func leave(planId: String) async -> String? {
        do {
            try await source.leave(planId)
            lists.left(planId: planId)
            readAgainIfMissed()
            return nil
        } catch {
            return plainMessage(error, fallback: PlanCopy.leaveFailed)
        }
    }
}

/// A line to show when a plan couldn't be saved.
struct PlanProblem: Error { let line: String }

/// The plan open over Explore.
enum WeekOpenPlan: Identifiable, Equatable {
    case sent(String)
    case joined(String)

    var id: String {
        switch self {
        case .sent(let id): return "sent-" + id
        case .joined(let id): return "joined-" + id
        }
    }
}

/// "Your plans" at the top of Explore's week: a row for each open plan. Gone when there are none.
struct WeekPlansSection: View {
    let sent: [SentPlan]
    let joined: [JoinedPlan]
    /// The row that makes a night people can join (`WeekPlans.canMake`).
    var canMake = false
    let onOpen: (WeekOpenPlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !sent.isEmpty || !joined.isEmpty {
                WeekSectionHeader(kicker: canMake ? PlanInviteCopy.sectionKicker : PlanCopy.sectionKicker,
                                  title: PlanCopy.sectionTitle)
            }
            VStack(spacing: 10) {
                ForEach(sent) { p in
                    WeekPlanRow(title: p.title, when: PlanCopy.when(p.startsAt, calendar: .current),
                                line: PlanCopy.joinedLine(p), faces: p.joiners.map(\.name)) { FaceliftHaptics.play(.open); onOpen(.sent(p.id)) }
                }
                ForEach(joined) { p in
                    WeekPlanRow(title: p.title, when: PlanCopy.when(p.startsAt, calendar: .current),
                                line: PlanCopy.fromLine(p), faces: p.ownerName.map { [$0] } ?? []) { FaceliftHaptics.play(.open); onOpen(.joined(p.id)) }
                }
                if canMake { PlanMakeRow() }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
    }
}

/// One plan's row: when, its title, who joined (or whose it is), and their faces.
struct WeekPlanRow: View {
    let title: String
    let when: String?
    let line: String
    let faces: [String]
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    if let when {
                        Text(when).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                    }
                    Text(title).font(WeekType.serif(21)).tracking(-0.015 * 21).foregroundColor(Facelift.Colors.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                    Text(line).scaledFont(size: 13).foregroundColor(Facelift.Colors.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !faces.isEmpty {
                    WeekFaceStack(names: Array(faces.prefix(3)), size: 28, ring: Facelift.Colors.card)
                }
                Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Facelift.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
            .padding(14)
            .weekCard(26)
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(WeekPressStyle(scale: 0.985))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, when, line].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the plan")
    }
}

/// A plan's page: its stops, then for a plan you sent who joined (each can be taken off) and
/// Cancel plan, and for one you joined Leave plan. It closes once you've left or cancelled.
struct WeekPlanSheet: View {
    let open: WeekOpenPlan
    @ObservedObject var plans: WeekPlans
    let onClose: () -> Void

    @State private var problem: String?
    /// Leaving or cancelling: the buttons wait.
    @State private var working = false
    @State private var asksToCancel = false
    /// The plan's text, going to someone else.
    @State private var sharing: IdentifiableStr?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var sentPlan: SentPlan? {
        guard case .sent(let id) = open else { return nil }
        return plans.sent.first { $0.id == id }
    }

    private var joinedPlan: JoinedPlan? {
        guard case .joined(let id) = open else { return nil }
        return plans.joined.first { $0.id == id }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let p = sentPlan {
                    header(title: p.title, startsAt: p.startsAt, line: nil)
                    stops(p.stops)
                    joiners(p)
                    if let text = p.shareText(calendar: .current) {
                        WeekCTA(title: PlanCopy.sendAgain, systemImage: "paperplane") {
                            FaceliftHaptics.play(.open)
                            sharing = IdentifiableStr(value: text)
                        }
                        .accessibilityIdentifier("plan.sendAgain")
                        .padding(.top, 20)
                    }
                    problemLine
                    WeekPill(title: PlanCopy.cancelPlan, height: 54) { asksToCancel = true }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                } else if let p = joinedPlan {
                    header(title: p.title, startsAt: p.startsAt, line: PlanCopy.fromLine(p))
                    stops(p.stops)
                    problemLine
                    WeekPill(title: PlanCopy.leavePlan, height: 54) { leave(p.id) }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                    fine(PlanCopy.leaveFine)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 30)
        }
        .disabled(working)
        .opacity(working ? 0.6 : 1)
        .background(Facelift.Colors.background.ignoresSafeArea())
        .sheet(item: $sharing) { ShareSheet(items: [$0.value]) }
        // Who joined may have changed since Explore opened.
        .task { await plans.refresh() }
        // Expired, or cancelled on another phone: there's nothing left to show. Asked as it opens too,
        // or a plan that went just before would leave an empty sheet.
        .onChange(of: sentPlan == nil && joinedPlan == nil, initial: true) { _, gone in if gone { onClose() } }
        .confirmationDialog(PlanCopy.cancelTitle, isPresented: $asksToCancel, titleVisibility: .visible) {
            Button(PlanCopy.cancelPlan, role: .destructive) { cancel() }
            Button(PlanCopy.keepPlan, role: .cancel) {}
        } message: {
            Text(PlanCopy.cancelMessage)
        }
    }

    // MARK: Pieces

    private func header(title: String, startsAt: Date?, line: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                if let when = PlanCopy.when(startsAt, calendar: .current) {
                    Text(when).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                }
                Text(title).font(WeekType.serif(26, .title2)).tracking(-0.018 * 26).foregroundColor(Facelift.Colors.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                    .accessibilityAddTraits(.isHeader)
                if let line {
                    Text(line).scaledFont(size: 14).foregroundColor(Facelift.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                    .frame(width: 44, height: 44).background(Circle().fill(Facelift.Colors.fill))
            }
            .buttonStyle(WeekPressStyle(scale: 0.92))
            .accessibilityLabel("Close")
        }
        .padding(.leading, 8)
    }

    private func label(_ text: String) -> some View {
        Text(text).font(WeekType.mono(12.5)).foregroundColor(Facelift.Colors.textSecondary)
            .padding(.top, 24).padding(.horizontal, 8).padding(.bottom, 10)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func stops(_ names: [String]) -> some View {
        if !names.isEmpty {
            label(WeekCopy.stopsLabel)
            VStack(spacing: 0) {
                ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(WeekType.mono(12, medium: true)).foregroundColor(Facelift.Colors.text)
                            .frame(width: 28, height: 28).background(Circle().fill(Facelift.Colors.fill))
                        Text(name).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(minHeight: 54)
                    .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Facelift.Colors.line).frame(height: 1) } }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 14)
            .weekCard(28)
        }
    }

    @ViewBuilder private func joiners(_ plan: SentPlan) -> some View {
        label(PlanCopy.joinedLabel)
        if plan.joiners.isEmpty {
            Text(PlanCopy.nobodyJoined).scaledFont(size: 14).foregroundColor(Facelift.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
        } else {
            VStack(spacing: 0) {
                // At accessibility sizes Remove goes under the name instead of squeezing it.
                let row = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                ForEach(plan.joiners) { j in
                    row {
                        MatteFace(id: j.userId, name: j.name, photoURL: j.friend?.avatarUrl.flatMap { URL(string: $0) },
                                  size: 36, ring: false)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(j.name).scaledFont(size: 16, weight: .semibold).foregroundColor(Facelift.Colors.text)
                            if let handle = j.handle {
                                Text(handle).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                        WeekPill(title: PlanCopy.remove) { remove(j, from: plan.id) }
                            .accessibilityLabel(PlanCopy.removeLabel(j.name))
                    }
                    .frame(minHeight: 54).padding(.vertical, 6)
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 14)
            .weekCard(28)
            fine(PlanCopy.removeFine)
        }
    }

    @ViewBuilder private var problemLine: some View {
        if let problem {
            Text(problem).scaledFont(size: 14, weight: .semibold).foregroundColor(Facelift.Colors.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12).padding(.horizontal, 16)
                .background(Facelift.Colors.fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding(.top, 14)
        }
    }

    private func fine(_ s: String) -> some View {
        Text(s).font(WeekType.mono(11.5)).foregroundColor(Facelift.Colors.textSecondary)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity).padding(.top, 12)
    }

    // MARK: Changes

    private func remove(_ joiner: PlanJoiner, from planId: String) {
        FaceliftHaptics.answer(adds: false)
        problem = nil
        Task { @MainActor in show(await plans.remove(joiner, from: planId)) }
    }

    private func cancel() {
        guard case .sent(let id) = open else { return }
        finish { await plans.cancel(planId: id) }
    }

    private func leave(_ planId: String) {
        finish { await plans.leave(planId: planId) }
    }

    /// Runs a change that ends the plan for you: the sheet closes when it worked, and says so when
    /// it didn't.
    private func finish(_ change: @escaping () async -> String?) {
        guard !working else { return }
        FaceliftHaptics.answer(adds: false)
        problem = nil
        working = true
        Task { @MainActor in
            let line = await change()
            working = false
            if line == nil { onClose() } else { show(line) }
        }
    }

    private func show(_ line: String?) {
        guard let line else { return }
        FaceliftHaptics.error()
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) { problem = line }
        UIAccessibility.post(notification: .announcement, argument: line)
    }
}

/// Who joined the plans you sent for an evening, for "Who was there?" (`PlanJoinPreselection`).
enum PlanJoinersFetch {
    struct Found {
        var joiners: [SBFriend] = []
        /// Who you follow: only they are pre-picked. Nil when it couldn't be read, so nobody is.
        var followedIds: Set<String>?
    }

    /// Nobody signed out, or with no open plan for that evening. Nil when the plans couldn't be read.
    static func load(nightDate: String) async -> Found? {
        guard LaunchFlags.weekRhythm, let me = SupabaseAPI.shared.userId else { return Found() }
        guard let plans = try? await SupabaseAPI.shared.fetchMyPlans() else { return nil }
        let joiners = PlanJoinPreselection.joiners(of: plans, nightDate: nightDate, ownerId: me,
                                                   blockedIds: SupabaseAPI.shared.blockedIds, now: Date())
        guard !joiners.isEmpty else { return Found() }
        return Found(joiners: joiners, followedIds: (try? await SupabaseAPI.shared.fetchFollowedIds()).map(Set.init))
    }
}

/// RootView: joins the plan a link asked for (`AuthModel.pendingPlanToken`), then says what
/// happened. Waits, as a night link does, until nothing else is on screen.
struct PlanJoinHost: ViewModifier {
    @ObservedObject var auth: AuthModel
    let isBusy: () -> Bool
    @State private var notice: PlanJoinNotice?
    /// The plan the alert is about, for Leave plan.
    @State private var planId: String?
    /// The invite a link opened, where the server has them.
    @State private var opened: OpenedInvite?

    func body(content: Content) -> some View {
        content
            .task(id: auth.pendingPlanToken) { await joinPendingPlan() }
            // Your plans, for "Try this night" and for the morning after one (`PlanMorning`).
            .task(id: auth.isLoggedIn) {
                guard LaunchFlags.weekRhythm, auth.isLoggedIn else { return }
                await WeekPlans.shared.refresh()
            }
            .sheet(item: $opened) { o in
                PlanInviteView(invite: o.invite, token: o.token, onClose: { opened = nil })
                    .presentationCornerRadius(34)
            }
            .alert(notice?.title ?? "", isPresented: Binding(
                get: { notice != nil },
                set: { if !$0 { notice = nil } }
            )) {
                if notice?.canLeave == true, let planId {
                    Button(PlanCopy.leavePlan, role: .destructive) { leave(planId) }
                }
                Button("OK", role: .cancel) {}
            } message: {
                Text(notice?.message ?? "")
            }
    }

    @MainActor
    private func joinPendingPlan() async {
        guard let token = auth.pendingPlanToken, await screenIsFree() else { return }
        // The invite asks before anyone is in. Without it on the server, opening the link joins.
        if let link = PlanLink(token: token) {
            do {
                let invite = try await WeekPlans.shared.invite(token: link.token)
                guard !Task.isCancelled, await screenIsFree() else { return }
                if let invite { opened = OpenedInvite(invite: invite, token: link.token) }
                else { notice = PlanJoinNotice(status: "unavailable", planTitle: nil, ownerName: nil) }
                auth.pendingPlanToken = nil
                return
            } catch let error as SupabaseAPI.Err where error.isMissingFunction {
                // As before, below.
            } catch {
                guard !Task.isCancelled, await screenIsFree() else { return }
                notice = .failed
                auth.pendingPlanToken = nil
                return
            }
        }
        let result = await Self.join(token)
        // Cancelled: another plan link, or a log out. This answer isn't for what's on screen now.
        // And a sheet opened while the server was answering would swallow the alert.
        guard !Task.isCancelled, await screenIsFree() else { return }
        planId = result.planId
        notice = result.notice
        if result.notice.canLeave { Task { await WeekPlans.shared.refresh() } }
        // Last: clearing it restarts (cancels) this task.
        auth.pendingPlanToken = nil
    }

    /// Waits until nothing else is on screen. False when cancelled.
    @MainActor
    private func screenIsFree() async -> Bool {
        repeat {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return false }
        } while isBusy() || UIApplication.shared.applicationState != .active
        return true
    }

    private static func join(_ token: String) async -> (notice: PlanJoinNotice, planId: String?) {
        let api = SupabaseAPI.shared
        guard let status = try? await api.joinNightPlan(token: token) else { return (.failed, nil) }
        do {
            let plan = try await api.fetchPlanByToken(token: token)
            return (.answer(status: status, planRead: true, planTitle: plan?.title, ownerName: plan?.ownerName), plan?.id)
        } catch {
            return (.answer(status: status, planRead: false, planTitle: nil, ownerName: nil), nil)
        }
    }

    /// Leave plan, from the alert. Quiet when it worked; says so when it didn't.
    private func leave(_ planId: String) {
        Task { @MainActor in
            guard await WeekPlans.shared.leave(planId: planId) != nil else { return }
            // The first alert has to be gone before another can show.
            try? await Task.sleep(nanoseconds: 600_000_000)
            notice = .leaveFailed
        }
    }
}

/// An invite opened from its link.
struct OpenedInvite: Identifiable {
    let invite: PlanInvite
    let token: String
    var id: String { invite.id }
}

// MARK: - Explore's chrome for the week

/// A message to send: through Messages when it can, else the share sheet.
struct WeekMessage: Identifiable {
    let id = UUID()
    let text: String
    let viaMessages: Bool
}

/// The draft night over Explore, the week's toast, and Send the plan's sheets. A modifier, so
/// Explore's body stays easy on the type checker.
struct WeekExploreChrome: ViewModifier {
    @Binding var draft: WeekDraft?
    let toast: String?
    @Binding var message: WeekMessage?
    @Binding var openPlan: WeekOpenPlan?
    let onBack: () -> Void
    var backLabel = "Back to Explore"
    @ObservedObject private var plans = WeekPlans.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if let d = draft, plans.canMake {
                    PlanMakerView(draft: PlanDraft(copying: d.plan, startsAt: PlanDraft.usualStart(now: Date(), calendar: .current)),
                                  onClose: onBack)
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                        .zIndex(2)
                } else if let d = draft {
                    WeekDraftNightView(draft: d, onBack: onBack, backLabel: backLabel,
                                       onSendInMessages: { message = WeekMessage(text: $0, viaMessages: true) },
                                       onMore: { message = WeekMessage(text: $0, viaMessages: false) },
                                       makeLink: { await WeekPlanLink.make(for: d) },
                                       onDiscard: { id in Task { _ = await WeekPlans.shared.cancel(planId: id) } })
                        .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                        .zIndex(2)
                }
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    WeekToast(text: toast).padding(.bottom, 104).transition(.opacity)
                }
            }
            .sheet(item: $message) { m in
                if m.viaMessages && MessageComposer.canSendText {
                    MessageComposer(recipients: [], message: m.text, onFinish: { _ in message = nil })
                } else {
                    ShareSheet(items: [m.text])
                }
            }
            .sheet(item: $openPlan) { p in
                if plans.canMake {
                    PlanInviteSheet(open: p, onClose: { openPlan = nil })
                } else {
                    WeekPlanSheet(open: p, plans: .shared, onClose: { openPlan = nil })
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
            }
    }
}

/// The mockup's toast (`#toast`): glass, 16 pt corners.
struct WeekToast: View {
    let text: String
    var body: some View {
        Text(text).scaledFont(size: 14, weight: .semibold).foregroundColor(Facelift.Colors.text)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(Facelift.Colors.glass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
            .accessibilityAddTraits(.isStaticText)
    }
}

extension ExploreRoute {
    /// The route as the week's rhythm reads it, each stop named with its neighbourhood.
    var weekNight: WeekNight {
        let name = ownerDisplayName?.split(separator: " ").first.map(String.init) ?? ownerUsername ?? ""
        return WeekNight(id: nightId ?? id, ownerId: ownerId ?? id, ownerName: name, isMine: kind == .mine,
                         title: title, nightDate: nightDate ?? "",
                         stops: stops.map { s in
                             WeekStop(name: s.name, area: ExploreNeighbourhoods.area(for: s.coordinate).name,
                                      latitude: s.coordinate.latitude, longitude: s.coordinate.longitude)
                         },
                         score: score)
    }
}
