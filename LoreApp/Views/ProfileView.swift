import SwiftUI
import PhotosUI
import LoreCore

/// Your Profile (approved redesign, Dec 12): one scrolling page, nights first. The header, a
/// one-line stats strip, your #1 night as the hero, your badges, then Nights | Spots | Map |
/// Stats, pinned under the app header as the page scrolls. A new account sees an empty #1
/// frame and "Get started" instead.
///
/// Want to try and Settings are the header's bookmark and gear (RootView), presented here
/// because Settings shares this page's profile and privacy models.
struct ProfileView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var auth: AuthModel
    /// Nights, Spots, Map or Stats. RootView keeps it, so it survives a trip to Feed.
    @Binding var profileTab: ProfileTab
    /// A scroll asked for by RootView (a second tap on Profile, a night just logged). Cleared
    /// once done, so coming back to Profile later doesn't scroll again.
    @Binding var scrollRequest: ProfileScrollRequest?
    @Binding var headerSheet: ProfileHeaderSheet?
    /// "Log last night →" on the empty #1 frame.
    var onLogLastNight: () -> Void = {}
    /// "Add past nights" under it.
    var onAddPastNights: (() -> Void)? = nil
    /// Follow requests waiting (the Settings row's count), for the dot on the header's gear.
    var onFollowRequests: (Int) -> Void = { _ in }
    /// Screenshot screens only: everything the page would load, given up front. Nothing loads.
    var fixture: ProfileFixture? = nil
    /// Goes up each time Profile is switched to. The tab stays built between visits (so it keeps
    /// its scroll position), and its profile, history and badges reload where they are.
    var visit: Int = 0

    @StateObject private var profile = ProfileModel()
    @StateObject private var history = ProfileStatsModel()
    /// The nights and their stats, kept between redraws: every letter typed in Edit profile redraws
    /// this page behind the sheet.
    @State private var kept = LastAnswer<ProfileStatsKey, (nights: [StatNight], stats: NightStats)>()
    @StateObject private var privacy = AccountPrivacyModel()
    @StateObject private var badges = ProfileBadgesModel()
    @ObservedObject private var uploads = StopPhotoUploads.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Your name font (Make it yours), kept on this phone for this account. Edit profile's Name font
    /// writes the same key, so the header changes as soon as one is picked.
    @AppStorage(NameFontPicker.storageKey) private var nameFontRaw = NameFontChoice.standard.rawValue
    @AppStorage(ProfileAccentPicker.storageKey) private var accentRaw = ProfileAccent.standard.rawValue
    @State private var showEdit = false
    /// The profile photo, full screen (a tap on the avatar when there is one).
    @State private var showAvatarViewer = false
    /// The photo picker, straight from a tap on the letter avatar.
    @State private var showAvatarPicker = false
    @State private var showYear = false
    @State private var showLeaderboard = false
    /// The badge sheet, from "6 badges" under your name.
    @State private var showBadges = false
    /// "Nights with Jess", from a face in Your people.
    @State private var personSheet: ProfilePerson? = nil
    /// Places (your map), once it unlocks at 10 nights.
    @State private var showPlaces = false
    /// People hidden from Your people with a long press. On this phone only, per user.
    @State private var hiddenPeople = HiddenPeopleStore(userId: SupabaseAPI.shared.userId).hidden()
    /// The server's tags on your nights (`night_tags`), for Your people: tags made on another
    /// phone, or before this launch, aren't in the local library.
    @State private var peopleTags: NightTagFetch = .idle
    /// The #1 night's recap, opened from the hero.
    @State private var heroRecapId: String? = nil
    /// "Top x% in NYC" (`my_city_rank()`). Nil hides the row: no bucket, or never loaded. A
    /// failed load keeps the last one, and the last answer is kept on this phone for this
    /// account (`CityRankMemory`), so a cold launch offline still shows it.
    @State private var cityRank: CityRankBucket? = CityRankMemory(userId: SupabaseAPI.shared.userId).last
    /// How many people the user follows. Nil until loaded (or if it couldn't load), which
    /// keeps the friend leaderboard entry hidden.
    @State private var followingCount: Int? = nil
    /// The "Get started" card was hidden with its Hide control, or every step was done once.
    /// Stored per user so the card never comes back.
    @State private var getStartedDismissed = GetStartedStore.isDismissed()
    /// Bumped on every follow, unfollow or cancelled request, so the count reloads even
    /// when the follow happened in a sheet over Profile (which doesn't make it reappear).
    @State private var followChanges = 0
    /// Every saved photo of each night with its id and stop, by night id: the hero's and the
    /// Nights cards'. Shown cover first (`coverPhotos`).
    @State private var photoRefs: [String: [NightPhotoRef]] = [:]
    /// Each night's starred stops (`stops.id`, night order): the default cover's stop.
    @State private var starredStops: [String: [String]] = [:]
    /// The covers you chose. A "Set as cover" redraws the hero and the cards at once.
    @ObservedObject private var covers = NightCoverStore.shared
    /// Likes and comments by night id (lowercased).
    @State private var social: [String: NightSocialCounts] = [:]
    /// Profile v2: the people you follow, from "Following" under your name.
    @State private var showFollowing = false
    /// Profile v2: "Share profile" is getting your invite code.
    @State private var preparingInvite = false
    @State private var inviteError: String? = nil
    @State private var inviteShare: IdentifiableStr? = nil

    /// Profile v2 (`LaunchFlags.profileV2`, or a v2 screenshot fixture): the header, then
    /// People · Nights · Gallery.
    private var usesV2: Bool { LaunchFlags.profileV2 || fixture?.v2 != nil }

    /// Ranked nights, best first.
    private var ranked: [Evening] { model.db.eveningRank.compactMap { model.db.evenings[$0] } }
    /// Only nights with uuid ids are on the server.
    private var serverNightIds: [String] { ranked.map(\.id).filter(SupabaseAPI.isUUID) }
    /// Reload photos when a night is added or removed, or an upload lands.
    private var photoReloadKey: String {
        "\(uploads.landed)|" + ranked.map(\.id).joined(separator: ",")
    }

    var body: some View {
        let (nights, st) = kept.value(for: ProfileStatsKey(db: model.dbRevision, server: history.revision,
                                                           today: ExploreDay(Date()))) {
            let nights = history.nights(with: model)
            return (nights: nights, stats: NightStats(nights: nights))
        }
        let following = fixture?.followingCount ?? followingCount
        // Year in review and the friend leaderboard show once they're earned; until then they're hidden.
        let unlocks = profileUnlocks(nightsThisYear: nightsInReviewYear(nights), followingCount: following)
        let steps = getStartedSteps(nights: max(st.nightCount, model.db.evenings.count),
                                    rankedNights: rankedNightCount(model.db),
                                    following: following,
                                    unlockAt: RankingConfig.standard.minRankedBeforeScores)
        let stepsDone = getStartedAllDone(steps)
        // Wait for the first history load and the library load so an existing user doesn't see
        // the card flash in, and an offline one doesn't see it with the wrong counts.
        let showGetStarted = fixture?.showsGetStarted ?? (!history.isFirstLoad
            && getStartedCardVisible(steps, following: following, libraryLoaded: model.libraryLoaded,
                                     dismissed: getStartedDismissed))
        let photos = coverPhotos()
        Group {
        if usesV2 {
            v2Page(st: st, photos: photos, nights: nights, unlocks: unlocks)
        } else {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if ProfileFlags.showsTabs {
                        header
                            .padding(.horizontal, Theme.spaceLG).padding(.top, 14)
                            .id(ProfileScrollID.top)
                        if let first = ranked.first {
                            nightsPage(first: first, st: st, nights: nights, unlocks: unlocks,
                                       steps: steps, showGetStarted: showGetStarted, photos: photos)
                        } else {
                            newAccountPage(steps: steps, showGetStarted: showGetStarted)
                        }
                    } else {
                        // One plain stack, so a scroll to a night far down the list finds it
                        // (a lazy stack hasn't built the rows below the card yet).
                        VStack(alignment: .leading, spacing: 0) {
                            simpleHeader
                                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
                                .id(ProfileScrollID.top)
                            if let first = ranked.first {
                                simplePage(first: first, photos: photos)
                            } else {
                                simpleNewAccountPage
                            }
                        }
                    }
                }
            }
            .task(id: scrollRequest?.id) {
                guard let request = scrollRequest else { return }
                // Let a night that was just logged reach the list first.
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard !Task.isCancelled else { return }
                withAnimation {
                    switch request.target {
                    case .top: proxy.scrollTo(ProfileScrollID.top, anchor: .top)
                    case .night(let id): proxy.scrollTo(ProfileScrollID.night(id), anchor: .center)
                    }
                }
                scrollRequest = nil
            }
        }
        }
        }
        // Once every step is done the card is gone for good, even if a count drops later.
        .onChange(of: stepsDone, initial: true) { _, done in
            if done && fixture == nil { dismissGetStarted() }
        }
        .task(id: visit) { if fixture == nil { await profile.load() } }
        .task(id: visit) { if fixture == nil { await history.load() } }
        .task(id: visit) {
            guard fixture == nil else { return }
            privacy.watchRequests()
            await privacy.load()
        }
        // The gear's dot: the same count the Settings row shows, loaded with the privacy model
        // (here and again when Settings' follow requests close). Gone as soon as it's 0.
        .onChange(of: fixture?.followRequests ?? privacy.incomingCount, initial: true) { _, count in
            onFollowRequests(count)
        }
        .task(id: followChanges) { if fixture == nil { await loadFollowingCount() } }
        // Signed photo links: loads them, and reloads before they expire (`signedPhotoReload`).
        .signedPhotoReload(id: photoReloadKey) { if fixture == nil { await loadPhotos() } }
        .task(id: serverNightIds) { if fixture == nil { await loadSocial() } }
        .task(id: serverNightIds) {
            guard fixture == nil, !serverNightIds.isEmpty else { return }
            peopleTags = await NightTagFetch.load(nightIds: serverNightIds).keeping(peopleTags)
        }
        // Unhide in Settings (or a hide anywhere) shows here straight away.
        .onReceive(NotificationCenter.default.publisher(for: HiddenPeopleStore.didChange)) { _ in
            if fixture == nil { hiddenPeople = HiddenPeopleStore(userId: SupabaseAPI.shared.userId).hidden() }
        }
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { _ in
            followChanges += 1
        }
        .task(id: visit) { if fixture == nil { await badges.load() } }
        .task(id: visit) {
            guard fixture == nil else { return }
            #if DEBUG
            // PR screenshots only (the `rank-profile-…` screens); nil on every other run.
            if let shot = ProfileShotData.current { cityRank = shot.cityRank; return }
            #endif
            // Offline, the last known rank stays up instead of the row going away.
            let fetch = await SupabaseAPI.shared.fetchMyCityRank()
            cityRank = cityRankAfterLoad(fetch, current: cityRank)
            if case .answered(let bucket) = fetch, SupabaseAPI.shared.isLoggedIn {
                CityRankMemory(userId: SupabaseAPI.shared.userId).remember(bucket)
            }
        }
        .sheet(isPresented: $showBadges) {
            BadgesGridSheet(badges: earnedBadges, newYears: hasNewYearsBadge, isPresented: $showBadges)
        }
        .sheet(item: $personSheet) { person in
            NightsWithPersonSheet(person: person, model: model, photosByNight: photos,
                                  isPresented: Binding(get: { personSheet != nil },
                                                       set: { if !$0 { personSheet = nil } }))
        }
        .sheet(isPresented: $showPlaces) {
            PlacesMapView(model: model, isPresented: $showPlaces)
        }
        // A swipe down is a Cancel: unsaved edits leave the profile (a no-op after Save).
        .sheet(isPresented: $showEdit, onDismiss: { profile.cancelEditing() }) {
            EditProfileView(profile: profile, auth: auth, isPresented: $showEdit)
        }
        .modifier(OwnAvatarPresentations(profile: profile, showViewer: $showAvatarViewer,
                                         showPicker: $showAvatarPicker, showEdit: $showEdit,
                                         avatarURL: shownAvatarURL, initial: avatarInitial,
                                         saves: fixture == nil, onTap: tapAvatar))
        .sheet(item: $headerSheet) { sheet in
            let shown = Binding(get: { headerSheet != nil }, set: { if !$0 { headerSheet = nil } })
            switch sheet {
            case .wantToTry: WantToTryView(library: model, isPresented: shown)
            // Blocked users, follow requests, the Private account switch, Log out, Delete
            // account and the rest live in Settings.
            case .settings: SettingsView(model: model, auth: auth, profile: profile, privacy: privacy, isPresented: shown,
                                         everyone: profilePeople(profilePeopleNights(model.db, tags: peopleTags)))
            }
        }
        .sheet(item: Binding(
            get: { heroRecapId.map { HeroNightID(value: $0) } },
            set: { heroRecapId = $0?.value }
        )) { item in
            NightRecapView(eveningId: item.value, model: model,
                           isPresented: Binding(get: { heroRecapId != nil },
                                                set: { if !$0 { heroRecapId = nil } }))
        }
        // The Stats tab's year card is the only way in, and it shows only once unlocked.
        .sheet(isPresented: $showYear) {
            YearInReviewView(model: model, history: history, isPresented: $showYear)
        }
        .sheet(isPresented: $showLeaderboard) {
            FriendLeaderboardView(isPresented: $showLeaderboard,
                                  scoresVisible: model.nightScoresVisible,
                                  nightsToUnlock: model.nightsToUnlockScores,
                                  cityRank: cityRank)
        }
        // A tagged friend's profile, opened from a night here, shows their nights with numbers
        // once your own scores unlock, like the feed does.
        .environment(\.nightScoresVisible, model.nightScoresVisible)
    }

    // MARK: Profile v2

    /// The id your circle is loaded for.
    private var myId: String { fixture?.v2?.myId ?? SupabaseAPI.shared.userId ?? "" }

    private func v2Page(st: NightStats, photos: [String: [String]], nights: [StatNight],
                        unlocks: ProfileUnlocks) -> some View {
        ProfileV2OwnPage(model: model, header: AnyView(v2Header(st, nights: nights, unlocks: unlocks)),
                         me: CircleOwner(id: myId, firstName: profileFirstName(shownName),
                                         initial: avatarInitial, avatarURL: shownAvatarURL),
                         photosByNight: photos, coverControls: coverControls,
                         social: fixture?.social ?? social, scrollRequest: $scrollRequest,
                         fixture: fixture?.v2, visit: visit, onLogNight: onLogLastNight,
                         pinned: ProfileHeaderPinInfo(name: shownName, initial: avatarInitial,
                                                      photoURL: shownAvatarURL, stats: tileStats(st),
                                                      nameFont: ownNameChoice, accent: ownAccent))
            .sheet(isPresented: $showFollowing) {
                FollowingListSheet(isPresented: $showFollowing)
            }
            .sheet(item: $inviteShare) { share in
                ShareSheet(items: [share.value])
            }
    }

    /// The facelift tile (people-web v3, "A short header with the stats inside it"): your avatar,
    /// name and @handle on the pastel gradient, with your nights, weeks in a row (from 2) and Top %
    /// in NYC inside it, your bio, Share and Settings, and Following and Edit profile. Under it,
    /// Year in review once earned. Your #1 and Lately are on the Nights tab.
    private func v2Header(_ st: NightStats, nights: [StatNight], unlocks: ProfileUnlocks) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Launch 1.1: the tile drops in from the top of the screen each time Profile opens
            // (ProfileHeaderDrop.swift); Reduce Motion, and the screenshots, have it in place.
            ProfileHeaderDropIn(visit: visit, plays: fixture == nil) { v2Tile(st) }
            v2HeaderDetails(nights: nights, unlocks: unlocks)
        }
    }

    /// The colored tile: your photo, name, @handle and bio, with your nights, weeks in a row,
    /// Following and Edit profile inside it.
    private func v2Tile(_ st: NightStats) -> some View {
        FaceliftProfileTile(name: shownName, username: handle, stats: tileStats(st), bio: bio,
                                 nameFont: ownNameFont, accent: ownAccent) {
            Button(action: tapAvatar) {
                Group {
                    if let pending = profile.pendingAvatar {
                        Image(uiImage: pending).resizable().scaledToFill()
                            .frame(width: 46, height: 46).clipShape(Circle())
                    } else {
                        FaceliftTileAvatar(initial: avatarInitial, photoURL: shownAvatarURL)
                    }
                }
                .frame(width: Facelift.minTarget + 2, height: Facelift.minTarget + 2)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(avatarAction.accessibilityLabel ?? "Profile photo")
            .accessibilityHint(avatarAction.accessibilityHint ?? "")
        } actions: {
            HStack(spacing: 10) {
                FaceliftTileButton(symbol: preparingInvite ? "hourglass" : "square.and.arrow.up",
                                   label: "Share profile") { Task { await shareProfile() } }
                // The one Settings gear on your profile (the mockup's), with the follow-request
                // dot and label the top bar's gear had: Profile → gear (Settings) → Delete account.
                let requests = fixture?.followRequests ?? privacy.incomingCount
                FaceliftTileButton(symbol: "gearshape", label: settingsButtonLabel(followRequests: requests),
                                   dot: showsFollowRequestDot(requests)) { FaceliftHaptics.play(.open); headerSheet = .settings }
            }
        } buttons: {
            // Following (no counts, ever), and Edit profile beside it: a way in without a photo
            // too, since the avatar opens the photo picker when there's none.
            FaceliftTilePill(title: "Following", hint: "Lists the people you follow") { FaceliftHaptics.play(.open); showFollowing = true }
            FaceliftTilePill(title: "Edit profile", hint: "Your name, username, photo and bio") { FaceliftHaptics.play(.open); showEdit = true }
        }
        .padding(.horizontal, CGFloat(ProfileBannerSpec.outer))
    }

    /// Under the tile: a photo that didn't save and Year in review once earned.
    private func v2HeaderDetails(nights: [StatNight], unlocks: ProfileUnlocks) -> some View {
        VStack(alignment: .leading, spacing: Facelift.Space.md) {
            if fixture == nil { FirstTipSlot(.you) }
            // A photo change that didn't save: the old photo is back. Clears after a few seconds.
            if let message = profile.avatarChangeError {
                Text(message)
                    .font(Facelift.Fonts.meta).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .tabSkyScrim()
            }
            if foundNightsWaiting > 0, let onAddPastNights {
                FoundNightsRow(count: foundNightsWaiting, action: onAddPastNights)
            }
            // The New Year's Eve 2026 badge, once that night is logged. The other badges aren't on this page.
            if hasNewYearsBadge {
                ProfileBadgesRow(badges: [], newYears: true)
                    .padding(.horizontal, -Theme.spaceLG)
                    .tabSkyScrim()
            }
            // Year in review (and its longest-streak tile) once earned. Its only way in was the
            // Stats tab's card, which the v2 profile doesn't have, so it couldn't be opened at all.
            if unlocks.yearInReview,
               yearInReviewEntry(profileV2: true, tabsShown: ProfileFlags.showsTabs) == .profileHeader {
                yearCard(nights)
            }
            if let inviteError {
                Text(inviteError)
                    .font(Facelift.Fonts.label).foregroundColor(Facelift.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .tabSkyScrim()
            }
        }
        .padding(.horizontal, 24).padding(.top, 14)
    }

    /// "32 nights", "4 weeks in a row" (from 2: one week is never a streak) and "Top 8% in NYC".
    private func tileStats(_ st: NightStats) -> [ProfileTileStat] {
        var out: [ProfileTileStat] = []
        if nightTotal > 0 { out.append(ProfileTileStat(value: "\(nightTotal)", label: nightTotal == 1 ? "night" : "nights")) }
        let weeks = fixture?.currentStreak ?? st.currentStreak ?? 0
        if weeks >= 2 { out.append(ProfileTileStat(value: "\(weeks)", label: "weeks in a row")) }
        if let cityRank { out.append(ProfileTileStat(value: cityRank.label, label: "in NYC")) }
        return out
    }

    /// Shares your invite link (signup needs its code), as Feed's Invite does.
    private func shareProfile() async {
        guard fixture == nil, !preparingInvite else { return }
        FaceliftHaptics.play(.open)
        preparingInvite = true
        inviteError = nil
        let code = await SupabaseAPI.shared.fetchMyInviteCode()
        preparingInvite = false
        switch inviteShareAction(code: code ?? SupabaseAPI.shared.myInviteCode,
                                 username: SupabaseAPI.shared.storedUsername) {
        case .share(let message): inviteShare = IdentifiableStr(value: message)
        case .failed(let text): inviteError = text
        }
    }

    // MARK: Simplified page (round 3)

    /// Your nights, for the line under your name and the Places unlock.
    private var nightTotal: Int { fixture?.nightCount ?? ranked.count }

    /// Your people: everyone you tagged or named on a night, minus the ones you hid.
    private var shownPeople: [ProfilePerson] {
        profilePeople(profilePeopleNights(model.db, tags: peopleTags), hidden: fixture == nil ? hiddenPeople : [])
    }

    private func hidePerson(_ person: ProfilePerson) {
        guard fixture == nil else { return }
        HiddenPeopleStore(userId: SupabaseAPI.shared.userId).hide(person.id, name: person.name)
        withAnimation { hiddenPeople.insert(person.id.lowercased()) }
    }

    /// Your #1 night as its card, Your people, Your nights, then Places once it unlocks.
    @ViewBuilder
    private func simplePage(first: Evening, photos: [String: [String]]) -> some View {
        let people = shownPeople
        let content = heroContent(first, photos: photos)
        let categories = first.stopIds.compactMap { model.db.items[$0]?.category }
        // "Top x% in NYC" (main #241). The stats strip it sits under on the tabbed Profile is
        // hidden here, so it comes first.
        if let cityRank {
            CityRankRow(bucket: cityRank)
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
        }
        if history.phase == .failed {
            HistoryStatusLine(history: history)
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
        }
        HeroLabel(text: "Your #1 night")
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXXL)
        HeroNightCard(data: content.cardData(categories: categories), cacheKey: content.cardCacheKey,
                      accessibilityText: content.accessibilityLabel,
                      fresh: model.justAdded == first.id,
                      onOpen: { heroRecapId = first.id })
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceSM)
            .id(ProfileScrollID.night(first.id))
        if !people.isEmpty {
            SimpleSectionHeading(title: "Your people", count: people.count)
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXXL).padding(.bottom, Theme.spaceLG)
            PeopleFaces(people: people, avatars: profilePeopleAvatars(model.db, tags: peopleTags),
                        onOpen: { personSheet = $0 }, onHide: hidePerson)
        }
        NightsView(model: model, photosByNight: photos, coverControls: coverControls,
                   social: fixture?.social ?? social, showsWeekRecap: fixture == nil, simple: true)
            .padding(.top, Theme.spaceXXL - Theme.spaceSM)
        if placesUnlocked(nightCount: nightTotal) {
            placesRow
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXL)
        }
        Color.clear.frame(height: 90)
    }

    /// A new account: the empty #1 frame ("Log last night →").
    @ViewBuilder
    private var simpleNewAccountPage: some View {
        HeroPlaceholder(kind: .own, onAction: onLogLastNight)
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXXL)
        if history.phase == .failed {
            HistoryStatusLine(history: history)
                .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceLG)
        }
        Color.clear.frame(height: 90)
    }

    /// Places: your map, at the end of the list once you have 10 nights. Hidden until then.
    private var placesRow: some View {
        Button { showPlaces = true } label: {
            HStack(spacing: Theme.spaceSM) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Places").font(Theme.heading).foregroundColor(Theme.text)
                    Text("Every spot from your nights, on a map")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Theme.spaceSM)
                Image(systemName: "chevron.right")
                    .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.textSecondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens your map")
    }

    /// Avatar (a tap opens it), name, @handle and "8 nights · 9 people · 6 badges". No pencil:
    /// Edit profile is in the avatar's viewer. At accessibility sizes the avatar goes above.
    private var simpleHeader: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceLG))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceLG))
        let line = profileHeaderLine(nights: nightTotal, people: shownPeople.count,
                                     badges: earnedBadges.count + (hasNewYearsBadge ? 1 : 0))
        return VStack(alignment: .leading, spacing: Theme.spaceSM) {
            layout {
                simpleAvatarButton
                VStack(alignment: .leading, spacing: 2) {
                    Text(shownName)
                        .font(Theme.nameSerif).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    WrappingText("@\(handle)")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    ProfileHeaderMetaLine(line: line, onBadges: { showBadges = true })
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // A photo change that didn't save: the old photo is back. Clears after a few seconds.
            if let message = profile.avatarChangeError {
                Text(message)
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Your avatar, 72 pt with no ring: opens your photo (with Change photo and Edit profile),
    /// or the picker when there's none yet.
    /// Your face on the facelift's header (`#hAv`): 64 pt, your photo or your initial in the name
    /// font on a dark disc. The same taps as `simpleAvatarButton`.
    private var faceliftAvatarButton: some View {
        let action = avatarAction
        return Button(action: tapAvatar) {
            Group {
                if let pending = profile.pendingAvatar {
                    Image(uiImage: pending).resizable().scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(Circle())
                } else {
                    AvatarView(url: shownAvatarURL, initial: avatarInitial, size: 64,
                               bg: Facelift.Colors.headerFace,
                               initialFont: Facelift.Fonts.name(30, relativeTo: .title))
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityLabel ?? "Profile photo")
        .accessibilityHint(action.accessibilityHint ?? "")
    }

    private var simpleAvatarButton: some View {
        let action = avatarAction
        return Button(action: tapAvatar) {
            Group {
                if let pending = profile.pendingAvatar {
                    Image(uiImage: pending).resizable().scaledToFill()
                        .frame(width: 72, height: 72)
                        .clipShape(Circle())
                } else {
                    AvatarView(url: shownAvatarURL, initial: avatarInitial, size: 72,
                               bg: personFaceColor(myId))
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityLabel ?? "Profile photo")
        .accessibilityHint(action.accessibilityHint ?? "")
    }

    // MARK: Page

    /// Get started (while unfinished), the stats strip, the #1 hero, badges, then the tabs.
    @ViewBuilder
    private func nightsPage(first: Evening, st: NightStats, nights: [StatNight], unlocks: ProfileUnlocks,
                            steps: [GetStartedStep], showGetStarted: Bool,
                            photos: [String: [String]]) -> some View {
        // Get started stays at the top while it's unfinished.
        if showGetStarted {
            getStartedCard(steps).padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD)
        }
        ProfileStatsStrip(cells: statCells(st))
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD)
        // "Top x% in NYC" under the stats, as main has it under the stat tiles.
        if let cityRank {
            CityRankRow(bucket: cityRank)
                .padding(.horizontal, Theme.spaceLG).padding(.top, 10)
        }
        if history.phase == .failed {
            HistoryStatusLine(history: history)
                .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM)
        }
        NightHero(content: heroContent(first, photos: photos),
                  fresh: model.justAdded == first.id,
                  onOpen: { heroRecapId = first.id })
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceLG)
            .id(ProfileScrollID.night(first.id))
        if hasNewYearsBadge || !earnedBadges.isEmpty {
            ProfileBadgesRow(badges: earnedBadges, newYears: hasNewYearsBadge).padding(.top, Theme.spaceLG)
        }
        Section {
            tabContent(st: st, nights: nights, unlocks: unlocks, photos: photos)
        } header: {
            // The room above the tabs is part of the bar's opaque ground, so nothing scrolls
            // through between the header and the pinned tabs.
            ProfileTabBar(tabs: ProfileTab.own, selection: $profileTab, counts: tabCounts,
                          topInset: Theme.spaceMD)
        }
    }

    /// A new account: the empty #1 frame, then Get started.
    @ViewBuilder
    private func newAccountPage(steps: [GetStartedStep], showGetStarted: Bool) -> some View {
        HeroPlaceholder(kind: .own, onAction: onLogLastNight, onAddPastNights: onAddPastNights)
            .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceLG)
        if showGetStarted {
            getStartedCard(steps).padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceLG)
        }
        if history.phase == .failed {
            HistoryStatusLine(history: history)
                .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD)
        }
        Color.clear.frame(height: 90)
    }

    /// Each night's photo URLs with its cover first (`NightCover`): the chosen photo, else the
    /// starred stop's first photo, else the first photo.
    private func coverPhotos() -> [String: [String]] {
        if let fixture {
            return fixture.photosByNight.reduce(into: [String: [String]]()) { out, entry in
                let refs = entry.value.map { NightPhotoRef(id: $0, url: $0) }
                out[entry.key] = NightCover.coverFirst(refs, chosen: fixture.coverPhotoIds[entry.key],
                                                       starredStopIds: []).map(\.url)
            }
        }
        return photoRefs.reduce(into: [String: [String]]()) { out, entry in
            out[entry.key] = NightCover.coverFirst(entry.value, chosen: covers.chosen(for: entry.key),
                                                   starredStopIds: starredStops[entry.key] ?? []).map(\.url)
        }
    }

    /// "Set as cover" for each of your nights with photos. None on the screenshot screens.
    private var coverControls: [String: NightCoverControl] {
        guard fixture == nil else { return [:] }
        return photoRefs.reduce(into: [String: NightCoverControl]()) { out, entry in
            out[entry.key] = NightCoverControl.own(nightId: entry.key, photos: entry.value,
                                  starredStopIds: starredStops[entry.key] ?? [])
        }
    }

    private func heroContent(_ first: Evening, photos: [String: [String]]) -> NightHeroContent {
        NightHeroContent.own(first, db: model.db, score: model.eveningScores[first.id],
                             scoresVisible: model.nightScoresVisible,
                             total: fixture?.nightCount ?? ranked.count,
                             photoURLs: photos[first.id] ?? [])
    }

    private var earnedBadges: [BadgeProgress] { fixture?.badges ?? badges.earned }

    /// The New Year's Eve 2026 badge, from the nights on this phone.
    private var hasNewYearsBadge: Bool {
        fixture == nil && Self.earnsNewYearsBadge(model.db.evenings.values, calendar: .current)
    }

    static func earnsNewYearsBadge<C: Collection>(_ evenings: C, calendar: Calendar,
                                                  defaults: UserDefaults = .standard) -> Bool where C.Element == Evening {
        let near = evenings.filter { NewYearsBadge.mayBe($0.date) }
        guard !near.isEmpty else { return false }
        return NewYearsBadge.isEarned(nightDates: LastNightReminderScheduler.loggedNightDates(
            near, calendar: calendar, defaults: defaults))
    }

    private var tabCounts: [ProfileTab: Int] {
        [.nights: fixture?.nightCount ?? ranked.count,
         .spots: fixture?.spotCount ?? rankedStopCount(model.db)]
    }

    // MARK: Header

    private var shownName: String {
        if let fixture { return fixture.displayName }
        if !profile.displayName.isEmpty { return profile.displayName }
        // Straight from sign-up: the name just typed, not the @handle while the profile loads.
        let typed = FirstRunName.kept
        return profile.loaded || typed.isEmpty ? auth.currentUsername : typed
    }

    private var handle: String { fixture?.username ?? auth.currentUsername }

    /// Your name on the header, in the name font you picked (Glam unless you picked another).
    /// Screenshots and fixtures keep Dusk, whatever this phone picked.
    private var ownAccent: ProfileAccent { fixture == nil ? ProfileAccent.decode(accentRaw) : .standard }

    /// Nights the photo scan found that still need a take (first run's step 3).
    private var foundNightsWaiting: Int {
        guard fixture == nil, onAddPastNights != nil else { return 0 }
        return FoundNightsStore().waiting(logged: Set(model.db.evenings.values.map(\.date))).dates.count
    }

    private var ownNameChoice: NameFontChoice { NameFontChoice.decode(nameFontRaw) }
    private var ownNameFont: Font {
        Facelift.Fonts.name(ownNameChoice, size: CGFloat(ProfileBannerSpec.nameSize), relativeTo: .largeTitle)
    }
    private var bio: String { fixture?.bio ?? profile.bio }
    private var tasteTags: [String] { fixture == nil ? profile.tasteTags : [] }
    private var avatarInitial: String { String(handle.prefix(1)).uppercased() }

    /// Your photo's URL: the fixture's on screenshot screens, else the loaded profile's.
    private var shownAvatarURL: String? {
        if let fixture { return fixture.avatarURL }
        return profile.avatarUrl
    }

    /// What a tap on your avatar does: the viewer if there's a photo, else the picker.
    private var avatarAction: AvatarTapAction {
        avatarTapAction(isOwn: true, avatarURL: shownAvatarURL, pendingPhoto: profile.pendingAvatar != nil)
    }

    private func tapAvatar() {
        switch avatarAction {
        case .openViewer: FaceliftHaptics.play(.open); showAvatarViewer = true
        case .pickPhoto: FaceliftHaptics.play(.open); showAvatarPicker = true
        case .nothing: break
        }
    }

    /// Avatar, name, @handle, bio and Edit. At accessibility sizes the avatar goes above the name.
    private var header: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 13))
        return VStack(alignment: .leading, spacing: Theme.spaceSM) {
            layout {
                avatarButton
                VStack(alignment: .leading, spacing: 2) {
                    Text(shownName)
                        .font(Theme.display).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    WrappingText("@\(handle)")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                    if !bio.isEmpty {
                        Text(bio)
                            .font(Theme.body).foregroundColor(Theme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !large {
                    Spacer(minLength: 0)
                    editButton
                }
            }
            .overlay(alignment: .topTrailing) {
                if large { editButton }
            }
            // A photo change that didn't save: the old photo is back. Clears after a few seconds.
            if let message = profile.avatarChangeError {
                Text(message)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !tasteTags.isEmpty {
                TasteChips(tags: tasteTags, ink: Theme.accent, fill: Theme.accentWash)
            }
        }
    }

    /// Your avatar, a button: opens your photo, or the picker when there's none yet. A photo
    /// just picked shows here at once while it saves. The pencil still opens Edit profile.
    private var avatarButton: some View {
        let action = avatarAction
        return Button(action: tapAvatar) {
            Group {
                if let pending = profile.pendingAvatar {
                    Image(uiImage: pending).resizable().scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(Circle())
                } else {
                    AvatarView(url: shownAvatarURL, initial: avatarInitial, size: 64,
                               bg: personFaceColor(myId))
                }
            }
            .padding(3)
            .overlay(Circle().stroke(Theme.accent, lineWidth: 2))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityLabel ?? "Profile photo")
        .accessibilityHint(action.accessibilityHint ?? "")
    }

    private var editButton: some View {
        HeaderCircleButton(symbol: "pencil", label: "Edit profile") { showEdit = true }
    }

    private func statCells(_ st: NightStats) -> [ProfileStatCell] {
        profileStatsStrip(nightCount: fixture?.nightCount ?? st.nightCount,
                          spotCount: fixture?.spotCount ?? st.spotCount,
                          best: st.best?.score, scoresVisible: model.nightScoresVisible,
                          currentStreak: fixture?.currentStreak ?? st.currentStreak)
    }

    // MARK: Tabs

    @ViewBuilder
    private func tabContent(st: NightStats, nights: [StatNight], unlocks: ProfileUnlocks,
                            photos: [String: [String]]) -> some View {
        switch profileTab {
        case .nights:
            NightsView(model: model, photosByNight: photos, coverControls: coverControls,
                       social: fixture?.social ?? social,
                       showsWeekRecap: fixture == nil)
        case .spots:
            SpotsView(model: model, onLogLastNight: onLogLastNight)
        case .map:
            PlacesMapView(model: model, isPresented: .constant(true), embedded: true)
                .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD).padding(.bottom, 90)
        case .stats:
            statsTab(st: st, nights: nights, unlocks: unlocks)
        }
    }

    /// Year in review, the friend leaderboard, who you go out with, how your nights land and
    /// where you go.
    private func statsTab(st: NightStats, nights: [StatNight], unlocks: ProfileUnlocks) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if unlocks.yearInReview {
                yearCard(nights)
            }
            if unlocks.leaderboard {
                leaderboardCard
            }
            peopleSection(st)
            bandsSection(st)
            categoriesSection(st)
            if !unlocks.yearInReview && !unlocks.leaderboard && st.people.isEmpty
                && st.scoredCount == 0 && st.catCounts.isEmpty {
                Text("Your stats fill in as you log.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.top, Theme.spaceLG)
            }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceXS).padding(.bottom, 90)
    }

    // MARK: Loading

    @MainActor
    private func loadPhotos() async {
        let index = await SupabaseAPI.shared.photoIndex(for: ranked, db: model.db, perStop: false, covers: true)
        // A newer load replaced this one; its half-finished index would blank the strips. A failed
        // reload (offline) keeps the photos already showing.
        guard !Task.isCancelled, index.photosLoaded else { return }
        photoRefs = index.refsByNight
        // A failed stops fetch leaves no starred stops; keep the last good ones for the covers.
        if index.stopsLoaded { starredStops = index.starredStopIds }
        // The chosen covers, in their own request. Before the cover migration this finds no
        // column, and every night keeps the default cover.
        await covers.load(nightIds: Array(index.refsByNight.keys))
    }

    /// Like and comment counts for your nights' footers. A failure leaves them at zero.
    @MainActor
    private func loadSocial() async {
        let ids = serverNightIds
        guard !ids.isEmpty,
              let rows = try? await SupabaseAPI.shared.fetchNightSocial(nightIds: ids),
              !Task.isCancelled else { return }
        var out: [String: NightSocialCounts] = [:]
        for row in rows {
            out[row.nightId.lowercased()] = NightSocialCounts(likes: row.likeCount, comments: row.commentCount)
        }
        social = out
    }

    // MARK: Get started

    private func getStartedCard(_ steps: [GetStartedStep]) -> some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            GetStartedHeader(done: getStartedDoneCount(steps), total: steps.count) {
                withAnimation { dismissGetStarted() }
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                GetStartedRow(step: step)
                if i < steps.count - 1 {
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
            }
        }
        .padding(Theme.spaceLG)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .padding(.bottom, Theme.spaceMD)
    }

    private func dismissGetStarted() {
        GetStartedStore.markDismissed()
        getStartedDismissed = true
    }

    // MARK: Unlocks

    /// The most nights dated in any one year. Counting only the year the review opens on hid
    /// the entry (the only way into Year in review) as soon as January's first night was
    /// logged, taking last year's review away with it.
    private func nightsInReviewYear(_ nights: [StatNight]) -> Int {
        let calendar = gregorianCalendar()
        return yearInReviewUnlockNights(nightYears: nights.compactMap { n in
            n.day.map { calendar.component(.year, from: $0) }
        })
    }

    /// One lightweight request for the follow count. Following someone happens on other
    /// screens, so this reloads each time Profile appears and after each follow change.
    private func loadFollowingCount() async {
        #if DEBUG
        if let shot = ProfileShotData.current { followingCount = shot.following; return }
        #endif
        if let ids = try? await SupabaseAPI.shared.fetchFollowedIds() {
            followingCount = ids.count
        }
    }

    // MARK: Friend leaderboard entry

    private var leaderboardCard: some View {
        Button(action: { showLeaderboard = true }) {
            HStack(spacing: 9) {
                ProfileRowIcon(name: "trophy")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Friend leaderboard")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    Text("See who's logged the most nights")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
            }
            .padding(Theme.spaceMD)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, Theme.spaceMD)
    }

    // MARK: Year in review entry

    private func yearCard(_ nights: [StatNight]) -> some View {
        let calendar = gregorianCalendar()
        let now = Date()
        let year = YearReview.defaultYear(for: nights, now: now, calendar: calendar)
        let review = YearReview(year: year, nights: nights, now: now, calendar: calendar)
        let isCurrent = YearReview.isCurrent(year, now: now, calendar: calendar)
        let summary = review.stats.nightCount == 0
            ? "No nights logged yet this year."
            : "\(countLabel(review.stats.nightCount, "night")) · \(countLabel(review.stats.spotCount, "spot"))"
                + (isCurrent ? " so far" : "")
        let showsSpinner = yearCardShowsSpinner(isFirstLoad: history.isFirstLoad, nightCount: review.stats.nightCount)
        return Button(action: { FaceliftHaptics.play(.open); showYear = true }) {
            YearCardLabel(title: "\(String(year)) in review", summary: summary, showsSpinner: showsSpinner)
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
    }

    // MARK: Sections

    /// Rows bring 10 pt of their own padding, so a title above a row list passes a smaller `bottom`.
    private func sectionTitle(_ text: String, bottom: CGFloat = 12) -> some View {
        Text(text)
            .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            .padding(.top, 24).padding(.bottom, bottom)
    }

    @ViewBuilder
    private func peopleSection(_ st: NightStats) -> some View {
        if !st.people.isEmpty {
            sectionTitle("WHO YOU GO WITH", bottom: 2)
            ForEach(Array(st.people.prefix(3).enumerated()), id: \.element.id) { i, p in
                RankedStatRow(index: i + 1, title: p.name,
                              sub: model.nightScoresVisible ? p.avg.map { "Nights average \(scoreText($0))" } : nil,
                              count: p.nights)
            }
        }
    }

    @ViewBuilder
    private func bandsSection(_ st: NightStats) -> some View {
        if st.scoredCount > 0 {
            sectionTitle("HOW YOUR NIGHTS LAND")
            ScoreBandBars(counts: st.bandCounts)
        }
    }

    @ViewBuilder
    private func categoriesSection(_ st: NightStats) -> some View {
        if !st.catCounts.isEmpty {
            sectionTitle("WHERE YOU GO")
            CategoryBars(counts: st.catCounts)
        }
    }
}

