import SwiftUI
import LoreCore

// The comments on one night, as a conversation (`LaunchFlags.commentBubbles`): the night at the top, faces
// and bubbles, yours on the right. `NightCommentsView` opens it, so every screen with comments has the same one.

// MARK: - The thread

/// One night's comments, and what you wrote here that hasn't been posted. It outlives the sheet while a
/// comment is on its way, and a sheet opened again meanwhile gets the same one.
@MainActor
final class CommentsModel: ObservableObject {
    /// Oldest first.
    @Published private(set) var comments: [SBNightComment] = []
    @Published private(set) var loading = true
    @Published private(set) var loadFailed = false
    /// Under the thread: the one on its way, and any that didn't send.
    @Published private(set) var unsent: [UnsentComment] = []
    @Published private(set) var sending: String?
    /// The last send didn't go through, for the haptic: the comment itself says so in the thread.
    @Published private(set) var didntSend = false
    /// A refused comment or a failed delete. Shown above the field.
    @Published private(set) var failure: String?
    /// Comments with a delete on its way. A second delete of the same comment
    /// would come back as a failure even though the first one worked.
    private var deleting: Set<String> = []
    /// What's in the field. Not published: typing redraws the field alone.
    var draft = ""

    let nightId: String
    let me: String?
    /// The count on the night's card.
    var count: Binding<Int> = .constant(0)
    /// Loads of the thread, and comments being sent or deleted (`FreshLoads`).
    private var threadLoads = FreshLoads()
    /// The name a comment's row keeps once it's posted, so the bubble stays where it is.
    private var rowIds: [String: String] = [:]
    /// A screenshot's thread: nothing is asked or sent.
    private var isFixed = false

    private final class Open { weak var model: CommentsModel?; init(_ model: CommentsModel) { self.model = model } }
    private static var open: [String: Open] = [:]

    static func of(_ nightId: String) -> CommentsModel {
        let key = (SupabaseAPI.shared.userId ?? "").lowercased() + "|" + nightId.lowercased()
        if let model = open[key]?.model { return model }
        open = open.filter { $0.value.model != nil }
        let model = CommentsModel(nightId: nightId, me: SupabaseAPI.shared.userId)
        open[key] = Open(model)
        return model
    }

    init(nightId: String, me: String?) {
        self.nightId = nightId
        self.me = me
        let kept = Self.kept().night(nightId)
        draft = kept.draft
        unsent = kept.comments
    }

    #if DEBUG
    /// A screenshot's thread.
    init(fixed: [SBNightComment], me: String, unsent: [UnsentComment] = [], sending: String? = nil) {
        nightId = ""
        self.me = me
        comments = fixed
        self.unsent = unsent
        self.sending = sending
        loading = false
        isFixed = true
    }
    #endif

    // MARK: Kept on this phone

    private static func kept() -> UnsentComments { OfflineCopies.load(UnsentComments.self, .comments) ?? UnsentComments() }

    /// Writes down the draft and what hasn't been posted.
    func keep() {
        guard !isFixed else { return }
        var kept = Self.kept()
        kept.set(draft: draft, comments: unsent, on: nightId)
        OfflineCopies.save(kept, .comments, owner: me)
    }

    // MARK: Rows

    enum Entry: Identifiable {
        case posted(SBNightComment, rowId: String)
        case unsent(UnsentComment)

        var id: String {
            switch self {
            case .posted(_, let rowId): return rowId
            case .unsent(let comment): return comment.id
            }
        }
    }

    var entries: [Entry] {
        comments.map { .posted($0, rowId: rowIds[$0.id] ?? $0.id) } + unsent.map(Entry.unsent)
    }

    func rows(of entries: [Entry], owner: String?, merges: Bool) -> [CommentThread.Row] {
        CommentThread.rows(entries.map { entry in
            switch entry {
            case .posted(let c, let rowId): return .init(id: rowId, userId: c.userId, date: supabaseDate(c.createdAt))
            case .unsent(let c): return .init(id: c.id, userId: me ?? "", date: c.at)
            }
        }, me: me, owner: owner, merges: merges)
    }

    /// Whether `comments` is the thread, not what there is of it while it loads.
    private var threadLoaded: Bool { !loading && !loadFailed }

    // MARK: Loading

