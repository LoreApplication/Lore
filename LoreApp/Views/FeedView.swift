import SwiftUI
import UIKit
import LoreCore

struct FeedView: View {
    /// Feed cards show night scores, so they follow the signed-in user's ranked-night count
    /// (a friend's own count is private). False shows Loved / Fine / Meh instead of numbers.
    let showScores: Bool
    /// Goes up each time Feed is switched to. The tab stays built between visits (so it keeps its
    /// scroll position); a new visit refreshes the nights in place when there's a reason to
    /// (`FeedPaging.reloadsOnReturn`).
    var visit: Int = 0
    @State private var posts: [FeedPost] = []
    @State private var isLoading = true
    @State private var isRefreshing = false
    /// The refresh was a pull, so its spinner shows. Coming back to the tab refreshes in place, with
    /// nothing moving.
    @State private var showsRefresh = false
    /// A refresh was asked for while one was running; it runs once more when that one ends.
    @State private var refreshQueued = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false
    @State private var loadError: String? = nil
    /// What's on screen is the feed this phone kept (`SavedFeed`), until the server answers.
    @State private var showsSaved = false
    /// Who the loaded pages were filtered to. Later pages reuse it, so one pass through
    /// the feed pages over a single, fixed set of people.
    @State private var followedIds: [String] = []
    /// Where the feed has got to on the server: the relevance feed while it lasts, then main's
    /// pager with the nights waiting for someone else's to go between them, so a run of past
    /// nights from one person can't fill the feed (`EngagementFeedLoader.Cursor`).
    @State private var cursor = EngagementFeedLoader.Cursor()
    @State private var hasMore = false
    /// Bumped by every page-0 load, so a response that arrives after a newer load
    /// started can tell it is stale and drop itself.
    @State private var generation = 0
    @State private var loadMoreTask: Task<Void, Never>? = nil
    /// When the first page on screen was asked for, whether the app has been in the background since
    /// it came in, and your own nights then: whether coming back to this tab loads it again
    /// (`FeedPaging.reloadsOnReturn`).
    @State private var loadedAt: Date? = nil
    @State private var awaySinceLoad = false
    @State private var ownNightsAtLoad: Set<String> = []
    /// The open Find Friends sheet, and whether it was opened to sync contacts.
    @State private var findFriends: FindFriendsEntry? = nil
    /// The invite text the share sheet is open with. Set only once the code is in it.
    @State private var inviteShare: InviteShareText? = nil
    @State private var inviteCode: String? = nil
    /// "Couldn't get your invite link." under the Invite button, after a tap that had no code.
    @State private var inviteError: String? = nil
    @State private var preparingInvite = false
    @State private var suggested: [SBProfile] = []
    @State private var followingSuggested: Set<String> = []
    /// Someone was followed, unfollowed or blocked, and the nights here are still the ones from before.
    @State private var followsChanged = false
    @State private var newFollows = NewFollows()
    /// The app was in the background.
    @State private var wasAway = false
    @Environment(\.tabPageHidden) private var tabPageHidden
    /// Each suggestion's reason line, by user id.
    @State private var suggestionReasons: [String: String] = [:]
    @State private var showAllSuggested = false
    /// Engagement calls (live, or a fake in tests and screenshots).
    @Environment(\.engagementService) private var engagement
    @Environment(\.scenePhase) private var scenePhase
    /// Hint cards from the server, before dismissals and the trends setting are applied.
    @State private var hints: [EngagementHint] = []
    @State private var dismissedHints: Set<String> = []
    @State private var trendsOn = true
    /// "Were you out?", while it's the morning's one prompt (`morningPrompt`).
    @State private var wereYouOut: WereYouOutPromptInfo? = nil
    /// The Last night sheet, opened from the friends-went-out card.
    @State private var lastNight: LastNightRequest? = nil
    /// Who the signed-in user has blocked. Their nights and tags leave the feed when this changes.
    @ObservedObject private var blocks = BlockList.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The week's rhythm (`LaunchFlags.weekRhythm`): where the feed is past the friends' pages
    /// (`WeekFeedPaging`), your own nights (ranked, for the recap and On this day), your saved
    /// places (the plans), the nights already seen when the feed loaded, and the card being shared.
    @State private var weekPaging = WeekFeedPaging()
    /// The loader at the feed's end is on screen.
    @State private var endOnScreen = false
    @StateObject private var weekOwn = WeekOwnNights()
    @State private var weekSeen: Set<String> = WeekSeenStore.shared.seen
    /// The nights already seen, shown again after everything new (`SeenAgainStore`), and whether the
    /// cards' counts are still on their way: the day's order waits for them.
    @ObservedObject private var seenAgain = SeenAgainStore.shared
    @State private var countsLoading = false
    @StateObject private var weekSaved = WeekSavedPlaces()
    /// Your lists, for the bookmarks on Lore's picks, and the place being saved to one.
    @StateObject private var userLists = UserListsModel()
    @State private var savingPlace: PlaceRef?
    @State private var weekShare: FeedPost? = nil
    /// Today's plan, made again only when something it's made from is different.
    @State private var lastWeekPlan = LastAnswer<WeekFeedInputs, WeekFeedPlan>()
    /// The feed's one extra, and whose turn it is (FeedMixViews.swift).
    @StateObject private var feedMix = FeedMixStore()
    /// Whether people you might know, and who reacted to what, have been asked for.
    @State private var suggestionsKnown = false
    @State private var reactionsKnown = false
    /// The first page's nights that came with theirs (`addMarks`): not asked for twice.
    @State private var cameWithMarks: Set<String> = []
    /// The week whose recap was closed here, and your week in numbers, open from it.
    @State private var closedRecap: String? = nil
    @State private var showWeekNumbers = false
    /// The guide and the first night's outline (FirstStepsViews.swift).
    @ObservedObject private var firstSteps = FirstStepsStore.shared
    @ObservedObject private var firstNight = FirstNightArrival.shared
    /// While the feed's first-open tip is up, nothing else at the top asks for anything.
    @ObservedObject private var tips = FirstTipsStore.shared
    /// Opens Explore (the lead row, the day's row and the feed's end).
    var onOpenExplore: () -> Void = {}
    /// Opens Explore on one place (a pick, or the first place of a plan).
    var onOpenPlace: (WeekPlace) -> Void = { _ in }
    /// Opens Explore on a whole night (the trending one).
    var onOpenRoute: (ExploreRoute) -> Void = { _ in }
    /// Your last week in numbers, for the recap's sheet. Nil when you logged nothing.
    var weekNumbers: () -> WeekNumbers? = { nil }
    /// How many people you follow, each time the feed loads: the star trails behind the tabs.
    var onFollowing: (Int) -> Void = { _ in }

    /// "Is this the Theo from your other 2 nights?" after someone joined from your link
    /// (`AppModel.joinedOffers`), and what to do with the answer.
    var joinedOffers: [JoinedLinkOffer] = []
    var onAnswerJoined: (JoinedLinkOffer, Bool) -> Void = { _, _ in }

    /// A night still to log (`LogNightCard`), and what its button and its X do.
    var logCard: LogNightCard? = nil
    var onLogCard: (LogNightCard) -> Void = { _ in }
    var onCloseLogCard: (LogNightCard) -> Void = { _ in }

    init(showScores: Bool, visit: Int = 0, joinedOffers: [JoinedLinkOffer] = [],
         onAnswerJoined: @escaping (JoinedLinkOffer, Bool) -> Void = { _, _ in },
         logCard: LogNightCard? = nil, onLogCard: @escaping (LogNightCard) -> Void = { _ in },
         onCloseLogCard: @escaping (LogNightCard) -> Void = { _ in },
         onOpenExplore: @escaping () -> Void = {}, onOpenPlace: @escaping (WeekPlace) -> Void = { _ in },
         onOpenRoute: @escaping (ExploreRoute) -> Void = { _ in },
         weekNumbers: @escaping () -> WeekNumbers? = { nil },
         onFollowing: @escaping (Int) -> Void = { _ in }) {
        self.showScores = showScores
        self.visit = visit
        self.joinedOffers = joinedOffers
        self.onAnswerJoined = onAnswerJoined
        self.logCard = logCard
        self.onLogCard = onLogCard
        self.onCloseLogCard = onCloseLogCard
        self.onOpenExplore = onOpenExplore
        self.onOpenPlace = onOpenPlace
        self.onOpenRoute = onOpenRoute
        self.weekNumbers = weekNumbers
        self.onFollowing = onFollowing
    }

    /// Whose nights the feed shows: the people you follow, and you. Your own posts sit in the
    /// feed like everyone else's; "Following" counts and the first-run screen still use the
    /// follows alone.
    static func feedAuthors(_ followed: [String], me: String?) -> [String] {
        guard let me, !me.isEmpty,
              !followed.contains(where: { $0.lowercased() == me.lowercased() }) else { return followed }
        return followed + [me]
    }

    nonisolated static func newPager() -> FeedPager<SBNight> {
        EngagementFeedLoader.newestPager()
    }

    /// Shown instead of a feed when there is no stored session.
    static let signedOutMessage = "You're signed out. Log in again to see your friends' nights."

    /// Following nobody yet: the feed explains itself (design/v3 First5Feed).
    private var showsFirstRun: Bool {
        feedShowsFirstRun(isLoading: isLoading, loadFailed: loadError != nil, followingCount: followedIds.count)
    }

    /// What shows in place of friends' nights (LoreCore `feedEmptyState`): the first-run card, or one
    /// line over Invite.
    private var emptyState: FeedEmptyState {
        feedEmptyState(isLoading: isLoading, loadFailed: loadError != nil, followedIds: followedIds,
                       nightOwnerIds: posts.map(\.ownerId), hasMore: hasMore)
    }

    /// Straight from sign-up: the night they just added leads, in no week's order, and what the feed asks
    /// waits for the next time. Finding friends goes under it.
    private var showsArrival: Bool {
        firstNight.nightId != nil && (isLoading || posts.first.map(firstNight.isIt) == true)
    }

    private var showsNightOutline: Bool { emptyState != .none && !showsArrival }

