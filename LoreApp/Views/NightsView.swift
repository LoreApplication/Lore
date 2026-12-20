import SwiftUI
import LoreCore

/// The Nights tab on Profile: every night but the #1 (the hero above shows that one), under a
/// line with the sort and search. Profile loads the photos and like counts and passes them in,
/// since the hero needs the #1 night's photos too.
struct NightsView: View {
    @ObservedObject var model: AppModel
    /// Every saved photo of each night (night-level and stop photos), by night id.
    var photosByNight: [String: [String]] = [:]
    /// "Set as cover" in each night's photo pager, by night id. Only your own nights get one.
    var coverControls: [String: NightCoverControl] = [:]
    /// Likes and comments by night id (lowercased).
    var social: [String: NightSocialCounts] = [:]
    /// False on screenshot screens, whose made-up dates would bring up last week's recap.
    var showsWeekRecap: Bool = true
    /// The simplified Profile (round 3): "Your nights" with "Best first ▾", then one row per
    /// night (rank, cover, title, one meta line, score). Share, Edit and Re-rank are on a long
    /// press; a tap opens the night.
    var simple: Bool = false
    /// Profile v2 (`LaunchFlags.profileV2`): every night newest first, the #1 included (there is
    /// no hero above), with no sort line. Off, the list is as before.
    var timeline: Bool = false
    @State private var editingId: String? = nil
    @State private var recapId: String? = nil
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false
    @State private var tagFetch: NightTagFetch = .idle
    /// The server's tags have been asked for (whatever came back), so an untagged night's "Who
    /// was there?" row (E1) doesn't flash on a tagged night while they load.
    @State private var tagsChecked = false
    /// E1: "Who was there?" opened from an untagged night's row.
    @State private var addPeopleId: String? = nil
    @State private var rerankId: String? = nil
    @State private var showSearch = false
    @State private var showWeekRecap = false
    @State private var order: ProfileNightsOrder = .best
    /// The week closed this session, so the card hides without waiting on UserDefaults.
    @State private var closedWeek: String? = nil
    /// Which of your nights are private: "Try this night" shows only on public ones.
    @ObservedObject private var ownVisibility = OwnNightVisibility.shared

    /// Every ranked night, best first (the #1 included).
    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    /// A night in the list, with its place in the ranking.
    private struct Listed: Identifiable {
        let rank: Int
        let ev: Evening
        var id: String { ev.id }
    }

    /// The list under the hero, in the chosen order.
    private var listed: [Listed] {
        var rankOf: [String: Int] = [:]
        for (i, id) in model.db.eveningRank.enumerated() where rankOf[id] == nil { rankOf[id] = i + 1 }
        let dates = model.db.evenings.mapValues(\.date)
        let ids = timeline
            ? profileTimelineNightIds(rankedIds: model.db.eveningRank, dates: dates)
            : profileListNightIds(rankedIds: model.db.eveningRank, dates: dates, order: order)
        return ids
            .compactMap { id in model.db.evenings[id].map { Listed(rank: rankOf[id] ?? 0, ev: $0) } }
    }

    /// Only nights with uuid ids can have tags in `night_tags`.
    private var serverNightIds: [String] { rows.map(\.id).filter(SupabaseAPI.isUUID) }

    private func taggedFriends(_ ev: Evening) -> [SBFriend] {
        tagFetch.friends(on: ev.id, local: model.db.nightTags[ev.id] ?? [])
    }

