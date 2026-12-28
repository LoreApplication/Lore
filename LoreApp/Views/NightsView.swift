import SwiftUI
import LoreCore

/// Profile v2's Nights tab shows only the next few of your ranked nights (ProfileShelf.swift), then
/// one row that opens them all.
struct NightsTopRows {
    /// In ranking order. Empty: no heading and no cards.
    let nightIds: [String]
    /// Every night, for the row's "42 nights".
    let total: Int
    let hasMore: Bool
    let onAll: () -> Void
}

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
    /// Profile v2 (`LaunchFlags.profileV2`): every night, the #1 included (there is no hero
    /// above), newest first under month labels. Launch 1.1 (Option A) gives it one header: what
    /// you're looking at ("every night"), how many, the sort and search, then a rail of filters
    /// (`NightsTab` in LoreCore). Off, the list is as before.
    var timeline: Bool = false
    /// Profile v2's Nights tab: these few nights and the "All nights" row, with none of the whole
    /// list's header, sort or filters. Nil: the whole list.
    var topRows: NightsTopRows? = nil
    @State private var editingId: String? = nil
    @State private var recapId: String? = nil
    @State private var onlyMe: OnlyMeRequest?
    @State private var shareData: ShareCardData? = nil
    @State private var showShareCard = false
    @State private var preparingShare = false
    @State private var tagFetch: NightTagFetch = .idle
    /// The server's tags have been asked for (whatever came back), so the "Who was there?" row (E1)
    /// knows who is on each night.
    @State private var tagsChecked = false
    /// E1: "Who was there?" opened from a night's row.
    @State private var addPeopleId: String? = nil
    @State private var rerankId: String? = nil
    @State private var showSearch = false
    @State private var showWeekRecap = false
    @State private var order: ProfileNightsOrder = .best
    /// Profile v2's Nights tab: its own order (newest first, as the tab always was) and filter.
    @State private var timelineOrder: ProfileNightsOrder = .newest
    @State private var timelineFilter: NightsTabFilter = .all
    /// The week closed this session, so the card hides without waiting on UserDefaults.
    @State private var closedWeek: String? = nil
    /// Which of your nights are private: "Try this night" shows only on public ones.
    @ObservedObject private var ownVisibility = OwnNightVisibility.shared
    /// Your Hall of Fame, for the orb on a night's card and the Hall of Fame filter.
    @ObservedObject private var hallOfFame = HallOfFameStore.shared

    /// Every ranked night, best first (the #1 included).
    var rows: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }

    /// A night in the list, with its place in the ranking.
    private struct Listed: Identifiable {
        let rank: Int
        let ev: Evening
        var id: String { ev.id }
    }

    /// A run of the timeline's cards under one label (a month), or the whole ranking with none.
    private struct NightsMonthSection: Identifiable {
        let id: String
        let title: String?
        let countLabel: String?
        let items: [Listed]
    }

    /// Each night's place in the ranking, from 1.
    private var rankByNight: [String: Int] {
        var rankOf: [String: Int] = [:]
        for (i, id) in model.db.eveningRank.enumerated() where rankOf[id] == nil { rankOf[id] = i + 1 }
        return rankOf
    }

    /// The list under the hero, in the chosen order.
    private var listed: [Listed] {
        let rankOf = rankByNight
        let dates = model.db.evenings.mapValues(\.date)
        let ids = timeline
            ? profileTimelineNightIds(rankedIds: model.db.eveningRank, dates: dates)
            : profileListNightIds(rankedIds: model.db.eveningRank, dates: dates, order: order)
        return ids
            .compactMap { id in model.db.evenings[id].map { Listed(rank: rankOf[id] ?? 0, ev: $0) } }
    }

    /// Your Hall of Fame nights' ids, lowercased (the server's ids are).
    private var hallOfFameIds: Set<String> {
        Set(hallOfFame.marks.map { $0.nightId.lowercased() })
    }

    /// Your nights as the Nights tab's header, filters and sections read them, in ranking order.
    private var tabNights: [NightsTabNight] {
        let db = model.db
        let loved = Set(db.eveningBucket.filter { $0.value == .loved }.keys)
        return NightsTab.nights(rankedIds: db.eveningRank.filter { db.evenings[$0] != nil },
                                dates: db.evenings.mapValues(\.date), lovedIds: loved,
                                hallOfFameIds: hallOfFameIds,
                                photoCounts: photosByNight.mapValues(\.count))
    }

    /// The Nights tab's cards: the filter in force, in the chosen order, a section a month when
    /// newest first.
    private func timelineSections(_ nights: [NightsTabNight]) -> [NightsMonthSection] {
        let rankOf = rankByNight
        let evenings = model.db.evenings
        let shown = NightsTab.listed(nights, filter: timelineFilter, order: timelineOrder)
        return NightsTab.sections(shown, order: timelineOrder).map { section in
            let items = section.nightIds.compactMap { id in
                evenings[id].map { Listed(rank: rankOf[id] ?? 0, ev: $0) }
            }
            return NightsMonthSection(id: section.id, title: section.title, countLabel: section.countLabel,
                                   items: items)
        }
    }

    /// Only nights with uuid ids can have tags in `night_tags`.
    private var serverNightIds: [String] { rows.map(\.id).filter(SupabaseAPI.isUUID) }

    private func taggedFriends(_ ev: Evening) -> [SBFriend] {
        model.friendsOn(ev.id, fetch: tagFetch)
    }

    var body: some View {
        let showScores = model.nightScoresVisible
        let scores = model.eveningScores
        let weekRecap = showsWeekRecap ? model.lastWeekRecap() : nil
        // The Nights tab's header, filters and sections read these; the other lists don't.
        let tabbed = timeline && !simple && topRows == nil ? tabNights : []
        // A long history is lazy: a card is built only as it scrolls into view. With every card
        // built at once, 60 nights made 924 accessibility elements and a 20 s VoiceOver read (#230
        // sim tests). A few nights are built at once (`NightsTab.buildsWholeList`): lazy, they
        // froze Profile on a Pro Max, where the list starts just below the screen.
        NightListStack(count: topRows?.nightIds.count ?? rows.count, spacing: Theme.spaceMD) {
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
                // Under Lately on Profile v2's Nights tab: a section's gap above it.
                .padding(.top, topRows == nil ? 0 : NightsTabLook.sectionGap)
                .sheet(isPresented: $showWeekRecap) {
                    WeeklyRecapView(recap: recap, streak: streak, isPresented: $showWeekRecap,
                                    toShare: model.recapToShare())
                }
            }
            listHeading(tabbed)
            if !showScores && !rows.isEmpty && topRows?.nightIds.isEmpty != true {
                ScoreUnlockHint(remaining: model.nightsToUnlockScores, unit: "nights")
                    .padding(.bottom, Theme.spaceXS)
            }
            if simple {
                simpleRows(showScores: showScores, scores: scores)
            } else if let topRows {
                topCards(topRows, showScores: showScores, scores: scores)
            } else if timeline {
                timelineCards(tabbed, showScores: showScores, scores: scores)
            } else {
                ForEach(listed) { item in
                    nightCard(item, showScores: showScores, scores: scores)
                }
            }
        }
        .padding(.horizontal, simple ? Theme.pageEdge : Theme.spaceLG)
        .padding(.top, topRows == nil ? Theme.spaceSM : 0).padding(.bottom, simple || topRows != nil ? 0 : 90)
        .riseInScope("nights")
        // A night just logged is scrolled to (Profile does that): it has to be in the list, so
        // a filter that would leave it out steps aside.
        .onChange(of: model.justAdded) { _, added in
            if added != nil { timelineFilter = .all }
        }
        .task(id: serverNightIds) {
            // The simplified list shows no tags (Profile loads them for Your people).
            guard !serverNightIds.isEmpty, !simple else { tagsChecked = true; return }
            tagFetch = await NightTagFetch.load(nightIds: serverNightIds).keeping(tagFetch)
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
        .onlyMeSwitch($onlyMe, model: model)
        .sheet(isPresented: $showShareCard) {
            if let data = shareData {
                ShareCardEditor(data: data, isPresented: $showShareCard, cover: shareCover,
                                textLinkNightId: shareNightId.flatMap(model.textLinkNightId))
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
                           ),
                           openingPhoto: photosByNight[item.value]?.first)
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
                             tagged: model.friendsOn(item.value, fetch: tagFetch),
                             isPresented: Binding(get: { addPeopleId != nil }, set: { if !$0 { addPeopleId = nil } }))
        }
        .sheet(isPresented: $showSearch) {
            SearchView(model: model, isPresented: $showSearch)
        }
        // A tagged friend's profile, opened from a night here or from Edit night, shows
        // their nights with numbers once your own scores unlock, like the feed does.
        .environment(\.nightScoresVisible, showScores)
    }

    // MARK: The list's heading and cards

    /// What sits over the list: "Your nights" with its sort (the simplified Profile), the Nights
    /// tab's header (Profile v2), or "Your #1 is up top" (the list under the hero).
    @ViewBuilder
    private func listHeading(_ tabbed: [NightsTabNight]) -> some View {
        if simple {
            SimpleSectionHeading(title: "Your nights", count: rows.count) {
                NightsSortMenu(order: $order, onSearch: { showSearch = true })
            }
        } else if let topRows {
            if !topRows.nightIds.isEmpty {
                NightsTabLabel(title: ProfileShelf.topRowsHeading)
                    // The label brings its own edges and gap; this stack already has some.
                    .padding(.horizontal, -Theme.spaceLG)
                    .padding(.bottom, -NightsTabLook.underLabel)
            }
        } else if timeline {
            if !tabbed.isEmpty { timelineHeader(tabbed) }
        } else if let meta = profileListMeta(nightCount: rows.count) {
            NightsListMeta(text: meta, order: $order, onSearch: { showSearch = true })
        }
    }

    /// The Nights tab's header: the heading and count for the filter in force, the sort and
    /// search, and the filters a night matches.
    private func timelineHeader(_ tabbed: [NightsTabNight]) -> some View {
        let filter = NightsTab.resolved(timelineFilter, nights: tabbed)
        let shown = NightsTab.listed(tabbed, filter: filter, order: timelineOrder).count
        return NightsTimelineHeader(heading: filter.heading,
                                    countLabel: NightsTab.countLabel(shown: shown, total: tabbed.count),
                                    order: $timelineOrder,
                                    filters: NightsTab.availableFilters(tabbed),
                                    selected: filter,
                                    nights: tabbed,
                                    edge: Theme.spaceLG,
                                    onSelect: { timelineFilter = $0 },
                                    onSearch: { showSearch = true })
            .padding(.top, Theme.spaceXS)
    }

    /// The few ranked nights, then "all nights · 42 nights".
    @ViewBuilder
    private func topCards(_ top: NightsTopRows, showScores: Bool, scores: [String: Double]) -> some View {
        let rankOf = rankByNight
        let items = top.nightIds.compactMap { id in
            model.db.evenings[id].map { Listed(rank: rankOf[id] ?? 0, ev: $0) }
        }
        ForEach(items) { item in
            nightCard(item, showScores: showScores, scores: scores)
        }
        if top.hasMore {
            AllNightsRow(count: countWord(top.total, "night"), onOpen: top.onAll)
                .spruceCardBleed(containerEdge: Theme.spaceLG)
        }
    }

    /// The Nights tab's cards, a month at a time when newest first. The sections sit straight in
    /// the list's stack, so a long history stays lazy.
    @ViewBuilder
    private func timelineCards(_ tabbed: [NightsTabNight], showScores: Bool, scores: [String: Double]) -> some View {
        ForEach(timelineSections(tabbed)) { section in
            if let title = section.title {
                FaceliftSectionLabel(title: title, trailing: section.countLabel, onSky: true)
                    .padding(.horizontal, Theme.spaceXS)
                    .padding(.top, Theme.spaceSM)
            }
            ForEach(section.items) { item in
                nightCard(item, showScores: showScores, scores: scores)
            }
        }
    }

    /// One night's card, and the retry line for a stop photo of its that didn't upload. A tap
    /// opens the night's recap (a light tap, the mockup's "open"), the card dips under a finger,
    /// and the cards on screen when Nights opens rise in together. Its own function, so the
    /// list's body stays quick to type-check. The card and the retry line are one view to the
    /// list (`NightListStack`): the line is usually nothing.
    private func nightCard(_ item: Listed, showScores: Bool, scores: [String: Double]) -> some View {
        let ev = item.ev
        let counts = social[ev.id.lowercased()]
        return VStack(alignment: .leading, spacing: Theme.spaceMD) {
            if timeline {
                shortCard(item, score: scores[ev.id], showScores: showScores, counts: counts)
                    .spruceCardBleed(containerEdge: Theme.spaceLG)
                    // The cards on screen when Nights opens rise in together.
                    .riseIn(0, scope: "nights")
            } else {
                fullCard(item, score: scores[ev.id], showScores: showScores, counts: counts)
            }
            StopPhotoRetryBanner(nightId: ev.id)
        }
        // On the whole row, so a scroll finds a night the lazy stack hasn't built yet.
        .id(ProfileScrollID.night(ev.id))
    }

    /// Profile v2: the short night card, with the night's Hall of Fame mark, "Who was there?",
    /// likes, comments, share and ⋯ under it.
    private func shortCard(_ item: Listed, score: Double?, showScores: Bool, counts: NightSocialCounts?) -> some View {
        let ev = item.ev
        let pill = ScorePillContent.night(score: score, bucket: model.db.eveningBucket[ev.id], scoresVisible: showScores)
        let brief = NightBrief(own: ev, stops: ev.stopIds.compactMap { model.db.items[$0] },
                               photos: photosByNight[ev.id] ?? [], pill: pill)
        return RankedNightCard(night: brief, rank: item.rank, fresh: model.justAdded == ev.id, onOpen: {
            FaceliftHaptics.play(.open)
            recapId = ev.id
        }) {
            if hallOfFameIds.contains(ev.id.lowercased()) {
                NightsHallOfFameMark().padding(.top, Theme.spaceSM)
            }
            NightCardActions(rank: nil, likes: counts?.likes ?? 0, comments: counts?.comments ?? 0,
                             onShare: ownVisibility.hidesSharing(ev.id) ? nil : { prepareShare(ev) },
                             onEdit: { editingId = ev.id },
                             onRerank: model.rerankEnabled ? { rerankId = ev.id } : nil,
                             onAddPeople: asksWhoWasThere(ev) ? { addPeopleId = ev.id } : nil,
                             hasPeople: !UntaggedNight.isUntagged(taggedCount: taggedFriends(ev).count, person: ev.person),
                             onlyMe: OnlyMeMenu(nightId: ev.id, ask: { onlyMe = $0 }))
        }
    }

    private func fullCard(_ item: Listed, score: Double?, showScores: Bool, counts: NightSocialCounts?) -> some View {
        let ev = item.ev
        return NightCard(ev: ev, rank: item.rank, score: score,
                         db: model.db, fresh: model.justAdded == ev.id,
                         bucket: model.db.eveningBucket[ev.id], showScore: showScores,
                         photoURLs: photosByNight[ev.id] ?? [],
                         cover: coverControls[ev.id],
                         tagged: taggedFriends(ev),
                         onShare: ownVisibility.hidesSharing(ev.id) ? nil : { prepareShare(ev) },
                         onEdit: { editingId = ev.id },
                         onRerank: model.rerankEnabled ? { rerankId = ev.id } : nil,
                         likes: counts?.likes ?? 0, comments: counts?.comments ?? 0,
                         onAddPeople: asksWhoWasThere(ev) ? { addPeopleId = ev.id } : nil,
                         hallOfFame: hallOfFameIds.contains(ev.id.lowercased()),
                         onlyMe: OnlyMeMenu(nightId: ev.id, ask: { onlyMe = $0 }))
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
            // The cards on screen when Nights opens rise in together.
            .riseIn(0, scope: "nights")
    }

    /// Saves the share card's Main as this night's cover.
    @State private var shareCover: NightCoverControl? = nil
    /// The night `shareData` is for.
    @State private var shareNightId: String? = nil
    @State private var shareRequest = LatestRequest<String>()

    /// The simplified list's rows, with Share, Edit and Re-rank on a long press. Lazy for a long
    /// history, like the card list: a plain VStack here built all 60 rows at once (#230).
    @ViewBuilder
    private func simpleRows(showScores: Bool, scores: [String: Double]) -> some View {
        NightListStack(count: rows.count, spacing: 0) {
            ForEach(listed) { item in
                let ev = item.ev
                VStack(alignment: .leading, spacing: 0) {
                    SimpleNightRow(rank: item.rank, coverURL: photosByNight[ev.id]?.first, title: ev.title,
                                   meta: nightRowMeta(person: ev.person, date: ev.date),
                                   score: simpleRowScore(scores[ev.id], scoresVisible: showScores,
                                                         bandLabel: model.db.eveningBucket[ev.id].map { band(for: $0).label }),
                                   fresh: model.justAdded == ev.id,
                                   widestRank: model.db.eveningRank.count, ownNightId: ev.id)
                        .onTapGesture { FaceliftHaptics.play(.open); recapId = ev.id }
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
                            if !ownVisibility.hidesSharing(ev.id) {
                                Button { prepareShare(ev) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                            }
                            OnlyMeMenuItem(nightId: ev.id, ask: { onlyMe = $0 })
                            Button { editingId = ev.id } label: { Label("Edit night", systemImage: "pencil") }
                            if model.rerankEnabled {
                                Button { rerankId = ev.id } label: { Label("Re-rank", systemImage: "arrow.up.arrow.down") }
                            }
                        }
                        .accessibilityActions {
                            if let route = tryRouteIfOffered(ev) {
                                Button(TryThisNight.title) { TryThisNightSharer.present(route) }
                            }
                            if !ownVisibility.hidesSharing(ev.id) { Button("Share") { prepareShare(ev) } }
                        }
                        .accessibilityAction(named: "Edit night") { editingId = ev.id }
                        // The rows on screen when Nights opens rise in together, like the cards.
                        .riseIn(0, scope: "nights")
                    StopPhotoRetryBanner(nightId: ev.id)
                }
                .id(ProfileScrollID.night(ev.id))
            }
        }
    }

    /// E1: every night of yours gets the quiet row, "Who was there?" or "Anyone else?". A night not on
    /// the server has only the phone's tags, so it never waits for the fetch.
    private func asksWhoWasThere(_ ev: Evening) -> Bool {
        !ownVisibility.hidesSharing(ev.id) && UntaggedNight.showsAddPeopleRow(ev, tagsKnown: tagsChecked || !SupabaseAPI.isUUID(ev.id))
    }

    /// "Try this night" on a night of yours: only a saved, public night with stops.
    private func tryRouteIfOffered(_ ev: Evening) -> TryThisNightRoute? {
        guard let route = tryRoute(evening: ev, db: model.db),
              TryThisNight.isOffered(isServerNight: true, stopCount: route.stops.count, isOwnNight: true,
                                     ownNightIsPrivate: ownVisibility.isPrivate(ev.id)) else { return nil }
        return route
    }

    private func prepareShare(_ ev: Evening) {
        FaceliftHaptics.play(.open)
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
            // and its cover control and card land together, so a stale tap can't pair
            // one night's cover with another's photos.
            guard shareRequest.isCurrent(ticket) else { return }
            shareRequest.finish(ticket)
            // `photoIndex` signs every photo, so the card and the cover control both use the
            // signed URLs.
            shareCover = index.shareCoverControl(nightId: ev.id)
            shareNightId = ev.id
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
            area: stops.last { !PrivatePlace.isPrivate(subtype: $0.venue.subtype) }?.venue.area
        ).hidingPrivatePlaces(stops.map { $0.venue.subtype })
    }
}