    var body: some View {
        // Where the hint cards and People you might know go among the nights (`feedLayout`).
        let flags = FeatureFlags.current
        let inline = showsFirstRun || !flags.hintCards ? [] : inlineHints
        // With the hint cards off, nothing goes among the nights (People you might know is in
        // Find Friends, #214).
        let layout = flags.hintCards
            ? feedLayout(nightCount: posts.count, inlineHints: inline.count, hasLead: hasLead)
            : FeedLayout()
        // The week's rhythm: what leads today, and the feed's order to its end.
        let today: WeekFeedPlan? = LaunchFlags.weekRhythm ? weekPlan : nil
        let arrived: Bool = showsArrival
        let week: WeekFeedPlan? = showsFirstRun || arrived ? nil : today
        let top: FeedTopCard? = arrived ? nil : topCard(today)
        VStack(spacing: Theme.spaceMD) {
            if showsRefresh {
                LineLoader().frame(maxWidth: .infinity).padding(.vertical, 4)
            }
            // One card at most. New Year's is RootView's, over the feed.
            switch top {
            // Only you see this, about your own nights, and only you decide.
            case .joined: JoinedLinkCards(offers: joinedOffers, onAnswer: onAnswerJoined)
            // "Were you out?" or the friends-went-out card.
            case .lastNight: leadCard
            case .tip: FirstTipSlot(.feed)
            case .logNight:
                if let logCard {
                    LogNightCardView(card: logCard, onLog: { onLogCard(logCard) }, onClose: { onCloseLogCard(logCard) })
                        .transition(.opacity)
                }
            case .week: if let today { weekLead(today) }
            case .invite: if !showsFirstRun { inviteButtons }
            // The guide's is in `FirstStepsFeed`.
            case .guide, .newYears, nil: EmptyView()
            }
            // The outline is where your first night goes, so it stays with a card above it.
            FirstStepsFeed(showsGuide: top == .guide, showsNight: showsNightOutline,
                           suggested: suggested, following: followingSuggested)
            if showsFirstRun, !arrived { firstRun(today, top: top) }

            if isLoading {
                ScreenLoading(screen: .nights, padding: 110)
            } else {
                if let loadError {
                    Text(loadError)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .tabSkyScrim()
                        .multilineTextAlignment(.center)
                }

                postsStack {
                    if let week {
                        ForEach(week.items, id: \.self) { item in weekRow(item, week) }
                        if loadMoreFailed, !isLoadingMore {
                            Button("Couldn't load more nights. Tap to retry.") { loadMore() }
                                .font(Theme.caption)
                                .tabSkyScrim()
                                .frame(maxWidth: .infinity).padding(.vertical, 8)
                        } else if isLoadingMore || !(week.items.last == .caughtUp) {
                            // Past the friends' pages: the extras load, then the feed ends warmly.
                            // `feedEnd` asks for the next page, for as long as this is here.
                            LineLoader().frame(maxWidth: .infinity).padding(.vertical, 8)
                                .onAppear { endOnScreen = true }
                                .onDisappear { endOnScreen = false }
                        }
                    } else {
                    if let top = layout.hintAtTop, top < inline.count {
                        placeCard(inline[top])
                    }
                    ForEach(Array(posts.enumerated()), id: \.element.id) { i, p in
                        FeedPostCard(post: binding(for: p), showScore: showScores)
                            .spruceCardBleed()
                            // The cards on screen when the feed opens rise in one after another.
                            .riseIn(i, scope: "feed")
                            .onAppear {
                                if p.id == posts.last?.id { loadMore() }
                            }
                            #if DEBUG
                            .background {
                                if ScreenshotHarness.feed?.scrollTo == p.id { ShotScrollTarget() }
                            }
                            #endif
                        if let h = layout.hintAfterNight[i], h < inline.count {
                            placeCard(inline[h])
                        }
                        if !showsFirstRun, layout.suggestionsAfterNight == i { suggestedRow }
                    }

                    if isLoadingMore {
                        LineLoader().frame(maxWidth: .infinity).padding(.vertical, 8)
                    } else if loadMoreFailed {
                        Button("Couldn't load more nights. Tap to retry.") { loadMore() }
                            .font(Theme.caption)
                            .tabSkyScrim()
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                    } else if FeedPaging.showsNextPageRow(hasMore: hasMore, isLoading: isLoading,
                                                          isRefreshing: isRefreshing,
                                                          isLoadingMore: isLoadingMore, failed: loadMoreFailed) {
                        // Asks again whenever the end of the feed is on screen with more to come. The
                        // last card asks too, once, and could be turned away.
                        Color.clear.frame(height: 1)
                            .onAppear { loadMore() }
                            .accessibilityHidden(true)
                    }
                    }
                }

                if showsFirstRun, arrived { firstRun(today, top: .invite) }

                if week == nil && !posts.isEmpty && !hasMore && !loadMoreFailed {
                    Text("You're all caught up.")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .tabSkyScrim()
                        .padding(.top, 6)
                }
            }
        }
        .loaderFades(isLoading)
        .onChange(of: tipFits && feedMix.isSetupTurn, initial: true) { _, fits in tips.feed(isFree: fits) }
        // One extra at a time: the guide asks about setting up, and the tip shows, on their turn.
        .onChange(of: feedMix.isSetupTurn, initial: true) { _, isOn in
            if LaunchFlags.weekRhythm { firstSteps.setupTurn(isOn) }
        }
        .onChange(of: setupState) { _, _ in settleMix() }
        .onChange(of: setupIsUp, initial: true) { _, isUp in if isUp { feedMix.saw(.setup, me: weekMeId) } }
        // The first in line has had long enough.
        .task(id: feedMix.choosingSince) {
            guard feedMix.choosingSince != nil else { return }
            try? await Task.sleep(nanoseconds: UInt64((FeedExtras.patience + 0.1) * 1_000_000_000))
            if !Task.isCancelled { settleMix() }
        }
        .modifier(SaveSheetHost(place: $savingPlace, lists: userLists, onClose: { Task { await weekSaved.refresh() } }))
        .sheet(isPresented: $showWeekNumbers) {
            if let week = weekNumbers() {
                WeeklyRecapView(recap: week.recap, streak: week.streak, isPresented: $showWeekNumbers, toShare: week.toShare)
            }
        }
        .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM)
        .padding(.bottom, TabBarClearance.bottom)
        .background(alignment: .top) {
            PullToRefreshProbe(onPull: { Task { await refresh(pulled: true) } })
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
        .task { await loadFirstPage() }
        // Not from the loader's own appearing: that comes once, and was turned away when something
        // was still loading, or the feed was covered. It then spun for good (Noah, Dec 30 2026).
        .onChange(of: feedEnd) { _, end in
            guard end.onScreen else { return }
            loadMore()
            syncWeekPaging()
        }
        .riseInScope("feed")
        .task { if LaunchFlags.weekRhythm && SupabaseAPI.shared.isLoggedIn { await weekSaved.refresh() } }
        .sheet(item: $weekShare) { post in
            ShareCardEditor(data: FeedPostCard.shareData(for: post, showScore: showScores),
                            isPresented: Binding(get: { weekShare != nil }, set: { if !$0 { weekShare = nil } }),
                            textLinkNightId: FeedPostCard.textLinkNightId(post))
        }
        .signedPhotoReload(id: 0) { await resignPhotos() }
        .onChange(of: visit) { _, _ in
            guard FeedPaging.reloadsOnReturn(loadedAt: loadedAt, now: Date(), wasAway: awaySinceLoad,
                                             failed: loadError != nil || showsSaved, ownNightsThen: ownNightsAtLoad,
                                             ownNightsNow: Self.ownNights) else { return }
            Task { await refresh() }
        }
        // Back online: what couldn't load does now, in place.
        .onReceive(NotificationCenter.default.publisher(for: ConnectionWatch.cameBack)) { _ in
            if showsSaved || loadError != nil { Task { await refresh() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .ownNightClosed)) { note in
            guard let id = note.object as? String else { return }
            Task { await reloadOwnNight(id) }
        }
        // Explore's cards lead with these nights' photos (ExplorePhotos.swift): no second fetch.
        .onChange(of: posts.allPhotoURLs, initial: true) { _, _ in ExplorePhotoIndex.shared.record(posts) }
        // Explore's week sections read the feed's nights (neighbourhoods, favorites, "often next").
        .onChange(of: posts.map(\.id), initial: true) { _, _ in
            if LaunchFlags.weekRhythm { WeekNightIndex.shared.record(posts, me: weekMeId) }
        }
        .task {
            await AfterLaunch.shared.wait()
            guard !Task.isCancelled else { return }
            await loadInviteCode()
            await loadSuggested()
        }
        .task { await blocks.refresh() }
        // "Were you out?" left up since the morning is put away on coming back at night.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !isMorningPromptTime(now: Date(), calendar: .current) { wereYouOut = nil }
            // Back after a while, at the top of the feed: that's opening it again.
            if phase == .background {
                feedMix.wentAway()
                wasAway = true
                awaySinceLoad = true
            }
            if phase == .active, wasAway {
                wasAway = false
                if followsChanged { Task { await reloadIfFollowsChanged() } }
            }
            if phase == .active, LaunchFlags.weekRhythm, feedMix.cameBack(items: weekPlan.items) { settleMix() }
        }
        // Following or unfollowing changes the feed's audience, wherever it happens: the
        // suggested row, Find Friends, or someone's profile page. Every one of them posts
        // this, so it is the only trigger. (Watching `followingSuggested` as well loaded
        // the feed twice for each follow made from the suggested row.) The nights wait until you
        // leave the feed or load it again: changing at once, the page jumped under the finger that
        // had just tapped Follow (Noah, Dec 29 2026).
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
            if let change = followStateChange(note) { newFollows.heard(change.state, of: change.userId) }
            followsChanged = true
            catchUpIfAway()
        }
        .onChange(of: tabPageHidden) { _, _ in catchUpIfAway() }
        // A block takes that person's nights and tags off the screen straight away. The rest waits
        // as a follow does: the server has dropped the follow, so the pages are counted differently.
        .onChange(of: blocks.ids) { _, _ in
            hideBlocked()
            newFollows.leaveOut(blocks.ids)
            followsChanged = true
            catchUpIfAway()
        }
        .sheet(item: $inviteShare) { share in
            ShareSheet(items: [share.text])
        }
        .sheet(item: $lastNight, onDismiss: {
            // A reaction or a comment made in there shows on the card behind it.
            Task { await loadSocial() }
        }) { request in
            LastNightSheet(nightDate: request.nightDate, posts: request.posts, showScores: showScores,
                           onClose: { lastNight = nil })
        }
        // "Rank it too" from a card in that sheet: close it, so RootView can present ranking.
        .onReceive(RankTooRouter.shared.$request) { request in
            if request != nil { lastNight = nil }
        }
        .sheet(isPresented: $showAllSuggested) {
            SuggestedFollowsListView(suggested: suggested, reasons: suggestionReasons,
                                     following: $followingSuggested, onClose: { showAllSuggested = false })
        }
        .sheet(item: $findFriends, onDismiss: {
            Task { await reloadIfFollowsChanged() }
        }) { entry in
            if LaunchFlags.exploreTab {
                // Explore v1: Find friends is gone; its contacts and invites live in search.
                PeopleSearchSheet(startWithContacts: entry == .syncContacts)
            } else {
            NavigationStack {
                FindFriendsView(syncContactsOnAppear: entry == .syncContacts)
                    .navigationTitle("Find friends")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("Done") { findFriends = nil }
                                .foregroundColor(Theme.accent)
                        }
                    }
            }
            }
        }
        // Profiles opened from a card, a tag or a suggestion are presented from here, so a
        // feed reload underneath can't close one. They show that person's nights the way
        // this feed does: numbers once the signed-in user's scores unlock.
        .friendProfileHost()
        .environment(\.nightScoresVisible, showScores)
    }

    /// Between the night cards: each is its own card now (layout spruce-up 2), so they sit
    /// closer than the 32 pt the open cards needed; the week's rhythm sets them 12 pt apart, as
    /// its mockup does.
    static var postSpacing: CGFloat { LaunchFlags.weekRhythm ? 12 : Theme.spaceMD }

    /// The cards, built as they scroll into view. PR screenshots that scroll to a card build every
    /// card at once instead: a lazy stack never builds one far down the feed (at XL text), so
    /// `ShotScrollTarget` behind it would never run.
    @ViewBuilder private func postsStack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        #if DEBUG
        if ScreenshotHarness.feed?.scrollTo != nil {
            VStack(spacing: Self.postSpacing, content: content)
        } else {
            LazyVStack(spacing: Self.postSpacing, content: content)
        }
        #else
        LazyVStack(spacing: Self.postSpacing, content: content)
        #endif
    }

    /// The one card above the nights.
    private func topCard(_ plan: WeekFeedPlan?) -> FeedTopCard? {
        var waiting = waitingCards
        if firstSteps.card != nil { waiting.insert(.guide) }
        if tipIsUp { waiting.insert(.tip) }
        if !isLoading {
            // Inviting needs a connection, so not over last time's feed. With no friend's night yet it goes
            // before an idea for the week, and after your own week.
            if showsFirstRun || !showsSaved { waiting.insert(.invite) }
            if plan?.recap?.hasYourNight == true || (emptyState == .none && (plan?.recap != nil || plan?.lead != nil)) {
                waiting.insert(.week)
            }
        }
        return FeedTopCard.pick(waiting)
    }

    /// What's waiting to ask something, whether the tip is up or not.
    private var asking: FeedTopCard? { FeedTopCard.pick(waitingCards.union(firstSteps.card == nil ? [] : [.guide])) }

    /// The ones that go before the guide.
    private var waitingCards: Set<FeedTopCard> {
        var waiting: Set<FeedTopCard> = []
        if firstSteps.newYearsCard { waiting.insert(.newYears) }
        if !joinedOffers.isEmpty { waiting.insert(.joined) }
        if hasLead { waiting.insert(.lastNight) }
        if showsLogCard { waiting.insert(.logNight) }
        return waiting
    }

    /// The setup tips' turn: the feed's first-open tip, or the guide asking who you go out with or
    /// about a plan. Not while a card above is asking about a real night or person.
    private var setupState: FeedExtraState {
        guard firstSteps.ready || firstSteps.record.retired, tips.isKnown else { return .waiting }
        let above = FeedTopCard.pick(waitingCards)
        if tips.wantsFeed, FirstTips.feedIsFree(isLoaded: true, topCard: above, logCard: logCard) { return .ready }
        return above == nil && firstSteps.wantsSetup ? .ready : .nothing
    }

    /// Seen, not only up: the guide behind first run would use up the turn, and the tip would lose its place.
    private var setupIsUp: Bool { tips.feedInSight && feedMix.isSetupTurn && (tipIsUp || asking == .guide) }

    private var tipIsUp: Bool { tips.showing == .feed }

    /// The feed is in, and what's waiting at its top isn't about a real night or person.
    private var tipFits: Bool {
        let isLoaded = !isLoading && loadError == nil && (firstSteps.ready || firstSteps.record.retired)
        return firstNight.nightId == nil && FirstTips.feedIsFree(isLoaded: isLoaded, topCard: asking, logCard: logCard)
    }

    /// The feed is in and the guide has had its say, so the card never comes up only to be replaced.
    private var showsLogCard: Bool {
        guard let logCard, !isLoading, firstSteps.ready || firstSteps.record.retired else { return false }
        return logCard.shows(besideGuide: firstSteps.card?.question, record: firstSteps.record,
                             outlineShown: emptyState != .none && firstSteps.isDrawn(.night),
                             now: Date(), calendar: .current)
    }

    /// The invite button and Find Friends, once the user follows someone.
    @ViewBuilder private var inviteButtons: some View {
        // No friend's night yet: one warm line over the invite button, and your own nights
        // (if any) under it.
        if emptyState == .invite {
            Text(EmptyStates.feedInvite.line)
                .font(Theme.body).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Big invite button
        Button(action: { Task { await prepareInviteAndShare() } }) {
            HStack(spacing: Theme.spaceSM) {
                if preparingInvite {
                    ProgressView().progressViewStyle(RouteProgressStyle(inTint: true)).tint(Facelift.Colors.ink)
                } else {
                    Image(systemName: "envelope.fill").font(Theme.body)
                }
                Text("Invite friends to Lore").font(Theme.body).fontWeight(.semibold)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // Large text needs the width; the envelope already says what it is.
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "square.and.arrow.up").font(Theme.body)
                }
            }
            .foregroundColor(Facelift.Colors.ink)
            .padding(.horizontal, Theme.spaceLG).padding(.vertical, 14)
            .background { FaceliftAccentGround(shape: Capsule()) }
        }
        .disabled(preparingInvite)
        inviteErrorLine

        // Find friends (secondary). Explore v1: people are found from Explore's search bar, not
        // a feed button. The feed's empty line is the one over Invite (`emptyState`).
        if !LaunchFlags.exploreTab {
        HStack {
            Spacer()
            Button(action: { FaceliftHaptics.play(.open); findFriends = .browse }) {
                HStack(spacing: 5) {
                    Image(systemName: "person.badge.plus").font(Theme.caption)
                    Text("Find friends").font(Theme.caption).fontWeight(.semibold)
                }
                .foregroundColor(Theme.accent)
                .padding(.horizontal, Theme.spaceMD).padding(.vertical, 7)
                .background(Theme.accentWash).cornerRadius(Theme.radiusLG)
            }
            }
        }
    }

    /// Following nobody: two ways to find friends, and "Invite friends" as the screen's one primary
    /// button. While a card above is asking something, that's the one thing to do, and all of this
    /// waits. Under your week, only people you might know.
    @ViewBuilder private func firstRun(_ plan: WeekFeedPlan?, top: FeedTopCard?) -> some View {
        // Your first follows, made right here: the page waits for you, not the other way round.
        if !newFollows.isEmpty {
            PrimaryButton(title: "See their nights") { Task { await refresh() } }
        }
        if top == .invite {
            FeedFirstRunCard(
                onSync: { findFriends = .syncContacts },
                onSearch: { findFriends = .browse })
        }
        if top == .invite || top == .week, let plan, let item = feedMix.extra?.item, plan.items.contains(item) {
            extraRow(item, plan)
        }
        if top == .invite {
            PrimaryButton(title: "Invite friends", disabled: preparingInvite, busy: preparingInvite) { Task { await prepareInviteAndShare() } }
                .padding(.top, Theme.spaceSM)
            inviteErrorLine
        }
    }

    /// Under the Invite button it belongs to, the way Find Friends shows the same line.
    @ViewBuilder private var inviteErrorLine: some View {
        if let inviteError {
            Text(inviteError)
                .font(Theme.caption).foregroundColor(Theme.accent)
                .fixedSize(horizontal: false, vertical: true)
                .tabSkyScrim()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func loadInviteCode() async {
        if let code = await SupabaseAPI.shared.fetchMyInviteCode() {
            inviteCode = code
        }
    }

    /// Opens the share sheet only with a code in the text: signup needs it, so a bare link
    /// would be a dead end. Without one it says so under the button.
    private func prepareInviteAndShare() async {
        guard !preparingInvite else { return }
        FaceliftHaptics.play(.open)
        preparingInvite = true
        inviteError = nil
        await loadInviteCode()
        preparingInvite = false
        switch inviteShareAction(code: inviteCode ?? SupabaseAPI.shared.myInviteCode,
                                 username: SupabaseAPI.shared.storedUsername) {
        case .share(let message): inviteShare = InviteShareText(text: message)
        case .failed(let text): inviteError = text
        }
    }

    /// People you might know: the server's suggestions merged with contacts already matched
    /// (when access was granted earlier). Without the server's suggestions, contacts only, as
    /// before (`EngagementSuggestions`).
    private func loadSuggested() async {
        // Asked for, with or without an answer.
        defer {
            suggestionsKnown = true
            settleMix()
        }
        var contacts: [SBProfile] = []
        // Contacts-based suggestions if already permitted (main's canRead: full or limited access).
        if ContactSync.permissionStatus().canRead {
            contacts = await ContactsOnLore.forFeed()
        }
        let merged = await EngagementSuggestions.load(service: engagement, contacts: contacts,
                                                      blocked: SupabaseAPI.shared.blockedIds)
        guard !merged.people.isEmpty else { return }
        suggested = merged.people
        suggestionReasons = merged.reasons
        // A failed check says nothing: people you follow must not turn back to "Follow".
        if let following = try? await SupabaseAPI.shared.followingAmong(merged.people.map { $0.id }) {
            followingSuggested = following
        }
    }

    /// Drops what is already loaded from anyone on the block list. The queries leave the same
    /// people out, and the database hides them by itself; this is only for what is on screen.
    private func hideBlocked() {
        posts.removeAll { blocks.contains($0.ownerId) }
        posts.removeFriendPhotos(addedBy: blocks.ids)
        weekOwn.removeFriendPhotos(addedBy: blocks.ids)
        for i in posts.indices where posts[i].tagged.contains(where: { blocks.contains($0.id) }) {
            posts[i].tagged.removeAll { blocks.contains($0.id) }
        }
        suggested.removeAll { blocks.contains($0.id) }
    }

    private func binding(for post: FeedPost) -> Binding<FeedPost> {
        Binding(
            get: { posts.first { $0.id == post.id } ?? post },
            set: { newVal in if let i = posts.firstIndex(where: { $0.id == post.id }) { posts[i] = newVal } }
        )
    }

    // MARK: Loading

    /// Page 0, from scratch. The first load, pull to refresh, and the reload after
    /// Find Friends all come through here.
    @MainActor
    private func loadFirstPage() async {
        #if DEBUG
        // PR screenshots only: made-up nights, with no session and no network.
        // The nights are picked the way the server query picks them: the follows, and you.
        if LoadingShots.isOn { return }
        if let demo = ScreenshotHarness.feed {
            let authors = Set(FeedView.feedAuthors(demo.followed, me: demo.me).map { $0.lowercased() })
            posts = demo.nights.filter { authors.contains($0.ownerId?.lowercased() ?? "") }
            followedIds = demo.followed
            onFollowing(demo.followed.count)
            isLoading = false
            return
        }
        #endif
        let api = SupabaseAPI.shared
        guard api.isLoggedIn else {
            // No stored session. RootView only shows while signed in, so this shouldn't
            // happen; if it does, say so instead of showing anything that looks like a feed.
            generation += 1
            loadMoreTask?.cancel()
            posts = []
            followedIds = []
            hasMore = false
            isLoadingMore = false
            loadMoreFailed = false
            loadError = FeedView.signedOutMessage
            isLoading = false
            return
        }
        // Last time's feed at once. The page that comes back takes its place, card for card.
        if posts.isEmpty, isLoading, let saved = SavedFeed.load() {
            posts = saved.nights.map { $0.night(base: api.base).toFeedPost() }
            followedIds = saved.followedIds
            onFollowing(saved.followedIds.count)
            showsSaved = true
            isLoading = false
        }
        let owner = api.userId
        // As they are before the load: a night saved while it's out is still news to the next visit.
        let askedAt = Date()
        let ownNights = Self.ownNights
        // Follows, page 0 and the like/comment counts: until the feed is fully filled in.
        let perf = PerfSignpost.begin("feed.firstPage")
        defer { PerfSignpost.end(perf) }
        // The week's rhythm starts over with the friends' pages, and reads the seen nights again.
        // A feed already read to its end keeps its end while it loads again, instead of a loader
        // coming back at the bottom each time.
        let hadEnded = weekPaging.finished && !posts.isEmpty
        if !hadEnded { weekPaging = WeekFeedPaging() }
        weekSeen = WeekSeenStore.shared.seen
        // The nights you've just scrolled past join the ones you've seen, rather than vanish.
        // (A new day's order waits for the counts instead.)
        if !hasMore, seenAgain.hasStarted() { buildSeenAgain() }
        generation += 1
        let gen = generation
        loadMoreTask?.cancel()
        isLoadingMore = false
        // The relevance feed doesn't need the follows, so both are asked for at once.
        let service = engagement
        let ranked = Task { try await service.fetchRankedFeedBatch(offset: 0) }
        defer { ranked.cancel() }
        // Before the follows are read: one made meanwhile still waits for the next load.
        let waited = followsChanged, waitedFor = newFollows
        followsChanged = false
        newFollows = NewFollows()
        do {
            let ids = try await api.fetchFollowedIds()
            // The relevance feed while it lasts (#198), then main's newest-first pager. The
            // newest-first pages are the follows and you (#270); with
            // 20261216165822_ranked_feed_own_nights.sql the relevance feed ranks your nights in
            // too. Following nobody, your nights still load once the relevance feed runs out.
            var fresh = EngagementFeedLoader.Cursor()
            var nights = try await EngagementFeedLoader.next(
                &fresh, followedIds: FeedView.feedAuthors(ids, me: api.userId), service: service,
                newest: { try await api.fetchFeed(followedIds: $0, offset: $1) },
                firstRanked: {
                    try await withTaskCancellationHandler { try await ranked.value } onCancel: { ranked.cancel() }
                })
            // Loading again brings back as much as was on screen, so the feed doesn't drop to its first
            // page, with a loader under it, each time you follow someone or come back to Lore.
            var pages = 1
            while FeedPaging.refreshGoesOn(shown: posts.count, loaded: nights.count, hadEnded: hadEnded,
                                           hasMore: fresh.hasMore, pages: pages) {
                guard gen == generation else { return }
                var next = fresh
                guard let more = try? await EngagementFeedLoader.next(
                    &next, followedIds: FeedView.feedAuthors(ids, me: api.userId), service: service,
                    newest: { try await api.fetchFeed(followedIds: $0, offset: $1) },
                    previousAuthors: nights.suffix(feedSpreadMaxRun).map(\.userId)) else { break }
                var seen = Set(nights.map { $0.id.lowercased() })
                nights += more.filter { seen.insert($0.id.lowercased()).inserted }
                fresh = next
                pages += 1
            }
            guard gen == generation else { return }
            let previous = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var page = nights.map { night in
                var post = night.toFeedPost()
                if let old = previous[post.id] { post.keepSocial(of: old) }
                return post
            }
            // The first page waits a moment for its stars and Hall of Fame lines, so its cards don't
            // grow once they're on screen. Slower than that, they come in on their own.
            if previous.isEmpty || showsSaved {
                let known = await Self.addMarks(to: &page, within: Self.marksWait)
                guard gen == generation else { return }
                // A star or a comment made on a saved card during that wait is newer than the page.
                cameWithMarks = known.subtracting(page.keepSocialChanges(from: posts, since: previous))
            }
            posts = page
            // Someone blocked while this loaded.
            hideBlocked()
            posts = firstNight.onTop(posts)
            followedIds = ids
            onFollowing(ids.count)
            showsSaved = false
            loadedAt = askedAt
            awaySinceLoad = false
            ownNightsAtLoad = ownNights
            Task.detached(priority: .utility) { SavedFeed.save(nights, followedIds: ids, owner: owner) }
            cursor = fresh
            hasMore = fresh.hasMore
            if hadEnded, fresh.hasMore { weekPaging = WeekFeedPaging() }
            loadError = nil
            loadMoreFailed = false
        } catch {
            if waited { followsChanged = true }
            newFollows.putBack(waitedFor)
            // Whatever was already on screen stays. With nothing loaded that is the empty
            // state.
            if gen == generation && !isCancellation(error) {
                // With nights on screen and no connection, the quiet line at the top says it.
                loadError = !posts.isEmpty && ConnectionWatch.isConnectionError(error)
                    ? nil : "Couldn't load your feed. Pull down to try again."
            }
        }
        AfterLaunch.shared.open()
        if gen == generation {
            isLoading = false
            if showsRefresh { feedMix.startOver() }
            settleMix()
            // Together: the cards' counts, the hints, and your own nights, so Monday's recap can say
            // your night's rank from the start.
            async let hints: Void = loadEngagement()
            async let mine: Void = loadWeekMine(always: showsRefresh)
            await loadSocial()
            await hints
            await mine
            // A newer load finishes on its own.
            guard gen == generation else { return }
            syncWeekPaging()
            await loadTrending()
            // The next page is on its way before you get there. (A refresh asks once it's over.)
            if gen == generation { loadMore() }
        }
    }

    /// What decides whether the feed's end asks for more. Any change asks again.
    private struct FeedEnd: Equatable {
        let onScreen: Bool
        let busy: Bool
        let countsLoading: Bool
        let hasMore: Bool
        let nights: Int
        let generation: Int
        let paging: WeekFeedPaging
    }

    private var feedEnd: FeedEnd {
        FeedEnd(onScreen: endOnScreen, busy: isLoading || isRefreshing || isLoadingMore || loadMoreFailed,
                countsLoading: countsLoading, hasMore: hasMore, nights: posts.count, generation: generation,
                paging: weekPaging)
    }

    /// Signs the loaded cards' photo links again before they run out, and those of your own nights
    /// that the recap and On this day show. The pages, the scroll position and the likes stay as
    /// they are. Nothing to do before the first page is in.
    @MainActor
    private func resignPhotos() async {
        let urls = posts.allPhotoURLs + weekMine.allPhotoURLs
        guard !urls.isEmpty else { return }
        let links = await SupabaseAPI.shared.refreshedPhotoLinks(urls)
        guard !Task.isCancelled else { return }
        // Before the cards: their change draws the feed again, places' photos included.
        WeekNightIndex.shared.replacePhotoURLs(links)
        posts.replacePhotoURLs(links)
        weekOwn.replacePhotoURLs(links)
    }

    /// Like and comment counts arrive after the cards, in their own request, so a
    /// slow or failed one never holds up or empties the feed. On failure the
    /// counts stay as they are.
    @MainActor
    private func loadSocial() async {
        let ids = posts.filter { $0.isServerNight }.map { $0.id }
        let likedBefore = Dictionary(posts.map { ($0.id, $0.likedByMe) }, uniquingKeysWith: { first, _ in first })
        // A reaction made while this is out, here or on another view of the night, is newer.
        let stamps = ReactionWrites.shared.stamps(ids)
        countsLoading = true
        defer {
            countsLoading = false
            Task { await loadReactionsAndHallOfFame(ids) }
        }
        guard let rows = try? await SupabaseAPI.shared.fetchNightSocial(nightIds: ids) else { return }
        posts.apply(rows, likedBefore: likedBefore, stamps: stamps)
        seenAgain.received(posts, ids: Set(rows.map { $0.nightId.lowercased() }))
    }

    /// Who reacted with which star, and the Hall of Fame marks, in their own requests after the
    /// counts. A failed one leaves the cards as they are. A reaction tapped while this was out
    /// is newer than the answer, so that card keeps yours.
    @MainActor
    private func loadReactionsAndHallOfFame(_ ids: [String]) async {
        defer {
            reactionsKnown = true
            settleMix()
        }
        let ids = ids.filter { !cameWithMarks.contains($0) }
        cameWithMarks = []
        guard !ids.isEmpty else { return }
        let api = SupabaseAPI.shared
        let mineBefore = Dictionary(posts.map { ($0.id, $0.myReaction) }, uniquingKeysWith: { first, _ in first })
        let stamps = ReactionWrites.shared.stamps(ids)
        async let reactions = api.fetchReactions(nightIds: ids)
        async let flags = api.fetchHallOfFameFlags(nightIds: ids)
        async let people = api.fetchHallOfFamePeople(nightIds: ids)
        let (r, f, p) = await (reactions, flags, people)
        posts.apply(reactions: r, flags: f, people: p, asked: ids, mineBefore: mineBefore, stamps: stamps, me: api.userId)
    }

    /// The longest the first page waits for its marks.
    private static let marksWait: Double = 0.6

    /// Who reacted and the Hall of Fame marks, on cards that aren't on screen yet. Left as they are when
    /// the answer takes longer than `seconds`. The nights it has all of them for.
    @MainActor
    private static func addMarks(to page: inout [FeedPost], within seconds: Double) async -> Set<String> {
        let ids = page.filter { $0.isServerNight }.map(\.id)
        guard !ids.isEmpty else { return [] }
        let api = SupabaseAPI.shared
        let mineBefore = Dictionary(page.map { ($0.id, $0.myReaction) }, uniquingKeysWith: { first, _ in first })
        let stamps = ReactionWrites.shared.stamps(ids)
        typealias Marks = (reactions: [String: [NightReaction]]?, flags: Set<String>?, people: [String: [HallOfFamePerson]]?)
        let marks = await withTaskGroup(of: Marks?.self) { group in
            group.addTask {
                async let reactions = api.fetchReactions(nightIds: ids)
                async let flags = api.fetchHallOfFameFlags(nightIds: ids)
                async let people = api.fetchHallOfFamePeople(nightIds: ids)
                return await (reactions, flags, people)
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let marks else { return [] }
        page.apply(reactions: marks.reactions, flags: marks.flags, people: marks.people, asked: ids,
                   mineBefore: mineBefore, stamps: stamps, me: api.userId)
        return marks.reactions != nil && marks.flags != nil && marks.people != nil ? Set(ids) : []
    }

    /// Your own nights as they'd show in the feed. One still being saved, or edited, reads as different
    /// once it's on the server: a feed loaded before then didn't have it.
    @MainActor
    private static var ownNights: Set<String> {
        let me = SupabaseAPI.shared.userId ?? ""
        let waiting = Set((OnlyMeHost.model?.outbox?.nights(for: me) ?? []).map { $0.id.lowercased() })
        return Set(MyNightsSnapshot.shared.db.evenings.values.map { night in
            let details = [night.id, night.title, night.person, night.date] + night.stopIds
            return (details + (waiting.contains(night.id.lowercased()) ? ["waiting"] : [])).joined(separator: "|")
        })
    }

    @MainActor
    private func refresh(pulled: Bool = false) async {
        guard !isLoading else { return }
        if pulled { showsRefresh = true }
        // Asked for while one is running: run once more afterwards. The running one may
        // have read the follow list before the follow that asked for this one landed.
        if isRefreshing { refreshQueued = true; return }
        isRefreshing = true
        // Its own request, so the feed never waits for it.
        Task { await LeftNightsStore.shared.refresh() }
        repeat {
            refreshQueued = false
            await loadFirstPage()
        } while refreshQueued
        isRefreshing = false
        showsRefresh = false
        loadMore()
    }

    /// Your own night was open: its card shows what it says now, or goes when you deleted it.
    @MainActor
    private func reloadOwnNight(_ id: String) async {
        if MyNightsSnapshot.shared.db.ownNightId(id) == nil, OnlyMeHost.model?.serverLibraryApplied == true {
            posts.removeAll { $0.nightId == id }
            OfflineCopies.drop(night: id)
        } else if let night = try? await SupabaseAPI.shared.fetchFeedNight(id: id),
                  let i = posts.firstIndex(where: { $0.nightId == id }) {
            var fresh = night.toFeedPost()
            fresh.keepSocial(of: posts[i])
            fresh.takeOwnRank(from: OnlyMeHost.model)
            posts[i] = fresh
        }
        // The recap and On this day read your nights from here.
        if weekOwn.loaded { await weekOwn.refresh() }
    }

    /// On another tab, where nobody sees the page change.
    private func catchUpIfAway() {
        guard followsChanged, tabPageHidden else { return }
        Task { await reloadIfFollowsChanged() }
    }

    /// Following or unfollowing changes whose nights belong here.
    @MainActor
    private func reloadIfFollowsChanged() async {
        guard !isLoading,
              let ids = try? await SupabaseAPI.shared.fetchFollowedIds(),
              Set(ids) != Set(followedIds) else { return }
        await refresh()
    }

    /// Starts loading the next page, unless one is already loading or there isn't one.
    private func loadMore() {
        guard hasMore, !isLoadingMore, !isLoading, !isRefreshing else { return }
        isLoadingMore = true
        loadMoreFailed = false
        let gen = generation
        loadMoreTask = Task { await appendNextPage(generation: gen) }
    }

    @MainActor
    private func appendNextPage(generation gen: Int) async {
        do {
            // Works on a copy, so a load that is stale or fails leaves the feed where it was.
            // When the relevance feed hands over to newest first, the first newest pages can be
            // nights already on screen. Those are dropped, and a load that adds nothing goes on
            // (nothing new at the bottom would trigger the next one) until something lands or
            // the feed ends.
            let people = followedIds
            var next = cursor
            var added = 0
            repeat {
                let nights = try await EngagementFeedLoader.next(
                    &next, followedIds: FeedView.feedAuthors(people, me: SupabaseAPI.shared.userId),
                    service: engagement,
                    newest: { try await SupabaseAPI.shared.fetchFeed(followedIds: $0, offset: $1) },
                    previousAuthors: posts.suffix(feedSpreadMaxRun).map { $0.ownerId ?? "" })
                guard gen == generation, !Task.isCancelled else { return }
                var seen = Set(posts.map { $0.id })
                let fresh = nights.filter { seen.insert($0.id).inserted }.map { $0.toFeedPost() }
                posts.append(contentsOf: fresh)
                added = fresh.count
            } while added == 0 && next.hasMore
            // Someone blocked while this loaded.
            hideBlocked()
            cursor = next
            hasMore = next.hasMore
        } catch {
            // A refresh that replaced this load has already reset the paging state.
            guard gen == generation, !Task.isCancelled else { return }
            loadMoreFailed = true
        }
        // A newer first page has its own paging state: an old load must not clear its flag.
        guard gen == generation else { return }
        // Before the likes and comments: a card appearing while they load can ask for the next page.
        isLoadingMore = false
        await loadSocial()
        if gen == generation { syncWeekPaging() }
    }
}

// MARK: - The week's rhythm

extension FeedView {
    /// Your own nights, for the recap's rank and On this day.
    fileprivate var weekMine: [FeedPost] { weekOwn.posts }

    /// Your account id: the session's, or the made-up account's on PR screenshots.
    fileprivate var weekMeId: String? {
        #if DEBUG
        if let demo = ScreenshotHarness.feed { return demo.me }
        #endif
        return SupabaseAPI.shared.userId
    }

    /// The curated places for "Lore picks in your neighborhoods" (the bundled New York list).
    static let weekCatalog: [WeekPlace] = NightRecommendationCatalog.newYork.all
        .map { WeekPlace(name: $0.name, area: $0.neighborhood) }

    /// What the feed shows today, from what has loaded (`WeekFeedPlan`).
    fileprivate var weekPlan: WeekFeedPlan {
        let me = weekMeId
        let asked = WeekFeedInputs(nights: posts.map { $0.weekNight(me: me) }, mine: weekMine.map { $0.weekNight(me: me) },
                                   saved: weekSaved.places, index: WeekNightIndex.shared.nights, seen: weekSeen,
                                   catalog: Self.weekCatalog, seenAgain: hasMore ? [] : seenAgain.lineup,
                                   seenLines: seenAgain.lines, extra: feedMix.extra, recapClosed: recapIsClosed,
                                   finished: weekPaging.finished,
                                   now: Date(), calendar: .current)
        return lastWeekPlan.value(for: asked) { asked.plan() }
    }

    /// This week's recap was put away with its X.
    fileprivate var recapIsClosed: Bool {
        guard let week = WeekRhythm.recapWeek(at: Date(), calendar: .current) else { return false }
        return closedRecap == week.start || WeeklyRecapStore.isDismissed(week.start, userId: weekMeId)
    }

    private func closeRecap() {
        guard let week = WeekRhythm.recapWeek(at: Date(), calendar: .current) else { return }
        WeeklyRecapStore.dismiss(week.start, userId: weekMeId)
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : Facelift.Motion.quick) { closedRecap = week.start }
    }

    /// A night's cover, from the loaded cards or your own nights.
    fileprivate func weekCover(_ nightId: String) -> String? {
        (posts.first { $0.id == nightId } ?? weekMine.first { $0.id == nightId })?.photosCoverFirst.first
    }

    fileprivate func weekPhotos(_ lead: WeekLead) -> [String?] {
        lead.photoKeys.map { key in
            lead.photosAreNights ? weekCover(key) : WeekNightIndex.shared.placePhotos[key]
        }
    }

    /// Opens a place on Explore's map, with the plus button's tap. With none, Explore as it is.
    fileprivate func openOnMap(_ place: WeekPlace?) {
        FaceliftHaptics.play(.logTap)
        guard let place else { return onOpenExplore() }
        onOpenPlace(place)
    }

    /// The lead: last week's recap, or Thursday's and Saturday's plan from a saved place. 12 pt from the screen's edge.
    @ViewBuilder fileprivate func weekLead(_ week: WeekFeedPlan) -> some View {
        Group {
            if let recap = week.recap {
                WeekRecapCard(recap: recap,
                              photos: Dictionary(recap.tiles.map { ($0.id, weekCover($0.id) ?? "") }.filter { !$0.1.isEmpty },
                                                 uniquingKeysWith: { a, _ in a }),
                              onOpen: { n in
                                  // A tile opens its night, the way the Last night sheet shows one.
                                  if let post = posts.first(where: { $0.id == n.id }) ?? weekMine.first(where: { $0.id == n.id }) {
                                      FaceliftHaptics.play(.open)
                                      lastNight = LastNightRequest(nightDate: post.nightDate ?? n.nightDate, posts: [post])
                                  }
                              },
                              onAll: {
                                  FaceliftHaptics.play(.open)
                                  let ids = Set(week.recap?.tiles.map(\.id) ?? [])
                                  guard let last = WeekRhythm.recapWeek(at: Date(), calendar: .current) else { return }
                                  let all = LastNightRequest.weekNights(posts: posts, mine: weekMine, week: last, tiles: ids)
                                  lastNight = LastNightRequest(nightDate: last.start, posts: all)
                              },
                              // Your phone's own library counts it: nothing to open until it has loaded.
                              onNumbers: recap.hasYourNight && weekNumbers() != nil ? {
                                  FaceliftHaptics.play(.open)
                                  showWeekNumbers = true
                              } : nil,
                              onClose: closeRecap)
            } else if let lead = week.lead {
                WeekLeadRow(kicker: lead.kicker, title: lead.title, line: lead.line, photos: weekPhotos(lead),
                            place: lead.showsStart ? lead.plan?.start : nil,
                            action: { openOnMap(lead.plan?.start) })
            }
        }
        .padding(.horizontal, 12 - Theme.pageEdge)
        .padding(.bottom, 18)
    }

    /// One row under the lead.
    @ViewBuilder fileprivate func weekRow(_ item: WeekFeedItem, _ week: WeekFeedPlan) -> some View {
        switch item {
        case .label(let text):
            WeekBandLabel(text: text, bottom: 0)
        case .night(let id, _):
            if let post = posts.first(where: { $0.id == id }) {
                VStack(alignment: .leading, spacing: 10) {
                    if let source = week.sources[id] { WeekSourceLine(text: source) }
                    FeedPostCard(post: binding(for: post), showScore: showScores)
                }
                .onAppear {
                    WeekSeenStore.shared.markSeen(id)
                    seenAgain.saw(post)
                    feedMix.saw(id, in: week.items)
                    if feedMix.extra?.content == .popular(id) { feedMix.saw(.popular, me: weekMeId) }
                    if id == posts.last?.id { loadMore() }
                }
                .onDisappear { feedMix.left(id) }
                .onChange(of: post.comments) { _, _ in seenAgain.saw(post) }
                #if DEBUG
                .background {
                    if ScreenshotHarness.feed?.scrollTo == id { ShotScrollTarget() }
                }
                #endif
            }
        case .people, .trending, .dayRow, .picks:
            extraRow(item, week)
        case .onThisDay:
            if let n = week.onThisDay {
                WeekOnThisDayCard(night: n, photoURL: weekCover(n.id)) {
                    if let post = weekMine.first(where: { $0.id == n.id }) {
                        FaceliftHaptics.play(.open)
                        lastNight = LastNightRequest(nightDate: post.nightDate ?? "", posts: [post])
                    }
                }
                .padding(.horizontal, 12 - Theme.pageEdge)
                .padding(.top, 6)
            }
        case .caughtUp:
            WeekCaughtUp(onExplore: onOpenExplore)
        }
    }

    /// The feed's one extra, in its spot.
    fileprivate func extraRow(_ item: WeekFeedItem, _ week: WeekFeedPlan) -> some View {
        extraContent(item, week)
            .onAppear { if let kind = feedMix.extra?.kind { feedMix.saw(kind, me: weekMeId) } }
            .transition(.opacity)
    }

    @ViewBuilder private func extraContent(_ item: WeekFeedItem, _ week: WeekFeedPlan) -> some View {
        switch item {
        case .dayRow:
            if let row = week.dayRow {
                WeekLeadRow(kicker: row.kicker, title: row.title, line: row.line, photos: weekPhotos(row)) {
                    if row.photosAreNights, let id = row.photoKeys.first {
                        FaceliftHaptics.play(.open)
                        let night = posts.first { $0.id == id } ?? weekMine.first { $0.id == id }
                        // Your own Only me night opens instead: there is nobody to send it to.
                        if let night, FeedPostCard.hidesSharing(night) {
                            lastNight = LastNightRequest(nightDate: night.nightDate ?? "", posts: [night])
                        } else {
                            weekShare = night
                        }
                    } else {
                        openOnMap(row.plan?.start)
                    }
                }
                .padding(.horizontal, 12 - Theme.pageEdge)
                .padding(.top, 6).padding(.bottom, 6)
            }
        case .people:
            SuggestedRow(suggested: mixPeople, following: $followingSuggested, reasons: suggestionReasons, onPutAway: {
                withAnimation(Facelift.Motion.quick) { feedMix.putAwayPeople(me: weekMeId) }
            })
        case .trending:
            if case .trending(let route)? = feedMix.extra?.content {
                FeedTrendingCard(route: route, onOpen: {
                    FaceliftHaptics.play(.logTap)
                    onOpenRoute(route)
                })
            }
        case .picks:
            VStack(alignment: .leading, spacing: 0) {
                WeekBandLabel(text: WeekCopy.labelPicks).padding(.horizontal, Theme.pageEdge)
                WeekPlaceShelf(places: week.picks.map { p -> WeekShelfPlace in
                    let why = week.pickWhy[p.key] ?? WeekCopy.pickLine
                    return WeekShelfPlace(name: p.name, area: p.area, why: why, whyIsPersonal: why != WeekCopy.pickLine,
                                          photoURL: WeekNightIndex.shared.placePhotos[p.key])
                }, saved: weekSaved.keys.union(userLists.placeKeys), onOpen: { openOnMap($0.place) },
                   onSave: { savingPlace = PlaceRef(name: $0.name, area: $0.area) })
                .task { await userLists.refresh() }
                .padding(.bottom, 6)
            }
            .padding(.horizontal, -Theme.pageEdge)
            .padding(.top, 12)
        case .label, .night, .onThisDay, .caughtUp:
            EmptyView()
        }
    }

    /// Moves the week's paging on once the friends' pages have run out: there's no public-nights
    /// source on the server yet, so that band is skipped, and the extras (your nights, for On
    /// this day and the recap's rank) load once. The feed then ends on "You're all caught up".
    /// The nights you've seen go in first, once the counts are in, so nothing lands above the end.
    fileprivate func syncWeekPaging() {
        guard LaunchFlags.weekRhythm, !isLoading, !hasMore, !loadMoreFailed, !countsLoading else { return }
        buildSeenAgain()
        if weekPaging.next == .friends { weekPaging.received(from: .friends, hasMore: false) }
        if weekPaging.next == .publicNights { weekPaging.failed(from: .publicNights) }
        if weekPaging.next == .extras {
            Task { @MainActor in
                // Loaded with the first page; asked for again only if that didn't get an answer.
                if !weekOwn.loaded { await loadWeekMine() }
                weekPaging.received(from: .extras, hasMore: false)
            }
        }
    }

    /// The people in the feed's row. The ones you follow from it stay while it's here.
    fileprivate var mixPeople: [SBProfile] {
        guard case .people(let ids)? = feedMix.extra?.content else { return [] }
        let shown = Set(ids)
        return suggested.filter { shown.contains($0.id) }
    }

    /// Gives the feed's spot to whoever's turn it is, from what has loaded (`FeedExtras`). Nothing to
    /// do once this opening of the feed has its one.
    @MainActor
    fileprivate func settleMix() {
        guard LaunchFlags.weekRhythm, !isLoading else { return }
        #if DEBUG
        // PR screenshots of the feed: only the nights they were given.
        if ScreenshotHarness.feed != nil { return }
        #endif
        let plan = weekPlan
        let me = weekMeId
        let followed = Set(followedIds.map { $0.lowercased() })
        let known = followed.union(followingSuggested).union(blocks.ids).union([me ?? ""])
        let people = feedMix.isResting(me: me) ? [] : FeedMix.people(suggested.map(\.id), leavingOut: known)
        let popular = FeedMix.popular(posts.filter {
            FeedMix.canRaise($0.id, in: plan.items, reached: feedMix.reached)
        }.map { post in
            let owner = post.ownerId?.lowercased()
            let friends = Set(post.reactions.map { $0.userId.lowercased() }).intersection(followed)
            return FeedMix.Buzz(id: post.id, nightDate: post.nightDate ?? "", isMine: owner == me?.lowercased(),
                                total: post.likes - (post.likedByMe ? 1 : 0) + post.comments,
                                friends: friends.filter { $0 != owner }.count)
        }, now: Date(), calendar: .current)
        let trending = FeedMix.trending(feedMix.crowd ?? [])
        func state(_ known: Bool, _ has: Bool) -> FeedExtraState { has ? .ready : known ? .nothing : .waiting }
        feedMix.choose(FeedExtras.allowed([
            .setup: setupState,
            .people: feedMix.isResting(me: me) ? .nothing : state(suggestionsKnown, !people.isEmpty),
            .popular: showsFirstRun ? .nothing : state(reactionsKnown, popular != nil),
            .trending: state(feedMix.crowd != nil, trending != nil),
            // Made from your own nights or saved places: not "nothing" before those are in.
            .day: showsFirstRun ? .nothing : state(weekOwn.loaded, plan.dayRow != nil),
            .picks: state(true, !plan.picks.isEmpty),
        ], following: followed.union(followingSuggested).count), items: plan.items, finished: weekPaging.finished, me: me) { kind in
            switch kind {
            case .setup: return .setup
            case .people: return .people(people)
            case .popular: return popular.map { .popular($0) }
            case .trending: return trending.map { .trending($0) }
            case .day: return .day
            case .picks: return .picks
            }
        }
    }

    /// Asks once what's trending around where you go out (`ExploreHome`, never where you are).
    @MainActor
    fileprivate func loadTrending() async {
        guard LaunchFlags.weekRhythm, weekOwn.loaded else { return }
        if feedMix.crowd == nil {
            let area = ExploreHome.make(own: weekMine).reach
            feedMix.crowd = await SupabaseAPI.shared.fetchCrowdRoutes(center: area.center).filter { area.includes($0) }
        }
        settleMix()
    }

    /// The day's order of nights you've seen, from the cards loaded.
    @MainActor
    fileprivate func buildSeenAgain() {
        guard LaunchFlags.weekRhythm, !posts.isEmpty else { return }
        seenAgain.build(seen: weekPlan.seenBefore, posts: posts, mine: weekMine, me: weekMeId)
    }

    /// Your own nights, again on each load of the feed: a night logged or deleted since counts. Not
    /// when nothing changed and they were just read, unless you pulled to refresh (`always`).
    @MainActor
    fileprivate func loadWeekMine(always: Bool = false) async {
        guard LaunchFlags.weekRhythm, SupabaseAPI.shared.isLoggedIn else { return }
        if always { await weekOwn.refresh() } else { await weekOwn.refreshIfNeeded() }
    }
}

// MARK: - Engagement cards

extension FeedView {
    /// The People-you-might-know row, with reasons and See all.
    @ViewBuilder fileprivate var suggestedRow: some View {
        SuggestedRow(suggested: suggested, following: $followingSuggested, reasons: suggestionReasons,
                     onSeeAll: { showAllSuggested = true })
    }

    fileprivate var hasLead: Bool { wereYouOut != nil || leadHint != nil }

    /// The friends-went-out hint, if the server sent one (shown or not).
    private var friendsHint: EngagementHint? { hints.first { $0.kind == .friendsOut } }

    /// Last night's nights already in the feed, for the friends-went-out card.
    fileprivate var lastNightPosts: [FeedPost] {
        let night = friendsHint?.nightDate.map { String($0.prefix(10)) } ?? yesterdayNightDate()
        return posts.filter { $0.nightDate.map { String($0.prefix(10)) } == night }
    }

    /// The hints to show (`pickFeedHints`): dismissals and the trends setting applied.
    private var hintPick: FeedHintPick {
        pickFeedHints(hints.compactMap(\.candidate), dismissed: dismissedHints, trendsOn: trendsOn,
                      wereYouOutShowing: wereYouOut != nil, lastNightLoaded: !lastNightPosts.isEmpty)
    }

    fileprivate var leadHint: EngagementHint? {
        hintPick.lead.flatMap { id in hints.first { $0.id == id } }
    }

    fileprivate var inlineHints: [EngagementHint] {
        hintPick.inline.compactMap { id in hints.first { $0.id == id } }
    }

    @ViewBuilder fileprivate var leadCard: some View {
        if !FeatureFlags.current.hintCards && !FeatureFlags.current.wereYouOut {
            EmptyView()
        } else if wereYouOut != nil {
            WereYouOutCard(onOut: { answerWereYouOut(.out) },
                           onNotThisTime: { answerWereYouOut(.notThisTime) })
                .transition(.opacity)
        } else if FeatureFlags.current.hintCards, let hint = leadHint {
            let nights = lastNightPosts
            FriendsOutHintCard(
                friendCount: hint.count ?? Set(nights.compactMap(\.ownerId)).count,
                onOpen: {
                    lastNight = LastNightRequest(nightDate: hint.nightDate ?? yesterdayNightDate(), posts: nights)
                },
                onDismiss: { dismissHint(hint) })
        }
    }

    fileprivate func placeCard(_ hint: EngagementHint) -> some View {
        PlaceHintCard(hint: hint, onDismiss: { dismissHint(hint) })
    }

    private func dismissHint(_ hint: EngagementHint) {
        HintDismissalStore.dismiss(hint.id)
        _ = withAnimation(Facelift.Motion.quick) { dismissedHints.insert(hint.id) }
    }

    /// Hints, "Were you out?" and the trends setting, after the first page. Each falls back to
    /// nothing when its function is missing.
    @MainActor
    fileprivate func loadEngagement() async {
        // Gated additions (`FeatureFlags`): with them off nothing is asked for.
        let flags = FeatureFlags.current
        if flags.wereYouOut { await loadWereYouOut() }
        guard flags.hintCards else { return }
        dismissedHints = HintDismissalStore.dismissedIds()
        trendsOn = TrendsPreference.isOn()
        hints = (try? await engagement.fetchMyHints()) ?? []
        if let on = try? await engagement.fetchShareInTrends() {
            trendsOn = on
            TrendsPreference.set(on)
        }
    }

    /// Shows "Were you out?" only when it is this morning's one prompt (`morningPrompt` in
    /// LoreCore): not once the night is logged or answered anywhere, not when the location
    /// debrief applies (it wins), and not after another prompt (or the 11:00 reminder) today.
    /// Once it shows, it is today's prompt, and that night's pending reminder is dropped.
    @MainActor
    private func loadWereYouOut() async {
        // A morning card: not asked for at night (`isMorningPromptTime`). Nor while a card above it is
        // asking: it wouldn't show, and would still use up the morning's one prompt.
        guard isMorningPromptTime(now: Date(), calendar: .current),
              !firstSteps.newYearsCard, joinedOffers.isEmpty else {
            wereYouOut = nil
            return
        }
        guard let info = try? await engagement.fetchWereYouOutPrompt(), info.show, info.friendCount > 0 else {
            wereYouOut = nil
            return
        }
        let night = info.nightDate.map { String($0.prefix(10)) } ?? yesterdayNightDate()
        let today = morningPromptDay(now: Date(), calendar: .current)
        let location = LocationManager.shared
        let answered = LastNightReminderScheduler.debriefShownNight()
        let visit = LastNightReminderScheduler.debriefVisit(
            location.pendingVisit, now: Date(), calendar: .current, loggedNightDates: [],
            debriefShownNight: answered, locationAuthorized: location.hasPermission)
        let state = MorningPromptState(
            nightDate: night, answeredNight: answered,
            debriefVisitApplies: visit?.night == night && NightDraftRules.visitedSomewhere(
                location.visitLog, nightDate: night, now: Date(), calendar: .current),
            shownToday: MorningPromptLog.shownToday(today: today),
            reminderDelivered: await LastNightReminderScheduler.reminderDelivered(forNight: night),
            wereYouOutOffered: true)
        guard morningPrompt(state) == .wereYouOut else {
            wereYouOut = nil
            return
        }
        arriveCalmly { wereYouOut = WereYouOutPromptInfo(show: true, friendCount: info.friendCount, nightDate: night) }
        MorningPromptLog.markWereYouOutShown(today: today)
        LastNightReminderScheduler.dropPendingReminder(forNight: night)
    }

    /// Every answer is one tap, hides the card, records the night as answered (so the reminder and
    /// the debrief don't ask again) and tells the server.
    fileprivate func answerWereYouOut(_ answer: WereYouOutAnswer) {
        guard let night = wereYouOut?.nightDate else { return }
        withAnimation(Facelift.Motion.quick) { wereYouOut = nil }
        MorningPromptLog.answered(nightDate: night,
                                  today: morningPromptDay(now: Date(), calendar: .current))
        let service = engagement
        Task { try? await service.answerWereYouOut(nightDate: night, answer: answer) }
        switch answer {
        case .out: EngagementRouter.shared.logNight = night
        case .notThisTime: break
        }
    }
}

/// The Last night sheet's nights, as a sheet item.
struct LastNightRequest: Identifiable {
    /// The recap's "All": every one of its nights. Yours can be on it without being in the feed's
    /// pages, and "All 3" opened two.
    static func weekNights(posts: [FeedPost], mine: [FeedPost], week: WeekWindow,
                           tiles: Set<String>) -> [FeedPost] {
        let shown = Set(posts.map { $0.id.lowercased() })
        return (posts + mine.filter { !shown.contains($0.id.lowercased()) })
            .filter { week.contains(nightDate: $0.nightDate ?? "") || tiles.contains($0.id) }
    }

    let nightDate: String
    let posts: [FeedPost]
    var id: String { nightDate }
}

/// How Find Friends was opened from the feed.
private enum FindFriendsEntry: String, Identifiable {
    /// Search and suggestions; contact sync waits for "Sync contacts".
    case browse
    /// "Friends already on Lore" on the empty feed: contact sync starts on open.
    case syncContacts
    var id: String { rawValue }
}

private func isCancellation(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

// MARK: - Pull to refresh

/// Reports a pull-down past the top of the feed.
///
/// `.refreshable` has to be applied to the ScrollView or above it, and the feed's
/// ScrollView belongs to RootView. So this sits inside the scroll content instead,
/// finds the enclosing UIScrollView, and listens to its pan gesture.
private struct PullToRefreshProbe: UIViewRepresentable {
    let onPull: () -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.onPull = onPull
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.onPull = onPull
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: ()) {
        view.detach()
    }

    final class ProbeView: UIView {
        var onPull: (() -> Void)?
        private weak var scrollView: UIScrollView?
        /// One refresh per drag.
        private var fired = false
        /// How far past its resting top the content has to be dragged.
        private let threshold: CGFloat = 70

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let found = ancestor as? UIScrollView else { return }
            found.panGestureRecognizer.addTarget(self, action: #selector(panChanged(_:)))
            scrollView = found
        }

        func detach() {
            scrollView?.panGestureRecognizer.removeTarget(self, action: #selector(panChanged(_:)))
            scrollView = nil
        }

        @objc private func panChanged(_ pan: UIPanGestureRecognizer) {
            guard let scrollView else { return }
            switch pan.state {
            case .began:
                fired = false
            case .changed:
                let pull = -(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
                if !fired && pull >= threshold {
                    fired = true
                    FaceliftHaptics.play(RevealHaptic.light)
                    onPull?()
                }
            default:
                break
            }
        }
    }
}

#if DEBUG
/// PR screenshots only (`ScreenshotHarness.DemoFeed.scrollTo`): scrolls the feed so the card this
/// sits behind is at the top of the screen. simctl can't scroll, and at large text a card lower
/// in the feed would be off screen.
private struct ShotScrollTarget: UIViewRepresentable {
    func makeUIView(context: Context) -> TargetView {
        let view = TargetView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: TargetView, context: Context) {}

    final class TargetView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            // After the feed has laid out.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.scroll() }
        }

        private func scroll() {
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            guard let scrollView = ancestor as? UIScrollView else { return }
            let top = convert(bounds.origin, to: scrollView).y
            let inset = scrollView.adjustedContentInset
            let maxY = max(-inset.top, scrollView.contentSize.height + inset.bottom - scrollView.bounds.height)
            // A little space over the card, less than the gap above it: none of what's above shows.
            let y = min(max(top - inset.top - Theme.spaceXS, -inset.top), maxY)
            scrollView.setContentOffset(CGPoint(x: 0, y: y), animated: false)
        }
    }
}
#endif

// MARK: - Post card

extension FeedPost {
    /// The counts, reactions and Hall of Fame marks already on the card: they come in requests of their own.
    mutating func keepSocial(of old: FeedPost) {
        likes = old.likes
        likedByMe = old.likedByMe
        comments = old.comments
        reactions = old.reactions
        myReaction = old.myReaction
        hallOfFame = old.hallOfFame
        hallOfFamePeople = old.hallOfFamePeople
    }
}

extension FeedPost {
    /// Your own night, ranked on this phone while its rank is still on its way to the server.
    @MainActor
    mutating func takeOwnRank(from model: AppModel?) {
        guard isUnranked, FeedPostCard.isOwn(self), let model, let id = model.db.ownNightId(nightId),
              model.db.eveningBucket[id] != nil, let mine = model.eveningScores[id] else { return }
        score = mine
        isUnranked = false
    }
}

extension Array where Element == FeedPost {
    /// Takes over what changed on the cards on screen (`now`) after this page was filled from them
    /// (`before`). Returns the nights it did that for.
    mutating func keepSocialChanges(from now: [FeedPost], since before: [String: FeedPost]) -> Set<String> {
        let onScreen = Dictionary(now.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = Set<String>()
        for i in indices {
            guard let old = before[self[i].id], let new = onScreen[self[i].id],
                  new.myReaction != old.myReaction || new.likedByMe != old.likedByMe || new.comments != old.comments else { continue }
            self[i].keepSocial(of: new)
            changed.insert(self[i].id)
        }
        return changed
    }
}

/// Who you've followed since the feed last loaded: what "See their nights" is about. A request, an
/// unfollow or a block has no nights to see.
struct NewFollows: Equatable {
    private var ids: Set<String> = []
    var isEmpty: Bool { ids.isEmpty }

    mutating func heard(_ state: FollowState, of userId: String) {
        if state == .following { ids.insert(userId.lowercased()) } else { ids.remove(userId.lowercased()) }
    }

    mutating func leaveOut(_ blocked: Set<String>) { ids.subtract(blocked.map { $0.lowercased() }) }

    /// The load they were waiting for failed.
    mutating func putBack(_ earlier: NewFollows) { ids.formUnion(earlier.ids) }
}

/// The "✦ rank context" line shows only when there is something to say. An empty one left a lone
/// icon whose frame ran into the stop line below it at accessibility text sizes (#169 preview).
func feedShowsRankContext(_ text: String) -> Bool {
    !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
}

struct FeedPostCard: View {
    @Binding var post: FeedPost
    /// False until the signed-in user's night scores unlock.
    var showScore: Bool = true
    /// The night's photos full screen, from a tap on the photo count.
    /// The photo the full-screen photos open at. Nil: they're closed.
    @State private var photosAt: IdentifiableStr?
    /// The card open as the full night.
    @State private var expanded = false
    /// Your own night being ranked, from the card's "Rank it".
    @State private var ranking: IdentifiableStr?
    @State private var pick = StarPick()
    /// The card is where the full night grows from, and shrinks back to.
    @Namespace private var zoom
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.faceliftReduceMotion) private var reduceOverride

    /// The route line ("Dante → Bar Pisellino"). A short stop name keeps to one line, so a name
    /// never splits while there's room for it on the next line. At accessibility sizes (`large`)
    /// a name may need the break.
    static func routeText(_ stops: [String], large: Bool) -> String {
        guard !large else { return feedRouteLine(stops) }
        return feedRouteLine(stops.map { name in
            name.count <= 24 ? name.replacingOccurrences(of: " ", with: "\u{00A0}") : name
        })
    }

    /// The night page, abbreviated (`NightBriefCard`, Noah, Dec 23): the photo across it, the route's map under it (beside
    /// it with `LaunchFlags.bigFeedPhotos` off) on the night's sky, the name and score, who and when, the stops. A tap opens the full
    /// night (`OpenedFeedNight`), which grows out of the card; the photo count opens the photos.
    /// Under it the feed's own footer (`FeedNightFooter`). A night whose date isn't known has no
    /// sky, so no full page: its card has the photos and the footer.
    var body: some View {
        let photos = post.photosCoverFirst
        let night = NightBrief(post: post, showScore: showScore)
        NightBriefCard(night: night,
                       face: NightCardFace(key: post.ownerId ?? post.who, name: post.who, photoURL: post.avatarURL),
                       // The face and the name open the author's profile.
                       ownerRef: Self.authorRef(post),
                       onOpen: night.moment == nil ? nil : { setExpanded(true, haptic: true) },
                       onPhotos: { FaceliftHaptics.play(.open); photosAt = IdentifiableStr(value: $0) },
                       takesTurns: !expanded && photosAt == nil && ranking == nil,
                       stars: post.isServerNight ? post.stars : [], pick: $pick, rankIt: rankIt,
                       bigPhoto: LaunchFlags.bigFeedPhotos) {
            FeedNightFooter(post: $post, showScore: showScore, compact: true, pick: $pick)
        }
        .modifier(NightSkyZoomSource(id: post.id, namespace: zoom))
        .fullScreenCover(item: $photosAt) { photo in
            PhotoPagerView(urls: photos, startIndex: photos.firstIndex(of: photo.value) ?? 0)
        }
        .sheet(item: $ranking, onDismiss: {
            post.takeOwnRank(from: OnlyMeHost.model)
            RankedCopiesObserver.shared.changed()
        }) { night in
            if let model = OnlyMeHost.model {
                RerankView(target: .night(night.value), model: model,
                           isPresented: Binding(get: { ranking != nil }, set: { if !$0 { ranking = nil } }))
            }
        }
        .fullScreenCover(isPresented: $expanded, onDismiss: {
            // Your own night may have been edited or deleted in there.
            if Self.isOwn(post), let id = post.nightId {
                NotificationCenter.default.post(name: .ownNightClosed, object: id)
            }
        }) { expandedPage }
    }

    /// "Rank it" in the score's place: only on your own night with no score.
    private var rankIt: RankItOnCard.Offer? {
        guard post.isUnranked, Self.isOwn(post), let id = post.nightId else { return nil }
        return .init(nightId: id) { ranking = IdentifiableStr(value: $0) }
    }

    // MARK: Opening the night

    /// How the card opens: it zooms, fades with Reduce Motion, and is simply there on a
    /// held-still screen.
    private var expandStyle: NightSkyV4Expand.Style {
        NightSkyV4Expand.style(reduceMotion: reduceOverride ?? systemReduceMotion, still: MotionEnv.still)
    }

    /// Opens or closes the full night. Only the zoom lets the system animate the cover.
    private func setExpanded(_ open: Bool, haptic: Bool = false) {
        if haptic { FaceliftHaptics.play(.open) }
        guard !NightSkyV4Expand.animatesPresentation(expandStyle) else {
            expanded = open
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { expanded = open }
    }

    @ViewBuilder private var expandedPage: some View {
        if let moment = Self.skyMoment(post) {
            OpenedFeedNight(post: $post, showScore: showScore, moment: moment, style: expandStyle,
                            onClose: { setExpanded(false) })
                .modifier(NightSkyZoomDestination(id: post.id, namespace: zoom, zooms: expandStyle == .zoom))
                .swipeDownClosesNight(grows: expandStyle == .zoom) { setExpanded(false) }
        }
    }

    /// Where and when a feed night's sky is: over its last stop with a place, at its time. Nil
    /// when the night's date isn't known.
    static func skyMoment(_ post: FeedPost) -> NightSkyMoment? {
        NightSkyV4Words.moment(nightDate: post.nightDate, stops: post.stops.map {
            (name: $0.name, minutes: $0.timeMinutes, latitude: $0.latitude, longitude: $0.longitude)
        })
    }

    /// "Sat, Dec 19 · West Village · 10h": the mono line over the name on the sky.
    static func skyDateLine(_ post: FeedPost) -> String {
        NightSkyV4Words.dateLine(nightDate: post.nightDate, dateLabel: post.dateLabel,
                                 area: NightSkyV4Words.area(post.stops.map(\.area)), posted: post.when)
    }

    // MARK: What the card says

    /// What the card says (LoreCore's `NightCardContent`, the same shape Explore's routes take).
    /// The date line carries the night's date too ("Dec 19, 2025 · 10h", main's #231), since a
    /// past night added later can be a year old. The chip is #358's call: a friend's night
    /// inside their top 10 shows "#4 · 8.9", never on your own; every other card shows the
    /// score alone. A night with no photos keeps its text-only card.
    static func cardContent(_ post: FeedPost, showScore: Bool, photoCount: Int) -> NightCardContent {
        NightCardContent.feed(title: post.title, who: post.who, person: post.person, dateLine: post.dateLine,
                              stops: post.stops.map(\.name), score: post.shownScore, scoresVisible: showScore,
                              bandLabel: post.shownBandLabel ?? "", rankPosition: post.rankPosition,
                              isOwn: isOwn(post), photoCount: photoCount, firstStopPlaced: false)
    }

    /// Whether the night is the signed-in user's own.
    static func isOwn(_ post: FeedPost) -> Bool {
        guard let me = SupabaseAPI.shared.userId?.lowercased() else { return false }
        return post.ownerId?.lowercased() == me
    }

    /// Your own night while it is Only me, or on its way there or back: nothing on it may be sent.
    static func hidesSharing(_ post: FeedPost) -> Bool {
        guard isOwn(post) else { return false }
        let visibility = OwnNightVisibility.shared
        // Before your nights have loaded, the feed's own word.
        return visibility.hidesSharing(post.nightId) || (post.onlyMe && visibility.isPrivate(post.nightId) != false)
    }

    /// The night "Text the link" sends, or nil when this post doesn't offer it. A post comes from
    /// the server, so its night is saved.
    static func textLinkNightId(_ post: FeedPost) -> String? {
        guard let id = post.nightId else { return nil }
        return TextNightLink.isOffered(nightId: id, isOwnNight: isOwn(post),
                                       isFriendsNightCopy: RankedCopies.source(of: id) != nil,
                                       isSaved: true, hidesSharing: hidesSharing(post)) ? id : nil
    }

    /// Who a tap on the byline opens.
    static func authorRef(_ post: FeedPost) -> FriendRef? {
        guard let ownerId = post.ownerId else { return nil }
        return FriendRef(id: ownerId, username: post.who == "someone" ? "" : post.who,
                         avatarURL: post.avatarURL)
    }

    // The facelift's type on the card (facelift-v2 `.post`).
    static let bylineFont = Facelift.Fonts.meta
    static let metaFont = Facelift.Fonts.label
    static let titleFont = Facelift.Fonts.card(22, relativeTo: .title2)
    static let titleFontNoCover = Facelift.Fonts.card(20, relativeTo: .title3)
    static let scoreFont = Facelift.Fonts.card(20, relativeTo: .title3)
    static let routeFont = Facelift.Fonts.mono(12.5, relativeTo: .caption)

    /// `.cover::after`: black at 0.18 at the top and bottom, clear between.
    static let coverShade = LinearGradient(stops: [
        .init(color: .black.opacity(0.18), location: 0), .init(color: .clear, location: 0.3),
        .init(color: .clear, location: 0.7), .init(color: .black.opacity(0.18), location: 1),
    ], startPoint: .top, endPoint: .bottom)

    /// The card for a feed night: each stop's photos in stop order, then the night's others, with
    /// the night's cover first so the card opens with it as Main.
    static func isMine(_ post: FeedPost, me: String?) -> Bool {
        guard let owner = post.ownerId, let me else { return false }
        return owner.caseInsensitiveCompare(me) == .orderedSame
    }

    static func shareData(for post: FeedPost, showScore: Bool) -> ShareCardData {
        var urls: [String] = []
        var photoStops: [String: Int] = [:]
        for (i, stop) in post.stops.enumerated() {
            for url in stop.photoURLs where photoStops[url] == nil {
                urls.append(url)
                photoStops[url] = i
            }
        }
        urls += post.photoURLs.filter { photoStops[$0] == nil }
        let cover = post.coverURL.flatMap { urls.contains($0) ? $0 : nil }
        // A friend's night goes out as a place to be, not as what they thought or who they were with:
        // the card is a public picture, and "with Sam" would read as being out with you.
        let mine = isMine(post, me: SupabaseAPI.shared.userId)
        return ShareCardData(
            title: post.title, person: mine ? post.person : "", score: mine && showScore ? post.shownScore : nil,
            dateLabel: post.shareDateLabel ?? post.dateLabel ?? post.when,
            venues: post.stops.map { (name: $0.name, category: $0.category, timeMinutes: $0.timeMinutes) },
            photoURLs: NightCover.leading(cover, in: urls), photoStops: photoStops,
            bandLabel: mine ? post.shownBandLabel : nil,
            nightDate: post.nightDate ?? "",
            coverURL: cover,
            // The share card's sky is over the last of these.
            venuePlaces: post.stops.map { stop -> NightSkyPlace? in
                guard let lat = stop.latitude, let lon = stop.longitude else { return nil }
                return NightSkyPlace(latitude: lat, longitude: lon)
            },
            area: NightSkyV4Words.area(post.stops.filter { !PrivatePlace.isPrivate(subtype: $0.subtype) }.map(\.area))
        ).hidingPrivatePlaces(post.stops.map(\.subtype))
    }
}

/// Under a feed night, on its card and on its full page: what only the feed has. Hall of Fame,
/// the tagged link, reactions, comments and one ••• (Try this night, Share, Leave, Report,
/// Block). It owns its own sheets, so it works the same wherever it is put: a page in a
/// full-screen cover can't present from the card under it.
struct FeedNightFooter: View {
    @Binding var post: FeedPost
    /// False until the signed-in user's night scores unlock.
    var showScore: Bool = true
    /// On the feed's short card: Hall of Fame is one line, and the row sits closer. The full page
    /// has the whole line with its faces.
    var compact = false
    /// False where the page has its own Try this night button: the ••• leaves it out.
    var triesInMenu = true
    /// False on a page opened from the owner's share link, which asks from there (`NightLinkAsk`).
    var asks = true
    /// Shared with the night's stars.
    @Binding var pick: StarPick
    @State private var showShareCard = false
    @State private var showCompare = false
    @State private var confirmLeave = false
    @State private var onlyMe: OnlyMeRequest?
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Redraws "I was there" / "Compare your ranks" when the copies cache changes.
    @ObservedObject private var rankedCopies = RankedCopiesObserver.shared
    /// Whether your own nights are private: what their ••• offers.
    @ObservedObject private var ownVisibility = OwnNightVisibility.shared
    /// "You left this night." and the way back.
    @ObservedObject private var leftNights = LeftNightsStore.shared
    /// The empty space between the ••• and the edge of its tap area.
    private static let menuInset: CGFloat = 13

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            hallOfFameLine
            taggedLine
            // The full page. The short card has Leave in its •••.
            if !compact, taggedSourceId != nil {
                OnFriendsNightLine(owner: post.who == "someone" ? nil : post.who) { confirmLeave = true }
                    .padding(.horizontal, CGFloat(SpruceCard.textInset))
                    .padding(.top, Theme.spaceSM)
            }
            socialRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: post.nightId) {
            // A night of yours: find out whether it's private before offering Try this night.
            if isOwnPost, let id = post.nightId, ownVisibility.isPrivate(id) == nil {
                await ownVisibility.load([id])
            }
        }
        .sheet(isPresented: $showShareCard) {
            ShareCardEditor(data: FeedPostCard.shareData(for: post, showScore: showScore),
                            isPresented: $showShareCard, textLinkNightId: FeedPostCard.textLinkNightId(post))
        }
        .sheet(isPresented: $showCompare) {
            CompareView(sourceNightId: post.nightId ?? "", title: post.title,
                        dateLabel: post.dateLabel ?? "", nightDate: post.nightDate, isPresented: $showCompare)
        }
        .leaveNight(post.nightId ?? "", isPresented: $confirmLeave) { showMeTagged(false) }
        .onlyMeSwitch($onlyMe)
    }

    /// "I was there", the one way onto the night. On it already: your photos, then ranking (`RootView`
    /// opens it), and once ranked your ranks beside theirs. Not on it: its owner is asked.
    @ViewBuilder private var taggedLine: some View {
        let textInset = CGFloat(SpruceCard.textInset)
        if let source = taggedSourceId {
            let ranked = YourSide.isRanked(copy: RankedCopies.copy(of: source), in: MyNightsSnapshot.shared.db)
            Group {
                if ranked || compact {
                    TextLinkButton(title: OverlapUI.title(ranked: ranked) + " →") { wasThere(ranked: ranked) }
                } else {
                    LNButton(title: OverlapUI.title(ranked: false), glow: false) { wasThere(ranked: false) }
                        .padding(.top, Theme.spaceMD)
                }
            }
            .accessibilityIdentifier("night.wasThere")
            .padding(.top, Theme.spaceXS)
            .padding(.horizontal, textInset)
        } else if let nightId = post.nightId, let left = leftNights.nights.left(nightId) {
            LeftNightLine(text: "You left this night.", night: left) { showMeTagged(true) }
                .padding(.top, Theme.spaceXS)
                .padding(.horizontal, textInset)
        } else if !compact, asks, !isOwnPost, post.isServerNight, let nightId = post.nightId {
            WasThereAsk(nightId: nightId, owner: post.who == "someone" ? nil : post.who)
                .padding(.top, Theme.spaceMD)
                .padding(.horizontal, textInset)
        }
    }

    private func wasThere(ranked: Bool) {
        FaceliftHaptics.play(.open)
        if ranked { showCompare = true } else { RankTooRouter.shared.request = post }
    }

    /// React and comments, and the ••• at the card's edge.
    private var socialRow: some View {
        let textInset = CGFloat(SpruceCard.textInset)
        let top = compact ? Theme.spaceXS : Theme.spaceSM
        return Group {
            if post.isServerNight {
                NightSocialRow(post: $post, pick: $pick, compact: compact) { menu }
            } else {
                menu.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.top, typeSize.isAccessibilitySize ? Theme.spaceLG : top)
        // The ••• sits nearer the card's edge than the text, as its 44 pt target is wide.
        .padding(.leading, textInset).padding(.trailing, textInset / 2)
    }

    /// Leave this night too, on a night you're tagged on. Nothing to send from a night of yours that
    /// is Only me.
    private var menu: some View {
        ModerationMenu(target: moderationTarget, circled: false,
                       onShare: FeedPostCard.hidesSharing(post) ? nil : { FaceliftHaptics.play(.open); showShareCard = true },
                       onTry: tryAction,
                       onOnlyMe: isOwnPost && post.isServerNight ? { onlyMe = $0 } : nil,
                       confirmLeave: taggedSourceId == nil ? nil : $confirmLeave)
            // The dots, not their 44 pt tap area, end at the card's edge. Large dots
            // already fill the area.
            .padding(.trailing, typeSize.isAccessibilitySize ? 0 : -Self.menuInset)
    }

    /// Takes you off the card's tagged friends after Leave, and puts you back after Undo or Rejoin.
    private func showMeTagged(_ on: Bool) {
        guard let me = SupabaseAPI.shared.userId else { return }
        post.tagged = taggedFriends(post.tagged, me: me, username: SupabaseAPI.shared.storedUsername, on: on)
    }

    /// Hall of Fame on the card: the owner's mark ("In Maya's Hall of Fame") and the friends who
    /// put their side of it in theirs. Your own night: the orb and "Hall of Fame", then friends.
    @ViewBuilder private var hallOfFameLine: some View {
        let me = SupabaseAPI.shared.userId
        let friends = HallOfFame.friendsToName(post.hallOfFamePeople, ownerId: post.ownerId ?? "", viewerId: me,
                                               blockedIds: SupabaseAPI.shared.blockedIds)
        if compact {
            if let words = HallOfFameShortLine.words(
                people: friends, mine: isOwnPost && post.hallOfFame,
                ownerName: !isOwnPost && post.hallOfFame ? post.who : nil,
                youToo: !isOwnPost && HallOfFame.viewerMarked(post.hallOfFamePeople, viewerId: me)) {
                HallOfFameShortLine(words: words)
                    .padding(.top, Theme.spaceMD)
                    .padding(.horizontal, CGFloat(SpruceCard.textInset))
            }
        } else if isOwnPost {
            if post.hallOfFame || !friends.isEmpty {
                HallOfFameFriendsLine(people: friends, youToo: post.hallOfFame && !friends.isEmpty, mine: post.hallOfFame,
                                      me: (id: me ?? "me", initial: post.initials))
                    .padding(.top, Theme.spaceMD)
            }
        } else if post.hallOfFame || !friends.isEmpty {
            HallOfFameFriendsLine(people: friends,
                                  youToo: HallOfFame.viewerMarked(post.hallOfFamePeople, viewerId: me),
                                  ownerName: post.hallOfFame ? post.who : nil, ownerId: post.ownerId)
                .padding(.top, Theme.spaceMD)
        }
    }

    private var isOwnPost: Bool { FeedPostCard.isOwn(post) }

    /// "Try this night", first in the •••, on a night that offers it (never your private one).
    private var tryAction: (() -> Void)? {
        guard triesInMenu,
              post.offersTryThisNight(me: SupabaseAPI.shared.userId, ownPrivate: ownVisibility.isPrivate(post.nightId)),
              let route = post.tryRoute else { return nil }
        return { TryThisNightSharer.present(route) }
    }

    /// Report and Block in the •••: someone else's real night. Otherwise the ••• has Share only.
    private var moderationTarget: ReportTarget {
        .night(id: post.nightId ?? post.id, ownerId: post.ownerId ?? "", ownerName: post.who)
    }

    /// The night's id when the signed-in user is tagged on someone else's real night.
    private var taggedSourceId: String? {
        guard let nightId = post.nightId,
              let me = SupabaseAPI.shared.userId?.lowercased(),
              post.ownerId?.lowercased() != me,
              post.tagged.contains(where: { $0.id.lowercased() == me }) else { return nil }
        return nightId
    }
}

// MARK: - The full V4 night

extension Notification.Name {
    /// Your own night was closed, opened from a feed card. `object` is its id.
    static let ownNightClosed = Notification.Name("LoreOwnNightClosed")
}

/// A feed card opened: your own night is its own page (`NightRecapView`), with Edit, Add photos,
/// Re-rank, Who was there and Delete; anyone else's is the feed's. Your own before your nights have
/// loaded is the feed's too.
struct OpenedFeedNight: View {
    @Binding var post: FeedPost
    let showScore: Bool
    let moment: NightSkyMoment
    let style: NightSkyV4Expand.Style
    let onClose: () -> Void
    private let model: AppModel?
    /// Set as it opens, so deleting the night there doesn't swap the page while it closes.
    @State private var ownId: String?

    @MainActor
    init(post: Binding<FeedPost>, showScore: Bool, moment: NightSkyMoment, style: NightSkyV4Expand.Style,
         model: AppModel? = nil, onClose: @escaping () -> Void) {
        // Not a default value: those are read off the main actor, where this one can't be.
        let model = model ?? OnlyMeHost.model
        _post = post
        self.showScore = showScore
        self.moment = moment
        self.style = style
        self.model = model
        self.onClose = onClose
        _ownId = State(initialValue: Self.ownId(post.wrappedValue, model: model))
    }

    @MainActor
    static func ownId(_ post: FeedPost, model: AppModel?) -> String? {
        FeedPostCard.isOwn(post) ? model?.db.ownNightId(post.nightId) : nil
    }

    var body: some View {
        if let ownId, let model {
            NightRecapView(eveningId: ownId, model: model,
                           isPresented: Binding(get: { true }, set: { if !$0 { onClose() } }),
                           openingPhoto: post.photosCoverFirst.first, friendPhotos: post.friendPhotoURLs,
                           reactions: post.reactions)
        } else {
            FeedNightSkyPage(post: $post, showScore: showScore, moment: moment, style: style, onClose: onClose)
        }
    }
}

/// A feed night open as the full V4 night view (Noah, Launch 1.1): the sky block with the photo
/// on it as a print, the date, the name, the score and who; then everything the card's footer
/// has (Hall of Fame, the tagged link, reactions, comments, the •••); then the route's map, the
/// stops on their timeline and the night's photos. It grows out of its card
/// (`NightSkyV4Expand`): a fade with Reduce Motion, simply there on a held-still screen.
struct FeedNightSkyPage: View {
    @Binding var post: FeedPost
    let showScore: Bool
    let moment: NightSkyMoment
    let style: NightSkyV4Expand.Style
    /// The link it was opened from, for "Ask Noah to add you". Nil: not from a link.
    var link: NightViewModel?
    let onClose: () -> Void

    @State private var pager: PhotoPage?
    @State private var pick = StarPick()
    /// The others' takes show, so what everyone agrees on may too.
    @State private var takesOpen = false
    /// The stop picked in the list and shown on the map, by its place in the night.
    @State private var pickedStop: String?
    @State private var showShareCard = false
    /// The night as a plan of yours, over the page.
    @State private var trying: WeekDraft?
    @StateObject private var addYours: NightAddModel
    @ObservedObject private var myPhotos = FriendNightPhotos.shared
    @State private var pickingPhotos = false
    /// You gave your take here with none of your photos on the night: the way to add them is under the
    /// takes until the page closes, and not by the photos too.
    @State private var addsUnderTakes = false
    /// It opened with no photo at the top. The first one added waits for the next time: a print coming in
    /// there would push the page down from under your finger.
    @State private var openedWithoutPrint: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False only while the page waits to fade in (Reduce Motion).
    @State private var shown: Bool
    /// Redraws the bar's Share when your own night is switched.
    @ObservedObject private var ownVisibility = OwnNightVisibility.shared

    /// The page's text edge, and the stops card's.
    static let textEdge: CGFloat = Theme.pageEdge
    static let cardEdge: CGFloat = 16

    init(post: Binding<FeedPost>, showScore: Bool, moment: NightSkyMoment, style: NightSkyV4Expand.Style,
         link: NightViewModel? = nil, onClose: @escaping () -> Void) {
        _post = post
        self.showScore = showScore
        self.moment = moment
        self.style = style
        self.link = link
        self.onClose = onClose
        _shown = State(initialValue: NightSkyV4Expand.startsVisible(style))
        let nightId = post.wrappedValue.nightId ?? post.wrappedValue.id
        _addYours = StateObject(wrappedValue: NightAddFinder.shared.model(nightId))
        _openedWithoutPrint = State(initialValue: post.wrappedValue.topPhotos.isEmpty)
    }

    /// The night's, with yours that just made it.
    private var photos: [String] { post.photos(with: myPhotos.landed[(post.nightId ?? "").lowercased()] ?? []) }

    private var role: NightTakes.Role {
        NightTakes.role(viewerId: SupabaseAPI.shared.userId, ownerId: post.ownerId, taggedIds: post.tagged.map(\.id))
    }

    /// The night yours can go on: a friend's you're tagged on.
    private var addsTo: String? {
        guard let nightId = post.nightId, post.isServerNight, role == .onNight else { return nil }
        return nightId
    }

    /// How many more of yours fit on it.
    private func room(_ nightId: String) -> Int {
        guard let me = SupabaseAPI.shared.userId else { return 0 }
        let mine = photos.filter { SupabaseAPI.ownNightPhotoPath($0, uid: me, nightId: nightId) != nil }.count
        return max(0, NightAddPhotos.limit - mine - myPhotos.items(on: nightId).count)
    }

    /// None on this page are yours, from the night itself or your own side of it.
    private var noneAreMine: Bool {
        !photos.nightPhotoAdders.contains((SupabaseAPI.shared.userId ?? "").lowercased())
    }

    /// The ones you deleted in the viewer.
    private func leaveOutDeleted() {
        guard post.friendPhotoURLs.contains(where: PhotoLoader.isDeleted) else { return }
        post.friendPhotoURLs.removeAll(where: PhotoLoader.isDeleted)
    }

    private func addView(_ nightId: String, underTakes: Bool, showsRow: Bool) -> some View {
        NightAddYours(nightId: nightId, room: room(nightId), underTakes: underTakes, offers: noneAreMine,
                      showsRow: showsRow, model: addYours, uploads: myPhotos, onPick: { pickingPhotos = true })
    }

    private func open(photo url: String) {
        guard let index = photos.firstIndex(of: url) else { return }
        FaceliftHaptics.play(.open)
        pager = PhotoPage(index: index)
    }

    /// Whose names are on this page already: you, whose night it is, and who was tagged.
    private var knownPeople: [NightPhotoPerson] {
        var out: [NightPhotoPerson] = []
        if let me = SupabaseAPI.shared.userId {
            out.append(NightPhotoPerson(id: me, name: "You", avatarURL: MyNightsSnapshot.shared.avatarURL))
        }
        if let owner = post.ownerId, post.who != "someone" {
            out.append(NightPhotoPerson(id: owner, name: post.who, avatarURL: post.avatarURL))
        }
        return out + post.tagged.map { NightPhotoPerson(id: $0.id, name: $0.username, avatarURL: $0.avatarURL) }
    }

    /// The stops the list has (`NightSkyV4Stops.rows`), so the map's numbers are the list's.
    private var namedStops: [FeedStop] {
        post.stops.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// The stops for the map: someone's place never has a spot on it.
    private var mapStops: [Venue] {
        namedStops.enumerated().map { i, stop in
            let spot = PrivatePlace.coordinates(subtype: stop.subtype, latitude: stop.latitude, longitude: stop.longitude)
            return Venue(id: "\(i)", name: stop.name, category: stop.category, eveningId: post.id, subtype: stop.subtype,
                         latitude: spot.latitude, longitude: spot.longitude)
        }
    }

    /// The first photo from each stop, for its pin.
    private var mapPhotos: [String: String] {
        namedStops.enumerated().reduce(into: [:]) { out, stop in out["\(stop.offset)"] = stop.element.photoURLs.first }
    }

    private var stopRows: [NightSkyV4Stop] {
        NightSkyV4Stops.rows(places: post.stops.map { (name: $0.name, minutes: $0.timeMinutes, highlight: $0.highlight,
                                               area: $0.area, subtype: $0.subtype) },
                             lastLeft: post.stops.last?.leftMinutes)
    }

    var body: some View {
        NightSkyPageFrame(title: post.title, showsMap: pickedStop, onClose: onClose) {
            shareButton
        } content: { safeTop in
            column(safeTop: safeTop)
        }
        .opacity(shown ? 1 : 0)
        .background(Theme.background.ignoresSafeArea())
        .onAppear(perform: fadeIn)
        .fullScreenCover(item: $pager, onDismiss: leaveOutDeleted) { page in
            // Yours stay yours to delete, off the night or on it.
            PhotoPagerView(urls: photos, startIndex: page.index, friendsNightId: role == .owner ? nil : post.nightId)
        }
        .modifier(NightAddPicker(isPresented: $pickingPhotos, nightId: addsTo, room: addsTo.map(room) ?? 0, model: addYours))
        .task(id: addsTo) { if addsTo != nil, noneAreMine { await addYours.look(for: post) } }
        .onChange(of: addsTo.flatMap { myPhotos.landed[$0.lowercased()] } ?? [], initial: true) { _, fresh in
            guard let addsTo, !fresh.isEmpty else { return }
            post.friendPhotoURLs = Array(post.photos(with: fresh).dropFirst(post.ownPhotosCoverFirst.count))
            addYours.added += fresh.count
            myPhotos.taken(addsTo)
        }
        .sheet(isPresented: $showShareCard) {
            ShareCardEditor(data: FeedPostCard.shareData(for: post, showScore: showScore),
                            isPresented: $showShareCard, textLinkNightId: FeedPostCard.textLinkNightId(post))
        }
        // The face and name, and the people in the footer, open profiles from here.
        .friendProfileHost()
        .modifier(TryNightChrome(draft: $trying))
        // The plan over the page isn't made yet.
        .holdsSwipeDown(trying != nil)
        .onAppear { if !FeedPostCard.isOwn(post) { ExploreLeadStore.shared.opened(post.nightId) } }
        // Ranking this night comes up from the root view, so the page makes way for it.
        // Any night's: another can be open over this one, from a profile.
        .onReceive(RankTooRouter.shared.$request) { if $0 != nil { onClose() } }
    }

    /// A friend's night to try. Your own keeps it in the •••.
    private var tryPlan: NightPlan? {
        guard !FeedPostCard.isOwn(post),
              post.offersTryThisNight(me: SupabaseAPI.shared.userId, ownPrivate: nil) else { return nil }
        return post.plan
    }

    private func open(_ plan: NightPlan) {
        let draft = WeekDraft.trying(plan)
        withAnimation(Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion)) { trying = draft }
    }

    /// Reduce Motion: the page is there at once and its content fades in.
    private func fadeIn() {
        guard !shown else { return }
        withAnimation(.easeInOut(duration: NightSkyV4Expand.fadeDuration)) { shown = true }
    }

    private func column(safeTop: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FeedNightSkyHeader(post: post, showScore: showScore, moment: moment,
                               safeTop: safeTop, showsPrint: !openedWithoutPrint,
                               paused: pager != nil, pick: $pick, onPhoto: open(photo:))
            // Tagged on it: your take in one tap, before any scrolling. Your own: your friends' takes.
            if let nightId = post.nightId, post.isServerNight {
                NightTakesPanel(nightId: nightId, role: role,
                                hasRanked: YourSide.isRanked(copy: RankedCopies.copy(of: nightId), in: MyNightsSnapshot.shared.db),
                                topPadding: Theme.spaceLG,
                                onTake: { if noneAreMine, myPhotos.items(on: nightId).isEmpty { addsUnderTakes = true } },
                                onOpen: { takesOpen = $0 })
                    .padding(.horizontal, Self.cardEdge)
                if addsUnderTakes, takesOpen, let addsTo {
                    addView(addsTo, underTakes: true, showsRow: noneAreMine)
                        .padding(.horizontal, Self.cardEdge)
                        .padding(.top, Theme.spaceMD)
                }
            }
            if let plan = tryPlan {
                TryNightButton { open(plan) }
                    .padding(.horizontal, Self.cardEdge)
                    .padding(.top, Theme.spaceLG)
            }
            FeedNightFooter(post: $post, showScore: showScore, triesInMenu: FeedPostCard.isOwn(post),
                            asks: link?.shareToken == nil, pick: $pick)
                .padding(.horizontal, Self.textEdge - CGFloat(SpruceCard.textInset))
                .padding(.top, Theme.spaceXS)
            // The route on its map, as your own night's page has it.
            if takesOpen, let nightId = post.nightId, post.isServerNight {
                NightFavoriteSection(nightId: nightId, role: role,
                                     withText: post.person)
                    .padding(.horizontal, Self.textEdge)
            }
            if NightRouteMapCard.hasPlaces(mapStops) {
                NightRouteMapCard(stops: mapStops, drawn: MotionEnv.still, nightId: post.nightId ?? post.id,
                                  photos: mapPhotos, selected: $pickedStop)
                    .nightMapAnchor(barBottom: safeTop + CGFloat(NightHeaderChrome.barHeight))
                    .padding(.horizontal, Self.cardEdge)
                    .padding(.top, Theme.spaceLG)
            }
            FeedNightSkyStops(rows: stopRows, onMap: Set(mapStops.filter(NightRouteMapCard.shows).map(\.id)),
                              picked: $pickedStop)
                .padding(.horizontal, Self.cardEdge)
                .padding(.top, Theme.spaceXL)
            if let link {
                NightLinkAsk(model: link, viewerId: SupabaseAPI.shared.userId)
                    .padding(.horizontal, Self.textEdge)
            }
            photosSection
        }
        .padding(.bottom, Theme.spaceXL * 2)
    }

    /// Everyone's photos, and the way to add yours. One photo is the print at the top already.
    @ViewBuilder private var photosSection: some View {
        let adding = addsTo.map { myPhotos.items(on: $0) } ?? []
        let others = photos.count > post.ownPhotosCoverFirst.count
        let shown = photos.count > 1 || others || openedWithoutPrint || !adding.isEmpty ? photos : []
        // Not while it's under the takes.
        let isAbove = addsUnderTakes && takesOpen
            && (noneAreMine || !adding.isEmpty || addYours.getting || addYours.missed > 0)
        let addsHere = isAbove ? nil : addsTo
        // The row says it when there's nothing else here.
        let rowOnly = shown.isEmpty && adding.isEmpty && !addYours.offersOnPage
        let hasLink = !rowOnly && !addYours.getting && (addsHere.map { room($0) > 0 } ?? false)
        if !shown.isEmpty || !adding.isEmpty || addsHere != nil {
            VStack(alignment: .leading, spacing: Theme.spaceLG) {
                NightPhotosGrid(urls: shown, includesOthers: others, known: knownPeople,
                                onAdd: hasLink ? { pickingPhotos = true } : nil, adding: adding, onOpen: open(photo:))
                if let addsHere { addView(addsHere, underTakes: false, showsRow: shown.isEmpty) }
            }
            .padding(.horizontal, Self.textEdge)
            .padding(.top, Theme.spaceXL)
        }
    }

    /// Not on your own Only me night.
    @ViewBuilder private var shareButton: some View {
        if !FeedPostCard.hidesSharing(post) {
            Button { FaceliftHaptics.play(.open); showShareCard = true } label: { FaceliftCircle(symbol: "square.and.arrow.up", glass: true) }
                .buttonStyle(.plain)
                .accessibilityLabel("Share this night")
        }
    }
}

// MARK: - What a night's page is made of, for the feed's night and a shared link's (`NightView`)

/// The page: it scrolls under the top bar, which gets its chrome and `title` once the words marked
/// `.tracksNightTitle()` reach it. `content` is given the height of the status bar.
struct NightSkyPageFrame<Trailing: View, Content: View>: View {
    let title: String
    /// The stop shown on the page's map: picking one brings the map into view.
    let showsMap: String?
    let onClose: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: (CGFloat) -> Content
    /// The top bar's chrome, from the words' frame. The frame itself isn't kept: it changes on
    /// every scrolled frame, and storing it redrew the whole page each time.
    @State private var chrome = NightHeaderChrome.state(titleMinY: 10_000, titleMaxY: 10_000, barBottom: 0)

    init(title: String, showsMap: String? = nil, onClose: @escaping () -> Void, @ViewBuilder trailing: @escaping () -> Trailing,
         @ViewBuilder content: @escaping (CGFloat) -> Content) {
        self.title = title
        self.showsMap = showsMap
        self.onClose = onClose
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        GeometryReader { outer in
            let safeTop = outer.safeAreaInsets.top
            let barBottom = safeTop + CGFloat(NightHeaderChrome.barHeight)
            ScrollViewReader { proxy in
                ScrollView {
                    content(safeTop)
                }
                .coordinateSpace(name: NightSkyPage.scrollSpace)
                .ignoresSafeArea(edges: .top)
                .onPreferenceChange(NightTitleFrameKey.self) { frame in
                    let next = NightHeaderChrome.state(titleMinY: Double(frame.minY), titleMaxY: Double(frame.maxY),
                                                       barBottom: Double(barBottom))
                    if next != chrome { chrome = next }
                }
                .bringsMapIntoView(showsMap, with: proxy)
            }
            .overlay(alignment: .top) {
                NightSkyPageBar(title: title, state: chrome, width: outer.size.width, onClose: onClose,
                                trailing: trailing)
            }
        }
        // VoiceOver's two-finger scrub closes the night, as Close does.
        .accessibilityAction(.escape) { onClose() }
    }
}

enum NightSkyPage {
    static let scrollSpace = "feed-night-sky-scroll"
}

extension View {
    /// The words the top bar takes its chrome and title from once they scroll up to it.
    func tracksNightTitle() -> some View {
        background {
            GeometryReader { g in
                Color.clear.preference(key: NightTitleFrameKey.self, value: g.frame(in: .named(NightSkyPage.scrollSpace)))
            }
        }
    }
}

/// The page's sky block: full bleed under the status bar, 34 pt corners at its foot. Room for the
/// top bar's buttons, the moon between them, then `content`.
struct NightSkyPageBlock<Content: View>: View {
    let sky: NightSkySnapshot
    /// The status bar's height.
    let safeTop: CGFloat
    /// The night's id, for the stars' drift. Nil: they hold still.
    let drift: String?
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var scheme

    /// Where the top bar's buttons start, from the top of the screen.
    private var top: CGFloat { max(16, safeTop + CGFloat(NightHeaderChrome.gap)) }

    private var shape: UnevenRoundedRectangle {
        let radius = CGFloat(NightSkyV4Layout.pageSkyRadius)
        return UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
    }

    var body: some View {
        NightSkyPanel(sky: sky, slot: NightSkyV4Layout.pageSlot(top: Double(top)), drift: drift) {
            VStack(alignment: .leading, spacing: 0) {
                buttonRoom
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CGFloat(NightSkyV4Layout.pagePrintInset))
            .padding(.bottom, 24)
        }
        .clipShape(shape)
        .shadow(color: NightSkyType.blockShadow(dark: scheme == .dark), radius: 17, x: 0, y: 14)
    }

    /// The top bar's buttons float over this.
    private var buttonRoom: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: Theme.minTarget)
            .padding(.top, top)
            .accessibilityHidden(true)
    }
}

