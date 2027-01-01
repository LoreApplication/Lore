import SwiftUI
import UIKit
import LoreCore

// "I was there" on the route of a shared night (LoreCore's RouteWereYouThere.swift has which rows
// offer it and where the stop lands): one tap puts a friend's stop on your own night, right there.
// Then the row has Edit (Edit night, on that stop) and Undo while the page is open.

// MARK: - What it did

/// The stops added from this page, and the ones that couldn't be.
@MainActor
final class RouteWereYouThereModel: ObservableObject {
    /// Your new stop's id, and the route's row it came from.
    @Published private(set) var added: [String: String]
    /// The line under a row whose stop couldn't be added, by the row's id.
    @Published private(set) var failures: [String: String] = [:]
    /// Your stops this page has shown (`SharedNightDisplay.following`).
    private var seen: Set<String> = []
    /// Stops that had a photo added while this page was open, sent or not.
    @Published private(set) var withPhotos: Set<String> = []
    private let prompts: ActivityPromptsModel

    init(added: [String: String] = [:], prompts: ActivityPromptsModel? = nil) {
        self.added = added
        self.prompts = prompts ?? ActivityPromptsModel.shared
    }

    /// Your stops now. One added here and since taken off on Edit night can be added again.
    func note(_ mine: [Venue]) {
        guard !mine.isEmpty else { return }
        let ids = Set(mine.map(\.id))
        seen.formUnion(ids)
        let left = added.filter { ids.contains($0.key) }
        if left != added { added = left }
    }

    /// The shared night with your own stops as they are on this phone.
    func route(_ display: SharedNightDisplay?, mine: [Venue]) -> SharedNightDisplay? {
        display?.following(mine, seen: seen, added: added)
    }

    func justAdded(_ stop: OverlapStop) -> Bool { stop.myStopId.map { added[$0] != nil } ?? false }

    func notePhotos(_ stopIds: [String]) {
        let next = withPhotos.union(stopIds)
        if next != withPhotos { withPhotos = next }
    }

    func canUndo(_ stop: OverlapStop, in db: AppDatabase) -> Bool {
        guard justAdded(stop), let id = stop.myStopId else { return false }
        return RouteWereYouThere.canUndo(db.items[id], hasPhotos: withPhotos.contains(id))
    }

    /// The tap. The stop is on your night when this returns; the task ends when its save has.
    @discardableResult
    func add(_ stop: OverlapStop, on display: SharedNightDisplay, nightId: String, app: AppModel) -> Task<Void, Never>? {
        guard !added.values.contains(stop.id) else { return nil }
        failures[stop.id] = nil
        let mine = RouteWereYouThere.stop(from: stop, id: IDGen.next())
        guard let save = app.addUnrankedStop(mine, to: nightId) else {
            fail(stop)
            return nil
        }
        added[mine.id] = stop.id
        seen.insert(mine.id)
        FaceliftHaptics.success()
        UIAccessibility.post(notification: .announcement, argument: RouteWereYouThere.added(place: stop.name))
        let friendNights = display.people(at: stop).filter { !$0.isMe }.compactMap(\.nightId)
        return Task { @MainActor in
            let outcome = await save.value
            // Undone while it was on its way.
            guard added[mine.id] != nil else { return }
            switch outcome {
            case .saved, .kept:
                // Activity needn't ask about the same night.
                prompts.answeredOnRoute(friendNights: friendNights)
            case .refused:
                added[mine.id] = nil
                fail(stop)
            case .gone:
                added[mine.id] = nil
            }
        }
    }

    func undo(_ stop: OverlapStop, nightId: String, app: AppModel) {
        guard let id = stop.myStopId, canUndo(stop, in: app.db) else { return }
        FaceliftHaptics.play(.selection)
        app.removeStop(id, from: nightId)
        added[id] = nil
    }

    private func fail(_ stop: OverlapStop) {
        let line = RouteWereYouThere.failed(place: stop.name)
        failures[stop.id] = line
        UIAccessibility.post(notification: .announcement, argument: line)
    }
}

// MARK: - On the route

/// What a shared route's rows can do, on your own night's page.
struct SharedRouteActions {
    /// Faces on every row, even once everyone was everywhere.
    let keepsFaces: Bool
    let offers: (OverlapStop) -> Bool
    let justAdded: (OverlapStop) -> Bool
    let canUndo: (OverlapStop) -> Bool
    let failure: (OverlapStop) -> String?
    let add: (OverlapStop) -> Void
    let edit: (OverlapStop) -> Void
    let undo: (OverlapStop) -> Void
    /// Whether this row's stop is the one shown on the map, and a tap to show it there or not. Nil: it
    /// isn't on it.
    var onMap: (OverlapStop) -> (isOn: Bool, toggle: () -> Void)? = { _ in nil }
    /// A tap on the faces at a stop of yours changes them. Nil: they can't be.
    var onFaces: (OverlapStop) -> (() -> Void)? = { _ in nil }
}

/// Under a stop's name: "I was there", or Edit and Undo once it's yours (Undo until it's ranked or has
/// photos). Nothing on any other row.
struct SharedRouteStopActions: View {
    let stop: OverlapStop
    let actions: SharedRouteActions

