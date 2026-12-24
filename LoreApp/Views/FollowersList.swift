import SwiftUI
import Combine
import LoreCore

// Who follows you, and removing one of them without blocking them (Noah, Dec 24 2026). The list is
// the second half of the Following sheet on your profile (`FollowingListSheet`); "Remove follower"
// is also in the ••• menu on their profile. No count anywhere (docs/emotion-guardrails.md).

// MARK: - Store

/// Your followers, read once and shared by the list and the ••• menu on people's profiles, so
/// opening a profile doesn't read them again.
@MainActor
final class FollowersStore: ObservableObject {
    static let shared = FollowersStore()

    /// Newest first. Nil until they've loaded.
    @Published private(set) var people: [SBFriend]?
    @Published private(set) var failed = false
    /// The server has `my_followers`: false until it has answered, and while the migration isn't
    /// applied. Nothing about followers shows then.
    @Published private(set) var isOffered = false
    /// Your own account is private. Nil when it couldn't be read.
    @Published private(set) var isPrivate: Bool?

    /// Read again for the ••• menu after this long, or after a request was answered.
    static let freshFor: TimeInterval = 5 * 60

    /// Whose followers these are: another account's never show after a switch.
    private var owner: String?
    private var loads = FreshLoads()
    private var askedAt: Date?
    private var watch: AnyCancellable?

    init() {
        // An accepted request is a new follower.
        watch = NotificationCenter.default.publisher(for: SupabaseAPI.followRequestsChanged)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.askedAt = nil }
            }
    }

    #if DEBUG
    /// Screenshot screens: these people, and nothing loads.
    init(people: [SBFriend]?, isPrivate: Bool?, failed: Bool = false) {
        self.people = people
        self.isPrivate = isPrivate
        self.failed = failed
        isOffered = true
    }
    #endif

    var isWaiting: Bool { people == nil && !failed }

    /// They follow you, as far as this phone knows.
    func person(_ userId: String) -> SBFriend? {
        guard let owner, owner == SupabaseAPI.shared.userId, !BlockList.shared.contains(userId) else { return nil }
        let id = userId.lowercased()
        return people?.first { $0.id.lowercased() == id }
    }

    func loadIfNeeded() async {
        if owner == SupabaseAPI.shared.userId, let askedAt, Date().timeIntervalSince(askedAt) < Self.freshFor { return }
        // In a task of its own: pushing another profile cancels the page's `.task`.
        await Task { await self.load() }.value
    }

    func load() async {
        let me = SupabaseAPI.shared.userId
        if owner != me {
            owner = me
            people = nil
            isPrivate = nil
            isOffered = false
        }
        guard me != nil else { return }
        failed = false
        askedAt = Date()
        let ticket = loads.startLoad()
        do {
            let answer = try await SupabaseAPI.shared.fetchFollowers()
            guard owner == me, SupabaseAPI.shared.userId == me else { return }
            guard let answer else {
                people = nil
                isOffered = false
                return
            }
            isOffered = true
            switch loads.answer(ticket) {
            case .apply: people = answer
            case .askAgain: await load(); return
            case .drop: return
            }
        } catch {
            guard owner == me else { return }
            // Closed while it was loading: not a failure, and asked again next time.
            askedAt = nil
            if Task.isCancelled { return }
            isOffered = true
            failed = people == nil
            return
        }
        await refreshPrivacy()
    }

    /// The question says what's true for your account now. A failed read keeps the last answer.
    func refreshPrivacy() async {
        guard let me = owner, let answer = try? await SupabaseAPI.shared.fetchAccountPrivate(), owner == me else { return }
        isPrivate = answer
    }

    /// Takes the row away at once and tells the server. When that fails the row goes back where it
    /// was, and this returns the line to show.
    func remove(_ person: SBFriend) async -> String? {
        let me = owner
        let place = people?.firstIndex { $0.id == person.id }
        if let place { people?.remove(at: place) }
        loads.beginChange()
        var line: String?
        do {
            try await SupabaseAPI.shared.removeFollower(person.id)
        } catch {
            line = plainMessage(error, fallback: FollowersCopy.failedMessage)
            if owner == me, let place, var list = people, !list.contains(where: { $0.id == person.id }) {
                list.insert(person, at: min(place, list.count))
                people = list
            }
        }
        if loads.endChange() { Task { await self.load() } }
        return line
    }
}

// MARK: - The question

/// The follower being asked about.
struct RemoveFollowerPrompt: Identifiable, Equatable {
    let person: SBFriend
    var id: String { person.id }
    var firstName: String { profileFirstName(followListName(person)) }
}