/// A feed night's sky block: the print (its top photos in turn; a tap opens them), then the words.
private struct FeedNightSkyHeader: View {
    let post: FeedPost
    let showScore: Bool
    let moment: NightSkyMoment
    let safeTop: CGFloat
    let showsPrint: Bool
    let paused: Bool
    @Binding var pick: StarPick
    let onPhoto: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sky = NightSkyCache.sky(moment)
        NightSkyPageBlock(sky: sky, safeTop: safeTop, drift: post.nightId ?? post.id) {
            if post.isServerNight, !post.stars.isEmpty {
                NightStars(stars: post.stars, night: post.id, onPage: true, moves: !paused, pick: $pick)
                    .onNightSky(shadow: false)
                    .transition(.opacity)
            }
            printBlock
            words(sky)
                .padding(.horizontal, 8)
                .padding(.top, 20)
        }
        .animation(MotionEnv.still ? nil : Facelift.Motion.resolved(Facelift.Motion.push, reduceMotion: reduceMotion),
                   value: post.stars.isEmpty)
    }

    @ViewBuilder private var printBlock: some View {
        if showsPrint, !post.topPhotos.isEmpty {
            NightTopPhotos(urls: post.topPhotos, paused: paused, onOpen: onPhoto)
                .padding(.top, 8)
        }
    }

    private func words(_ sky: NightSkySnapshot) -> some View {
        let content = FeedPostCard.cardContent(post, showScore: showScore, photoCount: 0)
        return NightSkyV4WordsView(dateLine: FeedPostCard.skyDateLine(post), title: post.title,
                                   score: NightSkyV4Words.score(content.chip, isOwn: FeedPostCard.isOwn(post)),
                                   face: NightCardFace(key: post.ownerId ?? post.who, name: post.who,
                                                       photoURL: post.avatarURL),
                                   who: content.who, with: content.with, ownerRef: FeedPostCard.authorRef(post),
                                   skySpoken: NightSkyV4Words.skySpoken(sky, moment: moment), style: .page,
                                   nightId: post.nightId)
            .tracksNightTitle()
    }
}

