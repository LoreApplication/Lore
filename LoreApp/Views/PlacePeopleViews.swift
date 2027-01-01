import SwiftUI
import LoreCore

// Who was at each place of a night (`LaunchFlags.peopleAtPlaces`): their faces at the place, and the sheet a
// tap on them opens. The rules, and what the server keeps, are LoreCore's `PlacePeople`.

/// Who was at a place, small at the end of its row. A tap changes them.
struct PlaceFaces: View {
    let place: String
    let icons: [WhoIcon]
    let action: () -> Void
    @ScaledMetric(relativeTo: .caption) private var scaled: CGFloat = 26

    static let hint = "Changes who was there"
    static let shown = 3

    init(place: String, icons: [WhoIcon], action: @escaping () -> Void) {
        self.place = place
        self.icons = icons
        self.action = action
    }

    var body: some View {
        let size = min(scaled, 40)
        Button { FaceliftHaptics.play(.open); action() } label: {
            HStack(spacing: -size * 0.3) {
                ForEach(icons.prefix(Self.shown)) { PersonCircle(icon: $0, size: size, showsBadge: false) }
                if icons.count > Self.shown {
                    Text("+\(icons.count - Self.shown)")
                        .font(.system(size: size * 0.42, weight: .semibold)).foregroundColor(Facelift.Colors.text)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Facelift.Colors.fill))
                }
                if icons.isEmpty {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: size * 0.6)).foregroundColor(Facelift.Colors.textSecondary)
                        .frame(width: size, height: size)
                }
            }
            .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(PlacePeople.spoken(place, names: icons.map(\.shortName)))
        .accessibilityHint(Self.hint)
        .accessibilityIdentifier("place.faces")
    }
}

/// "Who was at Dante?": everyone on the night, and a tap puts someone there or takes them off it. Nobody leaves
/// the night here. `only` nil asks about every place, one under the other. What's picked is handed over once,
/// as it closes.
struct WhoAtPlaceSheet: View {
    struct Place: Identifiable, Equatable {
        let id: String
        let name: String
    }

    /// Every place on the night, in its order.
    let places: [Place]
    let only: String?
    let friends: [SBFriend]
    /// On the night by name alone.
    let nameOnly: [String]
    let onClose: ([String: Set<String>]) -> Void

    private let opened: [String: Set<String>]
    @State private var there: [String: Set<String>]
    /// Tapped at the last place they have.
    @State private var stays: String?
    @ScaledMetric(relativeTo: .caption) private var column: CGFloat = 62
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(places: [Place], only: String?, friends: [SBFriend], nameOnly: [String], there: [String: Set<String>],
         onClose: @escaping ([String: Set<String>]) -> Void) {
        self.places = places
        self.only = only
        self.friends = friends
        self.nameOnly = nameOnly
        self.onClose = onClose
        opened = there
        _there = State(initialValue: there)
    }

    private var asked: [Place] { places.filter { only == nil || $0.id == only } }

    var body: some View {
        LNScreen {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                Text(only == nil ? PlacePeople.allTitle : PlacePeople.title(asked.first?.name ?? ""))
                    .lnSerif(26).foregroundColor(LN.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                ForEach(asked) { place in
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        if only == nil {
                            Text(place.name).ln(16, .semibold).foregroundColor(LN.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.isHeader)
                        }
                        faces(place)
                        if there[place.id]?.isEmpty != false, nameOnly.isEmpty { quiet(PlacePeople.justYou) }
                    }
                }
                if let stays { quiet(stays) }
                if let line = PlacePeople.wholeNight(nameOnly) { quiet(line) }
            }
            .padding(.horizontal, LN.edge)
            .padding(.top, Theme.spaceXL)
            .padding(.bottom, Theme.spaceLG)
            .frame(maxWidth: .infinity, alignment: .leading)
        } actions: {
            LNButton(title: "Done", glow: false) { dismiss() }
                .accessibilityIdentifier("place.done")
        }
        .background(LN.bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear { if there != opened { onClose(there) } }
    }