private struct IdentifiableString: Identifiable {
    let value: String
    var id: String { value }
}

/// One night in a list: its rank (a trophy with "#n" for the top three), the title in the
/// facelift's serif, who you were with, the date and where most of the night was, the Hall of
/// Fame orb when you put the night in yours, the route with the start time and the starred stop,
/// the score on a small ticket stub tinted by its band, up to four photos ("+N" on the last),
/// and, on your own Nights, likes, comments, share and a ⋯ menu with Edit and Re-rank.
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
    /// E1: set on your own night, for its quiet "Who was there?" or "Anyone else?" row.
    var onAddPeople: (() -> Void)? = nil
    /// The night is in your Hall of Fame: the orb sits under its date.
    var hallOfFame: Bool = false
    /// "Only me" in the •••.
    var onlyMe: OnlyMeMenu? = nil

    /// Where most of the night was ("East Village"), by the night page's own rule
    /// (`NightDetails.neighbourhood`). Nil when no stop has an area.
    static func area(of venues: [Venue]) -> String? {
        NightDetails.neighbourhood(venues.map {
            NightDetailStop(name: $0.name, area: $0.area, timeMinutes: $0.timeMinutes, highlight: false)
        })
    }

    var body: some View {
        let stops = ev.stopIds.compactMap { sid in db.items[sid].map { venue in (id: sid, venue: venue) } }
        NightCardLayout(
            rank: rank, title: ev.title, person: ev.person, dateLabel: formatNightDate(ev.date),
            tagged: tagged,
            start: stops.first?.venue.timeMinutes,
            stops: stops.map { RouteStop(name: keepingNumbersWithLabels($0.venue.name),
                                         starred: db.highlights.contains($0.id)) },
            stub: ScorePillContent.night(score: score, bucket: bucket, scoresVisible: showScore),
            photoURLs: photoURLs, cover: cover, fresh: fresh,
            area: Self.area(of: stops.map { $0.venue }), hallOfFame: hallOfFame, ownNightId: ev.id
        ) {
            NightCardActions(rank: rank, likes: likes, comments: comments, onShare: onShare, onEdit: onEdit,
                             onRerank: onRerank, onAddPeople: onAddPeople,
                             hasPeople: !UntaggedNight.isUntagged(taggedCount: tagged.count, person: ev.person),
                             onlyMe: onlyMe)
        }
    }
}

