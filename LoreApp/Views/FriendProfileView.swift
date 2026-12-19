import SwiftUI
import LoreCore

// Someone else's profile: who they are, their taste, and the nights they let you see.
// Your own Profile tab stays the place to edit and change settings.
//
// Any avatar or name wrapped in `ProfileLink` opens it: search results, feed bylines,
// and tagged friends.

// MARK: - Opening a profile

/// Who to open. The name and photo are whatever the tapped row already had, so the page
/// has a header while the rest loads.
struct FriendRef: Identifiable, Hashable {
    let id: String
    var username: String = ""
    var displayName: String? = nil
    var avatarURL: String? = nil
}

extension FriendRef {
    init(_ user: SBProfile) {
        self.init(id: user.id, username: user.username, displayName: user.displayName,
                  avatarURL: user.avatarUrl)
    }

    init(_ friend: SBFriend) {
        self.init(id: friend.id, username: friend.username, displayName: friend.displayName,
                  avatarURL: friend.avatarUrl)
    }
}

private struct OpenFriendProfileKey: EnvironmentKey {
    static let defaultValue: ((FriendRef) -> Void)? = nil
}

private struct NightScoresVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// How a tap on a person opens their profile from here. A screen with
    /// `friendProfileHost()` presents the sheet itself; inside a profile sheet it pushes
    /// onto that sheet's stack. Nil means nobody above has claimed it, and `ProfileLink`
    /// presents the sheet on its own.
    var openFriendProfile: ((FriendRef) -> Void)? {
        get { self[OpenFriendProfileKey.self] }
        set { self[OpenFriendProfileKey.self] = newValue }
    }

    /// Whether the signed-in user's night scores have unlocked. A friend's nights follow it,
    /// the same way feed cards do.
    var nightScoresVisible: Bool {
        get { self[NightScoresVisibleKey.self] }
        set { self[NightScoresVisibleKey.self] = newValue }
    }
}

/// Wraps a person's avatar or name so a tap opens their profile. With no `ref` (sample
/// content, an unknown author) it is just the label.
struct ProfileLink<Label: View>: View {
    let ref: FriendRef?
    @ViewBuilder var label: () -> Label

    @Environment(\.openFriendProfile) private var open
    @Environment(\.nightScoresVisible) private var showScores
    @State private var shown: FriendRef?

    var body: some View {
        if let ref {
            Button(action: { if let open { open(ref) } else { shown = ref } }) { label() }
                .buttonStyle(.plain)
                .accessibilityHint("Opens their profile")
                .sheet(item: $shown) { ref in
                    FriendProfileSheet(root: ref)
                        .environment(\.nightScoresVisible, showScores)
                }
        } else {
            label()
        }
    }
}

/// Presents profiles for every `ProfileLink` inside the view it is put on.
///
/// A list whose rows can change while a profile is open needs this: following someone
/// from their page reloads the feed, and answering a request removes its row. A sheet
/// owned by the row would close with it. Owned here, it stays up.
///
/// Put it on the root of each sheet that lists people, too: a sheet can't present from
/// the screen underneath it.
private struct FriendProfileHost: ViewModifier {
    @Environment(\.nightScoresVisible) private var showScores
    @State private var shown: FriendRef?

    func body(content: Content) -> some View {
        content
            .environment(\.openFriendProfile, { ref in shown = ref })
            .sheet(item: $shown) { ref in
                FriendProfileSheet(root: ref)
                    .environment(\.nightScoresVisible, showScores)
            }
    }
}

extension View {
    func friendProfileHost() -> some View { modifier(FriendProfileHost()) }
}

/// A profile in its own sheet. Profiles opened from inside it are pushed.
struct FriendProfileSheet: View {
    let root: FriendRef
    /// Profile v2: the first breadcrumb when the sheet opened from your own circle (your first
    /// name). A tap on it closes the sheet.
    var originName: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var path: [FriendRef] = []
    /// Profile v2: the profiles pushed from circles, each with its place in the breadcrumbs.
    @State private var v2Path: [ProfileV2Stop] = []

    var body: some View {
        if LaunchFlags.profileV2 {
            v2Body
        } else {
            legacyBody
        }
    }

    // MARK: Profile v2

    /// Crumbs before the root profile: 1 when opened from your own circle.
    private var crumbBase: Int { originName == nil ? 0 : 1 }