    var body: some View {
        let showScores = model.nightScoresVisible
        let scores = model.eveningScores
        let weekRecap = showsWeekRecap ? model.lastWeekRecap() : nil
        // Lazy: a card is built only as it scrolls into view. With every card built at once, 60
        // nights made 924 accessibility elements and a 20 s VoiceOver read (#230 sim tests).
        LazyVStack(alignment: .leading, spacing: Theme.spaceMD) {
            if let recap = weekRecap, closedWeek != recap.weekStart, !WeeklyRecapStore.isDismissed(recap.weekStart) {
                // One streak for the card, the sheet and its share image (nights out only, as on
                // the reveal).
                let streak = model.recapStreak(for: recap)
                WeeklyRecapBanner(recap: recap, streak: streak,
                                  onOpen: { showWeekRecap = true },
                                  onDismiss: {
                                      WeeklyRecapStore.dismiss(recap.weekStart)
                                      closedWeek = recap.weekStart
                                  })
                .sheet(isPresented: $showWeekRecap) {
                    WeeklyRecapView(recap: recap, streak: streak, isPresented: $showWeekRecap)
                }
            }
            if simple {
                SimpleSectionHeading(title: "Your nights", count: rows.count) {
                    NightsSortMenu(order: $order, onSearch: { showSearch = true })
                }
            } else if !timeline, let meta = profileListMeta(nightCount: rows.count) {
                NightsListMeta(text: meta, order: $order, onSearch: { showSearch = true })
            }
            if !showScores && !rows.isEmpty {
                ScoreUnlockHint(remaining: model.nightsToUnlockScores, unit: "nights")
                    .padding(.bottom, Theme.spaceXS)
            }
            if simple {
                simpleRows(showScores: showScores, scores: scores)
            } else {
            ForEach(listed) { item in
                nightCard(item, showScores: showScores, scores: scores)
                StopPhotoRetryBanner(nightId: item.ev.id)
            }
            }
        }
        .padding(.horizontal, simple ? Theme.pageEdge : Theme.spaceLG)
        .padding(.top, Theme.spaceSM).padding(.bottom, simple ? 0 : 90)
        .riseInScope("nights")
        .task(id: serverNightIds) {
            // The simplified list shows no tags (Profile loads them for Your people).
            guard !serverNightIds.isEmpty, !simple else { tagsChecked = true; return }
            tagFetch = await NightTagFetch.load(nightIds: serverNightIds)
            tagsChecked = true
        }
        .task(id: serverNightIds) {
            guard simple, !serverNightIds.isEmpty else { return }
            await ownVisibility.load(serverNightIds)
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
                ShareCardEditor(nightId: shareNightId, data: data, isPresented: $showShareCard,
                                cover: shareCover)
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
        .sheet(item: Binding(
            get: { addPeopleId.map { IdentifiableString(value: $0) } },
            set: { addPeopleId = $0?.value }
        )) { item in
            WhoWasThereSheet(model: model, nightId: item.value,
                             isPresented: Binding(get: { addPeopleId != nil }, set: { if !$0 { addPeopleId = nil } }))
        }
        .sheet(isPresented: $showSearch) {
            SearchView(model: model, isPresented: $showSearch)
        }
        // A tagged friend's profile, opened from a night here or from Edit night, shows
        // their nights with numbers once your own scores unlock, like the feed does.
        .environment(\.nightScoresVisible, showScores)
    }

    @State private var shareNightId: String? = nil
    /// Saves the share card's Main as this night's cover.
    @State private var shareCover: NightCoverControl? = nil
    @State private var shareRequest = LatestRequest<String>()

    /// One night's card: a tap opens its recap (a light tap, the mockup's "open"), and it dips
    /// under a finger. Its own function, so the list's body stays quick to type-check.
    private func nightCard(_ item: Listed, showScores: Bool, scores: [String: Double]) -> some View {
        let ev = item.ev
        let counts = social[ev.id.lowercased()]
        return NightCard(ev: ev, rank: item.rank, score: scores[ev.id],
                         db: model.db, fresh: model.justAdded == ev.id,
                         bucket: model.db.eveningBucket[ev.id], showScore: showScores,
                         photoURLs: photosByNight[ev.id] ?? [],
                         cover: coverControls[ev.id],
                         tagged: taggedFriends(ev),
                         onShare: { prepareShare(ev) },
                         onEdit: { editingId = ev.id },
                         onRerank: model.rerankEnabled ? { rerankId = ev.id } : nil,
                         likes: counts?.likes ?? 0, comments: counts?.comments ?? 0,
                         onAddPeople: asksWhoWasThere(ev) ? { addPeopleId = ev.id } : nil)
            // Layout spruce-up 2: 6 pt from the screen's edge.
            .spruceCardBleed(containerEdge: Theme.spaceLG)
            .contentShape(Rectangle())
            .onTapGesture {
                FaceliftHaptics.play(.open)
                recapId = ev.id
            }
            .pressDip()
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the night's recap")
            .id(ProfileScrollID.night(ev.id))
            // The cards on screen when Nights opens rise in together.
            .riseIn(0, scope: "nights")
    }

    /// The simplified list's rows, with Share, Edit and Re-rank on a long press. Lazy like the
    /// card list: a plain VStack here built all 60 rows of a long history at once (#230).
    @ViewBuilder
    private func simpleRows(showScores: Bool, scores: [String: Double]) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(listed) { item in
                let ev = item.ev
                SimpleNightRow(rank: item.rank, coverURL: photosByNight[ev.id]?.first, title: ev.title,
                               meta: nightRowMeta(person: ev.person, date: ev.date),
                               score: simpleRowScore(scores[ev.id], scoresVisible: showScores,
                                                     bandLabel: model.db.eveningBucket[ev.id].map { band(for: $0).label }),
                               fresh: model.justAdded == ev.id,
                               widestRank: model.db.eveningRank.count)
                    .onTapGesture { recapId = ev.id }
                    // Dips under a finger like the cards do (it never completes, so the tap and
                    // the long-press menu below still win).
                    .pressDip()
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Opens the night's recap")
                    .contextMenu {
                        if let route = tryRouteIfOffered(ev) {
                            Button { TryThisNightSharer.present(route) } label: {
                                Label(TryThisNight.title, systemImage: "paperplane")
                            }
                        }
                        Button { prepareShare(ev) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        Button { editingId = ev.id } label: { Label("Edit night", systemImage: "pencil") }
                        if model.rerankEnabled {
                            Button { rerankId = ev.id } label: { Label("Re-rank", systemImage: "arrow.up.arrow.down") }
                        }
                    }
                    .accessibilityActions {
                        if let route = tryRouteIfOffered(ev) {
                            Button(TryThisNight.title) { TryThisNightSharer.present(route) }
                        }
                    }
                    .accessibilityAction(named: "Share") { prepareShare(ev) }
                    .accessibilityAction(named: "Edit night") { editingId = ev.id }
                    .id(ProfileScrollID.night(ev.id))
                    // The rows on screen when Nights opens rise in together, like the cards.
                    .riseIn(0, scope: "nights")
                StopPhotoRetryBanner(nightId: ev.id)
            }
        }
    }

