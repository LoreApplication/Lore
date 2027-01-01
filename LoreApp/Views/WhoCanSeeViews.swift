import SwiftUI
import LoreCore

// Who can see what (docs/who-can-see-what.md; the words are LoreCore's WhoCanSee.swift): the line on
// your own night, the line on a friend's night you're on, and Settings > Privacy > Who can see what.

// MARK: - Whether your account is private

/// Whether the signed-in account is private, as the server last said, for the words about who can see
/// something. Nil until it has said, and then the words claim nothing about it. Never kept between
/// launches: it can be changed on another phone.
@MainActor
final class MyAccountPrivacy: ObservableObject {
    static let shared = MyAccountPrivacy()

    private struct Answer: Equatable { let userId: String; let isPrivate: Bool; let at: Date }
    @Published private var answer: Answer?
    /// Goes up with each change, so a read that was already out can't put the old setting back.
    private(set) var changes = 0
    var userId: () -> String? = { SupabaseAPI.shared.userId }
    /// How long an answer stands before a screen asks again.
    static let stale: TimeInterval = 300
    #if DEBUG
    /// Screenshots only.
    @Published var fixed: Bool?
    #endif

    var isPrivate: Bool? {
        #if DEBUG
        if let fixed { return fixed }
        #endif
        guard let answer, answer.userId == userId()?.lowercased() else { return nil }
        return answer.isPrivate
    }

    /// The server's answer to a read sent when `changes` was `asked`.
    func read(_ isPrivate: Bool, for userId: String, asked: Int) {
        guard asked == changes else { return }
        answer = Answer(userId: userId.lowercased(), isPrivate: isPrivate, at: Date())
    }

    /// A change is on its way: neither one nor the other until the server answers.
    func changing() {
        changes += 1
        answer = nil
    }

    func changed(to isPrivate: Bool, for userId: String) {
        changes += 1
        answer = Answer(userId: userId.lowercased(), isPrivate: isPrivate, at: Date())
    }

    /// Asks when it isn't known, or was a while ago. `fetchAccountPrivate` hands the answer to `read`.
    func refresh() async {
        guard let me = userId()?.lowercased() else { return }
        if let answer, answer.userId == me, Date().timeIntervalSince(answer.at) < Self.stale { return }
        _ = try? await SupabaseAPI.shared.fetchAccountPrivate()
    }
}

// MARK: - Your own night

extension NightTagFetch {
    /// First names of the friends the server has on this night: not one whose tag is still being sent.
    /// Nil when the tags haven't loaded.
    @MainActor
    func savedFirstNames(on nightId: String, model: AppModel) -> [String]? {
        guard case .loaded = self else { return nil }
        let here = Set(model.friendsOn(nightId, fetch: self).map(\.id))
        return friends(on: nightId, local: []).filter { here.contains($0.id) }.map(firstNameOrUsername)
    }
}

/// "Sam", or the username of someone with no name.
func firstNameOrUsername(_ friend: SBFriend) -> String {
    friend.shownName.split(separator: " ").first.map(String.init) ?? friend.username
}

/// "Your followers and Ava can see this. Change", on your night's page. A tap asks to switch it, with
/// Only me's own question. Nothing while the night isn't one the server could have.
struct NightAudienceLine: View {
    @ObservedObject var model: AppModel
    let nightId: String
    let tagged: [String]?
    let ask: (OnlyMeRequest) -> Void
    @ObservedObject private var visibility = OwnNightVisibility.shared
    @ObservedObject private var account = MyAccountPrivacy.shared

    var body: some View {
        if let standing = model.nightStanding(nightId) {
            NightAudienceRow(line: NightAudience.line(standing, isPrivateAccount: account.isPrivate, tagged: tagged),
                             isOnlyMe: standing == .onlyMe,
                             onChange: standing.tapAsksForOnlyMe.map { on in
                                 { ask(OnlyMeRequest(nightId: nightId, on: on)) }
                             })
                .task { await account.refresh() }
        }
    }
}

/// The line itself: a small symbol, the words and, when it can be switched, "Change".
private struct NightAudienceRow: View {
    let line: String
    let isOnlyMe: Bool
    let onChange: (() -> Void)?

    var body: some View {
        if let onChange {
            Button { FaceliftHaptics.play(.open); onChange() } label: { words }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(line)
                .accessibilityHint(NightAudience.change)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("night.audience")
        } else {
            words.accessibilityElement(children: .combine)
        }
    }