/// The page's top bar: Close, and what the page puts across from it, as glass circles over the sky. Once the words scroll up to
/// it, it gets its chrome and the night's name, small, between the buttons.
private struct NightSkyPageBar<Trailing: View>: View {
    let title: String
    let state: NightHeaderChrome.State
    let width: CGFloat
    let onClose: () -> Void
    let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onClose) { FaceliftCircle(symbol: "xmark", glass: true) }
                .buttonStyle(.plain)
                .accessibilityLabel(NightSkyV4Words.closeLabel)
            Spacer(minLength: 0)
            trailing()
        }
        .overlay { compactTitle }
        .padding(.horizontal, 16)
        .frame(height: CGFloat(NightHeaderChrome.barHeight))
        .frame(maxWidth: .infinity)
        .background { chrome }
        .animation(.easeOut(duration: 0.18), value: state.showsCompactTitle)
    }

    private var compactTitle: some View {
        Text(title)
            .font(Facelift.Fonts.card(17, relativeTo: .headline))
            .foregroundColor(Theme.text)
            .lineLimit(1)
            .frame(maxWidth: CGFloat(NightHeaderChrome.compactTitleWidth(screenWidth: Double(width))))
            .opacity(state.showsCompactTitle ? 1 : 0)
            .accessibilityHidden(!state.showsCompactTitle)
    }

    private var chrome: some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(.ultraThinMaterial)
            Facelift.Colors.chrome
            Rectangle().fill(Theme.border).frame(height: 0.5)
        }
        .opacity(state.barOpacity)
        .ignoresSafeArea(edges: .top)
    }
}

