import SwiftUI
import LoreCore

// The night a link opens: lore://night/<id> (docs/night-link.md). Row level security decides
// whether the signed-in person gets it; when they don't, the screen never says why.

/// A night loaded by id, with what the screen shows and what its link is built from.
struct LinkedNight: Equatable {
    struct Stop: Equatable {
        let name: String
        let category: Category
        let area: String?
        let highlight: Bool
        let timeMinutes: Int?
        let latitude: Double?
        let longitude: Double?
        let isPrivatePlace: Bool
    }

    let id: String
    let ownerId: String
    let title: String
    let date: String
    /// "Only me", or a server that didn't say. Either way there is no link to share.
    let isPrivate: Bool
    /// In the night's order.
    let stops: [Stop]
    let owner: NightLink.Person
    /// The people tagged on the night, without its owner, each once.
    let tagged: [NightLink.Person]

    init(night: SBNight, taggedIds: [String], profiles: [String: SBProfile]) {
        func person(_ id: String) -> NightLink.Person {
            let profile = profiles[id.lowercased()]
            return NightLink.Person(id: id, displayName: profile?.displayName, username: profile?.username)
        }
        id = night.id
        ownerId = night.userId
        title = night.title
        date = night.date
        isPrivate = night.visibility != "public"
        stops = (night.stops ?? []).sorted { ($0.sortOrder ?? 0) < ($1.sortOrder ?? 0) }.map {
            Stop(name: $0.name, category: Category(rawValue: $0.category) ?? .other, area: $0.area,
                 highlight: $0.highlight, timeMinutes: $0.timeMinutes, latitude: $0.latitude,
                 longitude: $0.longitude, isPrivatePlace: $0.placeKind == "private")
        }
        owner = person(night.userId)
        var seen: Set<String> = [night.userId.lowercased()]
        tagged = taggedIds.filter { seen.insert($0.lowercased()).inserted }.map(person)
    }

    func isOwner(_ userId: String?) -> Bool { userId?.lowercased() == ownerId.lowercased() }

    /// Who was there, for the screen: the owner, then the people tagged, first names only. "You"
    /// for the person looking. Someone with no first name to show is left out, never shown by
    /// their username.
    func names(viewerId: String?) -> [String] {
        ([owner] + tagged).compactMap { person in
            person.id.lowercased() == viewerId?.lowercased()
                ? "You" : NightLink.firstName(person.displayName, username: person.username)
        }
    }

    /// The link to send, or nil when there isn't one: only the owner shares a night, and never a
    /// private one.
    func shareURL(viewerId: String?, blockedIds: Set<String>) -> URL? {
        guard isOwner(viewerId) else { return nil }
        return NightLink.url(for: NightLink.Night(
            id: id, title: title, date: date, isPrivate: isPrivate, ownerUsername: owner.username,
            people: tagged,
            stops: stops.map {
                NightLink.Stop(name: $0.name, timeMinutes: $0.timeMinutes, latitude: $0.latitude,
                               longitude: $0.longitude, isPrivatePlace: $0.isPrivatePlace)
            }), blockedIds: blockedIds)
    }
}

/// Loads the night and makes its link. The server call is passed in, so tests run offline.
@MainActor
final class NightViewModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded(LinkedNight)
        /// Private, blocked, deleted, not followed or never there: one state, on purpose.
        case notAvailable
        /// The viewer's own night came back empty: only its owner can delete it, so this tells
        /// nobody anything they don't know. Everyone else gets `notAvailable`.
        case deleted
        /// The request didn't get an answer. The same for every night, so it gives nothing away.
        case failed
    }

    @Published private(set) var state: State
    @Published private(set) var sharing = false
    @Published private(set) var shareError: String?

    let nightId: String
    private let fetch: (String) async throws -> LinkedNight?

    init(nightId: String, state: State = .loading,
         fetch: @escaping (String) async throws -> LinkedNight? = {
             try await SupabaseAPI.shared.fetchLinkedNight(id: $0)
         }) {
        self.nightId = nightId
        self.state = state
        self.fetch = fetch
    }

    func load() async {
        state = .loading
        do {
            state = try await fetch(nightId).map(State.loaded) ?? .notAvailable
        } catch {
            state = .failed
        }
    }

    /// The link, from the night as it is now: it may have gone private, or someone on it may have
    /// blocked its owner, since the screen loaded.
    func makeShareURL(viewerId: String?, blockedIds: Set<String>) async -> URL? {
        guard !sharing else { return nil }
        sharing = true
        shareError = nil
        defer { sharing = false }
        let found: LinkedNight?
        do {
            found = try await fetch(nightId)
        } catch {
            shareError = "Couldn't make the link. Try again."
            return nil
        }
        // Deleted since the screen loaded: trying again wouldn't bring it back. Its owner is told
        // so; anyone else sees the same screen as any night they can't see.
        guard let fresh = found else {
            if case .loaded(let before) = state, before.isOwner(viewerId) {
                state = .deleted
            } else {
                state = .notAvailable
            }
            return nil
        }
        state = .loaded(fresh)
        let url = fresh.shareURL(viewerId: viewerId, blockedIds: blockedIds)
        if url == nil { shareError = "This night is private, so it can't be shared." }
        return url
    }

    /// Blocking the night's owner from its menu: the night is gone for them from here on.
    func ownerBlocked() { state = .notAvailable }
}