    /// Every profile in a NavigationStack, pushed with its depth so each page draws the trail up to
    /// itself. A tap on a face pushes; Back pops one; a crumb jumps back.
    private var v2Body: some View {
        let base = crumbBase
        return NavigationStack(path: $v2Path) {
            FriendProfileView(ref: root, crumbDepth: base)
                .navigationDestination(for: ProfileV2Stop.self) { stop in
                    FriendProfileView(ref: stop.ref, crumbDepth: stop.depth)
                }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }.foregroundColor(Theme.accent)
                    }
                }
        }
        .environment(\.openFriendProfile, { ref in
            // Tapping the person whose page this already is goes nowhere.
            let current = v2Path.last?.ref ?? root
            if ref.id.lowercased() != current.id.lowercased() {
                v2Path.append(ProfileV2Stop(ref: ref, depth: base + v2Path.count + 1))
            }
        })
        .environment(\.closeFriendProfile, { dismiss() })
        .environment(\.profileTrail, ProfileTrail(names: trailNames, jump: jump))
    }

    private var trailNames: [String] {
        (originName.map { [$0] } ?? []) + ([root] + v2Path.map(\.ref)).map(profileCrumbName)
    }

    /// A tap on crumb `index`: your own crumb closes the sheet; any other pops back to it.
    private func jump(_ index: Int) {
        var trail = Breadcrumbs(trailNames)
        trail.jump(to: index)
        if trail.count <= crumbBase {
            dismiss()
            return
        }
        let pushed = trail.count - crumbBase - 1
        if pushed < v2Path.count { v2Path = Array(v2Path.prefix(pushed)) }
    }

    // MARK: Before v2

    private var legacyBody: some View {
        NavigationStack(path: $path) {
            FriendProfileView(ref: root)
                .navigationDestination(for: FriendRef.self) { FriendProfileView(ref: $0) }
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") { dismiss() }.foregroundColor(Theme.accent)
                    }
                }
        }
        .environment(\.openFriendProfile, { ref in
            // Tapping the person whose page this already is goes nowhere.
            if ref.id.lowercased() != (path.last ?? root).id.lowercased() { path.append(ref) }
        })
        .environment(\.closeFriendProfile, { dismiss() })
    }
}

// MARK: - Follow control

/// The follow pill: "Follow", "Requested" or "Following".
struct FollowPill: View {
    let state: FollowState
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.caption).fontWeight(.semibold)
                // "Following" and "Requested" use `text` for the reason RequestPill gives below.
                .foregroundColor(RequestPill.foreground(filled: state == .none))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(state == .none ? Theme.accent : Theme.border)
                .cornerRadius(Theme.radiusLG)
                .fixedSize()
        }
        .disabled(busy)
        .accessibilityHint(hint)
    }

    private var title: String {
        switch state {
        case .none: return "Follow"
        case .requested: return "Requested"
        case .following: return "Following"
        }
    }

    private var hint: String {
        switch state {
        case .none: return ""
        case .requested: return "Cancels your request"
        case .following: return "Unfollows"
        }
    }
}

/// A small pill for answering a request: filled for the yes, quiet for the rest.
struct RequestPill: View {
    let title: String
    var filled = false
    var disabled = false
    let action: () -> Void

    /// The label ink. The quiet pill uses `text`, not `textSecondary`: on the `border` fill
    /// `textSecondary` is only about 4.1:1 in light mode and reads faint in dark.
    static func foreground(filled: Bool) -> Color { filled ? Theme.onAccent : Theme.text }
    static func fill(filled: Bool) -> Color { filled ? Theme.accent : Theme.border }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Self.foreground(filled: filled))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Self.fill(filled: filled))
                .cornerRadius(Theme.radiusLG)
                .fixedSize()
        }
        .disabled(disabled)
    }
}

/// A username or email address that wraps at "_", ".", "@" when it has to, with no hyphen
/// and nothing cut off (`TextBreaks.wrappable`). VoiceOver reads the plain text.
/// Set the font and color on it as on a `Text`.
struct WrappingText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: TextBreaks.wrappable(text))
            .allowsTightening(true)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(Text(verbatim: text))
    }
}

/// One plain sentence for a follow, unfollow or request that didn't go through.
func followFailureMessage(_ error: Error) -> String {
    if error is URLError { return "No connection. Try again." }
    if case .api(let message)? = error as? SupabaseAPI.Err { return message }
    return "Couldn't save that. Try again."
}

// MARK: - Unfollowing a private account

