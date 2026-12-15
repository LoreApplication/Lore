import SwiftUI
import UIKit
import LoreCore

/// A full-screen "memory" view of a single night: header + score, a photo
/// gallery, the night's timeline (read-only), and a share-card entry point.
/// Opened by tapping a night in Nights.
struct NightRecapView: View {
    let eveningId: String
    @ObservedObject var model: AppModel
    @Binding var isPresented: Bool

    @State private var photoURLs: [String] = []
    @State private var loadingPhotos = true
    @State private var showShareCard = false
    @State private var showEdit = false
    @State private var showCompare = false
    @State private var confirmLeave = false
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var deleteError: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Redraws "Compare with friends" when the copies cache changes (your nights finish loading).
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    /// The friend's night you left, if this one was your copy of it: offers the way back.
    @ObservedObject private var leftNights = LeftNightsStore.shared
    /// The night's tags from the server. `model.db.nightTags` only has tags added on this
    /// phone since launch, so a tagged night loaded from the server needs these.
    @State private var tagFetch: NightTagFetch = .idle
    /// "Everyone else shared this night. Make yours public?" on your private copy.
    @StateObject private var nudge: ShareNudgeModel
    /// Overlapping nights (flag off): friends' linked copies of this night. Nil keeps the page as today.
    @StateObject private var shared: SharedNightModel
    /// PR screenshots only: the shared night is already loaded (on a fake service) and the page is
    /// drawn as if the flag were on. Nil everywhere else.
    private let sharedPreview: Bool

    init(eveningId: String, model: AppModel, isPresented: Binding<Bool>,
         sharedPreview: SharedNightModel? = nil) {
        self.eveningId = eveningId
        self._model = ObservedObject(wrappedValue: model)
        self._isPresented = isPresented
        _nudge = StateObject(wrappedValue: ShareNudgeModel(nightId: eveningId))
        _shared = StateObject(wrappedValue: sharedPreview ?? SharedNightModel())
        self.sharedPreview = sharedPreview != nil
    }

    /// `LaunchFlags.overlappingNights`, or on for a screenshot preview.
    private var overlapOn: Bool { sharedPreview || LaunchFlags.overlappingNights }

    /// The original night to compare on: this one, or the friend's night it was ranked from.
    /// Only shown when someone else could have ranked it (it has tags, or it's a copy).
    private var compareSourceId: String? {
        compareSource(nightId: eveningId, rankedFrom: RankedCopies.source(of: eveningId),
                      tagFetch: tagFetch, localTags: model.db.nightTags[eveningId] ?? [])
    }

    private var ev: Evening? { model.db.evenings[eveningId] }

    /// The evening this night is about, so a New Year's Eve logged at 2 AM (dated Jan 1) still
    /// compares as "Our NYE, ranked".
    private var compareNightDate: String? {
        ev.map { nightOfDate($0.date, loggedAt: $0.loggedAt, calendar: .current) }
    }