    private var words: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isOnlyMe ? "lock.fill" : "eye")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
            (Text(line).foregroundColor(Theme.textSecondary)
                + (onChange == nil ? Text("")
                    : Text("  \(NightAudience.change)").fontWeight(.semibold).foregroundColor(Theme.accent)))
                .font(Theme.caption)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - A friend's night you're on

/// "Sam's followers can see you were there." and Leave this night, on a friend's night you're on. The
/// screen shows the question (`.leaveNight`).
struct OnFriendsNightLine: View {
    /// First name or username; nil or empty when there's none to say.
    let owner: String?
    let leave: () -> Void
    @ObservedObject private var account = MyAccountPrivacy.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "eye").font(Theme.caption)
                    .accessibilityHidden(true)
                Text(OnFriendsNight.line(owner: owner, myAccountIsPrivate: account.isPrivate))
                    .font(Theme.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundColor(Theme.textSecondary)
            Button(action: leave) {
                Text(OnFriendsNight.leave)
                    .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.accent)
                    .minTapTarget()
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("night.leave")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await account.refresh() }
    }
}

// MARK: - Settings > Privacy > Who can see what

/// One page: a short answer for each thing, with its control under it. Every control lives here only.
struct WhoCanSeeView: View {
    /// Profile's own model, so the Private account switch agrees everywhere.
    @ObservedObject var privacy: AccountPrivacyModel
    /// Everyone on your nights, hidden or not, so Hidden from your people can name them.
    var everyone: [ProfilePerson] = []
    /// "People you approve" from sign-up, not saved yet.
    @ObservedObject private var followRule = FollowRuleSaver.shared
    @StateObject private var trends: AnonymousTrendsModel
    @StateObject private var autoLink: AutoLinkNightsModel
    @StateObject private var findable: FindableByNumberModel

    @State private var showRequests = false
    @State private var showNightsOn = false
    @State private var showHidden = false
    @State private var showBlocked = false

    init(privacy: AccountPrivacyModel, everyone: [ProfilePerson] = [],
         trends: @autoclosure @escaping () -> AnonymousTrendsModel,
         autoLink: @autoclosure @escaping () -> AutoLinkNightsModel,
         findable: @autoclosure @escaping () -> FindableByNumberModel) {
        _privacy = ObservedObject(wrappedValue: privacy)
        self.everyone = everyone
        _trends = StateObject(wrappedValue: trends())
        _autoLink = StateObject(wrappedValue: autoLink())
        _findable = StateObject(wrappedValue: findable())
    }

    /// Nil until the server has said: the words then claim nothing about it.
    private var isPrivate: Bool? { privacy.available ? privacy.isPrivate : nil }

    /// Whether the Anonymous trends switch shows: `FeatureFlags.anonymousTrends`, on in `shipped`.
    static func showsTrends(_ flags: FeatureFlags = .current) -> Bool { flags.anonymousTrends }