/// Unfollowing a private account can't be undone with one tap (following again sends a
/// request they have to accept), so it asks first. `isPrivate` nil means it couldn't be
/// checked: that asks too, rather than risk the one-tap unfollow.
func unfollowNeedsConfirm(state: FollowState, isPrivate: Bool?) -> Bool {
    state == .following && isPrivate != false
}

/// The line under "Unfollow @name?".
func unfollowConfirmMessage(isPrivate: Bool?) -> String {
    isPrivate == true
        ? "Their account is private, so you'd have to ask to follow them again."
        : "If their account is private, you'd have to ask to follow them again."
}

/// Whether this account is private, from `friend_profile`. Nil when it can't be read. For rows
/// (search, suggestions) whose profile data doesn't say.
func accountIsPrivate(_ userId: String) async -> Bool? {
    try? await SupabaseAPI.shared.fetchFriendProfile(userId: userId).isPrivate
}

/// The unfollow being asked about.
struct UnfollowPrompt: Identifiable, Equatable {
    let userId: String
    let username: String
    let isPrivate: Bool?
    var id: String { userId }
}

/// The confirmation's words: the name in the title, once, and what happens under it.
func unfollowDialogText(username: String, isPrivate: Bool?) -> (title: String, message: String) {
    (username.isEmpty ? "Unfollow?" : "Unfollow @\(username)?", unfollowConfirmMessage(isPrivate: isPrivate))
}

/// Asked in the app's question sheet (`QuestionSheet`). The system dialog has no Cancel on iOS 26,
/// and it broke a long username with hyphens that aren't part of it.
private struct UnfollowConfirmation: ViewModifier {
    @Binding var prompt: UnfollowPrompt?
    let onConfirm: (UnfollowPrompt) -> Void
    /// Set by the Unfollow button; acted on once the sheet has closed.
    @State private var confirmed: UnfollowPrompt?

    func body(content: Content) -> some View {
        content.sheet(item: $prompt, onDismiss: {
            guard let shown = confirmed else { return }
            confirmed = nil
            onConfirm(shown)
        }) { shown in
            let text = unfollowDialogText(username: shown.username, isPrivate: shown.isPrivate)
            // `wrappable`: a long username may wrap after its dots, and never gains a hyphen.
            QuestionSheet(title: TextBreaks.wrappable(text.title), message: text.message, action: "Unfollow",
                          onConfirm: { confirmed = shown; prompt = nil },
                          onCancel: { prompt = nil })
        }
    }
}

extension View {
    /// The "Unfollow @name?" confirmation a profile page shows for a private account. Every
    /// Following pill uses it, so the question reads the same wherever it is asked.
    func unfollowConfirmation(_ prompt: Binding<UnfollowPrompt?>,
                              onConfirm: @escaping (UnfollowPrompt) -> Void) -> some View {
        modifier(UnfollowConfirmation(prompt: prompt, onConfirm: onConfirm))
    }
}

/// Reads a `SupabaseAPI.followStateChanged` notification.
func followStateChange(_ note: Notification) -> (userId: String, state: FollowState)? {
    guard let userId = note.userInfo?["userId"] as? String,
          let raw = note.userInfo?["state"] as? String,
          let state = FollowState(rawValue: raw) else { return nil }
    return (userId, state)
}

// MARK: - Model

@MainActor
final class FriendProfileModel: ObservableObject {
    let userId: String
    @Published private(set) var profile: SBFriendProfile?
    @Published private(set) var username: String
    @Published private(set) var displayName: String?
    @Published private(set) var avatarURL: String?
    @Published private(set) var state: FollowState = .none
    @Published private(set) var requestedMe = false
    /// How many people they follow, shown beside "Following" while you follow them. Nil until it
    /// loads, or when the server doesn't say.
    @Published private(set) var followingCount: Int?
    @Published private(set) var loading = true
    @Published private(set) var loadFailed = false
    /// The signed-in user has blocked this account. `friend_profile` hides a blocked account
    /// (`block_between`), so its load fails; the page says they're blocked instead.
    @Published private(set) var blocked = false
    @Published var posts: [FeedPost] = []
    /// The same nights as `posts`, as the server sent them: the map's pins, their spots, and
    /// the Together card read these.
    @Published private(set) var nights: [SBNight] = []
    @Published private(set) var nightsLoading = false
    @Published private(set) var nightsFailed = false
    @Published private(set) var loadingMore = false
    @Published private(set) var loadMoreFailed = false
    @Published private(set) var busy = false
    /// A follow, unfollow or request answer that didn't go through.
    @Published private(set) var actionError: String?

    private var didLoad = false
    private var hasMore = false
    private var nextOffset = 0

