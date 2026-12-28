import SwiftUI
import UIKit
import LoreCore

/// Every reaction and like on its way to the server, shared by every view of a night. The feed
/// card, a friend's profile and an open page each have their own footer for the same night: one
/// write at a time between them, and none of them applies counts read before a write that has
/// since been made (`WriteLedger`).
@MainActor
final class ReactionWrites {
    static let shared = ReactionWrites()
    private var ledger = WriteLedger<String>()

    /// False when this night already has a write out: the tap is ignored.
    func begin(_ nightId: String) -> Bool { ledger.begin(nightId.lowercased()) }
    func end(_ nightId: String) { ledger.end(nightId.lowercased()) }

    /// Taken before asking the server about these nights, by lowercased id.
    func stamps(_ nightIds: [String]) -> [String: Int] {
        var out: [String: Int] = [:]
        for id in nightIds.map({ $0.lowercased() }) { out[id] = ledger.stamp(id) }
        return out
    }

    /// Whether an answer asked for at `stamps` is still the newest word on this night.
    func isCurrent(_ stamps: [String: Int], for nightId: String) -> Bool {
        ledger.isCurrent(stamps[nightId.lowercased()], for: nightId.lowercased())
    }
}

extension Array where Element == FeedPost {
    /// The server's like and comment counts for these nights. `likedBefore` and `stamps` were taken
    /// before asking.
    @MainActor
    mutating func apply(_ rows: [SBNightSocial], likedBefore: [String: Bool], stamps: [String: Int]) {
        let byNight = Dictionary(rows.map { ($0.nightId.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for i in indices {
            guard let social = byNight[self[i].id.lowercased()] else { continue }
            self[i].comments = social.commentCount
            if self[i].likedByMe == likedBefore[self[i].id], ReactionWrites.shared.isCurrent(stamps, for: self[i].id) {
                self[i].likes = social.likeCount
                self[i].likedByMe = social.likedByMe
            } else {
                // A like tapped while this was loading is newer than the answer, so the
                // pill stays as it is. The count is still the server's: everyone
                // else's likes, plus yours if the pill is on.
                let others = social.likeCount - (social.likedByMe ? 1 : 0)
                self[i].likes = Swift.max(0, others + (self[i].likedByMe ? 1 : 0))
            }
        }
    }

    /// Who reacted with which word, and the Hall of Fame marks. Nil is an answer that didn't come:
    /// the cards stay as they are.
    @MainActor
    mutating func apply(reactions: [String: [NightReaction]]?, flags: Set<String>?, people: [String: [HallOfFamePerson]]?,
                        asked: [String], mineBefore: [String: ReactionKind?], stamps: [String: Int], me: String?) {
        let me = me?.lowercased(), asked = Set(asked.map { $0.lowercased() })
        for i in indices where asked.contains(self[i].id.lowercased()) {
            let key = self[i].id.lowercased()
            if let reactions, self[i].myReaction == mineBefore[self[i].id] ?? nil,
               ReactionWrites.shared.isCurrent(stamps, for: key) {
                self[i].reactions = reactions[key] ?? []
                self[i].myReaction = self[i].reactions.first { $0.userId.lowercased() == me }?.kind
            }
            if let flags { self[i].hallOfFame = flags.contains(key) }
            if let people { self[i].hallOfFamePeople = people[key] ?? [] }
        }
    }

    /// These cards without anyone blocked: their nights go, and their tag on other people's.
    func leavingOut(_ blocked: Set<String>) -> [FeedPost] {
        filter { !blocked.contains(($0.ownerId ?? "").lowercased()) }.map { post in
            guard post.tagged.contains(where: { blocked.contains($0.id.lowercased()) }) else { return post }
            var post = post
            post.tagged.removeAll { blocked.contains($0.id.lowercased()) }
            return post
        }
    }
}

// MARK: - Feed card footer

/// The footer of a feed card for a night that lives on the server: a like pill and
/// the comment count, both saved to Supabase.
///
/// The counts and the liked state live on the post, not in this view, so they
/// survive the card being rebuilt.
struct NightSocialRow: View {
    @Binding var post: FeedPost
    /// The round 3 feed card: a heart and a speech bubble with their counts, grey, no pills and
    /// no rule above. The heart turns accent once you've liked it.
    var simple: Bool = false
    @State private var liking = false
    @State private var likeFailed = false
    @State private var showComments = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The heart symbol has space of its own at its left. At accessibility sizes that's enough to
    /// look indented from the text above, so the row starts that much further left.
    private static let largeHeartInset: CGFloat = 5

    var body: some View {
        if simple {
            simpleBody
        } else {
            pillBody
        }
    }

    /// Reactions without stickers (Dec 19 2026): the react button opens the words (Legendary,
    /// I was there for people on the night, Take me next time), then the faces of who reacted
    /// and what they said. No count. The speech bubble and its count stay for comments. Until there's
    /// something to show, each icon has its word (not at accessibility sizes, which need the room).
    private var simpleBody: some View {
        let summary = Reactions.summary(post.reactions, viewerId: SupabaseAPI.shared.userId,
                                        blockedIds: SupabaseAPI.shared.blockedIds)
        return VStack(alignment: .leading, spacing: Theme.spaceXS) {
            HStack(spacing: Theme.spaceLG) {
                Menu {
                    ForEach(Reactions.trayKinds(viewerTagged: viewerTagged), id: \.self) { kind in
                        Button { react(kind) } label: {
                            if post.myReaction == kind {
                                Label(kind.word, systemImage: "checkmark")
                            } else {
                                Text(kind.word)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: Theme.spaceSM) {
                        Image(systemName: post.myReaction == nil ? "face.smiling" : "face.smiling.inverse")
                            .foregroundColor(post.myReaction == nil ? Theme.textSecondary : Theme.accent)
                        if let mine = post.myReaction {
                            Text(mine.word).font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                                .lineLimit(1)
                        } else if !typeSize.isAccessibilitySize {
                            Text(Reactions.react).font(Theme.caption.weight(.semibold))
                                .foregroundColor(Theme.textSecondary).lineLimit(1)
                        }
                    }
                    .font(Theme.title3Sans)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(Reactions.buttonLabel(mine: post.myReaction))
                .accessibilityHint("Pick a word")
                // Sim tests find it here (LoreAppUITests `react`).
                .accessibilityIdentifier("feed.react")
                Button(action: { FaceliftHaptics.play(.open); showComments = true }) {
                    HStack(spacing: Theme.spaceSM) {
                        Image(systemName: "bubble.left")
                        if post.comments > 0 {
                            Text("\(post.comments)")
                        } else if post.myReaction == nil, !typeSize.isAccessibilitySize {
                            Text(Reactions.comment).font(Theme.caption.weight(.semibold)).lineLimit(1)
                        }
                    }
                    .font(Theme.title3Sans)
                    .foregroundColor(Theme.textSecondary)
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Comments")
                .accessibilityValue("\(post.comments)")
            }
            // The react symbol has space of its own at its left, as the heart did (main's XL fix).
            .padding(.leading, typeSize.isAccessibilitySize ? -Self.largeHeartInset : 0)
            if !summary.isEmpty {
                ReactionFaces(summary: summary)
            }
            if likeFailed {
                Text(Reactions.saveFailed)
                    .font(Theme.meta).foregroundColor(Theme.textSecondary)
            }
        }
        .failureHaptic(likeFailed ? Reactions.saveFailed : nil)
        .sheet(isPresented: $showComments) {
            NightCommentsView(post: $post, isPresented: $showComments)
        }
    }

    /// You're tagged on the night: "I was there" is yours to say.
    private var viewerTagged: Bool {
        guard let me = SupabaseAPI.shared.userId?.lowercased() else { return false }
        return post.tagged.contains { $0.id.lowercased() == me }
    }

    /// Shows the new word straight away, then tells the server. Tapping your word again takes it
    /// back. A tap while a request is out is ignored, so the server ends up where the card is.
    private func react(_ picked: ReactionKind) {
        guard !liking, let me = SupabaseAPI.shared.userId, ReactionWrites.shared.begin(post.id) else { return }
        let before = (reactions: post.reactions, mine: post.myReaction, liked: post.likedByMe, likes: post.likes)
        let next = Reactions.toggled(current: post.myReaction, picked: picked)
        liking = true
        likeFailed = false
        var list = post.reactions.filter { $0.userId.lowercased() != me.lowercased() }
        if let next { list.insert(NightReaction(userId: me, name: "You", kind: next), at: 0) }
        post.reactions = list
        post.myReaction = next
        post.likedByMe = next != nil
        post.likes = max(0, post.likes + (next != nil ? 1 : 0) - (before.liked ? 1 : 0))
        FaceliftHaptics.answer(adds: next != nil)
        let nightId = post.id
        Task { @MainActor in
            do {
                try await SupabaseAPI.shared.setReaction(nightId: nightId, next)
            } catch {
                // Changing a word takes the old one off first, so a failure can leave none on the
                // server, or the new one with only its reply lost. Ask what is there. If that can't
                // be asked either, the card goes back to how it was.
                if let rows = await SupabaseAPI.shared.fetchReactions(nightIds: [nightId]) {
                    let list = rows[nightId.lowercased()] ?? []
                    let mine = list.first { $0.userId.lowercased() == me.lowercased() }?.kind
                    post.reactions = list
                    post.myReaction = mine
                    post.likedByMe = mine != nil
                    post.likes = max(0, before.likes + (mine != nil ? 1 : 0) - (before.liked ? 1 : 0))
                    likeFailed = mine != next
                } else {
                    post.reactions = before.reactions
                    post.myReaction = before.mine
                    post.likedByMe = before.liked
                    post.likes = before.likes
                    likeFailed = true
                }
            }
            ReactionWrites.shared.end(nightId)
            liking = false
        }
    }

    private var pillBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button(action: toggleLike) {
                    HStack(spacing: 4) {
                        Image(systemName: post.likedByMe ? "heart.fill" : "heart").font(Theme.caption)
                        Text("\(post.likes)").font(Theme.caption.weight(.semibold))
                    }
                    .foregroundColor(post.likedByMe ? Theme.accent : Theme.textSecondary)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(post.likedByMe ? Theme.accentWash : Theme.background)
                    .overlay(Capsule().stroke(post.likedByMe ? Theme.accent : Theme.border, lineWidth: 1))
                    .clipShape(Capsule())
                }
                .accessibilityLabel(post.likedByMe ? "Unlike night" : "Like night")
                .accessibilityValue("\(post.likes)")

                Spacer()

                Button(action: { FaceliftHaptics.play(.open); showComments = true }) {
                    HStack(spacing: 6) {
                        Image(systemName: "message")
                        Text("\(post.comments)")
                    }
                    .foregroundColor(Theme.textSecondary).font(Theme.caption.weight(.semibold))
                    // Room around the glyph so the count is easy to hit.
                    .padding(.leading, 16).padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Comments")
                .accessibilityValue("\(post.comments)")
            }

            if likeFailed {
                Text("Couldn't save your like. Try again.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
        }
        .padding(.top, 10)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .top)
        .failureHaptic(likeFailed ? Reactions.saveFailed : nil)
        .sheet(isPresented: $showComments) {
            NightCommentsView(post: $post, isPresented: $showComments)
        }
    }

    /// Flips the like straight away, then tells the server. A tap while a request
    /// is still out is ignored, so the server always ends up where the pill is.
    private func toggleLike() {
        guard !liking, ReactionWrites.shared.begin(post.id) else { return }
        let wasLiked = post.likedByMe
        FaceliftHaptics.answer(adds: !wasLiked)
        let nightId = post.id
        liking = true
        likeFailed = false
        post.likedByMe = !wasLiked
        post.likes = max(0, post.likes + (wasLiked ? -1 : 1))
        Task { @MainActor in
            do {
                if wasLiked {
                    try await SupabaseAPI.shared.unlikeNight(nightId)
                } else {
                    try await SupabaseAPI.shared.likeNight(nightId)
                }
            } catch {
                // Put the pill back to what the server still has.
                post.likedByMe = wasLiked
                post.likes = max(0, post.likes + (wasLiked ? 1 : -1))
                likeFailed = true
            }
            ReactionWrites.shared.end(nightId)
            liking = false
        }
    }
}

/// Up to 3 faces of who reacted, then who said what: "Sam Legendary · Jo Take me next time".
struct ReactionFaces: View {
    let summary: ReactionSummary

    var body: some View {
        HStack(spacing: Theme.spaceSM) {
            HStack(spacing: -8) {
                ForEach(Array(summary.faces.enumerated()), id: \.offset) { _, r in
                    AvatarView(url: r.avatarURL, initial: String(r.name.prefix(1)).uppercased(), size: 24,
                               bg: personFaceColor(r.userId))
                        .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                }
            }
            Text(summary.line)
                .font(Theme.meta).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.spoken)
    }
}

// MARK: - Comments sheet

/// Report and Block for a comment: someone else's only. Nil for your own (and when logged out),
/// so the row shows just the delete it already had.
func commentModerationTarget(_ comment: SBNightComment, me: String?) -> ReportTarget? {
    guard let me, !me.isEmpty, comment.userId.lowercased() != me.lowercased() else { return nil }
    return .comment(id: comment.id, authorId: comment.userId, authorName: comment.username ?? "")
}

/// `comments` without anyone in `blocked` (lowercased ids, as `BlockList` keeps them), in order.
/// The server hides a blocked person's comments too; this takes them off the screen right away.
func commentsHidingBlocked(_ comments: [SBNightComment], blocked: Set<String>) -> [SBNightComment] {
    SupabaseAPI.removingBlocked(comments, blocked: blocked, id: { $0.userId })
}

/// At accessibility text sizes a comment's ⋯ and ✕ go under its text, and Send goes under the
/// field, so the byline, the comment and the placeholder get the sheet's full width. Beside them,
/// a long username ("alexandra_montgomery") broke mid-word and "Add a comment…" was cut off.
func commentsStackControls(at size: DynamicTypeSize) -> Bool {
    size.isAccessibilitySize
}

/// "niabrooks · 2h", the same shape as the byline on a feed card. One line at every text size: a
/// long username is shortened in the middle ("alexandra…gomery") and "· 1h" always shows. It
/// used to wrap, and at accessibility sizes "alexandra_montgomery" broke mid-word.
struct CommentByline: View {
    let name: String
    let when: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(name)
                .fontWeight(.bold).foregroundColor(Theme.text)
                .lineLimit(1).truncationMode(.middle)
            if !when.isEmpty {
                Text(" · \(when)")
                    .foregroundColor(Theme.textSecondary)
                    .lineLimit(1).fixedSize()
                    .layoutPriority(1)
            }
        }
        .font(Theme.caption)
        .accessibilityElement(children: .combine)
    }
}

/// The comments on one night: the thread, oldest first, with a field to add to it.
/// You can delete your own comments, and any comment on your own night.
struct NightCommentsView: View {
    @Binding var post: FeedPost
    @Binding var isPresented: Bool

    @State private var comments: [SBNightComment] = []
    @State private var loading = true
    @State private var loadFailed = false
    @State private var draft = ""
    @State private var sending = false
    /// A send or delete that didn't go through. Shown above the field.
    @State private var failure: String?
    /// The comment whose send got no answer, and the comments there were before it: it may have
    /// posted with only the reply lost, so Send looks for it before posting it again.
    @State private var unanswered: (text: String, known: Set<String>)?
    /// Loads of the thread, and comments being sent or deleted (`FreshLoads`).
    @State private var threadLoads = FreshLoads()
    @State private var pendingDelete: SBNightComment?
    /// Comments with a delete on its way. A second delete of the same comment
    /// would come back as a failure even though the first one worked.
    @State private var deleting: Set<String> = []
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Not while the thread is loading: the answer could land after the send and
    /// replace the list with one that doesn't have the new comment in it yet.
    private var canSend: Bool {
        !sending && !loading && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var deleteDialogShown: Binding<Bool> {
        Binding(get: { pendingDelete != nil },
                set: { shown in if !shown { pendingDelete = nil } })
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                // The field is pinned under the thread at standard sizes. At accessibility sizes
                // it comes after the last comment and scrolls with it: pinned, it took a fifth of
                // the screen and covered the comments behind it.
                ScreenWithActions {
                    VStack(alignment: .leading, spacing: 0) {
                        if loading {
                            ProgressView()
                                .frame(maxWidth: .infinity).padding(.vertical, 50)
                        } else if loadFailed {
                            loadFailedState
                        } else if comments.isEmpty {
                            emptyState
                        } else {
                            ForEach(comments) { comment in
                                row(comment).id(comment.id)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                } actions: {
                    composer
                }
                .scrollDismissesKeyboard(.interactively)
                // Keep the newest comment in view: on first load, and after sending one.
                .onChange(of: comments.last?.id) { _, newest in
                    guard let newest = newest else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(newest, anchor: .bottom) }
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }
                        .foregroundColor(Theme.accent)
                }
            }
            .confirmationDialog("Delete this comment?", isPresented: deleteDialogShown,
                                titleVisibility: .visible, presenting: pendingDelete) { comment in
                Button("Delete comment", role: .destructive) { delete(comment) }
            }
            .task { await load() }
            // A block from anywhere (a byline's profile, a long press) takes that person's
            // comments off the thread at once.
            .onReceive(BlockList.shared.$ids) { ids in hideBlocked(ids) }
        }
        // A tapped byline opens the profile from this sheet: one under it can't present.
        .friendProfileHost()
        .failureHaptic(failure)
    }

    // MARK: Rows

    private func row(_ comment: SBNightComment) -> some View {
        let target = commentModerationTarget(comment, me: SupabaseAPI.shared.userId)
        let deletable = canDelete(comment)
        let stacked = commentsStackControls(at: typeSize)
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                // The name opens their profile, as a feed card's byline does.
                ProfileLink(ref: commentAuthorRef(comment)) {
                    CommentByline(name: comment.username ?? "someone", when: timeAgo(comment.createdAt))
                }
                Text(comment.body)
                    .font(Theme.caption).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if stacked && (target != nil || deletable) {
                    HStack(spacing: Theme.spaceSM) {
                        rowControls(comment, target: target, deletable: deletable)
                    }
                    .padding(.top, Theme.spaceXS)
                }
            }
            // Stacked, the text takes the row's whole width; beside the buttons, as before.
            .frame(maxWidth: stacked ? .infinity : nil, alignment: .leading)
            if !stacked {
                Spacer(minLength: 8)
                rowControls(comment, target: target, deletable: deletable)
            }
        }
        .padding(.vertical, 12)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
        // Long press anywhere on the row: Report comment and Block, as in its •••.
        .contentShape(Rectangle())
        .moderationContextMenu(target) { removeComments(by: comment.userId) }
    }

    /// Report or block someone else's comment (nothing on your own), then delete when you may.
    @ViewBuilder
    private func rowControls(_ comment: SBNightComment, target: ReportTarget?, deletable: Bool) -> some View {
        if let target {
            ModerationMenu(target: target, circled: false) { removeComments(by: comment.userId) }
        }
        if deletable {
            Button(action: { pendingDelete = comment }) {
                Image(systemName: "xmark")
                    .font(Theme.caption.weight(.semibold))
                    // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .foregroundColor(Theme.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(Theme.surface).clipShape(Circle())
                    .minTapTarget()
            }
            .accessibilityLabel("Delete comment")
            .disabled(deleting.contains(comment.id))
        }
    }

    /// Who wrote it, for the byline's profile link. Nil when the name couldn't be read.
    private func commentAuthorRef(_ comment: SBNightComment) -> FriendRef? {
        guard let name = comment.username, !name.isEmpty, SupabaseAPI.isUUID(comment.userId) else { return nil }
        return FriendRef(id: comment.userId, username: name)
    }

    /// After a block: the server hides that person's comments from now on, so they leave the
    /// thread here too, and the count drops with them.
    private func removeComments(by userId: String) {
        let before = comments.count
        comments.removeAll { $0.userId.lowercased() == userId.lowercased() }
        post.comments = max(0, post.comments - (before - comments.count))
        if let pending = pendingDelete, pending.userId.lowercased() == userId.lowercased() {
            pendingDelete = nil
        }
    }

    private func hideBlocked(_ ids: Set<String>) {
        let shown = commentsHidingBlocked(comments, blocked: ids)
        guard shown.count != comments.count else { return }
        post.comments = max(0, post.comments - (comments.count - shown.count))
        comments = shown
        if let pending = pendingDelete, ids.contains(pending.userId.lowercased()) { pendingDelete = nil }
    }

    /// The server enforces this too; here it only decides whether to show the button.
    private func canDelete(_ comment: SBNightComment) -> Bool {
        guard let me = SupabaseAPI.shared.userId?.lowercased() else { return false }
        return comment.userId.lowercased() == me || post.ownerId?.lowercased() == me
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "message").font(Theme.score).foregroundColor(Theme.border)
            Text("No comments yet. Be the first to say something.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
    }

    private var loadFailedState: some View {
        VStack(spacing: 8) {
            Image(systemName: "message").font(Theme.score).foregroundColor(Theme.border)
            Text("Couldn't load comments.")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button(action: { Task { await load() } }) {
                Text("Try again")
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            }
            // Not while a comment is on its way: the send reloads the thread itself,
            // and a second load started here could finish last without the comment.
            .disabled(sending)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
    }

    // MARK: Composer

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let failure = failure {
                Text(failure)
                    .font(Theme.caption).foregroundColor(Theme.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let stacked = commentsStackControls(at: typeSize)
            let layout = stacked
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .bottom, spacing: 10))
            layout {
                commentField
                Button(action: send) {
                    Text(sending ? "Sending…" : "Send")
                        .font(Theme.caption.weight(.semibold))
                        .foregroundColor(canSend ? Theme.onAccent : Theme.textSecondary)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(canSend ? Theme.accent : Theme.border)
                        .clipShape(Capsule())
                        .minTapTarget()
                }
                .disabled(!canSend)
                // Beside the field it sits level with the field's last line as the field grows
                // (its 44 pt target reaches past the pill, above and below).
            }
        }
        // ScreenWithActions draws the bar: its background, hairline and the space above.
        .padding(.horizontal, 18).padding(.bottom, 12)
    }

    /// Multi-line, so it can't be an AppTextField; same look by hand. The placeholder is a Text
    /// drawn behind the field, as in `SearchField`, so it follows the text size and wraps instead
    /// of being cut off; the field's own title stays its VoiceOver label.
    private var commentField: some View {
        ZStack(alignment: .topLeading) {
            if draft.isEmpty {
                Text(Self.placeholder)
                    .font(Theme.body)
                    .foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
            TextField(Self.placeholder, text: $draft, prompt: Text(""), axis: .vertical)
                // Typed text at this view's text size: a plain `.font(Theme.body)` reaches the
                // UIKit field at the standard size.
                .font(Theme.fieldBody(at: typeSize))
                .foregroundColor(Theme.text)
                .tint(Theme.accent)
                .lineLimit(1...4)
                .onChange(of: draft) { _, text in
                    if text.unicodeScalars.count > SupabaseAPI.commentMaxLength {
                        draft = SupabaseAPI.clampedComment(text)
                    }
                }
        }
        .padding(12)
        .background(Theme.surface)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.fieldBorder, lineWidth: 1))
    }