    var body: some View {
        List {
            section(WhoCanSeeCopy.nightsTitle, WhoCanSeeCopy.nights(isPrivateAccount: isPrivate),
                    notes: [privacy.note, followRule.isWaiting ? FollowRuleCopy.notPrivateYetElsewhere : nil],
                    failure: privacy.failure) {
                // Not while saving: a flip then is queued (`AccountPrivacyModel.set`), not dropped.
                SettingsToggle(title: "Private account", icon: "lock",
                               isOn: Binding(get: { privacy.isPrivate }, set: { on in privacy.flip(on) }))
                    .disabled(!privacy.available)
                Button { showRequests = true } label: { FollowRequestsLabel(waiting: privacy.incomingCount) }
                    .accessibilityValue(privacy.incomingCount == 0 ? "None waiting" : "\(privacy.incomingCount) waiting")
            }
            section(WhoCanSeeCopy.taggedTitle, WhoCanSeeCopy.tagged(isPrivateAccount: isPrivate)) {
                row(OnFriendsNight.listTitle, icon: "person.crop.circle.badge.minus") { showNightsOn = true }
            }
            if OverlapUI.showsAutoLinkSetting() { AutoLinkNightsSection(model: autoLink) }
            section(WhoCanSeeCopy.profileTitle, WhoCanSeeCopy.profile(isPrivateAccount: isPrivate)) {
                if findable.available { FindableByNumberRow(model: findable) }
                row("Blocked people", icon: "hand.raised") { showBlocked = true }
                row("Hidden from your people", icon: "eye.slash") { showHidden = true }
            }
            section(WhoCanSeeCopy.linksTitle, WhoCanSeeCopy.links) { EmptyView() }
            if Self.showsTrends() {
                section(WhoCanSeeCopy.exploreTitle,
                        WhoCanSeeCopy.explore(isPrivateAccount: isPrivate, counts: trends.available ? trends.isOn : nil),
                        notes: [trends.note], failure: trends.failure) {
                    SettingsToggle(title: AnonymousTrendsModel.title, icon: AnonymousTrendsModel.icon,
                                   isOn: Binding(get: { trends.isOn }, set: { on in Task { await trends.set(on) } }))
                        .disabled(!trends.available || trends.saving)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(WhoCanSeeCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showNightsOn) { NightsYoureOnView() }
        .task {
            if !privacy.available { await privacy.load() }
        }
        // It landed just now: the switch says so.
        .onChange(of: followRule.isWaiting) { _, waiting in if !waiting { Task { await privacy.load() } } }
        .task { await findable.load() }
        .task { if Self.showsTrends() { await trends.load() } }
        .task { if OverlapUI.showsAutoLinkSetting() { await autoLink.load() } }
        .sheet(isPresented: $showRequests, onDismiss: { Task { await privacy.load() } }) {
            FollowRequestsView(isPresented: $showRequests)
        }
        .sheet(isPresented: $showBlocked) { BlockedUsersView(isPresented: $showBlocked) }
        .sheet(isPresented: $showHidden) { HiddenPeopleView(everyone: everyone, isPresented: $showHidden) }
    }

    /// The answer, then what changes it.
    private func section<Controls: View>(_ title: String, _ answer: String, notes: [String?] = [],
                                         failure: String? = nil,
                                         @ViewBuilder controls: () -> Controls) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Theme.spaceXS) {
                Text(answer).foregroundColor(Theme.textSecondary)
                ForEach(notes.compactMap { $0 }, id: \.self) { Text($0).foregroundColor(Theme.textSecondary) }
                if let failure { Text(failure).foregroundColor(Theme.accent) }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            controls()
        } header: {
            Text(title).foregroundColor(Theme.textSecondary)
        }
        .listRowBackground(Theme.surface)
    }

    private func row(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { SettingsNavLabel(title: title, icon: icon) }
    }
}

/// A Settings switch. At the accessibility sizes it goes under its title, which then has the whole row.
struct SettingsToggle: View {
    let title: String
    let icon: String
    @Binding var isOn: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if SettingsView.toggleStacks(at: typeSize) {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    SettingsRowLabel(title: title, icon: icon)
                        .accessibilityHidden(true)
                    Toggle(title, isOn: $isOn)
                        .labelsHidden()
                }
            } else {
                Toggle(isOn: $isOn) { SettingsRowLabel(title: title, icon: icon) }
            }
        }
        .tint(Theme.accent)
    }
}

/// Follow requests, with how many are waiting.
private struct FollowRequestsLabel: View {
    let waiting: Int

    var body: some View {
        HStack {
            SettingsRowLabel(title: "Follow requests", icon: "person.badge.plus")
            Spacer(minLength: Theme.spaceSM)
            WaitingCount(count: waiting)
            SettingsChevron()
        }
    }
}

/// How many follow requests wait on you, on the rows that lead to them. Nothing at none.
struct WaitingCount: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(Theme.caption).fontWeight(.semibold)
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, Theme.spaceSM).padding(.vertical, 3)
                .background(Theme.accent).clipShape(Capsule())
        }
    }
}

// MARK: - Nights you're on

/// A friend's night with you on it.
struct NightYoureOn: Identifiable, Equatable {
    let id: String
    /// Nil when you can't open it: its owner's account is private and you don't follow them.
    let title: String?
    let date: String?
    /// First name, or username.
    let owner: String?
}

/// Every night someone else put you on, with Leave: the only way off one you can't open.
struct NightsYoureOnView: View {
    var fetch: () async throws -> [NightYoureOn] = { try await SupabaseAPI.shared.fetchNightsYoureOn() }
    @State private var nights: [NightYoureOn]?
    @State private var failed = false
    @State private var leaving = ""
    @State private var confirmLeave = false