    /// E1: your night with nobody on it gets the quiet "Who was there?" row. A night not on the
    /// server has only the phone's tags, so it never waits for the fetch.
    private func asksWhoWasThere(_ ev: Evening) -> Bool {
        UntaggedNight.showsAddPeopleRow(ev, tagged: taggedFriends(ev),
                                        tagsKnown: tagsChecked || !SupabaseAPI.isUUID(ev.id))
    }

    /// "Try this night" on a night of yours: only a saved, public night with stops.
    private func tryRouteIfOffered(_ ev: Evening) -> TryThisNightRoute? {
        guard let route = tryRoute(evening: ev, db: model.db),
              TryThisNight.isOffered(isServerNight: true, stopCount: route.stops.count, isOwnNight: true,
                                     ownNightIsPrivate: ownVisibility.isPrivate(ev.id)) else { return nil }
        return route
    }

    private func prepareShare(_ ev: Evening) {
        // Share on another night before this one's photos come back: only the last tap opens
        // the editor, and its night id always goes with its own data (`LatestRequest`).
        let ticket = shareRequest.begin(ev.id)
        preparingShare = true
        Task {
            // This night's chosen cover, asked for here so Share doesn't depend on Profile having
            // loaded covers first. If it can't be asked (offline), the store keeps what it knew:
            // this session's, or what the phone kept from the last launch.
            await NightCoverStore.shared.load(nightIds: [ev.id])
            // Asks for night_photos(url,stop_id) and falls back to night_photos(url) while stop_id
            // is missing; then every photo comes back as a night photo with no stop.
            let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true,
                                                            covers: true)
            // Nothing is awaited from here on. Only the latest Share tap goes on (`LatestRequest`),
            // and its night id, cover control and card land together, so a stale tap can't pair
            // one night's id with another's cover or photos.
            guard shareRequest.isCurrent(ticket) else { return }
            shareRequest.finish(ticket)
            shareNightId = ev.id
            // `photoIndex` signs every photo, so the card and the cover control both use the
            // signed URLs.
            shareCover = index.shareCoverControl(nightId: ev.id)
            shareData = Self.shareCardData(
                for: ev, db: model.db,
                // Hidden until night scores unlock; a nil score hides the number on the card.
                score: model.nightScoresVisible ? model.eveningScores[ev.id] : nil,
                index: index,
                chosenCover: NightCoverStore.shared.chosen(for: ev.id))
            shareData?.hallOfFame = HallOfFameStore.shared.isMarked(ev.id)
            preparingShare = false
            showShareCard = true
        }
    }

    /// The share card for one of your nights: each stop's photos in stop order, then the night's
    /// other photos, each once. A photo's stop is its index in `venues`. The URLs are the signed
    /// ones from `index`, so `photoStops` is keyed exactly like `photoURLs`. The night's cover
    /// (`chosenCover`, else the starred stop's first photo, else the first) goes first, so the card
    /// opens with it as Main (#216).
    static func shareCardData(for ev: Evening, db: AppDatabase, score: Double?,
                              index: NightPhotoIndex, chosenCover: String? = nil) -> ShareCardData {
        // The card's stops, in order. A photo's stop is its index in this list.
        let stops = ev.stopIds.compactMap { sid -> (id: String, venue: Venue)? in
            guard let v = db.items[sid] else { return nil }
            return (sid, v)
        }
        let venues = stops.map { (name: $0.venue.name, category: $0.venue.category,
                                  timeMinutes: $0.venue.timeMinutes) }
        // Each stop's photos in stop order, then the night's other photos, with the cover first.
        let card = index.shareCardPhotosCoverFirst(nightId: ev.id, stopIds: stops.map(\.id),
                                                   chosen: chosenCover)
        return ShareCardData(
            title: ev.title, person: ev.person, score: score,
            dateLabel: formatShareCardDate(ev.date),
            venues: venues, photoURLs: card.urls, photoStops: card.stops,
            bandLabel: db.eveningBucket[ev.id].map { band(for: $0).label },
            nightDate: ev.date,
            coverURL: card.cover,
            venuePlaces: stops.map { NightRecapView.skyPlace($0.venue) },
            area: stops.last?.venue.area
        )
    }
}