struct NightView: View {
    @StateObject private var model: NightViewModel
    private let viewerId: String?
    @State private var shareLink: IdentifiableStr?
    @Environment(\.dismiss) private var dismiss

    /// One message for every night that can't be shown. It must never say, or hint, why.
    static let notAvailableMessage = "This night isn't available. Ask your friend to tell you about it."
    /// Only ever shown to the night's owner.
    static let deletedMessage = "You deleted this night."
    /// The Try again button under it says what to do.
    static let failedMessage = "Couldn't load this night."

    init(nightId: String) {
        self.init(model: NightViewModel(nightId: nightId), viewerId: SupabaseAPI.shared.userId)
    }

    /// Tests and screenshots pass their own.
    init(model: @autoclosure @escaping () -> NightViewModel, viewerId: String?) {
        _model = StateObject(wrappedValue: model())
        self.viewerId = viewerId
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                content
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }.foregroundColor(Theme.accent)
                }
            }
        }
        .task { if model.state == .loading { await model.load() } }
        .sheet(item: $shareLink) { link in
            ShareSheet(items: [URL(string: link.value) ?? link.value])
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 50)
        case .loaded(let night):
            loaded(night)
        case .notAvailable:
            message(Self.notAvailableMessage)
        case .deleted:
            message(Self.deletedMessage)
        case .failed:
            VStack(spacing: Theme.spaceSM) {
                message(Self.failedMessage)
                TextLinkButton(title: "Try again") { Task { await model.load() } }
            }
        }
    }

    private func message(_ text: String) -> some View {
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: "moon.stars.fill").font(Theme.display).foregroundColor(Theme.border)
                .accessibilityHidden(true)
            Text(text)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.spaceXL)
    }

    private func loaded(_ night: LinkedNight) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceXL) {
            header(night)
            stops(night.stops)
            people(night.names(viewerId: viewerId))
            share(night)
        }
    }

    private func header(_ night: LinkedNight) -> some View {
        HStack(alignment: .top, spacing: Theme.spaceMD) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text(formatShareCardDate(night.date))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                Text(night.title)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            // Report or block. Nothing on your own night. No name passed: this screen shows first
            // names only, so the menu says "this account", not the @username.
            ModerationMenu(target: .night(id: night.id, ownerId: night.ownerId, ownerName: ""),
                           onBlocked: { model.ownerBlocked() })
        }
    }

    private func stops(_ stops: [LinkedNight.Stop]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel(label: "The stops")
            if stops.isEmpty {
                Text("No stops on this night.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .padding(.top, Theme.spaceSM)
            }
            ForEach(Array(stops.enumerated()), id: \.offset) { _, stop in
                NightStopRow(stop: stop)
            }
        }
    }

    @ViewBuilder private func people(_ names: [String]) -> some View {
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                FieldLabel(label: "Who was there")
                Text(names.joined(separator: ", "))
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func share(_ night: LinkedNight) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if let error = model.shareError {
                Text(error)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if night.shareURL(viewerId: viewerId, blockedIds: []) != nil {
                Text("Anyone with the link can see the title, date, stops, times, map and first names.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: model.sharing ? "Making the link…" : "Share link", disabled: model.sharing) {
                    Task {
                        let url = await model.makeShareURL(viewerId: viewerId,
                                                           blockedIds: SupabaseAPI.shared.blockedIds)
                        if let url { shareLink = IdentifiableStr(value: url.absoluteString) }
                    }
                }
            }
        }
    }
}

/// One stop: category icon, name, area, and the time on the trailing edge (under the name at the
/// accessibility text sizes, where a column beside it would squeeze the name).
/// A stop's name, and the star when it's the highlight. The star rides in the same text as the
/// name, so at the largest sizes it wraps after the name instead of taking width from it and
/// breaking a one-word name mid-word.
struct NightStopName: View {
    let name: String
    let highlight: Bool

    var body: some View {
        (Text(name).fontWeight(.semibold).foregroundColor(Theme.text)
            + (highlight
                ? Text("  ") + Text(Image(systemName: "star.fill")).font(Theme.caption)
                    .foregroundColor(Theme.accent).accessibilityLabel("Highlight")
                : Text("")))
            .font(Theme.body)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NightStopRow: View {
    let stop: LinkedNight.Stop
    @Environment(\.dynamicTypeSize) private var typeSize
    /// One width for every category icon, so the stop names line up. Grows with the text.
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 24

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.spaceMD) {
            Image(systemName: stop.category.icon)
                .font(Theme.body).foregroundColor(Theme.accent)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                NightStopName(name: stop.name, highlight: stop.highlight)
                PlaceMeta(area: stop.area, price: nil)
                if typeSize.isAccessibilitySize { time }
            }
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize { time }
        }
        .padding(.vertical, Theme.spaceMD)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var time: some View {
        if let minutes = stop.timeMinutes {
            Text(shortTime(minutes))
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize()
        }
    }
}