    init(ref: FriendRef, fixture: FriendProfileFixture? = nil) {
        userId = ref.id
        username = ref.username
        displayName = ref.displayName
        avatarURL = ref.avatarURL
        // Screenshot screens: the profile and nights given, and nothing loads.
        if let fixture {
            didLoad = true
            profile = fixture.profile
            username = fixture.profile.username
            displayName = fixture.profile.displayName
            avatarURL = fixture.profile.avatarUrl
            state = fixture.profile.state
            requestedMe = fixture.profile.requestedMe
            loading = false
            if state == .following {
                followingCount = fixture.followingCount
                nights = fixture.nights
                posts = fixture.nights.map { $0.toFeedPost() }
                hasMore = fixture.moreToLoad
            }
        }
    }

    /// More of their nights are still to load.
    var moreToLoad: Bool { hasMore }

    var isMe: Bool { SupabaseAPI.shared.userId?.lowercased() == userId.lowercased() }
    /// Report and Block for this account: on anyone's page but your own. Not once blocked,
    /// where the page offers Unblock instead.
    var moderationTarget: ReportTarget? {
        guard !isMe, !blocked else { return nil }
        return .user(id: userId, name: username)
    }
    var isPrivate: Bool { profile?.isPrivate ?? false }
    /// The server decides what comes back; this only decides whether to ask and what to say.
    var canSeeNights: Bool { isMe || state == .following }

    var shownName: String {
        if let name = displayName, !name.isEmpty { return name }
        return username.isEmpty ? "Profile" : username
    }

    var initial: String { String((username.isEmpty ? shownName : username).prefix(1)).uppercased() }

    /// First appearance only. Coming back from a pushed profile doesn't reload.
    func load() async {
        guard !didLoad else { return }
        didLoad = true
        await reload()
    }

    /// "You blocked @riley."
    var blockedText: String {
        username.isEmpty ? "You blocked this account." : "You blocked @\(username)."
    }

    func reload() async {
        loading = true
        loadFailed = false
        if BlockList.shared.contains(userId) {
            showBlocked()
            return
        }
        do {
            let loaded = try await SupabaseAPI.shared.fetchFriendProfile(userId: userId)
            // Blocked while the profile was loading (from a night's menu, or another device's
            // list arriving): stay blocked rather than show the profile that came back.
            if blocked || BlockList.shared.contains(userId) {
                showBlocked()
                return
            }
            profile = loaded
            username = loaded.username
            displayName = loaded.displayName
            avatarURL = loaded.avatarUrl
            state = loaded.state
            requestedMe = loaded.requestedMe
            loading = false
            async let count: Void = loadFollowingCount()
            if canSeeNights { await loadNights() }
            await count
        } catch {
            // The block may have been made on another device, so this phone's list doesn't
            // have it yet. Check the server's list once before calling it a failure.
            await BlockList.shared.refresh()
            if BlockList.shared.contains(userId) {
                showBlocked()
            } else {
                loadFailed = true
                loading = false
            }
        }
    }

    /// The number beside "Following". Dropped if you stopped following them while it loaded.
    private func loadFollowingCount() async {
        guard state == .following else { return }
        let count = await SupabaseAPI.shared.fetchFollowingCount(of: userId)
        if state == .following { followingCount = count }
    }

    private func showBlocked() {
        blocked = true
        profile = nil
        followingCount = nil
        state = .none
        requestedMe = false
        posts = []
        nights = []
        hasMore = false
        loadFailed = false
        loading = false
        // A follow or unblock failure from before the block no longer applies.
        actionError = nil
    }

    /// The block list changed while this page is open: blocked from a night's menu here, or
    /// unblocked somewhere else. `ids` is the new list (lowercased ids).
    func blockListChanged(_ ids: Set<String>) async {
        guard !busy else { return }   // `unblock` reloads by itself
        let nowBlocked = ids.contains(userId.lowercased())
        if nowBlocked && !blocked {
            showBlocked()
        } else if !nowBlocked && blocked {
            blocked = false
            await reload()
        }
    }

    func loadNights() async {
        guard !nightsLoading else { return }
        nightsLoading = true
        nightsFailed = false
        loadMoreFailed = false
        var fresh: [String] = []
        do {
            let nights = try await SupabaseAPI.shared.fetchNights(of: userId, offset: 0)
            // An unfollow while this was loading has already emptied the page.
            if canSeeNights {
                var seen = Set<String>()
                let unique = nights.filter { seen.insert($0.id).inserted }
                self.nights = unique
                posts = unique.map { $0.toFeedPost() }
                nextOffset = nights.count
                hasMore = nights.count == SupabaseAPI.feedPageSize
                fresh = posts.map { $0.id }
            }
        } catch {
            nightsFailed = true
        }
        nightsLoading = false
        await loadSocial(for: fresh)
    }