    var body: some View {
        List {
            if let nights, !nights.isEmpty {
                Section {
                    ForEach(nights) { row($0) }
                }
                .listRowBackground(Theme.surface)
            } else {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    if nights != nil {
                        Text(OnFriendsNight.empty).foregroundColor(Theme.textSecondary)
                    } else if failed {
                        Text(OnFriendsNight.failed).foregroundColor(Theme.textSecondary)
                        TextLinkButton(title: "Try again") { Task { await load() } }
                    } else {
                        LineLoader().frame(maxWidth: .infinity)
                    }
                }
                .font(Theme.body)
                .fixedSize(horizontal: false, vertical: true)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(OnFriendsNight.listTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .leaveNight(leaving, isPresented: $confirmLeave) { [leaving] in
            withAnimation(Facelift.Motion.quick) { nights?.removeAll { $0.id == leaving } }
        }
    }

    private func row(_ night: NightYoureOn) -> some View {
        let title = night.title ?? OnFriendsNight.unseen
        return HStack(spacing: Theme.spaceMD) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                let detail = OnFriendsNight.detail(owner: night.owner, date: night.date.map { formatDateLabel($0) })
                if !detail.isEmpty {
                    Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Theme.spaceSM)
            Button {
                leaving = night.id
                confirmLeave = true
            } label: {
                Text("Leave")
                    .font(Theme.caption).fontWeight(.semibold)
                    .foregroundColor(Theme.accent)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Theme.accentWash)
                    .clipShape(Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Leave \(title)")
        }
    }

    private func load() async {
        failed = false
        do {
            nights = try await fetch()
        } catch {
            guard !Task.isCancelled else { return }
            failed = nights == nil
        }
    }
}

// MARK: - Screenshots

#if DEBUG
/// Made-up people and nights, no network. Each also with `-dark`.
/// - `who-can-see`, `who-can-see-private`: the Settings page, on an account anyone can follow and a private one.
/// - `nights-youre-on`: the list with Leave, one of them a night you can't open.
/// - `night-audience`: your night's page with the line on it. (`log-empty` has it before any stop.)
struct WhoCanSeeShotScreen: View {
    static let screens: Set<String> = {
        let base = ["who-can-see", "who-can-see-private", "nights-youre-on", "night-audience"]
        return Set(base + base.map { $0 + "-dark" })
    }()
    let name: String
    @StateObject private var model = AppModel()
    @StateObject private var privacy = AccountPrivacyModel()
    @State private var ready = false

    private var base: String { name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if ready { screen }
        }
        .preferredColorScheme(name.hasSuffix("-dark") ? .dark : .light)
        .onAppear {
            let isPrivate = base == "who-can-see-private"
            privacy.fetch = { isPrivate }
            privacy.save = { $0 }
            privacy.fetchIncomingCount = { isPrivate ? 2 : 0 }
            MyAccountPrivacy.shared.fixed = isPrivate
            model.db = NightPageShots.database
            OwnNightVisibility.shared.setForTesting([NightPageShots.crawlId: false])
            ready = true
        }
    }

    @ViewBuilder private var screen: some View {
        switch base {
        case "nights-youre-on":
            NavigationStack {
                NightsYoureOnView(fetch: {
                    [NightYoureOn(id: "a", title: "WV Holiday Bar Crawl", date: "2026-12-19", owner: "Sam"),
                     NightYoureOn(id: "b", title: nil, date: nil, owner: "Jo"),
                     NightYoureOn(id: "c", title: "Late set at Smalls", date: "2026-12-05", owner: "Ava")]
                })
            }
        case "night-audience":
            NightRecapView(eveningId: NightPageShots.crawlId, model: model, isPresented: .constant(true),
                           fixture: NightPageShots.screen("night-page-sky").fixture)
        default:
            NavigationStack {
                WhoCanSeeView(privacy: privacy, trends: Self.trends, autoLink: AutoLinkNightsModel(),
                              findable: Self.findable)
            }
        }
    }

    /// The switch on, never the server.
    private static var findable: FindableByNumberModel {
        let model = FindableByNumberModel(saver: FindableByNumberSaver(
            defaults: UserDefaults(suiteName: "lore.shot.findable") ?? .standard, userId: { "shot" }))
        model.fetch = { true }
        model.save = { $0 }
        return model
    }

    private static var trends: AnonymousTrendsModel {
        let trends = AnonymousTrendsModel()
        trends.fetch = { true }
        trends.save = { $0 }
        return trends
    }
}
#endif