/// Everything Profile would load, given up front. For the DEBUG screenshot screens, which
/// never load anything; the counts stand in for a full history.
struct ProfileFixture {
    var displayName: String
    var username: String
    var bio: String = ""
    var badges: [BadgeProgress] = []
    var followingCount: Int = 0
    var showsGetStarted: Bool = false
    var photosByNight: [String: [String]] = [:]
    /// The cover chosen for a night: one of its URLs in `photosByNight` (they stand in for ids).
    var coverPhotoIds: [String: String] = [:]
    var social: [String: NightSocialCounts] = [:]
    var nightCount: Int? = nil
    var spotCount: Int? = nil
    var currentStreak: Int? = nil
    /// Follow requests waiting (the dot on the header's gear).
    var followRequests: Int = 0
    /// Your profile photo.
    var avatarURL: String? = nil
    /// Profile v2 screenshot screens: your circle and the tab to open on. Draws v2 whatever
    /// `LaunchFlags.profileV2` says.
    var v2: ProfileV2Fixture? = nil
}

/// Your avatar's full-screen viewer and photo picker, and the short line when a photo change
/// fails. Edit profile from the viewer opens once the viewer has closed (two can't show at once).
private struct OwnAvatarPresentations: ViewModifier {
    @ObservedObject var profile: ProfileModel
    @Binding var showViewer: Bool
    @Binding var showPicker: Bool
    @Binding var showEdit: Bool
    let avatarURL: String?
    let initial: String
    /// False on screenshot screens: a picked photo isn't uploaded.
    let saves: Bool
    let onTap: () -> Void
    @State private var picked: PhotosPickerItem? = nil
    @State private var editAfterViewer = false

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: $showViewer, onDismiss: {
                if editAfterViewer {
                    editAfterViewer = false
                    showEdit = true
                }
            }) {
                AvatarPhotoViewer(url: avatarURL, pending: profile.pendingAvatar, initial: initial,
                                  canEdit: true, error: profile.avatarChangeError,
                                  onPick: change,
                                  onEditProfile: {
                                      editAfterViewer = true
                                      showViewer = false
                                  })
            }
            .photosPicker(isPresented: $showPicker, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                picked = nil
                change(item)
            }
            // The failed-change line goes away by itself, and VoiceOver reads it out.
            .task(id: profile.avatarChangeError) {
                guard let message = profile.avatarChangeError else { return }
                UIAccessibility.post(notification: .announcement, argument: message)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled else { return }
                profile.avatarChangeError = nil
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapOwnAvatarNotification)) { _ in
                onTap()
            }
            #endif
    }

    private func change(_ item: PhotosPickerItem) {
        guard saves else { return }
        Task { await profile.changeAvatar(from: item) }
    }
}

