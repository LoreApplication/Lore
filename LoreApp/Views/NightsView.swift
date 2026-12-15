import SwiftUI
import LoreCore

struct NightsView: View {
    @ObservedObject var model: AppModel
    /// "Log last night →" on the empty state: the add flow, dated yesterday.
    var onLogLastNight: () -> Void = {}
    /// "Add past nights", shown while there are no nights.
    var onAddPastNights: () -> Void = {}
    @State private var editingId: String? = nil
    @ObservedObject private var uploads = StopPhotoUploads.shared
    /// Every saved photo of each night (night-level and stop photos), by night id.
    @State private var photosByNight: [String: [String]] = [:]
    @State private var recapId: String? = nil
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false
    @State private var tagFetch: NightTagFetch = .idle
    @State private var rerankId: String? = nil
    @State private var showSearch = false
    @State private var showWeekRecap = false
    /// The week closed this session, so the card hides without waiting on UserDefaults.
    @State private var closedWeek: String? = nil

    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    /// Only nights with uuid ids can have tags in `night_tags`.
    private var serverNightIds: [String] { rows.map(\.id).filter(SupabaseAPI.isUUID) }

    private func taggedFriends(_ ev: Evening) -> [SBFriend] {
        tagFetch.friends(on: ev.id, local: model.db.nightTags[ev.id] ?? [])
    }

    /// Reload photos when a night is added or removed, or an upload lands.
    private var photoReloadKey: String {
        "\(uploads.landed)|" + rows.map { $0.id }.joined(separator: ",")
    }

    var body: some View {
        let showScores = model.nightScoresVisible
        let scores = model.eveningScores
        let weekRecap = model.lastWeekRecap()
        // Lazy: a card is built only as it scrolls into view. With every card built at once, 60
        // nights made 924 accessibility elements and a 20 s VoiceOver read (#230 sim tests).
        LazyVStack(spacing: 10) {
            if let recap = weekRecap, closedWeek != recap.weekStart, !WeeklyRecapStore.isDismissed(recap.weekStart) {
                WeeklyRecapBanner(recap: recap,
                                  onOpen: { showWeekRecap = true },
                                  onDismiss: {
                                      WeeklyRecapStore.dismiss(recap.weekStart)
                                      closedWeek = recap.weekStart
                                  })
                .sheet(isPresented: $showWeekRecap) {
                    WeeklyRecapView(recap: recap, streak: model.recapStreak(for: recap), isPresented: $showWeekRecap)
                }
            }
            if nightsShowsFirstRun(nightCount: rows.count) {
                // No "0 NIGHTS" and no unlock hint until there's a night (design/v3 First5Nights).
                NightsFirstRun(onLogLastNight: onLogLastNight, onAddPastNights: onAddPastNights)
            } else {
                SectionLabel(n: rows.count, unit: "nights", singular: "night")
                if !showScores {
                    ScoreUnlockHint(remaining: model.nightsToUnlockScores, unit: "nights")
                }
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, ev in
                NightCard(ev: ev, rank: i + 1, score: scores[ev.id],
                          db: model.db, fresh: model.justAdded == ev.id,
                          bucket: model.db.eveningBucket[ev.id], showScore: showScores,
                          photoURLs: photosByNight[ev.id] ?? [],
                          tagged: taggedFriends(ev),
                          onShare: { prepareShare(ev) },
                          onEdit: { editingId = ev.id })
                    .contentShape(Rectangle())
                    .onTapGesture { recapId = ev.id }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the night's recap")
                    .contextMenu {
                        if model.rerankEnabled {
                            Button { rerankId = ev.id } label: {
                                Label("Re-rank", systemImage: "arrow.up.arrow.down")
                            }
                        }
                        Button { editingId = ev.id } label: { Label("Edit", systemImage: "pencil") }
                        Button { prepareShare(ev) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                    }
                StopPhotoRetryBanner(nightId: ev.id)
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, 90)
        .task(id: photoReloadKey) { await loadPhotos() }
        .task(id: serverNightIds) {
            guard !serverNightIds.isEmpty else { return }
            tagFetch = await NightTagFetch.load(nightIds: serverNightIds)
        }
        .overlay {
            if preparingShare {
                ProgressView().padding(20).background(.ultraThinMaterial).cornerRadius(14)
            }
        }
        .sheet(item: Binding(
            get: { editingId.map { IdentifiableString(value: $0) } },
            set: { editingId = $0?.value }
        )) { item in
            EditNightView(eveningId: item.value, model: model,
                          isPresented: Binding(
                            get: { editingId != nil },
                            set: { if !$0 { editingId = nil } }
                          ))
        }
        .sheet(isPresented: $showShareCard) {
            if let data = shareData {
                ShareCardEditor(nightId: shareNightId, data: data, isPresented: $showShareCard)
            }
        }
        .sheet(item: Binding(
            get: { recapId.map { IdentifiableString(value: $0) } },
            set: { recapId = $0?.value }
        )) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(
                             get: { recapId != nil },
                             set: { if !$0 { recapId = nil } }
                           ))
        }
        .sheet(item: Binding(
            get: { rerankId.map { IdentifiableString(value: $0) } },
            set: { rerankId = $0?.value }
        )) { item in
            RerankView(target: .night(item.value), model: model,
                       isPresented: Binding(
                        get: { rerankId != nil },
                        set: { if !$0 { rerankId = nil } }
                       ))
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: { showSearch = true }) {
                    Image(systemName: "magnifyingglass").foregroundColor(Theme.accent)
                }
                .accessibilityLabel("Search nights")
            }
        }
        .sheet(isPresented: $showSearch) {
            SearchView(model: model, isPresented: $showSearch)
        }
        // A tagged friend's profile, opened from a night here or from Edit night, shows
        // their nights with numbers once your own scores unlock, like the feed does.
        .environment(\.nightScoresVisible, showScores)
    }

    @State private var shareNightId: String? = nil

    private func prepareShare(_ ev: Evening) {
        preparingShare = true
        shareNightId = ev.id
        // The card's stops, in order. A photo's stop is its index in this list.
        let stops = ev.stopIds.compactMap { sid -> (id: String, venue: Venue)? in
            guard let v = model.db.items[sid] else { return nil }
            return (sid, v)
        }
        let venues = stops.map { (name: $0.venue.name, category: $0.venue.category) }
        Task {
            // Asks for night_photos(url,stop_id) and falls back to night_photos(url) while stop_id
            // is missing; then every photo comes back as a night photo with no stop.
            let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true)
            // Each stop's photos in stop order, then the night's other photos.
            var urls: [String] = []
            var photoStops: [String: Int] = [:]
            for (i, stop) in stops.enumerated() {
                for url in index.byStop[stop.id] ?? [] where photoStops[url] == nil {
                    urls.append(url)
                    photoStops[url] = i
                }
            }
            urls += (index.unattached[ev.id] ?? []).filter { photoStops[$0] == nil }
            shareData = ShareCardData(
                title: ev.title, person: ev.person,
                // Hidden until night scores unlock; a nil score hides the number on the card.
                score: model.nightScoresVisible ? model.eveningScores[ev.id] : nil,
                dateLabel: formatShareCardDate(ev.date),
                venues: venues, photoURLs: urls, photoStops: photoStops,
                bandLabel: model.db.eveningBucket[ev.id].map { band(for: $0).label }
            )
            preparingShare = false
            showShareCard = true
        }
    }

    @MainActor
    private func loadPhotos() async {
        let index = await SupabaseAPI.shared.photoIndex(for: rows, db: model.db, perStop: false)
        // A newer load replaced this one; its half-finished index would blank the strips.
        guard !Task.isCancelled else { return }
        photosByNight = index.byNight
    }
}