/// Under one of your nights' cards: the quiet "Who was there?" row (E1), or "Anyone else?" once
/// someone is on it, then likes, comments, share and a ⋯ menu. Nothing with nothing set.
struct NightCardActions: View {
    /// Set on a card with a rank column, to line up with its title.
    let rank: Int?
    let likes: Int
    let comments: Int
    var onShare: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var onRerank: (() -> Void)? = nil
    var onAddPeople: (() -> Void)? = nil
    /// Someone is on the night: the row says "Anyone else?".
    var hasPeople = false
    var onlyMe: OnlyMeMenu? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let onAddPeople {
                // Under the night, across the card like the footer's line.
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.border).frame(height: 1)
                        .padding(.horizontal, -nightCardPadding)
                    WhoWasThereAskRow(hasPeople: hasPeople, action: onAddPeople)
                        .padding(.vertical, Theme.spaceXS)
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
                        if let onlyMe { OnlyMeMenuItem(nightId: onlyMe.nightId, ask: onlyMe.ask) }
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
///
/// Launch 1.1 (Option A): the title is the facelift's Gelasio (as on the feed's card), the line
/// under it reads who, when, then where, and a Hall of Fame night carries the orb.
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
    /// Where most of the night was, after the date. Nil or blank: left out.
    var area: String? = nil
    /// The night is in its owner's Hall of Fame: the orb, under the date.
    var hallOfFame: Bool = false
    /// One of your own nights: the lock by its date when it is Only me.
    var ownNightId: String? = nil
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