private struct HeroNightID: Identifiable {
    let value: String
    var id: String { value }
}

// MARK: - Get started

/// Remembers, per signed-in user, that the "Get started" card was hidden or finished.
private enum GetStartedStore {
    private static var key: String? {
        guard let uid = SupabaseAPI.shared.userId, !uid.isEmpty else { return nil }
        return "profile.getStartedDismissed.\(uid)"
    }

    static func isDismissed() -> Bool {
        guard let key else { return false }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func markDismissed() {
        guard let key else { return }
        UserDefaults.standard.set(true, forKey: key)
    }
}

/// The Get started card's top line: "GET STARTED", "1 of 4" and "Hide". At accessibility
/// sizes the three didn't fit one line and "1 of 4" ran into "Hide", so "1 of 4" goes on its
/// own line under the title, with Hide staying on the trailing edge of the first.
struct GetStartedHeader: View {
    let done: Int
    let total: Int
    let onHide: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if getStartedHeaderStacks(at: typeSize) {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.spaceMD) {
                    title
                    Spacer(minLength: 0)
                    GetStartedHideButton(action: onHide)
                }
                progress
            }
        } else {
            HStack(spacing: Theme.spaceMD) {
                title
                Spacer(minLength: 0)
                progress
                GetStartedHideButton(action: onHide)
            }
        }
    }

    private var title: some View {
        Text("GET STARTED")
            .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .layoutPriority(1)
    }

    private var progress: some View {
        Text("\(done) of \(total)")
            .font(Theme.caption).foregroundColor(Theme.textSecondary)
            .lineLimit(1).fixedSize()
            .accessibilityLabel("\(done) of \(total) done")
    }
}