    var body: some View {
        if actions.justAdded(stop) {
            HStack(spacing: Theme.spaceLG) {
                quiet(RouteWereYouThere.edit) { actions.edit(stop) }
                    .accessibilityHint("Change its time, or say how it was")
                    .accessibilityIdentifier("route.edit")
                if actions.canUndo(stop) {
                    quiet(RouteWereYouThere.undo) { actions.undo(stop) }
                        .accessibilityHint("Takes it off your night")
                        .accessibilityIdentifier("route.undo")
                }
            }
        } else if actions.offers(stop) {
            VStack(alignment: .leading, spacing: 0) {
                Button { actions.add(stop) } label: {
                    Text(RouteWereYouThere.button)
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.accentWash, in: Capsule())
                        .minTapTarget(alignment: .leading)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(RouteWereYouThere.spoken(RouteWereYouThere.button, place: stop.name))
                .accessibilityHint("Adds it to your night")
                .accessibilityIdentifier("route.wereYouThere")
                if let failure = actions.failure(stop) {
                    Text(failure)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func quiet(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(RouteWereYouThere.spoken(title, place: stop.name))
    }
}

/// At the end of your night's route: opens Edit night on its add-a-stop search.
struct RouteAddStopButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Add a stop", systemImage: "plus")
                .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .minTapTarget(alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("route.addStop")
    }
}

#if DEBUG
// MARK: - Screenshots (`route-were-you-there`, `route-added`, each `-dark`)

/// A made-up Friday, linked with Sam's: you logged the first two bars, Sam went on to Von Bar and
/// then to someone's place.
enum RouteWereYouThereShots {
    static let screens = ["route-were-you-there", "route-were-you-there-dark", "route-added", "route-added-dark"]

    static let nightId = "0de00000-0000-4000-8000-0000000000d7"
    static let samsNightId = "0de00000-0000-4000-8000-0000000000d8"
    static let spaniard = "0de00000-0000-4000-8000-00000000d701"
    static let bayards = "0de00000-0000-4000-8000-00000000d702"
    static let vonBar = "0de00000-0000-4000-8000-00000000d703"
    /// Sam's stop at Von Bar: its row on the route.
    static let samsVonBar = "0de00000-0000-4000-8000-00000000d803"

    static let night = OverlapNight(
        nightId: nightId, title: "Friday at The Spaniard", date: "2026-12-18", ownerId: OverlapDemo.me,
        people: [OverlapPerson(id: OverlapDemo.me, name: "Riley", isMe: true, rankPosition: 3, rankedNightCount: 24,
                               nightId: nightId),
                 OverlapPerson(id: OverlapDemo.sam, name: "Sam", rankPosition: 2, rankedNightCount: 31,
                               nightId: samsNightId)],
        stops: [OverlapStop(id: spaniard, name: "The Spaniard", category: .drinks, timeMinutes: 20 * 60 + 15,
                            peopleIds: [OverlapDemo.me, OverlapDemo.sam], addedBy: OverlapDemo.me, isOnMyNight: true,
                            latitude: 40.7331, longitude: -74.0021, myStopId: spaniard),
                OverlapStop(id: bayards, name: "Bayard's Ale House", category: .drinks, timeMinutes: 21 * 60 + 50,
                            peopleIds: [OverlapDemo.me, OverlapDemo.sam], addedBy: OverlapDemo.me, isOnMyNight: true,
                            latitude: 40.7356, longitude: -74.0062, myStopId: bayards),
                OverlapStop(id: samsVonBar, name: "Von Bar", category: .drinks, timeMinutes: 23 * 60,
                            peopleIds: [OverlapDemo.sam], addedBy: OverlapDemo.sam,
                            latitude: 40.7255, longitude: -73.9926),
                OverlapStop(id: "0de00000-0000-4000-8000-00000000d804", name: "Kemi's place", category: .other,
                            timeMinutes: 23 * 60 + 15, peopleIds: [OverlapDemo.sam], addedBy: OverlapDemo.sam,
                            isPrivatePlace: true, privateKind: "Private place")])

    static var display: SharedNightDisplay { night.display(for: OverlapDemo.me) }

    /// Your library: the night with its two stops.
    static var library: AppDatabase {
        var d = emptyDatabase()
        for stop in night.stops where stop.isOnMyNight {
            d.items[stop.id] = Venue(id: stop.id, name: stop.name, category: stop.category, eveningId: nightId,
                                     bucket: .loved, area: "West Village", timeMinutes: stop.timeMinutes,
                                     latitude: stop.latitude, longitude: stop.longitude)
            d.catRanks[stop.category, default: []].append(stop.id)
        }
        d.evenings[nightId] = Evening(id: nightId, title: night.title, person: "Sam", date: night.date,
                                      stopIds: [spaniard, bayards])
        d.eveningRank = [nightId]
        d.eveningBucket[nightId] = .loved
        return d
    }

    /// The same, once "I was there" put Von Bar on it.
    static var addedLibrary: AppDatabase {
        let stop = RouteWereYouThere.stop(from: display.stops[2], id: vonBar)
        return RouteWereYouThere.adding(stop, to: nightId, in: library) ?? library
    }
}

struct RouteWereYouThereShot: View {
    let name: String
    @StateObject private var model = AppModel()
    @State private var ready = false
    private var added: Bool { name.hasPrefix("route-added") }

    var body: some View {
        ZStack { Theme.background.ignoresSafeArea() }
            .sheet(isPresented: .constant(ready)) {
                NightRecapView(eveningId: RouteWereYouThereShots.nightId, model: model, isPresented: .constant(true),
                               fixture: NightPageFixture(myId: OverlapDemo.me, myInitial: "R",
                                                         scrollTo: NightPageAnchor.route, drawsMap: true),
                               sharedPreview: SharedNightModel(service: OverlapShots.service(),
                                                               preloaded: RouteWereYouThereShots.display),
                               wereThere: RouteWereYouThereModel(
                                added: added ? [RouteWereYouThereShots.vonBar: RouteWereYouThereShots.samsVonBar] : [:]))
            }
            .onAppear {
                model.db = added ? RouteWereYouThereShots.addedLibrary : RouteWereYouThereShots.library
                ready = true
            }
    }
}
#endif