    private func quiet(_ words: String) -> some View {
        Text(words).ln(13.5).foregroundColor(LN.text2).fixedSize(horizontal: false, vertical: true)
    }

    private func faces(_ place: Place) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(column, 150)), spacing: 6, alignment: .top)], spacing: 12) {
            ForEach(friends) { friend in
                let on = there[place.id]?.contains(friend.id.lowercased()) ?? false
                let person = WhoPastPerson(name: whoName(of: friend), friend: friend, nights: 0, lastDate: "")
                WhoToggleFace(face: WhoFaceSuggestion(person: person), on: on,
                              spoken: "\(person.name), \(on ? "at" : "not at") \(place.name)") {
                    toggle(friend, at: place.id, on: on)
                }
            }
        }
    }

    private func toggle(_ friend: SBFriend, at place: String, on: Bool) {
        let who = friend.id.lowercased()
        guard !on || PlacePeople.isElsewhere(who, than: place, in: there) else {
            let line = PlacePeople.onlyHere(WhoIcon(lore: friend).shortName)
            stays = line
            UIAccessibility.post(notification: .announcement, argument: line)
            return
        }
        stays = nil
        FaceliftHaptics.answer(adds: !on)
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) {
            if on { there[place]?.remove(who) } else { there[place, default: []].insert(who) }
        }
    }
}

extension WhoAtPlaceSheet {
    /// For a night that's saved. It saves on its own, like "Who was there?".
    @MainActor
    static func saved(_ nightId: String, model: AppModel, fetch: NightTagFetch, only: String?) -> WhoAtPlaceSheet {
        let friends = model.friendsOn(nightId, fetch: fetch)
        let night = model.db.evenings[nightId]
        return WhoAtPlaceSheet(places: (night?.stopIds ?? []).compactMap { id in
            model.db.items[id].map { Place(id: id, name: $0.name) }
        }, only: only, friends: friends, nameOnly: WhoPeople(person: night?.person ?? "", tagged: friends).pending,
                               there: model.whoWasAt(nightId, fetch: fetch) ?? [:]) {
            model.setPeople(at: $0, nightId: nightId, fetch: fetch)
        }
    }
}

extension AppModel {
    /// The faces at a place of one of your nights. Nil when there's nothing to choose, or it isn't known yet.
    @MainActor
    func placeFaces(_ nightId: String, at stop: String, fetch: NightTagFetch, action: @escaping () -> Void) -> PlaceFaces? {
        guard let there = whoWasAt(nightId, fetch: fetch)?[stop], let place = db.items[stop] else { return nil }
        let people = WhoPeople(person: db.evenings[nightId]?.person ?? "", tagged: friendsOn(nightId, fetch: fetch))
        return PlaceFaces(place: place.name, icons: people.icons(at: there), action: action)
    }
}

extension WhoPeople {
    /// Those of them at a place: the accounts who were, and everyone who is only a name.
    func icons(at there: Set<String>) -> [WhoIcon] {
        icons().filter { icon in
            guard case .lore(let friend) = icon.kind else { return true }
            return there.contains(friend.id.lowercased())
        }
    }
}

// MARK: - While a night is being added

extension Array where Element == StopDraft {
    /// In the order the night is saved in.
    private var asSaved: [StopDraft] {
        enumerated().sorted { a, b in
            let ka = nightTimelineKey(a.element.timeMinutes), kb = nightTimelineKey(b.element.timeMinutes)
            return ka == kb ? a.offset < b.offset : ka < kb
        }.map(\.element)
    }

    /// Who was at each stop, by its id.
    func placePeople(tagged: [SBFriend]) -> [String: Set<String>] {
        let missing = map(\.notHere)
        return enumerated().reduce(into: [:]) { out, stop in
            out[stop.element.tmpId] = Set(tagged.map { $0.id.lowercased() }.filter { PlacePeople.isAt(stop.offset, $0, missing: missing) })
        }
    }