private struct RemoveFollowerConfirmation: ViewModifier {
    @Binding var prompt: RemoveFollowerPrompt?
    @ObservedObject var store: FollowersStore
    /// Set by Remove; acted on once the sheet has closed.
    @State private var confirmed: RemoveFollowerPrompt?
    @State private var failedName = ""
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .sheet(item: $prompt, onDismiss: {
                guard let shown = confirmed else { return }
                confirmed = nil
                remove(shown)
            }) { shown in
                QuestionSheet(title: TextBreaks.wrappable(FollowersCopy.question(name: shown.firstName)),
                              message: FollowersCopy.message(isPrivate: store.isPrivate),
                              action: FollowersCopy.remove,
                              onConfirm: { confirmed = shown; prompt = nil },
                              onCancel: { prompt = nil })
                    .task { await store.refreshPrivacy() }
            }
            .alert(FollowersCopy.failedTitle(name: failedName), isPresented: Binding(
                get: { failure != nil },
                set: { if !$0 { failure = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .failureHaptic(failure)
    }

    private func remove(_ shown: RemoveFollowerPrompt) {
        Task { @MainActor in
            if let line = await store.remove(shown.person) {
                failedName = shown.firstName
                failure = line
            } else {
                UIAccessibility.post(notification: .announcement,
                                     argument: FollowersCopy.removed(name: shown.firstName))
            }
        }
    }
}

extension View {
    /// "Remove Sam?", then the removal, and a plain line if it didn't go through.
    func removeFollowerConfirmation(_ prompt: Binding<RemoveFollowerPrompt?>, store: FollowersStore) -> some View {
        modifier(RemoveFollowerConfirmation(prompt: prompt, store: store))
    }
}

// MARK: - The sheet's pieces

enum FollowListTab: String, CaseIterable, Identifiable {
    case following, followers
    var id: String { rawValue }
    var title: String { self == .following ? FollowersCopy.followingTab : FollowersCopy.followersTab }
}

/// Following · Followers, in the look of the profile's own tabs; one under the other when they
/// don't fit side by side.
struct FollowListTabs: View {
    @Binding var selection: FollowListTab

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 26) {
                ForEach(FollowListTab.allCases) { tab in button(tab) }
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(FollowListTab.allCases) { tab in button(tab) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func button(_ tab: FollowListTab) -> some View {
        let selected = tab == selection
        return Button { selection = tab } label: {
            Text(tab.title.lowercased())
                .font(Facelift.Fonts.serif(21, relativeTo: .title3))
                .foregroundColor(selected ? Facelift.Colors.text : Facelift.Colors.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minHeight: Facelift.minTarget)
                .overlay(alignment: .bottom) {
                    Capsule().fill(Facelift.Gradients.pastel)
                        .frame(width: 20, height: 3)
                        .opacity(selected ? 1 : 0)
                        .padding(.bottom, 3)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

func followListName(_ friend: SBFriend) -> String {
    if let name = friend.displayName, !name.isEmpty { return name }
    return friend.username
}

/// A face, a name and a handle; a tap opens their profile.
struct FollowListPerson: View {
    let friend: SBFriend

    var body: some View {
        ProfileLink(ref: FriendRef(friend)) {
            HStack(spacing: Theme.spaceMD) {
                AvatarView(url: friend.avatarUrl, initial: String(friend.username.prefix(1)).uppercased(),
                           size: 40, bg: personFaceColor("u:" + friend.id.lowercased()))
                VStack(alignment: .leading, spacing: 2) {
                    Text(followListName(friend))
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    WrappingText("@\(friend.username)")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Theme.spaceSM)
            .frame(minHeight: Theme.minTarget)
            .contentShape(Rectangle())
        }
    }
}

/// Who follows you, each with a quiet Remove.
struct FollowersList: View {
    @ObservedObject var store: FollowersStore
    let onRemove: (SBFriend) -> Void
    @ObservedObject var blocks: BlockList = .shared
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let everyone = store.people {
            let people = everyone.filter { !blocks.contains($0.id) }
            if people.isEmpty {
                Text(FollowersCopy.empty)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.spaceXL)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(people, id: \.id) { friend in
                        row(friend)
                        Rectangle().fill(Theme.border).frame(height: 1)
                    }
                }
            }
        } else if store.failed {
            VStack(spacing: Theme.spaceSM) {
                Text(FollowersCopy.loadFailed)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                TextLinkButton(title: "Try again") { Task { await store.load() } }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.spaceXL)
        } else {
            ScreenLoading(screen: .people)
        }
    }

    /// Remove sits beside the name, and under it at the accessibility sizes.
    private func row(_ friend: SBFriend) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: Theme.spaceSM))
        return layout {
            FollowListPerson(friend: friend)
            RequestPill(title: FollowersCopy.remove) { onRemove(friend) }
                .accessibilityLabel("\(FollowersCopy.remove), \(followListName(friend))")
        }
    }
}

#if DEBUG
// MARK: - Screenshots

/// `-LoreShotScreen followers`, `followers-remove`, `followers-remove-private`, `followers-empty` and
/// `followers-failed`, each also with `-dark`. Made-up people, and nothing loads.
struct FollowersShot: View {
    let name: String
    @StateObject private var store: FollowersStore

    static let bases = ["followers", "followers-remove", "followers-remove-private", "followers-empty", "followers-failed"]
    static let screens: [String] = bases + bases.map { $0 + "-dark" }

    init(name: String) {
        self.name = name
        let base = Self.base(name)
        let isPrivate = base == "followers-remove-private"
        let people: [SBFriend]? = base == "followers-failed" ? nil : base == "followers-empty" ? [] : Self.people
        _store = StateObject(wrappedValue: FollowersStore(people: people, isPrivate: isPrivate,
                                                          failed: base == "followers-failed"))
    }

    private static func base(_ name: String) -> String {
        name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
    }

    private static func person(_ n: Int, _ username: String, _ name: String) -> SBFriend {
        SBFriend(id: String(format: "0de00000-0000-4000-8000-0000000008%02d", n), username: username,
                 displayName: name, avatarUrl: nil)
    }

    static var people: [SBFriend] {
        [person(1, "samokafor", "Sam Okafor"),
         person(2, "alexandra.montgomery", "Alexandra Montgomery-Whitfield"),
         person(3, "jessr", "Jess Rivera"),
         person(4, "theolam", "Theo Lam"),
         person(5, "niabrooks", "Nia Brooks")]
    }

    var body: some View {
        let asks = Self.base(name).hasPrefix("followers-remove")
        FollowingListSheet(isPresented: .constant(true), followers: store, tab: .followers,
                           removing: asks ? RemoveFollowerPrompt(person: Self.people[0]) : nil,
                           fixture: Self.people)
            .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
    }
}
#endif