    func loadMoreIfNeeded(after post: FeedPost) {
        guard post.id == posts.last?.id, hasMore, !loadingMore, !nightsLoading else { return }
        loadMore()
    }

    func loadMore() {
        guard hasMore, !loadingMore else { return }
        loadingMore = true
        loadMoreFailed = false
        Task {
            var fresh: [String] = []
            do {
                let nights = try await SupabaseAPI.shared.fetchNights(of: userId, offset: nextOffset)
                if canSeeNights {
                    var seen = Set(posts.map { $0.id })
                    let addedNights = nights.filter { seen.insert($0.id).inserted }
                    let added = addedNights.map { $0.toFeedPost() }
                    self.nights.append(contentsOf: addedNights)
                    posts.append(contentsOf: added)
                    nextOffset += nights.count
                    // A page of nothing new would leave no last card to ask for the next one.
                    hasMore = nights.count == SupabaseAPI.feedPageSize && !added.isEmpty
                    fresh = added.map { $0.id }
                }
            } catch {
                loadMoreFailed = true
            }
            loadingMore = false
            await loadSocial(for: fresh)
        }
    }

    /// Signs the loaded nights' photo links again before they run out. This page loads once and
    /// doesn't reload on the way back from a pushed profile, so nothing else would.
    func resignPhotos() async {
        let urls = posts.allPhotoURLs
        guard !urls.isEmpty else { return }
        let fresh = await SupabaseAPI.shared.resolveNightPhotoURLs(urls)
        guard !Task.isCancelled else { return }
        posts.replacePhotoURLs(fresh)
    }