    private var orderedStops: [Venue] {
        let venues = (ev?.stopIds ?? []).compactMap { model.db.items[$0] }
        return venues.sorted { nightTimelineKey($0.timeMinutes ?? 20 * 60) < nightTimelineKey($1.timeMinutes ?? 20 * 60) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { page in
                ScrollView {
                    if let ev = ev {
                        VStack(alignment: .leading, spacing: 20) {
                            header(ev)
                            if OverlapUI.showsSharedSection(shared.display, flag: overlapOn), let display = shared.display {
                                SharedNightSection(display: display, onLeave: OverlapUI.showsAutoLinkSetting(flag: overlapOn) ? {
                                    UIAccessibility.post(notification: .announcement, argument: AutoLinkNightsCopy.left)
                                    Task { await shared.leave(nightId: eveningId) }
                                } : nil)
                            }
                            SharedNightLeaveLine(model: shared)
                            if let line = nudge.message {
                                ShareNudgeCard(message: line, saving: nudge.saving, error: nudge.error,
                                               onMakePublic: { Task { await nudge.makePublic { id in
                                                   try await SupabaseAPI.shared.setNightPrivate(nightId: id, false)
                                               } } },
                                               onDismiss: { nudge.dismiss() })
                            }
                            if !photoURLs.isEmpty || loadingPhotos { gallery }
                            // Overlapping nights (flag off): when paths differ, the route with faces
                            // (friends' stops too); otherwise today's route.
                            if OverlapUI.showsSharedSection(shared.display, flag: overlapOn), let display = shared.display,
                               display.pathsDiffer {
                                SharedRouteList(display: display)
                            } else {
                                timeline
                            }
                            actions(ev)
                        }
                        .padding(18)
                        .padding(.bottom, 24)
                    } else {
                        Text("This night is no longer available.")
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                            .padding(40)
                    }
                }
                // The line goes in under the last button, which can be the bottom of the screen.
                .onChange(of: deleteError) { _, error in
                    guard error != nil else { return }
                    withAnimation { page.scrollTo(Self.deleteErrorID, anchor: .bottom) }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Night")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.textSecondary)
                        .disabled(deleting)
                }
            }
            .interactiveDismissDisabled(deleting)
            .question("Delete this night?", message: Self.deleteMessage, action: "Delete night",
                      isPresented: $confirmDelete, onConfirm: deleteNight)
            .leaveNight(RankedCopies.source(of: eveningId) ?? "", isPresented: $confirmLeave)
            .task { await loadPhotos() }
            // Again when the copies cache changes: on a new device it fills in after your nights load.
            .task(id: rankedCopies.version) {
                await nudge.load(sourceId: RankedCopies.source(of: eveningId), userId: SupabaseAPI.shared.userId,
                                 isPrivate: { await SupabaseAPI.shared.nightIsPrivate(nightId: $0) },
                                 compareRows: { try await SupabaseAPI.shared.compareNight(nightId: $0) })
            }
            .task {
                guard SupabaseAPI.isUUID(eveningId) else { return }
                tagFetch = await NightTagFetch.load(nightIds: [eveningId])
            }
            // Does nothing with the flag off.
            .task {
                guard !sharedPreview else { return }
                await shared.load(nightId: eveningId, meId: SupabaseAPI.shared.userId)
            }
            .sheet(isPresented: $showShareCard) {
                ShareCardEditor(nightId: eveningId, data: shareData, isPresented: $showShareCard)
            }
            .sheet(isPresented: $showCompare) {
                if let source = compareSourceId {
                    CompareView(sourceNightId: source, title: ev?.title ?? "",
                                dateLabel: formatDateLabel(ev?.date ?? ""), nightDate: compareNightDate,
                                isPresented: $showCompare)
                }
            }
            .sheet(isPresented: $showEdit) {
                EditNightView(eveningId: eveningId, model: model, isPresented: $showEdit)
            }
        }
    }

    // MARK: Header

    private func header(_ ev: Evening) -> some View {
        // At accessibility text sizes the pill goes under the name, which keeps the full width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.spaceMD))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(formatNightDate(ev.date).uppercased())
                    .font(Theme.caption).fontWeight(.bold).tracking(1.4)
                    .foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ev.title)
                    .font(Theme.score).fontWeight(.bold)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if withLine(ev.person) != nil {
                    (Text("with ").foregroundColor(Theme.textSecondary) +
                     Text(ev.person).foregroundColor(Theme.accent).fontWeight(.semibold))
                        .font(Theme.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ScorePill(Self.pill(ev.id, model: model))
        }
    }

    /// Loved / Fine / Meh until night scores unlock, as on the night's card in Nights.
    static func pill(_ nightId: String, model: AppModel) -> ScorePillContent {
        .night(score: model.eveningScores[nightId], bucket: model.db.eveningBucket[nightId],
               scoresVisible: model.nightScoresVisible)
    }

    /// The share card's number: none until night scores unlock, as when sharing from Nights.
    static func shareScore(_ nightId: String, model: AppModel) -> Double? {
        model.nightScoresVisible ? model.eveningScores[nightId] : nil
    }

    // MARK: Photo gallery

