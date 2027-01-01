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
                } else {
                    PlaceFacesMore().padding(.leading, size * 0.3 + 3)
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

/// The quiet sign that the faces open something.
struct PlaceFacesMore: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundColor(Theme.textSecondary)
            .accessibilityHidden(true)
    }
}

/// "Who was at Dante?": everyone on the night, and a tap puts someone there or takes them off it. Nobody leaves
/// the night here. `only` nil asks about every place, one under the other. What's picked is handed over once,
/// as it closes.
struct WhoAtPlaceSheet: View {
    let places: NightPlaces
    let only: String?
    /// On the night by name alone.
    let nameOnly: [String]
    let onClose: ([String: Set<String>]) -> Void

    @State private var there: [String: Set<String>]
    /// Why the last tap left someone where they are.
    @State private var stays: String?
    @ScaledMetric(relativeTo: .caption) private var column: CGFloat = 62
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `said`: the line a tap left, for a screenshot of it.
    init(places: NightPlaces, only: String?, person: String, said: String? = nil, onClose: @escaping ([String: Set<String>]) -> Void) {
        self.places = places
        self.only = only
        nameOnly = WhoPeople(person: person, tagged: places.people).pending
        self.onClose = onClose
        _there = State(initialValue: places.there)
        _stays = State(initialValue: said)
    }

    private var asked: [NightPlaces.Place] { places.places.filter { only == nil || $0.id == only } }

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
        .onDisappear {
            let changed = places.toSave(there)
            if !changed.isEmpty { onClose(changed) }
        }
    }

    private func quiet(_ words: String) -> some View {
        Text(words).ln(13.5).foregroundColor(LN.text2).fixedSize(horizontal: false, vertical: true)
    }

    private func faces(_ place: NightPlaces.Place) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: min(column, 150)), spacing: 6, alignment: .top)], spacing: 12) {
            ForEach(places.people) { friend in
                let on = there[place.id]?.contains(friend.id.lowercased()) ?? false
                let stuck = places.stays(friend, at: place)
                let person = WhoPastPerson(name: whoName(of: friend), friend: friend, nights: 0, lastDate: "")
                WhoToggleFace(face: WhoFaceSuggestion(person: person, caption: stuck?.short), on: on,
                              spoken: ["\(person.name), \(on ? "at" : "not at") \(place.name)", stuck?.why].compactMap { $0 }.joined(separator: ". ")) {
                    toggle(friend, at: place, on: on)
                }
            }
        }
    }

    private func toggle(_ friend: SBFriend, at place: NightPlaces.Place, on: Bool) {
        let who = friend.id.lowercased()
        if on, let line = places.stays(friend, at: place)?.why
            ?? (places.canComeOff(who, place.id, in: there) ? nil : PlacePeople.onlyHere(WhoIcon(lore: friend).shortName)) {
            stays = line
            UIAccessibility.post(notification: .announcement, argument: line)
            return
        }
        stays = nil
        FaceliftHaptics.answer(adds: !on)
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.pop, reduceMotion: reduceMotion)) {
            if on { there[place.id]?.remove(who) } else { there[place.id, default: []].insert(who) }
        }
    }
}

extension WhoAtPlaceSheet {
    /// For a night that's saved. It saves on its own, like "Who was there?".
    @MainActor
    static func saved(_ nightId: String, model: AppModel, fetch: NightTagFetch, places: NightPlaces, only: String?) -> WhoAtPlaceSheet {
        WhoAtPlaceSheet(places: places, only: only, person: model.db.evenings[nightId]?.person ?? "") {
            model.setPeople(at: $0, nightId: nightId, fetch: fetch, adding: places.people)
        }
    }
}