    /// Like and comment counts for cards that just arrived. A failure leaves them at zero.
    private func loadSocial(for ids: [String]) async {
        let wanted = Set(ids)
        guard !wanted.isEmpty,
              let rows = try? await SupabaseAPI.shared.fetchNightSocial(nightIds: ids) else { return }
        let byNight = Dictionary(rows.map { ($0.nightId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for i in posts.indices where wanted.contains(posts[i].id) {
            guard let social = byNight[posts[i].id.lowercased()] else { continue }
            posts[i].comments = social.commentCount
            posts[i].likes = social.likeCount
            posts[i].likedByMe = social.likedByMe
        }
    }

    func binding(for post: FeedPost) -> Binding<FeedPost> {
        Binding(
            get: { self.posts.first { $0.id == post.id } ?? post },
            set: { value in
                if let i = self.posts.firstIndex(where: { $0.id == post.id }) { self.posts[i] = value }
            }
        )
    }

    // MARK: Actions

    func follow() async {
        await act {
            self.state = try await SupabaseAPI.shared.follow(self.userId)
            if self.state == .following {
                async let count: Void = self.loadFollowingCount()
                await self.loadNights()
                await count
            }
        }
    }

    func unfollow() async {
        await act {
            try await SupabaseAPI.shared.unfollow(self.userId)
            self.state = .none
            self.followingCount = nil
            self.posts = []
            self.nights = []
            self.hasMore = false
        }
    }

    func cancelRequest() async {
        await act {
            self.state = try await SupabaseAPI.shared.cancelFollowRequest(to: self.userId)
            if self.state == .following { await self.loadNights() }
        }
    }

    func acceptTheirRequest() async {
        await act {
            do {
                try await SupabaseAPI.shared.acceptFollowRequest(from: self.userId)
            } catch SupabaseAPI.Err.api(let message) {
                // They took the request back before the tap landed, so the card goes too.
                self.requestedMe = false
                throw SupabaseAPI.Err.api(message)
            }
            self.requestedMe = false
        }
    }

    func declineTheirRequest() async {
        await act {
            try await SupabaseAPI.shared.declineFollowRequest(from: self.userId)
            self.requestedMe = false
        }
    }

    func unblock() async {
        await act {
            try await BlockList.shared.unblock(self.userId)
            self.blocked = false
        }
        if !blocked { await reload() }
    }

    private func act(_ work: @escaping () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        actionError = nil
        do {
            try await work()
        } catch {
            actionError = followFailureMessage(error)
        }
        busy = false
    }
}

// MARK: - Page

struct FriendProfileView: View {
    @StateObject private var model: FriendProfileModel
    @Environment(\.nightScoresVisible) private var showScores
    @State private var confirmUnfollow: UnfollowPrompt?
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Nights, Spots or Map, under their #1 night.
    @State private var tab: ProfileTab = .nights
    /// Their profile photo, full screen.
    @State private var showAvatar = false
    /// Profile v2: this page's place in the breadcrumb trail (nil: no trail).
    private let crumbDepth: Int?
    /// Profile v2 screenshot screens: the circle and "You and …", given up front. Draws v2
    /// whatever the flag says.
    private let v2Fixture: ProfileV2Fixture?

    init(ref: FriendRef, fixture: FriendProfileFixture? = nil, crumbDepth: Int? = nil,
         v2Fixture: ProfileV2Fixture? = nil) {
        _model = StateObject(wrappedValue: FriendProfileModel(ref: ref, fixture: fixture))
        self.crumbDepth = crumbDepth
        self.v2Fixture = v2Fixture
    }

    /// Profile v2 (`LaunchFlags.profileV2`): header, "You and …", then People · Nights · Gallery.
    private var usesV2: Bool { LaunchFlags.profileV2 || v2Fixture != nil }

    /// Their nights are showing: the tabs go under the #1 night.
    private var showsNightTabs: Bool {
        ProfileFlags.showsTabs && !model.blocked && !model.loading && !model.loadFailed && model.canSeeNights && !model.posts.isEmpty
    }

    var body: some View {
        Group {
            if usesV2 {
                v2Page
            } else {
                legacyPage
            }
        }
        .background(Theme.background.ignoresSafeArea())
        // No title: the header already shows the name and @username, as your own Profile
        // does. A "@username" title as well repeated it (and was clipped at the top).
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.load() }
        .signedPhotoReload(id: model.userId) { await model.resignPhotos() }
        .onReceive(BlockList.shared.$ids) { ids in Task { await model.blockListChanged(ids) } }
        .toolbar {
            // Report or block from their page. A block switches the page to its blocked
            // state through `blockListChanged`, so there is nothing to do here afterwards.
            ToolbarItem(placement: .navigationBarTrailing) {
                if let target = model.moderationTarget {
                    ModerationMenu(target: target, circled: false)
                }
            }
        }
        .unfollowConfirmation($confirmUnfollow) { _ in Task { await model.unfollow() } }
    }

    // MARK: Profile v2

    private var v2Page: some View {
        FriendProfileV2Page(model: model, showScores: showScores, crumbDepth: crumbDepth,
                            header: AnyView(v2Header), status: v2Status, fixture: v2Fixture)
    }

    /// Avatar, name, @username, "31 nights", bio, Follow, and a request to answer.
    private var v2Header: some View {
        VStack(alignment: .leading, spacing: Theme.spaceMD) {
            // Name line with their Top %, bio, and "You and Ben both go out with …" (FriendTopPercent.swift).
            FriendHeaderTop(userId: model.userId, firstName: profileFirstName(model.shownName),
                             avatar: AnyView(avatar), name: model.shownName, username: model.username,
                             nightsLine: model.canSeeNights && !model.posts.isEmpty
                                ? (model.moreToLoad ? "\(model.posts.count)+ nights" : countWord(model.posts.count, "night"))
                                : nil,
                             isPrivate: model.isPrivate, bio: model.profile?.bio,
                             me: SupabaseAPI.shared.userId,
                             loads: !model.isMe && !model.blocked && model.profile != nil,
                             refreshKey: model.canSeeNights ? "reads" : "no-reads")
            if !model.isMe && model.profile != nil {
                v2FollowRow
            }
            if model.requestedMe { theirRequestCard }
            if let actionError = model.actionError {
                Text(actionError)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The follow pill and, once you follow them, how many people they follow: "Following" then
    /// "12 following" (Ben, Dec 19). Under the pill at accessibility sizes.
    private var v2FollowRow: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceSM))
            : AnyLayout(HStackLayout(spacing: Theme.spaceMD))
        return layout {
            FollowPill(state: model.state, busy: model.busy) { followTapped() }
            if model.state == .following, let following = followingCountLabel(model.followingCount) {
                Text(following)
                    .font(Theme.meta.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Blocked, loading, failed, or nights you can't see: what shows instead of the tabs. Nil
    /// once their nights can show.
    private var v2Status: AnyView? {
        if model.blocked || model.loading || model.loadFailed || !model.canSeeNights
            || (model.nightsFailed && model.posts.isEmpty) {
            return AnyView(nights.padding(.top, Theme.spaceLG))
        }
        return nil
    }

    // MARK: Before v2

    private var legacyPage: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    header

                    if model.requestedMe { theirRequestCard }

                    if ProfileFlags.showsTabs, let bio = model.profile?.bio, !bio.isEmpty {
                        Text(bio)
                            .font(Theme.body).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if ProfileFlags.showsTabs, let tags = model.profile?.tasteTags, !tags.isEmpty {
                        WrapHStack(spacing: 6) {
                            ForEach(tags, id: \.self) { tag in
                                Text(tag)
                                    .font(Theme.caption).foregroundColor(Theme.accent)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Theme.accentWash).clipShape(Capsule())
                            }
                        }
                    }

                    if let actionError = model.actionError {
                        Text(actionError)
                            .font(Theme.caption).foregroundColor(Theme.accent)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    nights
                }
                .padding(.horizontal, ProfileFlags.showsTabs ? 18 : Theme.pageEdge)
                .padding(.vertical, ProfileFlags.showsTabs ? 18 : Theme.spaceLG)
                .padding(.bottom, ProfileFlags.showsTabs ? 0 : Theme.spaceXL)
                if showsNightTabs {
                    Section {
                        FriendNightsTabContent(model: model, tab: tab, showScores: showScores)
                    } header: {
                        ProfileTabBar(tabs: ProfileTab.friend, selection: $tab,
                                      counts: [.nights: model.posts.count,
                                               .spots: friendSpots(model.nights).count])
                    }
                }
            }
        }
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.scrollFriendProfileNotification)) { _ in
            proxy.scrollTo(FriendSimpleNights.togetherAnchor, anchor: .top)
        }
        #endif
        }
    }