    func load() async {
        guard !isFixed else { return }
        loading = true
        loadFailed = false
        do {
            while true {
                let ticket = threadLoads.startLoad()
                let thread = try await SupabaseAPI.shared.fetchComments(nightId: nightId)
                let answer = threadLoads.answer(ticket)
                // Read before a comment sent or deleted here: it may not have it, or still have it.
                if answer == .askAgain { continue }
                // One is still on its way: the thread loads again when it ends (`changeEnded`).
                guard answer == .apply else { return }
                comments = thread
                break
            }
            // A full page may not be the whole thread, so only then leave the count alone.
            if comments.count < SupabaseAPI.commentPageSize { count.wrappedValue = comments.count }
        } catch {
            loadFailed = true
        }
        loading = false
    }

    /// A send or delete ended. The thread loads again when a load came back meanwhile, or never did.
    private func changeEnded(reload: Bool = false) async {
        if threadLoads.endChange() || reload { await load() }
    }

    // MARK: Sending

    /// One at a time, and not while the thread is loading: the answer could land after the send and
    /// replace the list with one that doesn't have the new comment in it yet.
    var canSend: Bool { sending == nil && !loading }

    /// Shows the comment in the thread and sends it. False: it stays in the field.
    func send(_ text: String) -> Bool {
        guard canSend, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard PostFilter.allows(text) else {
            failure = PostFilter.refusal
            return false
        }
        let comment = UnsentComment(text: SupabaseAPI.clampedComment(text))
        unsent.append(comment)
        draft = ""
        start(comment)
        return true
    }

    func retry(_ id: String) {
        guard canSend, let comment = unsent.first(where: { $0.id == id }) else { return }
        start(comment)
    }

    private func start(_ comment: UnsentComment) {
        FaceliftHaptics.answer()
        sending = comment.id
        failure = nil
        didntSend = false
        // The first try's thread: every later one was read after it. Nil when it never loaded, as there's
        // nothing to tell an old comment from this one.
        if comment.known == nil, threadLoaded, let i = unsent.firstIndex(where: { $0.id == comment.id }) {
            unsent[i].known = comments.map(\.id)
        }
        // Before it's sent, so closing Lore now doesn't lose it.
        keep()
        let before = count.wrappedValue
        threadLoads.beginChange()
        Task { @MainActor in
            var reload = false
            do {
                // It was tried before, and may have posted with only the reply lost.
                if let known = comment.known, let me {
                    let thread = try await SupabaseAPI.shared.fetchComments(nightId: nightId)
                    let listed = thread.map { PostedComment(id: $0.id, userId: $0.userId, body: $0.body) }
                    if let there = commentAlreadyPosted(comment.text, by: me, in: listed, knownBefore: Set(known)) {
                        SupabaseAPI.shared.commentWasPosted(nightId: nightId, body: comment.text)
                        count.wrappedValue = CommentCount.afterSend(now: count.wrappedValue, before: before, thread: thread.count,
                                                                    pageSize: SupabaseAPI.commentPageSize)
                        rowIds[there] = comment.id
                        comments = thread
                        loadFailed = false
                        posted(comment)
                        await changeEnded()
                        return
                    }
                }
                let saved = try await SupabaseAPI.shared.addComment(nightId: nightId, body: comment.text)
                let loaded = threadLoaded
                // Not twice: an earlier try may have posted it, and a load since then has it.
                if loaded, !comments.contains(where: { $0.id == saved.id }) {
                    rowIds[saved.id] = comment.id
                    comments.append(saved)
                }
                count.wrappedValue = CommentCount.afterSend(now: count.wrappedValue, before: before,
                                                            thread: loaded ? comments.count : nil,
                                                            pageSize: SupabaseAPI.commentPageSize)
                // The thread never loaded, so the new comment alone would pass for
                // the whole of it. Fetch the real thing, new comment included.
                reload = loadFailed
                posted(comment)
            } catch {
                // It stays where it is, and says so.
                sending = nil
                didntSend = true
            }
            await changeEnded(reload: reload)
        }
    }

    private func posted(_ comment: UnsentComment) {
        unsent.removeAll { $0.id == comment.id }
        sending = nil
        keep()
    }

    /// Takes away a comment that didn't send.
    func discard(_ id: String) {
        guard sending != id else { return }
        FaceliftHaptics.answer(adds: false)
        unsent.removeAll { $0.id == id }
        keep()
    }

    // MARK: Deleting, and blocked people