extension NightPlaces {
    /// The faces at a place. `person`: the night's people by name.
    @MainActor
    func faces(at stop: String, person: String, action: @escaping () -> Void) -> PlaceFaces? {
        guard let here = there[stop], let place = places.first(where: { $0.id == stop }) else { return nil }
        return PlaceFaces(place: place.name, icons: WhoPeople(person: person, tagged: people).icons(at: here), action: action)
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
    /// One place's sheet, every place's, the places while adding a night, and a saved night's route: on its own,
    /// then with a friend's night in it, and that one's sheet after a tap on someone who stays.
    static let screens = ["sheet", "sheet-just-you", "sheet-all", "add", "night", "linked", "linked-sheet"]
        .flatMap { ["place-who-\($0)", "place-who-\($0)-dark"] }

    let name: String

    private static let sam = SBFriend(id: "sam", username: "sam", displayName: "Sam Kim", avatarUrl: nil)
    private static let ava = SBFriend(id: "ava", username: "ava", displayName: "Ava Cole", avatarUrl: nil)
    private static let jo = SBFriend(id: "jo", username: "jo", displayName: "Jo Park", avatarUrl: nil)
    private static let friends = [sam, ava, jo]
    private static let places = [NightPlaces.Place(id: "0", name: "Dante"), .init(id: "1", name: "Bar Pisellino"),
                                 .init(id: "2", name: "Smalls")]
    private static let there: [String: Set<String>] = ["0": ["sam", "ava"], "1": ["sam", "ava", "jo"], "2": []]
    private static let night = NightPlaces(places: places, people: friends, there: there)

    /// Jo's night has two places more, and Employees Only, where Sam and you were too. Ava joined at Smalls.
    private static let linked = OverlapNight(
        nightId: "n", title: "Saturday", date: "2026-12-19", ownerId: "me",
        people: [OverlapPerson(id: "me", name: "Riley", isMe: true), OverlapPerson(id: "jo", name: "Jo Park"),
                 OverlapPerson(id: "sam", name: "Sam Kim", hasOwnNight: false), OverlapPerson(id: "ava", name: "Ava Cole", hasOwnNight: false)],
        stops: [stop("a", "Dante", 19 * 60, ["jo", "ava"]), stop("b", "Via Carota", 20 * 60 + 30, ["jo", "ava"]),
                stop("c", "Employees Only", 22 * 60 + 15, ["me", "jo", "sam"], mine: true),
                stop("d", "Smalls", 23 * 60 + 40, ["me", "jo", "sam", "ava"], mine: true)]).display(for: "me")
    private static let linkedPlaces = NightPlaces(
        places: [.init(id: "c", name: "Employees Only"), .init(id: "d", name: "Smalls")],
        tags: [NightTag(friend: sam, stopId: nil), NightTag(friend: ava, stopId: "d")], linked: linked,
        said: [PlaceSaid(stopId: "c", who: "jo", night: "jo"), PlaceSaid(stopId: "d", who: "jo", night: "jo")])

    private static func stop(_ id: String, _ name: String, _ minutes: Int, _ people: [String], mine: Bool = false) -> OverlapStop {
        OverlapStop(id: id, name: name, category: .drinks, timeMinutes: minutes, peopleIds: people, isOnMyNight: mine,
                    myStopId: mine ? id : nil)
    }

    @ViewBuilder private var content: some View {
        if name.contains("linked-sheet") {
            WhoAtPlaceSheet(places: Self.linkedPlaces, only: "c", person: "",
                            said: Self.linkedPlaces.stays(Self.jo, at: Self.linkedPlaces.places[0])?.why) { _ in }
        } else if name.contains("linked") {
            ScrollView {
                SharedRouteList(display: Self.linkedPlaces.route(Self.linked), actions: SharedRouteActions(
                    keepsFaces: false, offers: { $0.myStopId == nil }, justAdded: { _ in false }, canUndo: { _ in false },
                    failure: { _ in nil }, add: { _ in }, edit: { _ in }, undo: { _ in },
                    onFaces: { $0.myStopId == nil ? nil : {} }))
                    .padding(Theme.pageEdge)
            }
            .background(Theme.background.ignoresSafeArea())
        } else if name.contains("sheet") {
            WhoAtPlaceSheet(places: Self.night, only: name.contains("all") ? nil : name.contains("just-you") ? "2" : "0",
                            person: name.contains("just-you") ? "" : "Leo") { _ in }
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
                                         faces: Self.night.faces(at: place.id, person: "") {})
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