    // MARK: Header

    /// Avatar, name and Follow in one row. At the accessibility sizes they stack, so a long
    /// name gets the full width instead of wrapping a word per line beside the pill.
    private var header: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceMD))
            : AnyLayout(HStackLayout(spacing: Theme.spaceMD))
        if !ProfileFlags.showsTabs { return AnyView(simpleHeader) }
        return AnyView(layout {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(model.shownName)
                    .font(Theme.display).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.username.isEmpty {
                    WrappingText("@\(model.username)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                // "31 nights · 74 spots · 9.6 best", from the nights loaded so far.
                if model.canSeeNights, let best = model.posts.map(\.score).max(),
                   let line = friendSummaryLine(nights: model.posts.count, moreToLoad: model.moreToLoad,
                                                spots: friendSpots(model.nights).count, best: best,
                                                scoresVisible: showScores) {
                    Text(line)
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.isPrivate {
                    HStack(spacing: Theme.spaceXS) {
                        Image(systemName: "lock").font(Theme.caption)
                        Text("Private account").font(Theme.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(Theme.textSecondary)
                }
            }
            if !large { Spacer(minLength: Theme.spaceSM) }
            if !model.isMe && model.profile != nil {
                FollowPill(state: model.state, busy: model.busy) { followTapped() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading))
    }

    /// Round 3: avatar, name, @handle, "31 nights", and Follow / Following under that line.
    private var simpleHeader: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.spaceLG))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Theme.spaceLG))
        return layout {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                Text(model.shownName)
                    .font(Theme.nameSerif).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !model.username.isEmpty {
                    WrappingText("@\(model.username)")
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                }
                if model.canSeeNights, !model.posts.isEmpty {
                    Text(model.moreToLoad ? "\(model.posts.count)+ nights" : countWord(model.posts.count, "night"))
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                }
                if model.isPrivate {
                    HStack(spacing: Theme.spaceXS) {
                        Image(systemName: "lock").font(Theme.caption)
                        Text("Private account").font(Theme.meta)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundColor(Theme.textSecondary)
                }
                if !model.isMe && model.profile != nil {
                    FollowPill(state: model.state, busy: model.busy) { followTapped() }
                        .padding(.top, Theme.spaceSM)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Their avatar. With a photo it's a button that opens the photo full screen, to look at
    /// only; the letter avatar isn't a button.
    @ViewBuilder
    private var avatar: some View {
        let action = avatarTapAction(isOwn: false, avatarURL: model.avatarURL)
        if action == .nothing {
            AvatarView(url: model.avatarURL, initial: model.initial, size: 64, bg: personFaceColor("u:" + model.userId.lowercased()))
        } else {
            Button { showAvatar = true } label: {
                AvatarView(url: model.avatarURL, initial: model.initial, size: 64, bg: personFaceColor("u:" + model.userId.lowercased()))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(action.accessibilityLabel ?? "Profile photo")
            .accessibilityHint(action.accessibilityHint ?? "")
            .fullScreenCover(isPresented: $showAvatar) {
                AvatarPhotoViewer(url: model.avatarURL, initial: model.initial)
            }
            #if DEBUG
            .onReceive(NotificationCenter.default.publisher(for: ScreenshotHarness.tapFriendAvatarNotification)) { _ in
                showAvatar = true
            }
            #endif
        }
    }

    private func followTapped() {
        switch model.state {
        case .none:
            Task { await model.follow() }
        case .requested:
            Task { await model.cancelRequest() }
        case .following:
            // Unfollowing a private account can't be undone with one tap, so ask first.
            if unfollowNeedsConfirm(state: model.state, isPrivate: model.isPrivate) {
                confirmUnfollow = UnfollowPrompt(userId: model.userId, username: model.username,
                                                 isPrivate: model.isPrivate)
            } else {
                Task { await model.unfollow() }
            }
        }
    }

    /// Shown when this person has asked to follow you: answer it without leaving their page.
    private var theirRequestCard: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("\(model.shownName) asked to follow you.")
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            // Side by side, or one under the other if both don't fit at a large text size.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.spaceSM) { requestAnswers }
                VStack(alignment: .leading, spacing: Theme.spaceSM) { requestAnswers }
            }
        }
        .padding(Theme.spaceLG)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentWash)
        .cornerRadius(Theme.radiusLG)
    }

    @ViewBuilder
    private var requestAnswers: some View {
        RequestPill(title: "Accept", filled: true, disabled: model.busy) {
            Task { await model.acceptTheirRequest() }
        }
        RequestPill(title: "Decline", disabled: model.busy) {
            Task { await model.declineTheirRequest() }
        }
    }

    // MARK: Nights

    @ViewBuilder
    private var nights: some View {
        if model.blocked {
            blockedNote
        } else if model.loading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if model.loadFailed {
            note(icon: "person.slash", text: "Couldn't load this profile.") {
                Task { await model.reload() }
            }
        } else if !model.canSeeNights {
            if model.isPrivate {
                // Their #1 behind a frosted stand-in, and what they'd show once they accept.
                FriendProfileTop(model: model, showScores: showScores)
            } else {
                note(icon: "heart", text: lockedText)
            }
        } else if model.nightsLoading && model.posts.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if model.nightsFailed && model.posts.isEmpty {
            note(icon: "heart", text: "Couldn't load their nights.") {
                Task { await model.loadNights() }
            }
        } else if ProfileFlags.showsTabs {
            // The Together card and their #1 night (or the empty #1 frame).
            FriendProfileTop(model: model, showScores: showScores)
        } else {
            // Their #1 night as its card, You & them, then their nights.
            FriendSimpleNights(model: model, showScores: showScores)
        }
    }

    /// Shown instead of the profile for someone the signed-in user has blocked.
    private var blockedNote: some View {
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: "hand.raised").font(Theme.display).foregroundColor(Theme.border)
            Text(model.blockedText)
                .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("You won't see each other's nights, and neither of you can follow or tag the other.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if model.busy {
                ProgressView().padding(.top, Theme.spaceXS)
            } else {
                Button(action: { Task { await model.unblock() } }) {
                    Text("Unblock")
                        .font(Theme.body).fontWeight(.semibold)
                        .foregroundColor(Theme.accent)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(Theme.accentWash)
                        .clipShape(Capsule())
                }
                .padding(.top, Theme.spaceXS)
                .accessibilityLabel(model.username.isEmpty ? "Unblock" : "Unblock @\(model.username)")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40).padding(.horizontal, Theme.spaceXL)
    }

    /// Why there are no nights here, then what to do about it.
    private var lockedText: String {
        switch (model.isPrivate, model.state) {
        case (true, .requested):
            return "Request sent. Their nights show up here once they accept."
        case (true, _):
            return "This account is private. Follow to ask to see their nights."
        case (false, _):
            return "Follow to see their nights."
        }
    }

    private func note(icon: String, text: String, retry: (() -> Void)? = nil) -> some View {
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: icon).font(Theme.display).foregroundColor(Theme.border)
            Text(text)
                .font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
            if let retry {
                Button(action: retry) {
                    Text("Try again").font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.accent)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40).padding(.horizontal, Theme.spaceXL)
    }
}
