import SwiftUI
import LoreCore

// Activity (behind `LaunchFlags.exploreTab`; mockups/people-search option B, `t02`): a calm inbox
// of what people did with you and your nights, grouped Today / This week / Earlier. Every row
// opens something: the night, its comments, the person, or your follow requests. The rows come
// from `my_activity` (supabase/migrations/20261214120000_my_activity.sql); until Ben applies it,
// this is the empty state.
//
// docs/emotion-guardrails.md, Activity: being seen, never guilt. Names, not counts.

struct ActivityView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var activity: ActivityModel
    /// Screenshots: draw what's there without loading.
    var loads = true
    var now: () -> Date = { Date() }
    /// Profile v2: Activity is opened from Feed's bell rather than being a tab, so its title
    /// row gets a back button to Feed. Nil (the Activity tab) draws the title alone, as before.
    var onBack: (() -> Void)? = nil
    /// Screenshots: these follow requests at the top instead of loading them.
    var previewRequests: [FollowRequest]? = nil
    /// Screenshots: open the people search on these made-up results.
    var searchFixture: PeopleSearchFixture? = nil

    @State private var recapId: String?
    /// Someone else's night you were added to.
    @State private var openNight: IdentifiableStr?
    @State private var leaving = ""
    @State private var confirmLeave = false
    /// Goes up on a pull to refresh: requests, asks and invites load again too.
    @State private var reloads = 0
    @State private var comments: FeedPost?
    @State private var profile: FriendRef?
    @State private var showRequests = false
    @State private var showSearch = false
    @State private var following: Set<String> = []
    /// Private accounts asked but not answered yet: "Requested" where Follow back was.
    @State private var requested: Set<String> = []
    @State private var followBusy: Set<String> = []
    @State private var failure: String?
    @ObservedObject private var blocks = BlockList.shared
    /// The rows Lore works out itself: a friend's new night, "Were you there?" (ActivityPromptRows.swift).
    @ObservedObject private var prompts = ActivityPromptsModel.shared
    /// The same size as a follow request's (`FollowRequestRow`), so the names above and below line up.
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 44
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: Theme.spaceXS) {
                    if let onBack {
                        Button(action: onBack) {
                            Image(systemName: "chevron.left")
                                .font(Theme.title.weight(.regular))
                                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                .foregroundColor(Theme.text)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Back to Feed")
                    }
                    // Layout spruce-up 1: the big lowercase title.
                    SpruceScreenTitle(title: "Activity")
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    Button(action: { FaceliftHaptics.play(.open); showSearch = true }) {
                        Image(systemName: "magnifyingglass")
                            .font(Theme.title)
                            // As the back button: the glyph stops growing at XL, so it stays in its
                            // tap area and inside the margin.
                            .dynamicTypeSize(...DynamicTypeSize.xLarge)
                            .foregroundColor(Theme.text)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Search people")
                }
                .padding(.leading, onBack == nil ? 24 : 14).padding(.trailing, 14)
                .padding(.top, onBack == nil ? 16 : 8).padding(.bottom, 4)
                // Requests are answered here, so the inbox doesn't list them a second time.
                ActivityRequestsSection(loads: loads, preview: previewRequests, reloads: reloads,
                                        hidesFailure: showsLoadFailed, onSeeAll: { showRequests = true })
                // The invite loop: "Jules asked to be added to …", with Add and Ignore. Only the owner
                // sees an ask, and only for 7 days; Ignore is silent.
                NightAsksSection(loads: loads, reloads: reloads, now: now)
                // The invite inbox: people you tagged who aren't on Lore yet, with Invite and Invite
                // all. Gone when there is nobody to invite.
                InviteInboxSection(loads: loads, reloads: reloads, nights: inviteNights,
                                   onlyMe: { Set(model.db.evenings.values.filter { $0.privacy != nil }.map(\.id)) })
                if let failure {
                    Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                        .padding(.horizontal, 24).padding(.top, 4)
                }
                let rows = Self.inboxRows(activity.rows)
                if rows.isEmpty && prompts.items.isEmpty {
                    if activity.loading && loads {
                        ScreenLoading(screen: .activity, padding: 60)
                    } else if activity.loadFailed && loads {
                        loadFailedNote
                    } else {
                        empty
                    }
                } else {
                    ForEach(ActivityPrompts.sections(rows: rows, prompts: prompts.items, now: now()), id: \.section) { group in
                        // The facelift: a mono label over each group's dark card.
                        FaceliftSectionLabel(title: group.section.rawValue)
                            .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(group.entries) { entry in
                                switch entry {
                                case .row(let row): rowView(row)
                                case .prompt(let prompt): ActivityPromptRow(prompt: prompt, prompts: prompts, now: now())
                                }
                            }
                        }
                        .padding(.vertical, 6)
                        .faceliftCard(radius: Facelift.Radius.card)
                        .padding(.horizontal, 16)
                    }
                }
                // The end of the list asks for the next page. Not a row's `onAppear`: a whole
                // group's rows appear at once, so every page loaded in a chain, and a page that
                // only added to rows already on screen stopped it.
                if loads && activity.hasMore {
                    Color.clear.frame(height: 1)
                        .accessibilityHidden(true)
                        .task(id: activity.events.count) { await activity.loadMore() }
                }
            }
            .padding(.bottom, TabBarClearance.bottom)
        }
        .loaderFades(activity.loading && loads && activity.rows.isEmpty)
        .refreshable {
            reloads += 1
            await activity.refresh()
            await prompts.load(model)
        }
        .modifier(ActivityPromptsHost(model: model, prompts: prompts, loads: loads))
        .background(Theme.background)
        // The screen owns the profile sheets its rows open: accepting a request from the
        // requester's profile removes that row, and a sheet owned by the row would close with it.
        .friendProfileHost()
        .task {
            if searchFixture != nil { showSearch = true }
            guard loads else { return }
            await activity.refresh()
            activity.markSeen()
        }
        .background { presence }
        .onChange(of: blocks.ids) { _, _ in
            activity.removeBlocked()
            prompts.removeBlocked()
        }
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
            guard let change = followStateChange(note) else { return }
            if change.state == .following { following.insert(change.userId) } else { following.remove(change.userId) }
            if change.state == .requested { requested.insert(change.userId) } else { requested.remove(change.userId) }
        }
        .sheet(item: Binding(get: { recapId.map { IdentifiableStr(value: $0) } }, set: { recapId = $0?.value })) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { recapId != nil }, set: { if !$0 { recapId = nil } }))
        }
        // Off a night you can't open: this row is the only place that says you're on it.
        .leaveNight(leaving, isPresented: $confirmLeave) { Task { await activity.refresh() } }
        .sheet(item: $openNight) { OpenedNightPage(nightId: $0.value, model: model) }
        .sheet(item: $comments) { post in
            NightCommentsView(post: Self.openPost($comments, post),
                              isPresented: Binding(get: { comments != nil }, set: { if !$0 { comments = nil } }))
        }
        .sheet(item: $profile) { ref in FriendProfileSheet(root: ref) }
        .sheet(isPresented: $showRequests) { FollowRequestsView(isPresented: $showRequests) }
        .sheet(isPresented: $showSearch) {
            ActivitySearch(model: model, fixture: searchFixture)
        }
        .failureHaptic(failure)
    }

    /// The open comments' post. Once the sheet has closed nothing is written back: a comment still
    /// sending ended after Done, and its new count brought the sheet up again by itself.
    static func openPost(_ open: Binding<FeedPost?>, _ post: FeedPost) -> Binding<FeedPost> {
        Binding(get: { open.wrappedValue ?? post },
                set: { if open.wrappedValue != nil { open.wrappedValue = $0 } })
    }

    /// Tells the inbox it's being looked at, and looks up who you follow among the followers listed:
    /// also the ones a later page or a pull down brings. Only the first page was asked about, so
    /// people you follow already were offered Follow back.
    private var presence: some View {
        Color.clear
            .task(id: followerIds) { if loads { await loadFollowing() } }
            .onAppear { if loads { activity.isOnScreen = true } }
            .onDisappear { activity.isOnScreen = false }
            .accessibilityHidden(true)
    }

    /// The people whose "started following you" is loaded, for each one's Follow back. Someone who
    /// joined from your invite and follows you is among them: the server sends that follow too.
    private var followerIds: [String] {
        activity.events.filter { $0.kind == .follower }.map(\.actorId)
    }

    /// Your nights, for the night each invite is about (the same read the People tab's Invite uses).
    private var inviteNights: () -> [InviteInbox.NightRef] {
        let model = self.model
        // Never an Only me night: an invite names its night.
        return { model.db.evenings.values.filter { $0.privacy == nil }
            .map { (id: $0.id, date: $0.date, title: $0.title, person: $0.person) } }
    }

    /// The inbox under the requests: everything but follow requests, which are answered above.
    static func inboxRows(_ rows: [ActivityRow]) -> [ActivityRow] {
        rows.filter { $0.kind != .followRequest }
    }

    /// "Couldn't load your activity." is up, with its Try again.
    private var showsLoadFailed: Bool {
        activity.loadFailed && !activity.loading && Self.inboxRows(activity.rows).isEmpty && prompts.items.isEmpty
    }

    // MARK: Empty

    /// One warm line and Invite friends (LoreCore `EmptyStates.activity`).
    private var empty: some View {
        VStack(alignment: .leading, spacing: Theme.spaceXL) {
            ScreenStateMark(screen: .activity)
            Text(EmptyStates.activity.line)
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            EmptyStateButton(copy: EmptyStates.activity)
        }
        .padding(.horizontal, 24).padding(.top, 28)
    }

    /// The first load failed: said plainly, with a way to try again (it read as an empty inbox).
    private var loadFailedNote: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("Couldn't load your activity.")
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            TextLinkButton(title: "Try again") {
                reloads += 1
                Task {
                    await activity.refresh()
                    activity.markSeen()
                }
            }
            .accessibilityIdentifier("activity.retry")
        }
        .padding(.horizontal, 24).padding(.top, 28)
    }

    // MARK: Rows

    private func rowView(_ row: ActivityRow) -> some View {
        // At accessibility sizes Follow back goes under the words: beside them it left room for two
        // or three letters a line.
        let large = typeSize.isAccessibilitySize
        let rowLayout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return HStack(alignment: large ? .top : .center, spacing: 12) {
            ProfileLink(ref: ref(row.lead)) {
                AvatarView(url: row.lead.actorAvatarURL,
                           initial: String(row.lead.actorShortName.first.map(String.init) ?? "?").uppercased(),
                           size: min(avatarSize, 56), bg: personFaceColor("u:" + row.lead.actorId.lowercased()))
            }
            rowLayout {
                Button(action: { open(row) }) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            words(row)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                            if row.kind == .followRequest {
                                Text(ActivityInbox.requestsLine(row))
                                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            }
                        }
                        Spacer(minLength: 0)
                        if row.kind == .followRequest {
                            Image(systemName: "chevron.right").font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let night = row.unseenNightId {
                    Button {
                        leaving = night
                        confirmLeave = true
                    } label: {
                        Text("Leave")
                            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(Theme.accentWash).clipShape(Capsule())
                            .fixedSize()
                            .minTapTarget()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Leave the night \(row.lead.actorShortName) added you to")
                }
                if row.offersFollowBack && requested.contains(row.lead.actorId) {
                    FollowPill(state: .requested, busy: followBusy.contains(row.lead.actorId)) { cancelRequest(row.lead) }
                } else if row.offersFollowBack && !following.contains(row.lead.actorId) {
                    Button {
                        FaceliftHaptics.answer()
                        followBack(row.lead)
                    } label: {
                        Text("Follow back")
                            .font(Theme.caption.weight(.semibold)).foregroundColor(Facelift.Colors.ink)
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background { FaceliftAccentGround(shape: Capsule()) }
                            .fixedSize()
                            .minTapTarget()
                    }
                    .buttonStyle(.plain)
                    .disabled(followBusy.contains(row.lead.actorId))
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    /// "Nia and 3 others liked **Birthday that ended on a ferry** 5h".
    private func words(_ row: ActivityRow) -> Text {
        let t = ActivityInbox.text(row, me: SupabaseAPI.shared.userId)
        var out = Text(t.lead).foregroundColor(Theme.text)
        if let title = t.title { out = out + Text(title).fontWeight(.semibold).foregroundColor(Theme.text) }
        if !t.tail.isEmpty { out = out + Text(t.tail).foregroundColor(Theme.text) }
        out = out + Text(" " + ActivityInbox.timeLabel(row.createdAt, now: now())).foregroundColor(Theme.textSecondary)
        return out.font(Theme.body)
    }

    private func ref(_ e: ActivityEvent) -> FriendRef {
        FriendRef(id: e.actorId, username: e.actorUsername, displayName: e.actorDisplayName, avatarURL: e.actorAvatarURL)
    }

    enum NightOpens: Equatable { case ownPage(String), comments, night }

    /// Your own night is its own page (its comments until your nights have loaded). Someone else's
    /// that you were added to is that night, as much of it as you may see.
    static func nightOpens(_ id: String, row: ActivityRow, me: String?, db: AppDatabase) -> NightOpens {
        guard row.nightIsMine(me: me) else { return .night }
        return db.ownNightId(id).map(NightOpens.ownPage) ?? .comments
    }

    private func open(_ row: ActivityRow) {
        FaceliftHaptics.play(.open)
        switch row.target {
        case .night(let id, _):
            let me = SupabaseAPI.shared.userId
            switch Self.nightOpens(id, row: row, me: me, db: model.db) {
            case .ownPage(let own): recapId = own
            case .comments: comments = post(nightId: id, title: row.nightTitle, owner: me)
            case .night: openNight = IdentifiableStr(value: id)
            }
        case .comments(let nightId):
            comments = post(nightId: nightId, title: row.nightTitle,
                            owner: row.nightOwnerId ?? SupabaseAPI.shared.userId)
        case .profile:
            profile = ref(row.lead)
        case .followRequests:
            showRequests = true
        }
    }

    /// Enough of a feed post for the comments sheet.
    private func post(nightId: String, title: String?, owner: String?) -> FeedPost {
        FeedPost(id: nightId, who: "", initials: "", when: "", title: title ?? "", person: "", score: 0,
                 stops: [], rankContext: "", comments: 0, ownerId: owner, nightId: nightId)
    }

    // MARK: Following back

    private func loadFollowing() async {
        let ids = followerIds
        guard !ids.isEmpty else { return }
        let states = await SupabaseAPI.shared.followStates(among: ids)
        guard !Task.isCancelled else { return }
        states.apply(following: &following, requested: &requested)
    }

    private func followBack(_ e: ActivityEvent) {
        changeFollow(e) { try await SupabaseAPI.shared.follow(e.actorId) }
    }

    private func cancelRequest(_ e: ActivityEvent) {
        changeFollow(e) { try await SupabaseAPI.shared.cancelFollowRequest(to: e.actorId) }
    }

    /// Nil from `work`: a cancelled request whose check failed. The button stays as it is.
    private func changeFollow(_ e: ActivityEvent, _ work: @escaping () async throws -> FollowState?) {
        guard loads, !followBusy.contains(e.actorId) else { return }
        followBusy.insert(e.actorId)
        Task { @MainActor in
            do {
                if let state = try await work() {
                    if state == .following { following.insert(e.actorId) } else { following.remove(e.actorId) }
                    if state == .requested { requested.insert(e.actorId) } else { requested.remove(e.actorId) }
                }
                failure = nil
            } catch {
                failure = followFailureMessage(error)
            }
            followBusy.remove(e.actorId)
        }
    }
}

/// Activity's people search. Your nights and places in it open over it, and closing one comes back.
struct ActivitySearch: View {
    @ObservedObject var model: AppModel
    var fixture: PeopleSearchFixture? = nil
    @State private var night: IdentifiableStr?
    @State private var place: PlaceRef?

    var body: some View {
        PeopleSearchSheet(nights: LibrarySearch.nights(model.db), places: LibrarySearch.places(model.db),
                          onNight: { night = IdentifiableStr(value: $0) },
                          onPlace: { place = Self.ref($0, in: model.db) },
                          fixture: fixture)
            .sheet(item: $night) { opened in
                PlaceNightSheet(nightId: opened.value, model: model,
                                isPresented: Binding(get: { night != nil }, set: { if !$0 { night = nil } }))
            }
            .sheet(item: $place) { opened in
                PlaceSheet(place: opened, model: model,
                           isPresented: Binding(get: { place != nil }, set: { if !$0 { place = nil } }))
            }
    }

    /// The place's page. It comes from your own stop when there is one, which knows if it's someone's
    /// place. A recent search with neither a stop nor a spot counts as one, so it's never looked up.
    static func ref(_ found: SearchPlace, in db: AppDatabase) -> PlaceRef {
        if let stop = db.items[found.id] ?? db.items.values.first(where: { $0.name == found.name }) {
            return stop.placeRef
        }
        return PlaceRef(name: found.name, latitude: found.coordinate?.latitude, longitude: found.coordinate?.longitude,
                        area: found.area, isPrivate: found.coordinate == nil)
    }
}