    /// The title, then "with Sam · Dec 6 · East Village" (or just the date), then the Hall of
    /// Fame orb on a night that's in it.
    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Wraps instead of truncating: at accessibility sizes the stacked card offered the
            // title one line, which cut "WV Holiday Bar Crawl" to "WV Holiday Bar C…".
            Text(title)
                .font(nightCardTitleFont)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            dateLine
            if hallOfFame { NightsHallOfFameMark() }
        }
    }

    /// The area as shown: trimmed, nil when blank.
    private var shownArea: String? {
        let trimmed = area?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "with Sam · Dec 5 · East Village". A part moves to its own line, without the dot, when
    /// they don't all fit.
    private var dateLine: some View {
        let with = withLine(person)
        var segments = [Text(dateLabel).foregroundColor(Theme.textSecondary)]
        if with != nil {
            segments.insert(Text("with ").foregroundColor(Theme.textSecondary) +
                            Text(person).foregroundColor(Theme.accent).fontWeight(.semibold), at: 0)
        }
        var spoken = [with, dateLabel].compactMap { $0 }
        if let place = shownArea {
            let placeText = Text(place).foregroundColor(Theme.textSecondary)
            // A night with no date: the place takes the date's spot, so no dot hangs before it.
            if dateLabel.isEmpty {
                segments[segments.count - 1] = placeText
            } else {
                segments.append(placeText)
            }
            spoken = NightsTab.cardMetaParts(with: with, dateLabel: dateLabel, area: place)
        }
        return OnlyMeDated(nightId: ownNightId) {
            ChoiceCardView.MetaLine(segments: segments, spokenLabel: spoken.joined(separator: ", "))
                .font(Theme.caption)
        }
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

/// A night card's title: Gelasio SemiBold, 20 pt at the standard size, as on a feed card with no
/// cover (`FeedPostCard.titleFontNoCover`). A constant here because `NightCardLayout` is generic.
let nightCardTitleFont = Facelift.Fonts.card(20, relativeTo: .title3)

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

// MARK: - The Nights tab's header (Launch 1.1, Option A)

/// Over Profile v2's list of nights: what you're looking at in the facelift's italic, lowercase
/// ("every night", "hall of fame"), how many in DM Mono ("24 nights", "3 of 24 nights"), the sort
/// with Search in its menu, then the filters. At large text the sort goes under the heading and
/// the filters wrap onto more lines instead of scrolling sideways.
struct NightsTimelineHeader: View {
    /// The heading as VoiceOver reads it ("Every night"); drawn lowercase.
    let heading: String
    let countLabel: String
    @Binding var order: ProfileNightsOrder
    /// The filters to offer, `all` first. One or none: no rail.
    let filters: [NightsTabFilter]
    let selected: NightsTabFilter
    /// Your nights, for each pill's spoken count.
    let nights: [NightsTabNight]
    /// The list's distance from the screen's edge: the rail scrolls out to the edge.
    var edge: CGFloat = Theme.spaceLG
    let onSelect: (NightsTabFilter) -> Void
    let onSearch: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Gelasio semibold italic, 28 pt at the standard size.
    static let headingFont = Facelift.Fonts.title
    /// DM Mono, 12 pt.
    static let countFont = Facelift.Fonts.label

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            titleRow
            if filters.count > 1 { rail }
        }
    }

    /// The heading with the sort beside it, or under it when the two don't fit one row.
    private var titleRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.spaceSM) {
                titleBlock
                Spacer(minLength: Theme.spaceSM)
                sortMenu
            }
            VStack(alignment: .leading, spacing: 0) {
                titleBlock
                sortMenu
            }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(SpruceTitle.text(heading))
                .font(Self.headingFont)
                .foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                // The italic's last letter leans past its advance.
                .padding(.trailing, Theme.spaceXS)
            Text(countLabel)
                .font(Self.countFont)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .tabSkyScrim()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(heading), \(countLabel)")
        .accessibilityAddTraits(.isHeader)
    }

    private var sortMenu: some View {
        NightsSortMenu(order: $order, onSearch: onSearch)
    }

    /// One row that scrolls to the screen's edge; at the accessibility sizes the pills wrap.
    @ViewBuilder private var rail: some View {
        if typeSize.isAccessibilitySize {
            WrapHStack(spacing: Theme.spaceSM) { pills }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Theme.spaceSM) { pills }
                    .padding(.horizontal, edge)
            }
            .padding(.horizontal, -edge)
        }
    }

    private var pills: some View {
        ForEach(filters) { filter in
            NightsFilterPill(filter: filter, on: filter == selected,
                             spoken: NightsTab.filterSpoken(filter, nights: nights),
                             action: { onSelect(filter) })
        }
    }
}