/// "1 of 4" goes under "GET STARTED" at accessibility sizes.
func getStartedHeaderStacks(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// "Hide" on the Get started card: caption text, with a tap area at least 44 x 44pt. The word
/// stays on the card's trailing edge; the extra width is to its left.
struct GetStartedHideButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("Hide")
                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                .lineLimit(1).fixedSize()
                .padding(.vertical, Theme.spaceXS)
                .minTapTarget(alignment: .trailing)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Hide get started")
    }
}

/// One checklist row: an accent check when done, an empty ring when not, the step, and
/// "N of M" on the trailing edge while a counted step is unfinished.
struct GetStartedRow: View {
    let step: GetStartedStep
    @ScaledMetric(relativeTo: .body) private var mark: CGFloat = 22

    var body: some View {
        HStack(spacing: Theme.spaceMD) {
            Group {
                if step.done {
                    Image(systemName: "checkmark")
                        .font(Theme.caption).fontWeight(.bold)
                        .foregroundColor(Theme.onAccent)
                        .frame(width: mark, height: mark)
                        .background(Theme.accent).clipShape(Circle())
                } else {
                    Circle().stroke(Theme.border, lineWidth: 1)
                        .frame(width: mark, height: mark)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(step.title)
                    .font(Theme.body).fontWeight(step.done ? Font.Weight.regular : Font.Weight.semibold)
                    .foregroundColor(step.done ? Theme.textSecondary : Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !step.done, let detail = step.detail {
                    Text(detail)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if let progress = step.progressLabel {
                Text(progress).font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.vertical, Theme.spaceXS)
        .accessibilityElement(children: .combine)
        .accessibilityValue(step.done ? "Done" : "Not done")
    }
}

// MARK: - Header

/// The top of your own Profile: avatar, name, handle, the nights line, Edit and Settings.
/// At accessibility text sizes the avatar and the two buttons share the first line and the name
/// block gets the full width under them. Side by side, the 64pt avatar and the two 36pt buttons
/// squeezed the nights line to one word per line ("19 nights · / 10 spots / ranked") and left an
/// empty block beside the avatar.
struct ProfileHeader: View {
    let avatarUrl: String?
    let initial: String
    let name: String
    let username: String
    let statsLine: String?
    let onEdit: () -> Void
    let onSettings: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                HStack(spacing: 13) {
                    avatar
                    Spacer(minLength: 0)
                    buttons
                }
                nameBlock
            }
        } else {
            HStack(spacing: 13) {
                avatar
                nameBlock
                Spacer()
                buttons
            }
        }
    }

    private var avatar: some View {
        AvatarView(url: avatarUrl, initial: initial, size: 64)
    }

    private var nameBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
                .font(Theme.score).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(username)")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
            if let statsLine {
                Text(statsLine)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: onEdit) { circleIcon("pencil") }
            .accessibilityLabel("Edit profile")
        // Blocked users, Log out, Delete account and the rest live in Settings.
        Button(action: onSettings) { circleIcon("gearshape") }
            .accessibilityLabel("Settings")
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(Theme.body.weight(.semibold))
            // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundColor(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.accentWash).clipShape(Circle())
    }
}

/// The leading icon of Profile's row cards (Want to try, Map of places, Friend leaderboard,
/// Follow requests, Private account). One column width for every glyph, so the titles beside
/// them start at the same x: each glyph's own width put every title somewhere else.
struct ProfileRowIcon: View {
    let name: String
    /// Wide enough for the widest glyph used ("person.badge.plus") at every text size.
    @ScaledMetric(relativeTo: .body) private var column: CGFloat = 26