/// Nights with no nights: the empty state, one example night where their #1 will go,
/// and "Log last night →".
private struct NightsFirstRun: View {
    let onLogLastNight: () -> Void
    let onAddPastNights: () -> Void

    var body: some View {
        VStack(spacing: Theme.spaceXL) {
            VStack(spacing: Theme.spaceSM) {
                Image(systemName: "heart").font(Theme.display).foregroundColor(Theme.border)
                    .accessibilityHidden(true)
                Text("No nights yet. Log last night and it starts your rankings.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, Theme.spaceXL)

            exampleNight

            VStack(spacing: Theme.spaceSM) {
                PrimaryButton(title: "Log last night →", action: onLogLastNight)
                TextLinkButton(title: ImportSourcesView.title, action: onAddPastNights)
            }
        }
    }

    @ViewBuilder private var exampleNight: some View {
        let db = FirstRunExamples.nightDatabase
        if let id = db.eveningRank.first, let ev = db.evenings[id] {
            VStack(spacing: Theme.spaceSM) {
                // Scores are always hidden with no nights, so the pill shows the band label.
                // The score is only there so the pill draws that label instead of "—".
                NightCard(ev: ev, rank: 1, score: 0, db: db, fresh: false,
                          bucket: db.eveningBucket[id], showScore: false)
                (Text(FirstRunExamples.label).fontWeight(.semibold) +
                 Text(" — your #1 will sit right here."))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

private struct IdentifiableString: Identifiable {
    let value: String
    var id: String { value }
}

struct NightCard: View {
    let ev: Evening
    let rank: Int
    let score: Double?
    let db: AppDatabase
    let fresh: Bool
    var bucket: Bucket? = nil
    /// False until night scores unlock: the pill shows Loved / Fine / Meh instead of a number.
    var showScore: Bool = true
    var photoURLs: [String] = []
    /// Lore accounts tagged on this night or one of its stops.
    var tagged: [SBFriend] = []
    /// Share and edit buttons, shown above the score pill when set.
    var onShare: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// "with Sam · Dec 5". The date moves to its own line, without the dot, when both don't fit.
    private var dateLine: some View {
        let with = withLine(ev.person)
        let date = formatNightDate(ev.date)
        var segments = [Text(date).foregroundColor(Theme.textSecondary)]
        if with != nil {
            segments.insert(Text("with ").foregroundColor(Theme.textSecondary) +
                            Text(ev.person).foregroundColor(Theme.accent).fontWeight(.semibold), at: 0)
        }
        return ChoiceCardView.MetaLine(segments: segments,
                                       spokenLabel: [with, date].compactMap { $0 }.joined(separator: ", "))
            .font(Theme.caption)
    }

    var body: some View {
        // At accessibility sizes the row stacks (rank, then the title at full width, then the
        // pill), so the title isn't squeezed to one word per line between the rank and the pill.
        let layout = nightCardStacks(at: dynamicTypeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            NightRankColumn(rank: rank)

            VStack(alignment: .leading, spacing: 2) {
                // Wraps instead of truncating: at accessibility sizes the stacked card offered the
                // title one line, which cut a title like "Jazz at midnight, pizza at 3" to "Jazz at midni…".
                Text(ev.title)
                    .font(Theme.title)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                dateLine
                if !tagged.isEmpty {
                    TaggedFriendsRow(friends: tagged).padding(.top, 4)
                }
                FlowChips(stopIds: ev.stopIds, db: db).padding(.top, 6)
                if !photoURLs.isEmpty {
                    PhotoStrip(urls: photoURLs, size: 56).padding(.top, 8)
                }
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 8) {
                // The buttons sit in their own row above the pill, so neither covers the other.
                if onShare != nil || onEdit != nil {
                    HStack(spacing: 6) {
                        if let onShare {
                            Button(action: onShare) {
                                NightCardIcon(systemName: "square.and.arrow.up")
                                    .foregroundColor(Theme.accent)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.accentWash)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Share night")
                        }
                        if let onEdit {
                            Button(action: onEdit) {
                                NightCardIcon(systemName: "pencil")
                                    .foregroundColor(Theme.textSecondary)
                                    .frame(width: 30, height: 30)
                                    .background(Theme.background)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit night")
                        }
                    }
                }
                ScorePill(ScorePillContent.night(score: score, bucket: bucket, scoresVisible: showScore))
            }
        }
        .padding(Theme.spaceMD)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(fresh ? Theme.accent : Theme.border, lineWidth: fresh ? 2 : 1))
    }
}

/// The share or edit icon on a night card. Its circle has a fixed size (30pt), so the icon stops
/// growing with the text before it spills out (see `StepHeaderIcon`).
struct NightCardIcon: View {
    let systemName: String
    var body: some View {
        StepHeaderIcon(systemName: systemName).font(Theme.caption).fontWeight(.semibold)
    }
}

/// A night card is a row (rank | title | pill) at standard text sizes and a column at
/// accessibility sizes, where the row left the title a few characters wide.
func nightCardStacks(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// The rank at the left of a night card: a trophy for #1 to #3, then "#4", "#12", "#105".
/// The column is always as wide as "#105" in the current text size, so every card's title
/// starts at the same x whatever its rank shows. A hidden "#105" sets that width, so it scales
/// with Dynamic Type exactly as the visible label does. Digits are monospaced, so every 3-digit
/// rank is the same width; a 4-digit rank widens its own column rather than truncating.
/// When the card stacks at accessibility sizes the column sits above the title, leading, and
/// its reserved width doesn't show.
struct NightRankColumn: View {
    let rank: Int

    /// The widest rank the column is sized for.
    static let widestLabel = "#105"

    /// Rose for every trophy. It was accent, secondary ink, then `border` for third place,
    /// which is a hairline color (about 1.3:1 on a card) and left the #3 trophy nearly
    /// invisible. The three were a fade, not gold, silver and bronze, so they now match the
    /// #1 trophy (4.8:1 light, 9.2:1 dark on `surface`). The trophy already says "top three";
    /// the order of the list says which.
    static func trophyColor(rank: Int) -> Color? {
        (1...3).contains(rank) ? Theme.accent : nil
    }

    var body: some View {
        ZStack(alignment: .leading) {
            label(Self.widestLabel).hidden().accessibilityHidden(true)
            if let color = Self.trophyColor(rank: rank) {
                Image(systemName: "trophy.fill")
                    .foregroundColor(color)
                    .font(Theme.body)
                    .accessibilityLabel("Rank \(rank)")
            } else {
                label("#\(rank)")
            }
        }
    }

    /// Never truncated: a rank label keeps its full width on one line.
    private func label(_ text: String) -> some View {
        Text(text)
            .font(Theme.body).fontWeight(.semibold)
            .monospacedDigit()
            .foregroundColor(Theme.textSecondary)
            .lineLimit(1)
            .fixedSize()
    }
}

struct FlowChips: View {
    let stopIds: [String]
    let db: AppDatabase
    var body: some View {
        WrapHStack(spacing: 5) {
            ForEach(stopIds, id: \.self) { sid in
                if let v = db.items[sid] {
                    Chip(name: keepingNumbersWithLabels(v.name), icon: v.category.icon,
                         highlight: db.highlights.contains(sid))
                }
            }
        }
    }
}