private struct IdentifiableString: Identifiable {
    let value: String
    var id: String { value }
}

/// One night in a list: its rank (a trophy with "#n" for the top three), the title in serif,
/// who you were with and the date, the route with the start time and the starred stop, the score
/// on a small ticket stub tinted by its band, up to four photos ("+N" on the last), and, on your
/// own Nights, likes, comments, share and a ⋯ menu with Edit and Re-rank.
struct NightCard: View {
    let ev: Evening
    let rank: Int
    let score: Double?
    let db: AppDatabase
    let fresh: Bool
    var bucket: Bucket? = nil
    /// False until night scores unlock: the stub shows Loved / Fine / Meh instead of a number.
    var showScore: Bool = true
    var photoURLs: [String] = []
    /// "Set as cover" in the photo pager, on your own nights.
    var cover: NightCoverControl? = nil
    /// Lore accounts tagged on this night or one of its stops.
    var tagged: [SBFriend] = []
    /// The footer (likes, comments, share, ⋯) shows when share or edit is set.
    var onShare: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onRerank: (() -> Void)? = nil
    var likes: Int = 0
    var comments: Int = 0
    /// E1: set on your untagged night, for its quiet "Who was there? · Add people" row.
    var onAddPeople: (() -> Void)? = nil

    var body: some View {
        let stops = ev.stopIds.compactMap { sid in db.items[sid].map { venue in (id: sid, venue: venue) } }
        NightCardLayout(
            rank: rank, title: ev.title, person: ev.person, dateLabel: formatNightDate(ev.date),
            tagged: tagged,
            start: stops.first?.venue.timeMinutes,
            stops: stops.map { RouteStop(name: keepingNumbersWithLabels($0.venue.name),
                                         starred: db.highlights.contains($0.id)) },
            stub: ScorePillContent.night(score: score, bucket: bucket, scoresVisible: showScore),
            photoURLs: photoURLs, cover: cover, fresh: fresh
        ) {
            if let onAddPeople {
                // Under the night, across the card like the footer's line.
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.border).frame(height: 1)
                        .padding(.horizontal, -nightCardPadding)
                    WhoWasThereAskRow(action: onAddPeople).padding(.vertical, Theme.spaceXS)
                }
                .padding(.top, Theme.spaceMD)
            }
            if onShare != nil || onEdit != nil {
                NightCardFooter(rank: rank, likes: likes, comments: comments) {
                    if let onShare {
                        Button(action: onShare) {
                            Image(systemName: "square.and.arrow.up")
                                .font(Theme.body)
                                .foregroundColor(Theme.textSecondary)
                                .minTapTarget()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Share night")
                    }
                    Menu {
                        if let onEdit {
                            Button { onEdit() } label: { Label("Edit", systemImage: "pencil") }
                        }
                        if let onRerank {
                            Button { onRerank() } label: { Label("Re-rank", systemImage: "arrow.up.arrow.down") }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(Theme.body).fontWeight(.semibold)
                            .foregroundColor(Theme.textSecondary)
                            .minTapTarget()
                    }
                    .accessibilityLabel("More for this night")
                }
            }
        }
    }
}