    var body: some View {
        Image(systemName: name)
            .font(Theme.body)
            .foregroundColor(Theme.accent)
            .frame(width: column)
            .accessibilityHidden(true)
    }
}

// MARK: - Stat components

/// A row of stat tiles: side by side at normal text sizes, one per line at accessibility sizes,
/// where two or three across would cut their labels. Tiles in a row share a height.
struct StatRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var content: () -> Content
    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 10) { content() }
        } else {
            HStack(spacing: 10) { content() }
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StatCard: View {
    let icon: String
    let label: String
    let value: String
    var sub: String? = nil
    var accent: Bool = false
    /// A streak's tile: its flame and number take the streak's heat.
    var heat: StreakHeatTier? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let heat {
                StreakFlame(heat: heat, font: Theme.body)
            } else {
                Image(systemName: icon).font(Theme.body).foregroundColor(Theme.accent)
            }
            Text(value).font(Theme.display)
                .foregroundColor(heat.map { $0 > .cold ? $0.inkColor : Theme.text } ?? Theme.text)
                .lineLimit(1).minimumScaleFactor(0.5)
                .padding(.top, 4)
            // Wraps between words instead of being cut off at large text sizes.
            Text(sub ?? label).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
        .background(accent ? Theme.accentWash : Theme.surface)
        .cornerRadius(16)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(accent ? Theme.accentWash : Theme.border, lineWidth: 1))
    }
}