    func delete(_ comment: SBNightComment) {
        guard !isFixed, !deleting.contains(comment.id) else { return }
        FaceliftHaptics.answer(adds: false)
        deleting.insert(comment.id)
        failure = nil
        let before = count.wrappedValue
        threadLoads.beginChange()
        Task { @MainActor in
            do {
                try await SupabaseAPI.shared.deleteComment(id: comment.id)
                comments.removeAll { $0.id == comment.id }
                count.wrappedValue = CommentCount.afterDelete(now: count.wrappedValue, before: before,
                                                              thread: threadLoaded ? comments.count : nil,
                                                              pageSize: SupabaseAPI.commentPageSize)
            } catch {
                failure = "Couldn't delete that comment. Try again."
            }
            deleting.remove(comment.id)
            await changeEnded()
        }
    }

    /// The server hides a blocked person's comments too; this takes them off the screen at once.
    func hideBlocked(_ ids: Set<String>) {
        let shown = commentsHidingBlocked(comments, blocked: ids)
        guard shown.count != comments.count else { return }
        count.wrappedValue = max(0, count.wrappedValue - (comments.count - shown.count))
        comments = shown
    }
}

// MARK: - The sheet

struct CommentsSheet: View {
    @Binding var post: FeedPost
    @Binding var isPresented: Bool
    @StateObject private var model: CommentsModel

    private struct Reported: Identifiable {
        let target: ReportTarget
        var id: String { target.userId }
    }
    @State private var reporting: Reported?
    @State private var blocking: ReportTarget?
    @State private var blockFailure: String?
    @State private var deleting: String?
    @State private var detent: PresentationDetent
    /// The thread opens at its newest comment without travelling there.
    @State private var hasOpened = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `model` and `detent` are for screenshots.
    init(post: Binding<FeedPost>, isPresented: Binding<Bool>, model: CommentsModel? = nil,
         detent: PresentationDetent = .medium) {
        _post = post
        _isPresented = isPresented
        let nightId = post.wrappedValue.id
        _model = StateObject(wrappedValue: model ?? CommentsModel.of(nightId))
        _detent = State(initialValue: detent)
    }

    /// What the thread ends with, and whether it's all there.
    private struct Newest: Equatable {
        let id: String?
        let loading: Bool
    }

    private var stacked: Bool { commentsStackControls(at: typeSize) }
    private var isMyNight: Bool {
        guard let me = model.me, let owner = post.ownerId else { return false }
        return me.caseInsensitiveCompare(owner) == .orderedSame
    }