/// One filter on the Nights tab's rail: the pastel gradient with ink when it's the one in force,
/// else a plain fill. The Hall of Fame's carries the orb, still. The pill is 36 pt tall at the
/// standard size inside a 44 pt tap area.
struct NightsFilterPill: View {
    let filter: NightsTabFilter
    let on: Bool
    /// "Hall of Fame, 3 nights".
    let spoken: String
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var height: CGFloat = 36
    @ScaledMetric(relativeTo: .subheadline) private var orb: CGFloat = 18

    static let font = Font.system(.subheadline, weight: .semibold)

    var body: some View {
        Button(action: action) {
            label
                .frame(minHeight: Theme.minTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var label: some View {
        HStack(spacing: 6) {
            if filter == .hallOfFame {
                HallOfFameOrb(size: orb, breathes: false)
            }
            Text(filter.title)
                .lineLimit(1)
                .fixedSize()
        }
        .font(Self.font)
        .foregroundColor(on ? Facelift.Colors.ink : Facelift.Colors.text)
        .padding(.horizontal, 14)
        .frame(minHeight: height)
        .background { FaceliftAccentGround(shape: Capsule(), on: on) }
        .overlay(Capsule().strokeBorder(Facelift.Colors.glassLine, lineWidth: 1))
    }
}

/// The Hall of Fame on a night's card: the orb, drawn still, and its name in the facelift's mono,
/// lowercase like the profile's shelf. No count, no outline and no tilt
/// (docs/emotion-guardrails.md, Hall of Fame).
struct NightsHallOfFameMark: View {
    @ScaledMetric(relativeTo: .caption) private var orb: CGFloat = 20

    static let font = Facelift.Fonts.labelStrong

    var body: some View {
        HStack(spacing: 6) {
            HallOfFameOrb(size: orb, breathes: false)
            Text(SpruceTitle.text(HallOfFame.title))
                .font(Self.font)
                .foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(NightsTab.hallOfFameSpoken)
    }
}