    private var gallery: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if loadingPhotos && photoURLs.isEmpty {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 14).fill(Theme.surface)
                            .frame(width: 190, height: 220)
                            .overlay(ProgressView())
                    }
                } else {
                    ForEach(photoURLs, id: \.self) { url in
                        AsyncImage(url: URL(string: url)) { phase in
                            if let img = phase.image { img.resizable().scaledToFill() }
                            else { Theme.surface }
                        }
                        .frame(width: 190, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
    }

    // MARK: Timeline (read-only)

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 0) {
            FieldLabel(label: "The night")
                .padding(.bottom, 8)
            if orderedStops.isEmpty {
                Text("No stops on this night.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            } else {
                ForEach(Array(orderedStops.enumerated()), id: \.element.id) { pos, v in
                    RecapStopRow(
                        venue: v,
                        isFirst: pos == 0,
                        isLast: pos == orderedStops.count - 1,
                        highlight: model.db.highlights.contains(v.id)
                    )
                }
            }
        }
    }

    // MARK: Actions

    private func actions(_ ev: Evening) -> some View {
        VStack(spacing: 10) {
            PrimaryButton(title: "Share this night") { showShareCard = true }
            if compareSourceId != nil {
                TextLinkButton(title: compareNightDate.map(isNewYearsEve) == true ? ourNYETitle : "Compare with friends") {
                    showCompare = true
                }
            }
            TextLinkButton(title: "Edit night") { showEdit = true }
            // Your copy of a friend's night: take yourself off theirs. Yours stays.
            if RankedCopies.source(of: eveningId) != nil {
                quietButton("Leave your friend's night") { confirmLeave = true }
            } else if let left = leftNights.nights.left(copy: eveningId) {
                LeftNightLine(text: "You left your friend's night.", night: left)
            }
            quietButton(deleting ? "Deleting…" : "Delete night") { confirmDelete = true }
            if let deleteError {
                Text(deleteError)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(Self.deleteErrorID)
            }
        }
        .disabled(deleting)
        .padding(.top, 4)
    }

    /// A way out, kept quieter than Share and Edit.
    private func quietButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .minTapTarget()
        }
    }

    static let deleteMessage = "Its stops, photos, tags, likes and comments go too, for good. Friends who ranked it keep their own night."
    private static let deleteErrorID = "deleteError"

    private func deleteNight() {
        guard !deleting else { return }
        deleting = true
        deleteError = nil
        Task { @MainActor in
            deleteError = await model.deleteNight(eveningId)
            deleting = false
            if deleteError == nil { isPresented = false }
        }
    }

    // MARK: Share data

    private var shareData: ShareCardData {
        ShareCardData(
            title: ev?.title ?? "", person: ev?.person ?? "",
            score: Self.shareScore(eveningId, model: model),
            dateLabel: formatShareCardDate(ev?.date ?? ""),
            venues: orderedStops.map { (name: $0.name, category: $0.category) },
            photoURLs: photoURLs
        )
    }

    private func loadPhotos() async {
        loadingPhotos = true
        photoURLs = (try? await SupabaseAPI.shared.fetchNightPhotos(nightId: eveningId)) ?? []
        loadingPhotos = false
    }
}

// MARK: - One read-only timeline row

/// Internal, not private, so tests can measure it.
struct RecapStopRow: View {
    let venue: Venue
    let isFirst: Bool
    let isLast: Bool
    let highlight: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Vertical rail with a node
            VStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : Theme.border)
                    .frame(width: 2, height: 14)
                Circle()
                    .fill(highlight ? Theme.fine.opacity(0.28) : Theme.accentWash)
                    .frame(width: 30, height: 30)
                    .overlay(
                        Image(systemName: venue.category.icon)
                            .font(.system(size: 12))
                            .foregroundColor(highlight ? Theme.fine : Theme.accent)
                    )
                Rectangle()
                    .fill(isLast ? Color.clear : Theme.border)
                    .frame(width: 2)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 30)

            VStack(alignment: .leading, spacing: 5) {
                if typeSize.isAccessibilitySize {
                    // Every part on its own line, so the name keeps the card's full width.
                    VStack(alignment: .leading, spacing: 5) {
                        name
                        if let st = venue.subtype { kind(st) }
                        if highlight { star }
                        time
                    }
                } else {
                    // One line when the whole name fits. If not, the kind of place moves under the
                    // name, which wraps rather than being cut ("Smalls Jazz Cl…").
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            name
                            if let st = venue.subtype { kind("· \(st)") }
                            if highlight { star }
                            Spacer(minLength: 4)
                            time
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                name
                                if highlight { star }
                                Spacer(minLength: 4)
                                time
                            }
                            if let st = venue.subtype { kind(st) }
                        }
                    }
                }
                if venue.area != nil || venue.price != nil {
                    PlaceMeta(area: venue.area, price: venue.price, compact: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Theme.surface)
            .cornerRadius(12)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1))
            .padding(.bottom, isLast ? 0 : 10)
        }
    }

    /// The place's name and its map pin, opening Maps.
    private var name: some View {
        Link(destination: mapsURL(venue.name)) {
            HStack(spacing: 4) {
                Text(venue.name)
                    .font(Theme.body).fontWeight(.semibold)
                    .foregroundColor(Theme.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "mappin.and.ellipse")
                    .font(Theme.caption)
                    .foregroundColor(Theme.accent)
            }
        }
    }

    private func kind(_ text: String) -> some View {
        Text(text).font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var star: some View {
        Image(systemName: "star.fill").font(Theme.caption).foregroundColor(Theme.fine)
    }

    @ViewBuilder private var time: some View {
        if let t = venue.timeMinutes {
            Text(timeLabel(t))
                .font(.system(.caption, design: .serif, weight: .semibold))
                .fixedSize()
                .foregroundColor(Theme.accent)
                .monospacedDigit()
        }
    }

    private func timeLabel(_ minutes: Int) -> String {
        let h24 = (minutes / 60) % 24
        let m = minutes % 60
        let ampm = h24 < 12 ? "AM" : "PM"
        var h12 = h24 % 12
        if h12 == 0 { h12 = 12 }
        return String(format: "%d:%02d %@", h12, m, ampm)
    }
}