    var body: some View {
        page
            .background(Theme.background.ignoresSafeArea())
            .background { questions }
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large], selection: $detent)
            .presentationDragIndicator(.visible)
            .onAppear { model.count = $post.comments }
            .onDisappear { model.keep() }
            .task { await model.load() }
            // A block from anywhere (the menu, Report, a profile) takes that person's comments off at once.
            .onReceive(BlockList.shared.$ids) { model.hideBlocked($0) }
            // A tapped face opens the profile from this sheet: one under it can't present.
            .friendProfileHost()
            .closesForRanking()
            .failureHaptic(model.failure ?? blockFailure ?? (model.didntSend ? CommentThread.didntSend : nil))
    }

    private var page: some View {
        VStack(spacing: 0) {
            CommentsHeader(post: post, isMine: isMyNight) { isPresented = false }
            ScrollViewReader { proxy in
                // The field is pinned under the thread at standard sizes. At accessibility sizes it comes
                // after the last comment and scrolls with it: pinned, it covered the comments behind it.
                ScreenWithActions {
                    thread.padding(.horizontal, 18).padding(.vertical, Theme.spaceMD)
                } actions: {
                    CommentField(model: model) { focused in
                        guard focused else { return }
                        // Half a sheet and a keyboard leave no room for the thread.
                        detent = .large
                        showNewest(proxy, after: 0.35)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: Newest(id: model.entries.last?.id, loading: model.loading), initial: true) { _, newest in
                    if newest.id != nil { showNewest(proxy) }
                }
            }
        }
    }

    /// Delete, Report and Block, each asked once here instead of by every comment.
    private var questions: some View {
        Color.clear
            .confirmationDialog("Delete this comment?", isPresented: shown($deleting), titleVisibility: .visible,
                                presenting: deleting) { id in
                Button("Delete comment", role: .destructive) { delete(id) }
            }
            .background { blockQuestion }
            .sheet(item: $reporting) { reported in
                ReportSheet(target: reported.target, isPresented: shown($reporting))
            }
    }

    private var blockQuestion: some View {
        Color.clear
            .confirmationDialog(BlockCopy.question(handle: blocking?.handle ?? ""), isPresented: shown($blocking),
                                titleVisibility: .visible, presenting: blocking) { target in
                Button(BlockCopy.confirmAction, role: .destructive) { block(target) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(BlockCopy.questionMessage)
            }
            .alert("Couldn't block", isPresented: shown($blockFailure)) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(blockFailure ?? "")
            }
    }

    private func delete(_ id: String) {
        if let comment = model.comments.first(where: { $0.id == id }) { model.delete(comment) } else { model.discard(id) }
    }

    private func shown<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    private func showNewest(_ proxy: ScrollViewProxy, after delay: Double = 0) {
        let moves = hasOpened && !reduceMotion
        hasOpened = !model.loading
        Task { @MainActor in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard let newest = model.entries.last?.id else { return }
            withAnimation(moves ? Facelift.Motion.quick : nil) { proxy.scrollTo(newest, anchor: .bottom) }
        }
    }

    private func block(_ target: ReportTarget) {
        Task { @MainActor in
            do {
                try await BlockList.shared.block(target.userId)
            } catch {
                blockFailure = plainMessage(error, fallback: "Couldn't block that account. Try again.")
            }
        }
    }

    // MARK: The conversation

    @ViewBuilder private var thread: some View {
        let entries = model.entries
        VStack(alignment: .leading, spacing: 0) {
            if model.loading {
                LineLoader().frame(maxWidth: .infinity).padding(.vertical, 50)
            } else if model.loadFailed {
                plain("Couldn't load comments.")
                Button { Task { await model.load() } } label: {
                    Text("Try again").font(Theme.meta.weight(.semibold)).foregroundColor(Theme.accent)
                        .frame(maxWidth: .infinity).minTapTarget()
                }
                // Not while a comment is on its way: the send loads the thread itself.
                .disabled(model.sending != nil)
            } else if entries.isEmpty {
                plain(CommentThread.empty)
            }
            // What you wrote is there whatever the thread does.
            let shown = model.loading || model.loadFailed ? entries.filter { if case .unsent = $0 { true } else { false } } : entries
            let rows = model.rows(of: shown, owner: post.ownerId, merges: !stacked)
            ForEach(Array(zip(shown, rows)), id: \.1.id) { entry, row in
                bubble(entry, row)
                    .padding(.top, row.id == rows.first?.id ? 0 : row.startsRun ? Theme.spaceLG : Theme.spaceXS)
                    .id(row.id)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func plain(_ line: String) -> some View {
        Text(line)
            .font(Theme.meta).foregroundColor(Theme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, Theme.spaceXL)
    }

    private func bubble(_ entry: CommentsModel.Entry, _ row: CommentThread.Row) -> CommentBubbleRow {
        switch entry {
        case .posted(let comment, _):
            let target = commentModerationTarget(comment, me: model.me)
            return CommentBubbleRow(
                row: row, userId: comment.userId, name: comment.username ?? "someone", avatarURL: comment.avatarURL,
                when: timeAgo(comment.createdAt), words: comment.body, state: .posted, stacked: stacked,
                opensProfile: comment.username?.isEmpty == false && SupabaseAPI.isUUID(comment.userId),
                acts: Self.acts(canModerate: target != nil, canDelete: row.isMine || isMyNight)) { act in
                    switch act {
                    case .report: reporting = target.map(Reported.init)
                    case .block: blocking = target
                    case .delete: deleting = comment.id
                    case .retry: break
                    }
                }
        case .unsent(let comment):
            let isSending = model.sending == comment.id
            return CommentBubbleRow(
                row: row, userId: model.me ?? "", name: "You", avatarURL: nil, when: isSending ? CommentThread.sending : "",
                words: comment.text, state: isSending ? .sending : .failed, stacked: stacked, opensProfile: false,
                acts: isSending ? [] : [.retry, .delete]) { act in
                    if act == .delete { deleting = comment.id } else if act == .retry { model.retry(comment.id) }
                }
        }
    }

    /// Report and Block on someone else's; Delete on your own, and on anyone's on your night. The server
    /// enforces it too; here it only decides what the menu has.
    static func acts(canModerate: Bool, canDelete: Bool) -> [CommentAct] {
        (canModerate ? [.report, .block] : []) + (canDelete ? [.delete] : [])
    }
}

enum CommentAct: String, Identifiable {
    case retry, report, block, delete
    var id: String { rawValue }
}

// MARK: - The night, at the top

private struct CommentsHeader: View {
    let post: FeedPost
    let isMine: Bool
    let onDone: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var title: String { post.title.isEmpty ? "Comments" : post.title }
    private var line: String { CommentThread.nightLine(who: post.who, isMine: isMine, date: post.dateLabel) }

    var body: some View {
        HStack(spacing: Theme.spaceMD) {
            thumb
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.title).foregroundColor(Theme.text)
                if !line.isEmpty { Text(line).font(Theme.meta).foregroundColor(Theme.textSecondary) }
            }
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(post.title.isEmpty ? title : "Comments on \(title). \(line)")
            .accessibilityAddTraits(.isHeader)
            Button("Done", action: onDone)
                .font(Theme.body).foregroundColor(Theme.accent)
                .fixedSize()
                .minTapTarget()
        }
        .padding(.horizontal, 18)
        .padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceMD)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    /// Its photo, over its sky while that loads or when it has none.
    private var thumb: some View {
        NightSkyPanel(sky: FeedPostCard.skyMoment(post).map(NightSkyCache.sky) ?? .calm,
                      slot: NightSkySlot(x: 22, y: 20)) { Color.clear }
            .overlay {
                if let url = (post.coverURL ?? post.photoURLs.first).flatMap(URL.init(string:)) {
                    CachedImage(url: url, tile: 44) { phase in
                        if case .success(let image) = phase { image.resizable().scaledToFill() } else { Color.clear }
                    }
                }
            }
    }
}

// MARK: - One comment

struct CommentBubbleRow: View {
    enum Sent: Equatable { case posted, sending, failed }

    let row: CommentThread.Row
    let userId: String
    let name: String
    let avatarURL: String?
    let when: String
    let words: String
    let state: Sent
    let stacked: Bool
    let opensProfile: Bool
    let acts: [CommentAct]
    let onAct: (CommentAct) -> Void

    static let face: CGFloat = 32

    private var mark: String? { CommentThread.ownerMark(row) }
    private var ref: FriendRef? { opensProfile ? FriendRef(id: userId, username: name) : nil }

    var body: some View {
        if row.isMine {
            VStack(alignment: .trailing, spacing: Theme.spaceXS) {
                let meta = CommentThread.meta(when: when, mark: when.isEmpty ? nil : mark)
                if row.startsRun, !meta.isEmpty {
                    Text(meta).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .accessibilityHidden(true)
                }
                bubble
                if state == .failed {
                    Button { onAct(.retry) } label: {
                        Text(CommentThread.didntSend).font(Theme.caption.weight(.semibold)).foregroundColor(Theme.danger)
                            .minTapTarget()
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, stacked ? 0 : 56)
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else if stacked {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                HStack(spacing: Theme.spaceSM) {
                    face
                    byline
                    Spacer(minLength: 0)
                    more
                }
                if let mark { Text(mark).font(Theme.caption).foregroundColor(Theme.textSecondary) }
                bubble
            }
        } else {
            HStack(alignment: .top, spacing: Theme.spaceSM) {
                if row.startsRun { face } else { Color.clear.frame(width: Self.face, height: 1) }
                VStack(alignment: .leading, spacing: Theme.spaceXS) {
                    if row.startsRun { byline }
                    HStack(spacing: 0) {
                        bubble
                        more
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var face: some View {
        ProfileLink(ref: ref) { PastelFaceView(key: userId, name: name, photoURL: avatarURL, size: Self.face) }
            .accessibilityHidden(true)
    }

    private var byline: some View {
        ProfileLink(ref: ref) {
            CommentByline(name: name, when: stacked ? when : CommentThread.meta(when: when, mark: mark))
                .contentShape(Rectangle())
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }

    private var bubble: some View {
        Text(words)
            .font(Theme.body).foregroundColor(Theme.text)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(row.isMine ? Theme.accentWash : Theme.surface, in: shape)
            .opacity(state == .sending ? 0.55 : 1)
            .contentShape(.contextMenuPreview, shape)
            .contentShape(shape)
            .modifier(CommentLongPress(acts: acts) { menu })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityActions { menu }
    }

    private var spoken: String {
        "\(row.isMine ? "You" : name): \(words)" + (when.isEmpty ? "" : ", \(when)")
    }

    /// Report and Block, in plain sight beside someone else's comment: a long press alone is too easy to miss.
    @ViewBuilder private var more: some View {
        if !row.isMine, !acts.isEmpty {
            Menu { menu } label: {
                Image(systemName: "ellipsis")
                    .font(Theme.caption.weight(.semibold))
                    .foregroundColor(Theme.textSecondary)
                    .minTapTarget()
            }
            .accessibilityLabel("More options for \(name)")
        }
    }

    private var menu: some View {
        ForEach(acts) { act in
            switch act {
            case .retry:
                Button { onAct(.retry) } label: { Label("Try again", systemImage: "arrow.clockwise") }
            case .report:
                Button { onAct(.report) } label: { Label("Report comment", systemImage: "flag") }
            case .block:
                Button(role: .destructive) { onAct(.block) } label: { Label("Block @\(name)", systemImage: "hand.raised") }
            case .delete:
                Button(role: .destructive) { onAct(.delete) } label: { Label("Delete comment", systemImage: "trash") }
            }
        }
    }
}

/// A long press for the comment's menu; nothing when it has none.
private struct CommentLongPress<Items: View>: ViewModifier {
    let acts: [CommentAct]
    @ViewBuilder let items: () -> Items

    func body(content: Content) -> some View {
        if acts.isEmpty { content } else { content.contextMenu { items() } }
    }
}

// MARK: - The field

/// Your face, the field and the arrow. It holds what's typed itself, so a long thread isn't drawn again for
/// every letter.
private struct CommentField: View {
    @ObservedObject var model: CommentsModel
    let onFocus: (Bool) -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool
    @ObservedObject private var ownPhoto = OwnPhoto.shared
    @Environment(\.dynamicTypeSize) private var typeSize

    private var canSend: Bool { model.canSend && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            if let failure = model.failure {
                Text(failure)
                    .font(Theme.caption).foregroundColor(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom, spacing: Theme.spaceSM) {
                if !typeSize.isAccessibilitySize { face.padding(.bottom, 6) }
                field
                sendButton
            }
        }
        // ScreenWithActions draws the bar: its background, hairline and the space above.
        .padding(.horizontal, 18).padding(.bottom, Theme.spaceMD)
        .onAppear { draft = model.draft }
        .onChange(of: focused) { _, now in onFocus(now) }
        .task { await ownPhoto.learn() }
    }

    private var face: some View {
        PastelFaceView(key: model.me ?? "", name: SupabaseAPI.shared.storedUsername ?? "You", photoURL: ownPhoto.url, size: 32)
            .overlay {
                // Picked here and still on its way up.
                if let image = ownPhoto.image { Image(uiImage: image).resizable().scaledToFill().clipShape(Circle()) }
            }
            .accessibilityHidden(true)
    }

    /// The placeholder is a Text drawn behind the field, so it follows the text size and wraps; the field's
    /// own title stays its VoiceOver label.
    private var field: some View {
        ZStack(alignment: .topLeading) {
            if draft.isEmpty {
                Text(NightCommentsView.placeholder)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
            TextField(NightCommentsView.placeholder, text: $draft, prompt: Text(""), axis: .vertical)
                .font(Theme.fieldBody(at: typeSize))
                .foregroundColor(Theme.text)
                .tint(Theme.accent)
                .lineLimit(1...4)
                .focused($focused)
                .onChange(of: draft) { _, text in
                    if text.unicodeScalars.count > SupabaseAPI.commentMaxLength {
                        draft = SupabaseAPI.clampedComment(text)
                    }
                    model.draft = draft
                }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.fieldBorder, lineWidth: 1))
    }

    private var sendButton: some View {
        Button { if model.send(draft) { draft = "" } } label: {
            Image(systemName: "arrow.up")
                .font(Theme.body.weight(.bold))
                // In a circle of its own size: capped so the arrow isn't cut off at large text sizes.
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .foregroundColor(canSend ? Theme.onAccent : Theme.textSecondary)
                .frame(width: 36, height: 36)
                .background(canSend ? Theme.accent : Theme.border, in: Circle())
                .minTapTarget()
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        .accessibilityLabel("Send")
        .animation(Facelift.Motion.quick, value: canSend)
    }
}