/// The night card's anatomy, shared by your nights and a friend's. A row at standard text sizes
/// (rank | title, people, route | stub); at accessibility sizes a column, with the stub under
/// the title so the title gets the card's full width. Photos and the footer go under both.
struct NightCardLayout<Footer: View>: View {
    let rank: Int?
    let title: String
    let person: String
    let dateLabel: String
    var tagged: [SBFriend] = []
    let start: Int?
    let stops: [RouteStop]
    let stub: ScorePillContent
    var photoURLs: [String] = []
    var cover: NightCoverControl? = nil
    var fresh: Bool = false
    @ViewBuilder var footer: () -> Footer
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let stacks = nightCardStacks(at: dynamicTypeSize)
        VStack(alignment: .leading, spacing: 0) {
            if stacks {
                VStack(alignment: .leading, spacing: 10) {
                    if let rank { NightRankColumn(rank: rank) }
                    heading
                    ScoreStub(content: stub)
                    details
                    if !photoURLs.isEmpty { NightThumbsRow(urls: photoURLs, cover: cover) }
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    if let rank { NightRankColumn(rank: rank) }
                    VStack(alignment: .leading, spacing: 0) {
                        heading
                        details.padding(.top, 2)
                    }
                    Spacer(minLength: 0)
                    ScoreStub(content: stub)
                }
                if !photoURLs.isEmpty {
                    HStack(alignment: .top, spacing: 10) {
                        if let rank { NightRankColumn(rank: rank).hidden().accessibilityHidden(true) }
                        NightThumbsRow(urls: photoURLs, cover: cover)
                    }
                    .padding(.top, 10)
                }
            }
            footer()
        }
        // Layout spruce-up 2: the rounder card, near the screen's edge (its list sets that).
        .padding(nightCardPadding)
        .spruceNightCard(fresh: fresh)
    }

    /// The title, then "with Sam · Dec 6" (or just the date).
    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Wraps instead of truncating: at accessibility sizes the stacked card offered the
            // title one line, which cut "WV Holiday Bar Crawl" to "WV Holiday Bar C…".
            Text(title)
                .font(Theme.title)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            dateLine
        }
    }

    /// "with Sam · Dec 5". The date moves to its own line, without the dot, when both don't fit.
    private var dateLine: some View {
        let with = withLine(person)
        var segments = [Text(dateLabel).foregroundColor(Theme.textSecondary)]
        if with != nil {
            segments.insert(Text("with ").foregroundColor(Theme.textSecondary) +
                            Text(person).foregroundColor(Theme.accent).fontWeight(.semibold), at: 0)
        }
        return ChoiceCardView.MetaLine(segments: segments,
                                       spokenLabel: [with, dateLabel].compactMap { $0 }.joined(separator: ", "))
            .font(Theme.caption)
    }

    /// Tagged friends and the route.
    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !tagged.isEmpty {
                TaggedFriendsRow(friends: tagged).padding(.top, 4)
            }
            if !stops.isEmpty {
                RouteLine(start: start, stops: stops).padding(.top, 6)
            }
        }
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

/// A night card's padding (`SpruceCard.rowPadding`). Rows that run across the card (the
/// footer's line, the tagged strip) reach out by this much.
let nightCardPadding = CGFloat(SpruceCard.rowPadding)

/// A night card is a row (rank | title | pill) at standard text sizes and a column at
/// accessibility sizes, where the row left the title a few characters wide.
func nightCardStacks(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// The rank at the left of a night card: a trophy over "#1" to "#3", then "#4", "#12", "#105".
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

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let color = Self.trophyColor(rank: rank)
        let leading = color == nil || nightCardStacks(at: typeSize)
        // A trophy sits centred over its "#n"; a number keeps to the leading edge. So does the
        // trophy when the card stacks: the title starts right under it.
        ZStack(alignment: leading ? .topLeading : .top) {
            label(Self.widestLabel).hidden().accessibilityHidden(true)
            if let color {
                VStack(spacing: 1) {
                    Image(systemName: "trophy.fill")
                        .font(Theme.body)
                    Text("#\(rank)")
                        .font(Theme.caption).fontWeight(.bold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }
                .foregroundColor(color)
                .accessibilityElement(children: .ignore)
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