/// The stops on their timeline (the prototype's `.stops`): one card, a numbered dot for each stop
/// on a rail, the last dot filled (the one the sky is over), the name, the time in mono.
struct FeedNightSkyStops: View {
    let rows: [NightSkyV4Stop]
    /// Each stop opens in Maps. Not on a night's public version.
    var opensMaps = true
    /// The stops on the page's map (0 is the first): a tap shows one there instead.
    var onMap: Set<String> = []
    var picked: Binding<String?> = .constant(nil)

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                FaceliftSectionLabel(title: NightSkyV4Words.stopsTitle, trailing: NightSkyV4Stops.countLabel(rows.count))
                    .padding(.horizontal, 8)
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        let id = "\(row.number - 1)"
                        FeedNightSkyStopRow(row: row, opensMaps: opensMaps, isPicked: picked.wrappedValue == id,
                                            onPick: onMap.contains(id) ? { picked.wrappedValue = picked.wrappedValue == id ? nil : id } : nil)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
                .faceliftCard(radius: 26)
            }
        }
    }
}

/// One stop on the timeline. A tap shows it on the page's map, or opens Maps when it isn't on one;
/// someone's place has nothing to show.
private struct FeedNightSkyStopRow: View {
    let row: NightSkyV4Stop
    let opensMaps: Bool
    var isPicked = false
    var onPick: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var dotSize: CGFloat = CGFloat(NightSkyV4Stops.dotSize)