// MARK: - Make yours public? (private copy nudge)

// "Everyone else shared this night. Make yours public?" A gentle prompt on your own private
// copy of a night a friend tagged you in, once at least one other tagged friend shared theirs.
// "Not now" is remembered per night and per user. Product decision, Dec 10.

/// Where "Not now" is remembered. `UserDefaults.standard` in the app; tests pass their own suite.
struct ShareNudgeStore {
    private static let key = "lore.shareNudgeDismissed"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var dismissals: ShareNudgeDismissals {
        ShareNudgeDismissals(keys: Set(defaults.stringArray(forKey: Self.key) ?? []))
    }

    func isDismissed(userId: String, nightId: String) -> Bool {
        dismissals.isDismissed(userId: userId, nightId: nightId)
    }

    func dismiss(userId: String, nightId: String) {
        var d = dismissals
        d.dismiss(userId: userId, nightId: nightId)
        defaults.set(Array(d.keys).sorted(), forKey: Self.key)
    }
}

/// Decides whether the prompt shows, and runs its two buttons. The server calls are passed in,
/// so tests run offline.
@MainActor
final class ShareNudgeModel: ObservableObject {
    /// The line to show, or nil for no prompt.
    @Published private(set) var message: String? = nil
    @Published private(set) var saving = false
    @Published private(set) var error: String? = nil

    /// Your copy (the night on screen).
    let nightId: String
    let store: ShareNudgeStore
    /// Who "Not now" is remembered for: the account `load` ran as.
    private(set) var userId: String? = nil

    init(nightId: String, store: ShareNudgeStore = ShareNudgeStore()) {
        self.nightId = nightId
        self.store = store
    }

    /// Checks, in order: this night is a copy (`sourceId`, the friend's night it was ranked
    /// from), signed in, not dismissed, private, then who else shared. Any failure means no prompt.
    func load(sourceId: String?, userId: String?,
              isPrivate: (String) async -> Bool?,
              compareRows: (String) async throws -> [SBCompareRow]) async {
        self.userId = userId
        guard let sourceId, sourceId.lowercased() != nightId.lowercased(),
              let userId, !store.isDismissed(userId: userId, nightId: nightId),
              await isPrivate(nightId) == true,
              let rows = try? await compareRows(sourceId) else {
            message = nil
            return
        }
        let counts = shareNudgeCounts(in: rows, me: userId)
        message = shareNudgeMessage(myCopyIsPrivate: true,
                                    dismissed: store.isDismissed(userId: userId, nightId: nightId),
                                    othersShared: counts.othersShared, othersPrivate: counts.othersPrivate)
    }

    /// "Not now": hides it here and on every later visit to this night, for this account.
    func dismiss() {
        if let userId { store.dismiss(userId: userId, nightId: nightId) }
        message = nil
        error = nil
    }

    /// "Make it public": on success the prompt goes away; on failure it stays with a short reason.
    func makePublic(_ setPublic: (String) async throws -> Void) async {
        guard !saving else { return }
        saving = true
        error = nil
        do {
            try await setPublic(nightId)
            message = nil
        } catch {
            self.error = "Couldn't make it public. Try again."
        }
        saving = false
    }
}

/// The prompt itself: one warm line and two buttons.
struct ShareNudgeCard: View {
    let message: String
    var saving: Bool = false
    var error: String? = nil
    let onMakePublic: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text(message)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceLG) { buttons }
                VStack(alignment: .leading, spacing: Theme.spaceSM) { buttons }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onMakePublic) {
            Text(shareNudgeAction)
                .font(Theme.body).fontWeight(.semibold)
                .foregroundColor(Theme.accent)
        }
        .disabled(saving)
        Button(action: onDismiss) {
            Text(shareNudgeDismiss)
                .font(Theme.body)
                .foregroundColor(Theme.textSecondary)
        }
        .disabled(saving)
    }
}