    /// What saving the night sends. Nothing with everyone everywhere: the night's own tags say that.
    func peopleWrites(tagged: [SBFriend]) -> [StopPeopleWrite] {
        let there = placePeople(tagged: tagged)
        guard count > 1, there.values.contains(where: { $0.count < Set(tagged.map { $0.id.lowercased() }).count }) else { return [] }
        return asSaved.enumerated().map { StopPeopleWrite(sortOrder: $0, userIds: (there[$1.tmpId] ?? []).sorted()) }
    }
}

/// The night's sky, where its faces are: a tap on it opens who was where. Nil: nothing to choose yet.
struct WhoWhereTap: ViewModifier {
    let open: (() -> Void)?

    func body(content: Content) -> some View {
        if let open {
            content
                .overlay { Color.clear.contentShape(Rectangle()).onTapGesture { FaceliftHaptics.play(.open); open() }.accessibilityHidden(true) }
                .accessibilityAction(named: PlacePeople.allTitle) { open() }
        } else {
            content
        }
    }
}

#if DEBUG
// MARK: - Screenshots: made-up data, no network

struct PlacePeopleShotScreen: View {
    /// One place's sheet, every place's, the places while adding a night, and a saved night's route.
    static let screens = ["sheet", "sheet-just-you", "sheet-all", "add", "night"]
        .flatMap { ["place-who-\($0)", "place-who-\($0)-dark"] }

    let name: String

    private static let sam = SBFriend(id: "sam", username: "sam", displayName: "Sam Kim", avatarUrl: nil)
    private static let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava Cole", avatarUrl: nil)
    private static let jo = SBFriend(id: "jo", username: "jo", displayName: "Jo Park", avatarUrl: nil)
    private static let friends = [sam, ava, jo]
    private static let places = [WhoAtPlaceSheet.Place(id: "0", name: "Dante"), .init(id: "1", name: "Bar Pisellino"),
                                 .init(id: "2", name: "Smalls")]
    private static let there: [String: Set<String>] = ["0": ["sam", "ava"], "1": ["sam", "ava", "jo"], "2": []]

    @ViewBuilder private var content: some View {
        if name.contains("sheet") {
            WhoAtPlaceSheet(places: Self.places, only: name.contains("all") ? nil : name.contains("just-you") ? "2" : "0",
                            friends: Self.friends, nameOnly: name.contains("just-you") ? [] : ["Leo"], there: Self.there) { _ in }
        } else if name.contains("add") {
            LogNightView(flow: .constant(Self.flow), auth: LogNightShotScreen.auth, onClose: {}, animatesIn: false,
                         clock: LogNightShotScreen.clock, memory: .constant(LogStepShotScreen.memory(.places)),
                         whoFaces: LogNightShotScreen.faces)
                .background(LN.bg.ignoresSafeArea())
        } else {
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Array(Self.places.enumerated()), id: \.element.id) { i, place in
                        NightPageStopRow(venue: Venue(id: place.id, name: place.name, category: .drinks, eveningId: "n",
                                                      bucket: .loved, timeMinutes: (20 + i) * 60),
                                         highlight: false, number: i + 1, endsNight: i == 2,
                                         faces: PlaceFaces(place: place.name,
                                                           icons: WhoPeople(person: "", tagged: Self.friends).icons(at: Self.there[place.id] ?? [])) {})
                    }
                }
                .padding(Theme.pageEdge)
            }
            .background(Theme.background.ignoresSafeArea())
        }
    }

    private static var flow: FlowState {
        var flow = LogNightShotScreen.flow(named: false)
        flow.tagged = friends
        if let last = flow.stops.indices.last { flow.stops[last].notHere = ["ava", "jo"] }
        return flow
    }

    var body: some View {
        content.preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }
}
#endif