    static let placeholder = "Add a comment…"

    // MARK: Actions

    @MainActor
    private func load() async {
        loading = true
        loadFailed = false
        do {
            while true {
                let ticket = threadLoads.startLoad()
                let thread = try await SupabaseAPI.shared.fetchComments(nightId: post.id)
                let answer = threadLoads.answer(ticket)
                // Read before a comment sent or deleted here: it may not have it, or still have it.
                if answer == .askAgain { continue }
                // One is still on its way: the thread loads again when it ends (`changeEnded`).
                guard answer == .apply else { return }
                comments = thread
                break
            }
            // A full page may not be the whole thread, so only then leave the count alone.
            if comments.count < SupabaseAPI.commentPageSize { post.comments = comments.count }
        } catch {
            loadFailed = true
        }
        loading = false
    }

    /// Whether `comments` is the thread, not what there is of it while it loads.
    private var threadLoaded: Bool { !loading && !loadFailed }

    /// A send or delete ended. The thread loads again when a load came back meanwhile, or never did.
    @MainActor
    private func changeEnded(reload: Bool = false) async {
        if threadLoads.endChange() || reload { await load() }
    }

    private func send() {
        guard canSend else { return }
        guard PostFilter.allows(draft) else {
            failure = PostFilter.refusal
            return
        }
        FaceliftHaptics.answer()
        let text = draft
        sending = true
        failure = nil
        // Nil when the thread never loaded: nothing to tell an old comment from this one.
        let known: Set<String>? = threadLoaded ? Set(comments.map { $0.id }) : nil
        let before = post.comments
        threadLoads.beginChange()
        Task { @MainActor in
            var reload = false
            do {
                if let last = unanswered, last.text == text, let me = SupabaseAPI.shared.userId {
                    let thread = try await SupabaseAPI.shared.fetchComments(nightId: post.id)
                    let posted = thread.map { PostedComment(id: $0.id, userId: $0.userId, body: $0.body) }
                    if commentAlreadyPosted(SupabaseAPI.clampedComment(text), by: me, in: posted,
                                            knownBefore: last.known) != nil {
                        SupabaseAPI.shared.commentWasPosted(nightId: post.id, body: text)
                        post.comments = CommentCount.afterSend(now: post.comments, before: before, thread: thread.count,
                                                               pageSize: SupabaseAPI.commentPageSize)
                        comments = thread
                        loadFailed = false
                        unanswered = nil
                        draft = ""
                        sending = false
                        await changeEnded()
                        return
                    }
                }
                let comment = try await SupabaseAPI.shared.addComment(nightId: post.id, body: text)
                unanswered = nil
                draft = ""
                let loaded = threadLoaded
                // Not twice: an earlier try may have posted it, and a load since then has it.
                if loaded, !comments.contains(where: { $0.id == comment.id }) { comments.append(comment) }
                post.comments = CommentCount.afterSend(now: post.comments, before: before,
                                                       thread: loaded ? comments.count : nil,
                                                       pageSize: SupabaseAPI.commentPageSize)
                // The thread never loaded, so the new comment alone would pass for
                // the whole of it. Fetch the real thing, new comment included.
                reload = loadFailed
            } catch {
                // The same text keeps the first try's list: every later one was read after it.
                if sendFailureKind(error) == .passing, unanswered?.text != text, let known {
                    unanswered = (text: text, known: known)
                }
                failure = "Couldn't send your comment. Try again."
            }
            sending = false
            await changeEnded(reload: reload)
        }
    }

    private func delete(_ comment: SBNightComment) {
        guard !deleting.contains(comment.id) else { return }
        FaceliftHaptics.answer(adds: false)
        deleting.insert(comment.id)
        failure = nil
        let before = post.comments
        threadLoads.beginChange()
        Task { @MainActor in
            do {
                try await SupabaseAPI.shared.deleteComment(id: comment.id)
                comments.removeAll { $0.id == comment.id }
                post.comments = CommentCount.afterDelete(now: post.comments, before: before,
                                                         thread: threadLoaded ? comments.count : nil,
                                                         pageSize: SupabaseAPI.commentPageSize)
            } catch {
                failure = "Couldn't delete that comment. Try again."
            }
            deleting.remove(comment.id)
            await changeEnded()
        }
    }
}