    static let nameFont = Font.system(.callout, weight: .semibold)
    static let timeFont = Facelift.Fonts.mono(12, relativeTo: .caption)
    static let numberFont = Facelift.Fonts.mono(11.5, relativeTo: .caption2, medium: true)

    var body: some View {
        if row.isPrivate || !opensMaps {
            line.accessibilityElement(children: .combine)
                .accessibilityLabel(row.spoken)
                .overlay(alignment: .bottom) { hairline }
        } else if let onPick {
            line.modifier(NightStopTap(isOn: isPicked, spoken: row.spoken, maps: mapsURL(row.name, area: row.area),
                                       inset: dotSize + 14, rail: row.isLast ? .clear : Facelift.Colors.fill, toggle: onPick))
                .overlay(alignment: .bottom) { hairline }
        } else {
            Link(destination: mapsURL(row.name, area: row.area)) { line }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(row.spoken)
                .accessibilityHint("Opens in Maps")
                .overlay(alignment: .bottom) { hairline }
        }
    }

    private var line: some View {
        HStack(alignment: .center, spacing: 14) {
            dot
            words
        }
        .frame(minHeight: CGFloat(NightSkyV4Stops.rowMinHeight))
        .background(alignment: .leading) { rail }
        .contentShape(Rectangle())
    }