/// One earned badge: the medal, the badge name, the tier, and how far to the next tier
/// ("12 to Platinum"; the count at Diamond). Read-only at launch: tapping does nothing.
struct BadgeTile: View {
    let badge: BadgeProgress
    var body: some View {
        VStack(spacing: Theme.spaceXS) {
            if let tier = badge.tier {
                BadgeMedal(kind: badge.kind, tier: tier)
                    .padding(.bottom, Theme.spaceXS)
            }
            Text(badge.kind.displayName)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
            if let tier = badge.tier {
                Text(tier.displayName)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.text)
            }
            if let caption = badge.progressCaption {
                Text(caption)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(Theme.spaceMD)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(badge.accessibilityLabel)
    }
}

/// A badge medal: a disc in the tier's pastel, shaded light to dark with the middle kept on the
/// mid tone, a 1 pt rim in the dark tone so the disc keeps its edge on the light surface, and
/// the kind's symbol in the tier's ink (4.5:1 or more on the whole disc). Drawn from
/// `BadgeTier.metal(darkMode:)` through `Theme.metal`. Decoration: the tile carries the label.
struct BadgeMedal: View {
    let kind: BadgeKind
    let tier: BadgeTier
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 48

    var body: some View {
        let ink = Theme.metal(tier)
        ZStack {
            Circle().fill(LinearGradient(stops: [
                Gradient.Stop(color: ink.light, location: 0),
                Gradient.Stop(color: ink.mid, location: 0.35),
                Gradient.Stop(color: ink.mid, location: 0.7),
                Gradient.Stop(color: ink.dark, location: 1),
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            Circle().strokeBorder(ink.dark, lineWidth: 1)
            Image(systemName: kind.symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .foregroundColor(ink.ink)
                .frame(width: size * 0.48, height: size * 0.48)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A plain numbered row for a top-N list: position, name, an optional line under it, and a count.
struct RankedStatRow: View {
    let index: Int
    let title: String
    var detail: String? = nil
    var sub: String? = nil
    var starred: Bool = false
    let count: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The name, its detail and the ★ as one run of text, so the star always follows the last
    /// word. As a separate view beside the text it took a share of the row's width: the name
    /// wrapped early ("Juniper / Room") and the star floated in the gap between the two lines.
    private var titleLine: Text {
        var line = Text(title).font(Theme.body.weight(.semibold)).foregroundColor(Theme.text) +
            Text(detail.map { " · \($0)" } ?? "").font(Theme.caption).foregroundColor(Theme.textSecondary)
        if starred {
            // A no-break space keeps the star on the last word's line.
            line = line + Text("\u{00A0}") +
                Text(Image(systemName: "star.fill")).font(Theme.caption).foregroundColor(Theme.fine)
            // A label on the star's own segment is lost once the segments are joined (VoiceOver
            // read "Juniper Room ￼"), so the joined line carries it.
            line = line.accessibilityLabel(title + (detail.map { " · \($0)" } ?? "") + ", Highlight")
        }
        return line
    }

    var body: some View {
        // At accessibility sizes the count moves under the text and the sub line wraps, so the
        // name gets the row's width: beside the count it broke mid-word ("Dumplin g Den") and the
        // sub line was cut to "Nights aver…".
        let stacked = typeSize.isAccessibilitySize
        HStack(spacing: 10) {
            Text("\(index)").font(Theme.caption.weight(.semibold)).foregroundColor(Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                titleLine
                    .fixedSize(horizontal: false, vertical: true)
                if let sub = sub, !sub.isEmpty {
                    Text(sub).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .lineLimit(stacked ? nil : 1)
                        .fixedSize(horizontal: false, vertical: stacked)
                }
                if stacked {
                    Text("\(count)×").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if !stacked {
                Text("\(count)×").font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.vertical, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }
}

/// One labelled bar: a leading glyph, a name, a track filled in proportion, and the count.
struct StatBarRow<Lead: View>: View {
    let label: String
    let count: Int
    let maxCount: Int
    let fill: Color
    var labelWidth: CGFloat = 64
    @ViewBuilder var lead: () -> Lead
    @Environment(\.dynamicTypeSize) private var typeSize
    /// How much larger than standard the text is, so the name's column grows with it.
    @ScaledMetric(relativeTo: .caption) private var textScale: CGFloat = 1

    var body: some View {
        // At accessibility text sizes the bar goes under the name, which then keeps its word whole.
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    HStack(spacing: 10) {
                        lead()
                        name
                        Spacer(minLength: 0)
                        total
                    }
                    bar
                }
            } else {
                HStack(spacing: 10) {
                    lead()
                    name.frame(width: labelWidth * textScale, alignment: .leading)
                    bar
                    total
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(count)")
    }

    private var name: some View {
        Text(label).font(Theme.caption).foregroundColor(Theme.text)
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.border)
                if count > 0 {
                    Capsule().fill(fill)
                        .frame(width: geo.size.width * CGFloat(count) / CGFloat(max(1, maxCount)))
                }
            }
        }
        .frame(height: 8)
    }

    private var total: some View {
        Text("\(count)").font(Theme.caption).foregroundColor(Theme.textSecondary)
            .frame(minWidth: 24, alignment: .trailing)
    }
}

/// Nights per score band. Colors come from `band(for:)`, never picked here.
struct ScoreBandBars: View {
    let counts: [Bucket: Int]
    var body: some View {
        let maxCount = max(1, counts.values.max() ?? 1)
        VStack(spacing: 10) {
            ForEach([Bucket.loved, .fine, .meh], id: \.self) { bucket in
                let band = band(for: bucket)
                StatBarRow(label: band.label, count: counts[bucket] ?? 0, maxCount: maxCount,
                           fill: band.color, labelWidth: 76) {
                    Circle().fill(band.color).frame(width: 9, height: 9)
                }
            }
        }
    }
}

/// Stops per category, skipping the categories with none.
struct CategoryBars: View {
    let counts: [Category: Int]
    /// As wide as the icons at the current text size, so the names line up.
    @ScaledMetric(relativeTo: .body) private var iconColumn: CGFloat = 20
    var body: some View {
        let maxCount = max(1, counts.values.max() ?? 1)
        VStack(spacing: 10) {
            ForEach(Category.allCases) { cat in
                let n = counts[cat] ?? 0
                if n > 0 {
                    StatBarRow(label: cat.label, count: n, maxCount: maxCount, fill: Theme.accent) {
                        // Drawn to fit the column: at its font size the wider glyphs (Activity's
                        // ticket, Coffee's cup) spilled past the column's sides at XL text,
                        // out past the page margin and into their names.
                        Image(systemName: cat.icon)
                            .resizable().scaledToFit()
                            .foregroundColor(Theme.accent)
                            .frame(width: iconColumn, height: iconColumn)
                    }
                }
            }
        }
    }
}

/// The soft failure line for stats that couldn't reach the server, with a way to retry.
struct HistoryStatusLine: View {
    @ObservedObject var history: ProfileStatsModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Couldn't load your full history. Showing what's on this device.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { Task { await history.load() } }) {
                Text("Try again")
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// "1 night", "3 nights".
func countLabel(_ n: Int, _ unit: String) -> String {
    "\(n) \(unit)\(n == 1 ? "" : "s")"
}

/// One decimal, or an em dash when there is no score.
func scoreText(_ score: Double?) -> String {
    score.map { String(format: "%.1f", $0) } ?? "—"
}


/// Spinner beside the year card's summary: only while the first load is still running AND there
/// are nights to count. With no nights it sat next to "No nights logged yet this year." forever.
func yearCardShowsSpinner(isFirstLoad: Bool, nightCount: Int) -> Bool {
    isFirstLoad && nightCount > 0
}

/// The year card switches from a row (icon | text | "See it →") to a column at accessibility text
/// sizes. In the row, the 36 pt icon and the trailing link squeezed the title to one word per line
/// and the card was cut off at the bottom.
func yearCardStacks(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// Which layout the year card drew (true: column). Only tests read it.
struct YearCardStackedKey: PreferenceKey {
    static let defaultValue: Bool? = nil
    static func reduce(value: inout Bool?, nextValue: () -> Bool?) { value = nextValue() ?? value }
}

/// The year-in-review card's contents. Row layout at normal sizes; at accessibility sizes a column
/// where the title, summary and "See it →" each get the card's full width and grow to any height.
///
/// It reads the text size from its own environment, like `StatRow`. It used to be handed
/// `stacked` by ProfileView, read from ProfileView's environment: wherever the card was built
/// outside ProfileView's own body (the Profile screenshot fixture builds it from a bare
/// `ProfileView` value), that read gave the default size, so the card stayed a row at XL.
struct YearCardLabel: View {
    let title: String
    let summary: String
    let showsSpinner: Bool
    @Environment(\.dynamicTypeSize) private var size

    private var stacked: Bool { yearCardStacks(at: size) }

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    icon
                    titleText
                    summaryLine
                    seeIt
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Theme.spaceMD) {
                    icon
                    VStack(alignment: .leading, spacing: 2) {
                        titleText
                        summaryLine
                    }
                    Spacer(minLength: 0)
                    seeIt
                }
            }
        }
        .padding(14)
        .background(Theme.surface)
        .cornerRadius(Theme.radiusLG)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
        .preference(key: YearCardStackedKey.self, value: stacked)
    }

    private var icon: some View {
        Image(systemName: "calendar")
            .font(Theme.body.weight(.semibold))
            // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .foregroundColor(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.accentWash).clipShape(Circle())
    }

    private var titleText: some View {
        Text(title)
            .font(Theme.title).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var summaryLine: some View {
        HStack(spacing: 6) {
            Text(summary).font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if showsSpinner {
                LoreSpinner().scaleEffect(0.6).frame(width: 12, height: 12)
            }
        }
    }

    private var seeIt: some View {
        Text("See it →")
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            .fixedSize(horizontal: false, vertical: true)
    }
}