    /// The numbered dot: on `fill`, filled with the text color on the last stop, or in the pin's pastel
    /// while it's the one on the map.
    private var dot: some View {
        Text("\(row.number)")
            .font(Self.numberFont)
            .foregroundColor(isPicked ? Facelift.Colors.ink : row.isLast ? Facelift.Colors.background : Facelift.Colors.text)
            .frame(width: dotSize, height: dotSize)
            .background {
                if isPicked {
                    FaceliftAccentGround(shape: Circle())
                } else {
                    Circle().fill(row.isLast ? Facelift.Colors.text : Facelift.Colors.fill)
                }
            }
            .accessibilityHidden(true)
    }

    /// The rail: up from the dot to the stop before, down from it to the stop after.
    private var rail: some View {
        VStack(spacing: 0) {
            Rectangle().fill(row.number > 1 ? Facelift.Colors.fill : Color.clear)
            Rectangle().fill(row.isLast ? Color.clear : Facelift.Colors.fill)
        }
        .frame(width: CGFloat(NightSkyV4Stops.railWidth))
        .frame(width: dotSize)
    }

    /// The name with the time at the row's end; the time under the name at accessibility sizes.
    private var words: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Theme.spaceSM))
        return layout {
            name.frame(maxWidth: .infinity, alignment: .leading)
            if let time = row.time {
                Text(time)
                    .font(Self.timeFont).foregroundColor(Theme.textSecondary)
                    .fixedSize()
            }
        }
        .padding(.vertical, Theme.spaceSM)
    }

    @ViewBuilder private var name: some View {
        if typeSize.isAccessibilitySize {
            NightStopName(name: row.name, highlight: row.isHighlight, font: Self.nameFont)
                .multilineTextAlignment(.leading)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(row.name)
                    .font(Self.nameFont).foregroundColor(Theme.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if row.isHighlight {
                    Image(systemName: "star.fill")
                        .font(Theme.caption).foregroundStyle(Facelift.Gradients.pastel)
                }
            }
        }
    }

    /// The hairline between two rows, from the name's edge.
    @ViewBuilder private var hairline: some View {
        if !row.isLast {
            Rectangle().fill(Facelift.Colors.line)
                .frame(height: 1)
                .padding(.leading, dotSize + 14)
        }
    }
}

/// Under a night's photos when some are from someone else's side of it.
struct OthersPhotosNote: View {
    static let text = "Includes photos from others on this night."

    var body: some View {
        Text(Self.text)
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The feed's rank chip on a friend's top-10 night (Facelift v2 `.chip.dk`): "#4 · 8.9" in white,
/// 13 pt bold, 28 tall, in dark glass. On a #1 the "#1" shimmers through the pastel gradient
/// (3.4 s, still under Reduce Motion). (#358's `FeedRankChip`, renamed in Launch 1.1: #365's
/// facelift has a `FeedRankChip` of its own, the score chip.)
struct FeedTopTenChip: View {
    /// The chip's dark glass: `FaceliftPhotoChip.opacity`, as on #365's chips.
    static let glassOpacity = FaceliftPhotoChip.opacity
    let position: Int
    let score: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = false

    var body: some View {
        HStack(spacing: 0) {
            if position == 1 {
                Text("#1")
                    .foregroundStyle(LinearGradient(stops: [
                        .init(color: Color(hex: "F9A8C9"), location: 0), .init(color: Color(hex: "FFCBA4"), location: 0.22),
                        .init(color: Color(hex: "FFF6EA"), location: 0.32), .init(color: Color(hex: "FFCBA4"), location: 0.42),
                        .init(color: Color(hex: "CDB4F6"), location: 0.7), .init(color: Color(hex: "F9A8C9"), location: 1)],
                        startPoint: UnitPoint(x: phase ? -1 : 0, y: 0), endPoint: UnitPoint(x: phase ? 1 : 2, y: 0)))
            } else {
                Text("#\(position)")
            }
            if let score, !score.isEmpty { Text(" · \(score)") }
        }
        .font(.system(size: 13, weight: .bold)).monospacedDigit()
        .foregroundColor(.white)
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 11).frame(height: 28)
        // The same glass as #365's photo chips (0.78, not the mockup's 0.66), so the pastel "#1"
        // reads at 4.5:1 even over a white photo and both chips match.
        .background(Capsule().fill(Color(red: 20 / 255, green: 18 / 255, blue: 16 / 255).opacity(Self.glassOpacity)))
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(FriendRank.feedChipSpoken(position: position, score: score) ?? "#\(position)")
        .onAppear {
            guard position == 1, !reduceMotion, !MotionEnv.still, !MotionEnv.savesPower else { return }
            withAnimation(.linear(duration: 3.4).repeatForever(autoreverses: false)) { phase = true }
        }
    }
}

/// "jordan · with Alex" on a feed card. When the two don't fit one line, "with Alex" moves to the
/// next one and the dot goes, so it never hangs after the name.
struct FeedByline: View {
    let who: String
    let person: String
    /// One space at body size, scaled with the text.
    @ScaledMetric(relativeTo: .body) private var gap: CGFloat = 4.5

    var body: some View {
        ItineraryLine.RouteFlow(joins: [.glue, .dot], gap: gap) {
            Text(who).fontWeight(.bold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let with = withLine(person) {
                ItineraryLine.glyph(Text("·").foregroundColor(Theme.textSecondary))
                Text(with).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(Theme.body)
    }
}

/// The night's route: "8 PM Los Tacos No. 1 → High Line walk → Westlight · Westlight was the
/// highlight". It flows part by part (`RouteFlow`), so at large text it wraps between stops, never
/// inside a stop name that fits a row, and never leaves an arrow or a dot hanging at a row's end:
///
///     ⤷ 8 PM Los Tacos No. 1
///     → High Line walk
///     → Westlight
///     Westlight was the highlight
///
/// VoiceOver reads it once, as a sentence, without the arrows.
struct ItineraryLine: View {
    let stops: [FeedStop]
    /// One space at caption size, scaled with the text: the room between parts, and twice that on
    /// each side of an arrow (the old line's "  →  ").
    @ScaledMetric(relativeTo: .caption) private var gap: CGFloat = 3.5

    static let iconName = "point.topleft.down.curvedto.point.bottomright.up"

    enum Part: Equatable {
        case icon
        case time(String)
        case stop(String)
        case note(String)
    }

    /// The route's parts in order: the icon, the start time, each stop, the highlight note.
    /// "Los Tacos No. 1" keeps its number with its label if the name has to wrap.
    static func parts(_ stops: [FeedStop]) -> [Part] {
        var parts: [Part] = [.icon]
        if let start = stops.first?.timeMinutes { parts.append(.time(shortTime(start))) }
        parts += stops.map { .stop(keepingNumbersWithLabels($0.name)) }
        if let star = stops.first(where: { $0.highlight }) {
            parts.append(.note("\(keepingNumbersWithLabels(star.name)) was the highlight"))
        }
        return parts
    }

    /// How each part joins the one before it (the first entry is unused): the icon is glued to
    /// the time, the first stop follows a space, stops are joined by arrows, and the note by a dot.
    static func joins(_ parts: [Part]) -> [RouteFlow.Join] {
        parts.indices.map { i in
            guard i > 0 else { return .glue }
            switch (parts[i - 1], parts[i]) {
            case (.icon, .time): return .glue
            case (.stop, .stop): return .arrow
            case (_, .note): return .dot
            default: return .space
            }
        }
    }

    /// What VoiceOver reads: "8 PM, Los Tacos No. 1, then High Line walk, then Westlight.
    /// Westlight was the highlight."
    static func spokenLabel(_ stops: [FeedStop]) -> String {
        guard !stops.isEmpty else { return "" }
        var route = stops.map(\.name).joined(separator: ", then ")
        if let start = stops.first?.timeMinutes { route = "\(shortTime(start)), " + route }
        var label = route + "."
        if let star = stops.first(where: { $0.highlight }) { label += " \(star.name) was the highlight." }
        return label
    }

    var body: some View {
        let parts = Self.parts(stops)
        let joins = Self.joins(parts)
        RouteFlow(joins: joins, gap: gap) {
            ForEach(parts.indices, id: \.self) { i in
                if i > 0 { separator(joins[i]) }
                text(parts[i]).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(Theme.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spokenLabel(stops))
    }

    private func text(_ part: Part) -> Text {
        switch part {
        case .icon: return Text(Image(systemName: Self.iconName)).foregroundColor(Theme.textSecondary)
        case .time(let time): return Text(time).fontWeight(.semibold).foregroundColor(Theme.accent)
        case .stop(let name): return Text(name).foregroundColor(Theme.textSecondary)
        case .note(let note): return Text(note).foregroundColor(Theme.accent)
        }
    }

    /// The view before part `i`. Glue and space joins have nothing to draw, but still take a
    /// subview slot so the flow's subviews keep alternating part, separator, part.
    @ViewBuilder private func separator(_ join: RouteFlow.Join) -> some View {
        switch join {
        case .arrow: Self.glyph(Text("→").foregroundColor(Theme.textSecondary))
        case .dot: Self.glyph(Text("·").foregroundColor(Theme.accent))
        case .glue, .space: Color.clear.frame(width: 0, height: 0)
        }
    }

    static func glyph(_ text: Text) -> some View {
        text.fixedSize()
            // A dot the layout leaves off (at a wrap) is given no room, and clipping makes sure
            // none of it shows.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
            .accessibilityHidden(true)
    }

    /// A flow layout for the route, after `SpotRow.MetaFlow`. Its subviews alternate part,
    /// separator, part. Parts go left to right and wrap only between parts; a part wider than a
    /// whole row wraps inside itself. Each part's join to the one before it decides the wrap:
    /// - `glue`: never wraps (the icon and the time).
    /// - `space`: a gap on the same row; dropped at a wrap.
    /// - `arrow`: drawn between two parts on one row; at a wrap it leads the next row, so no row
    ///   ends with "→".
    /// - `dot`: drawn only between two parts on one row; dropped at a wrap, so no row starts or
    ///   ends with "·".
    /// Rows align on their first baselines, and the flow reports its first and last baselines.
    struct RouteFlow: Layout {
        enum Join: Equatable { case glue, space, arrow, dot }

        var joins: [Join]
        var gap: CGFloat
        var rowSpacing: CGFloat = 0

        enum Item: Equatable {
            case part(Int)
            /// The arrow or dot before part `n`.
            case separator(Int)
        }

        /// An item on a row: where it starts and how wide it may be (a part narrower than its
        /// natural width wraps inside itself).
        struct Placed: Equatable {
            var item: Item
            var x: CGFloat
            var width: CGFloat
        }

        /// The room on each side of a separator.
        static func padding(_ join: Join, gap: CGFloat) -> CGFloat { join == .arrow ? 2 * gap : gap }

        /// Breaks parts of the given natural widths into rows no wider than `maxWidth`. Pure, so
        /// it can be tested without drawing.
        static func rows(widths: [CGFloat], joins: [Join], arrowWidth: CGFloat, dotWidth: CGFloat,
                         gap: CGFloat, maxWidth: CGFloat) -> [[Placed]] {
            var rows: [[Placed]] = []
            var row: [Placed] = []
            var x: CGFloat = 0
            // A part that fits where it goes keeps its full width, even if it runs up to half a point
            // past the row (rounding): narrowing it by a fraction would wrap its last word. Only a
            // part starting a row (or glued) is narrowed to the room left, and wraps inside itself.
            func place(_ i: Int, at start: CGFloat, fitted: Bool = false) {
                let width = fitted ? widths[i] : min(widths[i], max(maxWidth - start, 0))
                row.append(Placed(item: .part(i), x: start, width: width))
                x = start + width
            }
            func fits(_ end: CGFloat) -> Bool { end <= maxWidth + 0.5 }
            for i in widths.indices {
                guard i > 0, !row.isEmpty else { place(i, at: 0); continue }
                let join = i < joins.count ? joins[i] : .space
                let pad = padding(join, gap: gap)
                switch join {
                case .glue:
                    place(i, at: x + gap)
                case .space:
                    if fits(x + gap + widths[i]) {
                        place(i, at: x + gap, fitted: true)
                    } else {
                        rows.append(row); row = []
                        place(i, at: 0)
                    }
                case .arrow, .dot:
                    let glyph = join == .arrow ? arrowWidth : dotWidth
                    if fits(x + pad + glyph + pad + widths[i]) {
                        row.append(Placed(item: .separator(i), x: x + pad, width: glyph))
                        place(i, at: x + pad + glyph + pad, fitted: true)
                    } else {
                        rows.append(row); row = []
                        if join == .arrow {
                            row.append(Placed(item: .separator(i), x: 0, width: glyph))
                            place(i, at: glyph + pad)
                        } else {
                            place(i, at: 0)
                        }
                    }
                }
            }
            if !row.isEmpty { rows.append(row) }
            return rows
        }

        private struct Arrangement {
            var frames: [Int: CGRect] = [:]
            var size: CGSize = .zero
            /// Baselines of the first and last rows, from the top of the layout.
            var firstBaseline: CGFloat?
            var lastBaseline: CGFloat?
        }

        private func subviewIndex(_ item: Item) -> Int {
            switch item {
            case .part(let i): return 2 * i
            case .separator(let i): return 2 * i - 1
            }
        }

        private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> Arrangement {
            let ideal = subviews.map { $0.sizeThatFits(.unspecified) }
            let partCount = (subviews.count + 1) / 2
            let widths = (0..<partCount).map { ideal[2 * $0].width }
            func glyphWidth(_ kind: Join) -> CGFloat {
                (1..<max(partCount, 1)).first { $0 < joins.count && joins[$0] == kind }
                    .map { ideal[2 * $0 - 1].width } ?? 0
            }
            var result = Arrangement()
            var y: CGFloat = 0
            for row in Self.rows(widths: widths, joins: joins, arrowWidth: glyphWidth(.arrow),
                                 dotWidth: glyphWidth(.dot), gap: gap, maxWidth: maxWidth) {
                // Each item's size at the width it is given on the row, and its first baseline.
                let measured: [(index: Int, x: CGFloat, size: CGSize, baseline: CGFloat)] = row.map { placed in
                    let i = subviewIndex(placed.item)
                    let proposal: ProposedViewSize
                    if case .part = placed.item {
                        proposal = ProposedViewSize(width: placed.width, height: nil)
                    } else {
                        proposal = ProposedViewSize(ideal[i])
                    }
                    let size = subviews[i].sizeThatFits(proposal)
                    return (i, placed.x, size, subviews[i].dimensions(in: proposal)[.firstTextBaseline])
                }
                let ascent = measured.map { $0.baseline }.max() ?? 0
                let descent = measured.map { $0.size.height - $0.baseline }.max() ?? 0
                for m in measured {
                    result.frames[m.index] = CGRect(x: m.x, y: y + ascent - m.baseline,
                                                    width: m.size.width, height: m.size.height)
                    result.size.width = max(result.size.width, m.x + m.size.width)
                }
                if result.firstBaseline == nil { result.firstBaseline = y + ascent }
                result.lastBaseline = y + ascent
                y += ascent + descent + rowSpacing
            }
            result.size.height = max(0, y - rowSpacing)
            return result
        }

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            arrange(subviews, maxWidth: proposal.width ?? .infinity).size
        }

        /// Reports the text baselines, so the line lines up with text beside it.
        func explicitAlignment(of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
                               subviews: Subviews, cache: inout ()) -> CGFloat? {
            let arrangement = arrange(subviews, maxWidth: flowLayoutWidth(proposal: proposal, bounds: bounds))
            switch guide {
            case .firstTextBaseline: return arrangement.firstBaseline.map { bounds.minY + $0 }
            case .lastTextBaseline: return arrangement.lastBaseline.map { bounds.minY + $0 }
            default: return nil
            }
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            let arrangement = arrange(subviews, maxWidth: flowLayoutWidth(proposal: proposal, bounds: bounds))
            for (i, sub) in subviews.enumerated() {
                if let frame = arrangement.frames[i] {
                    sub.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(frame.size))
                } else {
                    // A dot left off at a wrap (or a glue/space slot): no room, so nothing is drawn.
                    sub.place(at: bounds.origin, proposal: ProposedViewSize(width: 0, height: 0))
                }
            }
        }
    }
}

/// Short "9 PM" / "9:15 PM" label from minutes-since-midnight. The share card's route uses the
/// same rule (`clockLabel` in LoreCore).
func shortTime(_ minutes: Int) -> String {
    clockLabel(minutes)
}

// MARK: - Suggested to follow

/// The invite text for the share sheet, as a sheet item.
private struct InviteShareText: Identifiable {
    let text: String
    var id: String { text }
}

struct SuggestedRow: View {
    let suggested: [SBProfile]
    @Binding var following: Set<String>
    /// Each person's reason line ("Out with Sam and Ben 2×", "14 mutual friends", "In your
    /// contacts"), by user id. Empty with contacts-only suggestions.
    var reasons: [String: String] = [:]
    /// How the people are laid out: the feed's card row, or the full list behind "See all".
    var layout: Style = .row
    /// "See all" next to the title; nil hides it.
    var onSeeAll: (() -> Void)? = nil
    /// The X next to the title; nil hides it.
    var onPutAway: (() -> Void)? = nil
    /// Private accounts asked but not answered yet.
    @State private var requested: Set<String> = []
    /// Cards with a follow change on its way, so a second tap can't race the first.
    @State private var busy: Set<String> = []
    /// A follow, unfollow or cancelled request that didn't go through.
    @State private var failure: String?
    /// "Unfollow @name?", for a private account (or one whose privacy couldn't be checked).
    @State private var confirmUnfollow: UnfollowPrompt?
    @Environment(\.dynamicTypeSize) private var typeSize

    enum Style { case row, list }

    /// At accessibility sizes a card grows with the text, so two side by side are wider than the
    /// screen and the second is cut off mid-letter. There the cards stack, one per line.
    /// Standard sizes keep the sideways-scrolling row.
    static func stacksVertically(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    private func card(for user: SBProfile) -> some View {
        SuggestedCard(user: user, state: state(for: user.id), busy: busy.contains(user.id),
                      reason: reasons[user.id]) {
            toggle(user)
        }
    }

    private func listRow(for user: SBProfile) -> some View {
        SuggestedListRow(user: user, state: state(for: user.id), busy: busy.contains(user.id),
                         reason: reasons[user.id]) {
            toggle(user)
        }
    }

    var body: some View {
        if suggested.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                if layout == .row {
                    HStack(alignment: .firstTextBaseline) {
                        Text("PEOPLE YOU MIGHT KNOW")
                            .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Theme.spaceSM)
                        if let onSeeAll {
                            Button(action: onSeeAll) {
                                Text("See all").font(Theme.caption).fontWeight(.semibold)
                                    .foregroundColor(Theme.accent)
                                    .minTapTarget(alignment: .trailing)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("See all people you might know")
                        }
                        if let onPutAway {
                            Button(action: onPutAway) {
                                Image(systemName: "xmark")
                                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                    .minTapTarget(alignment: .trailing)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(FeedMixCopy.putAwayPeople)
                            .accessibilityHint(FeedMixCopy.putAwayPeopleHint)
                        }
                    }
                }
                if layout == .list {
                    VStack(spacing: 0) {
                        ForEach(suggested) { user in listRow(for: user) }
                    }
                } else if Self.stacksVertically(at: typeSize) {
                    // Accessibility sizes: one card per line, so no card runs off the screen edge.
                    VStack(spacing: 10) {
                        ForEach(suggested) { user in card(for: user) }
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(suggested) { user in card(for: user) }
                        }
                        // Every card as tall as the tallest, so the Follow pills line up.
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    // Scrolls to the edges of the box, so the next person isn't cut off inside it.
                    .contentMargins(.horizontal, SuggestedRowFrame.inset, for: .scrollContent)
                    .padding(.horizontal, -SuggestedRowFrame.inset)
                }
                if let failure {
                    Text(failure)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .unfollowConfirmation($confirmUnfollow) { prompt in
                run(prompt.userId) {
                    try await SupabaseAPI.shared.unfollow(prompt.userId)
                    return FollowState.none
                }
            }
            .modifier(SuggestedRowFrame(card: layout == .row))
            .task(id: suggested.map { $0.id }) {
                let states = await SupabaseAPI.shared.followStates(among: suggested.map { $0.id })
                guard !Task.isCancelled else { return }
                states.apply(following: &following, requested: &requested)
            }
            // A follow made on someone's profile page shows on their card here too.
            .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
                guard let change = followStateChange(note),
                      suggested.contains(where: { $0.id == change.userId }) else { return }
                setState(change.state, for: change.userId)
            }
        }
    }

    private func state(for userId: String) -> FollowState {
        if following.contains(userId) { return .following }
        return requested.contains(userId) ? .requested : .none
    }

    private func setState(_ state: FollowState, for userId: String) {
        if state == .following {
            if !following.contains(userId) { following.insert(userId) }
        } else if following.contains(userId) {
            following.remove(userId)
        }
        if state == .requested { requested.insert(userId) } else { requested.remove(userId) }
    }

    /// Follow, unfollow, or take back a request, whichever the card shows. Unfollowing a
    /// private account asks first, as it does on their profile page.
    private func toggle(_ user: SBProfile) {
        guard !busy.contains(user.id) else { return }
        switch state(for: user.id) {
        case .following:
            busy.insert(user.id)
            failure = nil
            Task { @MainActor in
                // These cards don't carry privacy, so ask the profile before deciding.
                let isPrivate = await accountIsPrivate(user.id)
                busy.remove(user.id)
                if unfollowNeedsConfirm(state: state(for: user.id), isPrivate: isPrivate) {
                    confirmUnfollow = UnfollowPrompt(userId: user.id, username: user.username,
                                                     isPrivate: isPrivate)
                } else if state(for: user.id) == .following {
                    run(user.id) {
                        try await SupabaseAPI.shared.unfollow(user.id)
                        return FollowState.none
                    }
                }
            }
        case .requested:
            run(user.id) { try await SupabaseAPI.shared.cancelFollowRequest(to: user.id) }
        case .none:
            run(user.id) { try await SupabaseAPI.shared.follow(user.id) }
        }
    }

    /// One follow change. A failure says why under the cards, the way Find Friends and a
    /// profile page do; it used to be dropped without a word.
    private func run(_ userId: String, _ work: @escaping () async throws -> FollowState?) {
        guard !busy.contains(userId) else { return }
        busy.insert(userId)
        failure = nil
        Task { @MainActor in
            do {
                // Nil: a cancelled request whose check failed. The button stays as it is.
                if let state = try await work() { setState(state, for: userId) }
            } catch {
                failure = followFailureMessage(error)
            }
            busy.remove(userId)
        }
    }
}

/// The feed row sits in a card; the full list is on the page.
private struct SuggestedRowFrame: ViewModifier {
    let card: Bool
    static let inset: CGFloat = 14
    func body(content: Content) -> some View {
        if card {
            content
                .padding(Self.inset)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusLG)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        } else {
            content
        }
    }
}

/// The Follow / Following / Requested pill on a suggestion.
private struct SuggestedFollowPill: View {
    let state: FollowState
    var large = false
    var body: some View {
        Text(state == .following ? "Following" : (state == .requested ? "Requested" : "Follow"))
            .font(Theme.caption).fontWeight(.semibold)
            // The facelift: Follow is ink on the pastel gradient.
            .foregroundColor(state == .none ? Facelift.Colors.ink : Theme.textSecondary)
            .lineLimit(1).minimumScaleFactor(large ? 1 : 0.8)
            .fixedSize(horizontal: large, vertical: false)
            .padding(.horizontal, state == .requested ? Theme.spaceSM : 14).padding(.vertical, 5)
            .background { FaceliftAccentGround(shape: Capsule(), on: state == .none, off: Theme.border) }
            .minTapTarget()
    }
}

struct SuggestedCard: View {
    let user: SBProfile
    let state: FollowState
    var busy = false
    /// Why they're suggested, under the name. Nil shows the card as before.
    var reason: String? = nil
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    /// BB-34: at accessibility sizes a fixed 92 pt cut names ("alexandr…") and the Follow pill
    /// ("Foll…"). There the card grows with the text and the pill keeps its whole word.
    ///
    /// The name wraps at every size: on one line "Maya Fields" was cut to "Maya Fiel…" with empty
    /// space beside it, and two weren't enough for "Alexandra Montgomery-Whitfield".
    static let nameLineLimit = 3

    /// Standard sizes: 108 pt, or 120 pt with a reason line so "Out with Sam and Ben 2×" fits in two lines.
    static func width(hasReason: Bool) -> CGFloat { hasReason ? 120 : 108 }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let hasReason = !(reason ?? "").isEmpty
        VStack(spacing: Theme.spaceSM) {
            // The avatar, name and reason open their profile.
            ProfileLink(ref: FriendRef(user)) {
                VStack(spacing: Theme.spaceSM) {
                    AvatarView(url: user.avatarUrl,
                               initial: String(user.username.prefix(1)).uppercased(),
                               size: 52, bg: personFaceColor(user.id))
                    VStack(spacing: 2) {
                        Text(user.displayName?.isEmpty == false ? user.displayName! : user.username)
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .lineLimit(Self.nameLineLimit)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        if let reason, hasReason {
                            Text(reason)
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .lineLimit(large ? nil : 2)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if !large { Spacer(minLength: 0) }
            Button {
                FaceliftHaptics.answer(adds: state == .none)
                onTap()
            } label: {
                SuggestedFollowPill(state: state, large: large)
            }
            .disabled(busy)
            .accessibilityLabel(followLabel)
        }
        .frame(width: large ? nil : Self.width(hasReason: hasReason))
        .frame(maxWidth: large ? .infinity : nil)
        .padding(.vertical, Theme.spaceXS)
    }

    private var followLabel: String {
        let name = user.displayName?.isEmpty == false ? user.displayName! : user.username
        switch state {
        case .following: return "Following \(name)"
        case .requested: return "Requested to follow \(name)"
        case .none: return "Follow \(name)"
        }
    }
}

/// A row of the full "People you might know" list: avatar, name, reason, and the Follow pill on the
/// right (under the name at accessibility sizes).
struct SuggestedListRow: View {
    let user: SBProfile
    let state: FollowState
    var busy = false
    var reason: String? = nil
    let onTap: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceMD))
        let name = user.displayName?.isEmpty == false ? user.displayName! : user.username
        layout {
            ProfileLink(ref: FriendRef(user)) {
                HStack(spacing: Theme.spaceMD) {
                    AvatarView(url: user.avatarUrl, initial: String(user.username.prefix(1)).uppercased(),
                               size: 44, bg: personFaceColor(user.id))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name)
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let reason, !reason.isEmpty {
                            Text(reason)
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .multilineTextAlignment(.leading)
                }
            }
            if !large { Spacer(minLength: Theme.spaceSM) }
            Button {
                FaceliftHaptics.answer(adds: state == .none)
                onTap()
            } label: {
                SuggestedFollowPill(state: state, large: large)
                    .minTapTarget(alignment: large ? .leading : .center)
            }
            // Under the name, not under the picture.
            .padding(.leading, large ? 44 + Theme.spaceMD : 0)
            .disabled(busy)
            .accessibilityLabel(state == .following ? "Following \(name)"
                                : state == .requested ? "Requested to follow \(name)" : "Follow \(name)")
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}

// MARK: - First run: following nobody yet

/// Why the feed is empty, and the two ways in: contacts (the strongest path, so it's first)
/// and search by username. Both are quiet rows: Invite friends under them is the one filled button.
struct FeedFirstRunCard: View {
    let onSync: () -> Void
    let onSearch: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text("Your feed fills up with friends")
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Follow people you go out with to see their nights.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, Theme.spaceMD)

            row(icon: "person.badge.plus", title: "Friends already on Lore",
                sub: "Matched from your contacts, privately", action: onSync) {
                // Before iOS has asked, the tap brings up its prompt (App Review 5.1.1(iv)).
                if ContactSync.permissionStatus() == .notDetermined {
                    Text(FirstRunCopy.continueAction).font(Theme.caption).fontWeight(.semibold)
                        .foregroundColor(Theme.accent).fixedSize()
                } else {
                    chevron
                }
            }
            row(icon: "magnifyingglass", title: "Search by username",
                sub: "If you know their handle", action: onSearch) { chevron }
        }
        .padding([.horizontal, .top], Theme.spaceLG)
        // The last row has its own space under it.
        .padding(.bottom, Theme.spaceXS)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(Theme.caption).fontWeight(.semibold)
            .foregroundColor(Theme.textSecondary)
    }

    private func row<Trailing: View>(icon: String, title: String, sub: String,
                                     action: @escaping () -> Void,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        Button(action: action) {
            // At accessibility text sizes the icon and the button share a top row and the title
            // and line under it get the card's full width, instead of one word per line.
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Theme.spaceSM) {
                        HStack(spacing: Theme.spaceMD) {
                            rowIcon(icon)
                            Spacer(minLength: Theme.spaceSM)
                            trailing()
                        }
                        rowText(title: title, sub: sub)
                    }
                } else {
                    HStack(spacing: Theme.spaceMD) {
                        rowIcon(icon)
                        rowText(title: title, sub: sub)
                        Spacer(minLength: Theme.spaceSM)
                        trailing()
                    }
                }
            }
            .padding(.vertical, Theme.spaceMD)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .top)
    }

    private func rowIcon(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(Theme.caption).fontWeight(.semibold)
            // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundColor(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.accentWash).clipShape(Circle())
            .accessibilityHidden(true)
    }

    private func rowText(title: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
