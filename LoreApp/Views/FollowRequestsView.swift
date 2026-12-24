import Combine
import SwiftUI
import LoreCore

// The settings half of friend profiles, shown on your own Profile: the Private account
// switch, and the follow requests you've received and sent.

// MARK: - Model

@MainActor
final class AccountPrivacyModel: ObservableObject {
    @Published private(set) var isPrivate = false
    /// False until the server has answered with the setting.
    @Published private(set) var available = false
    @Published private(set) var saving = false
    /// Why the switch can't be used right now. The person can carry on without it.
    @Published private(set) var note: String?
    /// A change that didn't go through.
    @Published private(set) var failure: String?
    /// People waiting on an answer from the signed-in user.
    @Published private(set) var incomingCount = 0

    /// Where the setting and the waiting requests are read and written. Tests swap these.
    var fetch: () async throws -> Bool? = { try await SupabaseAPI.shared.fetchAccountPrivate() }
    var save: (Bool) async throws -> Bool = { try await SupabaseAPI.shared.setAccountPrivate($0) }
    var fetchIncomingCount: () async throws -> Int = {
        try await SupabaseAPI.shared.fetchFollowRequests().incoming.count
    }

    private var requestsWatch: AnyCancellable?

    /// Counts the waiting requests again whenever they change, so the dots on your profile's gear and
    /// on the tab bar go once you've answered from Activity.
    func watchRequests() {
        guard requestsWatch == nil else { return }
        requestsWatch = NotificationCenter.default.publisher(for: SupabaseAPI.followRequestsChanged)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in await self?.refreshRequests() }
            }
    }

    static let loadFailed = "Couldn't load this setting. Open Profile again to retry."
    static let saveFailed = "Couldn't change your privacy setting. Try again."

    /// What the server last said the setting is. A save that fails puts the switch back to it.
    private var confirmed = false
    /// Goes up when a flip starts and when its saves end. A load that sees it change while its
    /// read was on its way may have read the server before the flip, so its answer is dropped
    /// instead of undoing the flip on screen.
    private var generation = 0

    /// What the Private account switch does, then what it doesn't. Shown under the switch on
    /// Profile and in Settings.
    var explanation: String {
        isPrivate
            ? "New followers need your OK before they see your nights. People who already follow you still can."
            : "Anyone on Lore can follow you and see your nights."
    }

    func load() async {
        let started = generation
        do {
            if let value = try await fetch() {
                // A flip made while this read was on its way, or still saving, wins.
                if started == generation && !saving {
                    isPrivate = value
                    confirmed = value
                }
                available = true
                note = nil
            } else {
                available = false
                note = Self.loadFailed
            }
        } catch {
            // A refresh that fails keeps a switch that already works, at the last known setting:
            // switching it off here would swallow the next tap.
            if !available { note = Self.loadFailed }
        }
        await refreshRequests()
    }

    func refreshRequests() async {
        if let count = try? await fetchIncomingCount() {
            incomingCount = count
        }
    }

    /// Shows the new setting straight away. A flip made while a save is on its way isn't dropped:
    /// it shows at once and is sent when that save ends, so the server ends on the last flip.
    func set(_ on: Bool) async {
        guard available, on != isPrivate else { return }
        generation += 1
        isPrivate = on
        failure = nil
        guard !saving else { return }
        saving = true
        while isPrivate != confirmed {
            let wanted = isPrivate
            do {
                let ended = try await save(wanted)
                confirmed = ended
                // A newer flip made during this save stays on screen; the loop sends it next.
                if isPrivate == wanted { isPrivate = ended }
            } catch {
                isPrivate = confirmed
                if case .api(let message)? = error as? SupabaseAPI.Err {
                    failure = message
                } else {
                    failure = Self.saveFailed
                }
                break
            }
        }
        saving = false
        generation += 1
        // Going public accepts whoever was waiting, so the count drops with it.
        await refreshRequests()
    }
}

/// Keeps the dot on your planet right when a request is answered from Activity: Profile, which counts
/// them, may not be built then, and the dot stayed until you opened it.
struct FollowRequestRecount: ViewModifier {
    @Binding var count: Int
    /// Tests swap it.
    var fetch: () async throws -> Int = { try await SupabaseAPI.shared.fetchFollowRequests().incoming.count }

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followRequestsChanged)) { _ in
            guard count > 0 else { return }
            Task { @MainActor in
                if let waiting = try? await fetch() { count = waiting }
            }
        }
    }
}

// MARK: - Profile section

/// Two rows for your own Profile: follow requests, then the Private account switch.
struct AccountPrivacySection: View {
    @ObservedObject var privacy: AccountPrivacyModel
    @State private var showRequests = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: { showRequests = true }) {
                HStack(spacing: 9) {
                    ProfileRowIcon(name: "person.badge.plus")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Follow requests")
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                        Text(requestsLine)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    Spacer()
                    if privacy.incomingCount > 0 {
                        Text("\(privacy.incomingCount)")
                            .font(Theme.caption).fontWeight(.semibold)
                            .foregroundColor(Theme.onAccent)
                            .padding(.horizontal, Theme.spaceSM).padding(.vertical, 3)
                            .background(Theme.accent).clipShape(Capsule())
                            .accessibilityHidden(true)
                    }
                    Image(systemName: "chevron.right")
                        .font(Theme.caption).fontWeight(.semibold).foregroundColor(Theme.textSecondary)
                }
                .padding(Theme.spaceMD)
                .background(Theme.surface)
                .cornerRadius(Theme.radiusMD)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(get: { privacy.isPrivate },
                                     set: { on in Task { await privacy.set(on) } })) {
                    HStack(spacing: 9) {
                        ProfileRowIcon(name: "lock")
                        Text("Private account")
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                    }
                }
                .tint(Theme.accent)
                // Not while saving: a flip then is queued (`AccountPrivacyModel.set`), not dropped.
                .disabled(!privacy.available)

                Text(privacy.note ?? privacy.explanation)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let failure = privacy.failure {
                    Text(failure)
                        .font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Theme.spaceMD)
            .background(Theme.surface)
            .cornerRadius(Theme.radiusMD)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusMD).stroke(Theme.border, lineWidth: 1))
        }
        .sheet(isPresented: $showRequests, onDismiss: {
            Task { await privacy.refreshRequests() }
        }) {
            FollowRequestsView(isPresented: $showRequests)
        }
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followRequestsChanged)) { _ in
            Task { await privacy.refreshRequests() }
        }
    }

    private var requestsLine: String {
        switch privacy.incomingCount {
        case 0: return "People asking to follow you, and requests you've sent"
        case 1: return "1 person is waiting on you"
        default: return "\(privacy.incomingCount) people are waiting on you"
        }
    }
}

// MARK: - Requests sheet

/// Report and Block for the person behind a request.
func requestModerationTarget(_ request: FollowRequest) -> ReportTarget {
    .user(id: request.id, name: request.profile.username)
}

/// Requests sent to you (accept or decline) and requests you've sent (cancel).
struct FollowRequestsView: View {
    @Binding var isPresented: Bool

    @State private var requests = FollowRequests()
    @State private var loading = true
    @State private var loadFailed = false
    /// Rows with an answer on its way, so a second tap can't race the first.
    @State private var busy: Set<String> = []
    @State private var failure: String?
    /// Loads of the lists, and answers on their way: an older load never brings a request back.
    @State private var loads = FreshLoads()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if loading {
                        ScreenLoading(screen: .requests, padding: 50)
                    } else if loadFailed {
                        emptyState(text: "Couldn't load your requests.") { Task { await load() } }
                    } else if requests.incoming.isEmpty && requests.sent.isEmpty {
                        ScreenEmpty(screen: .requests)
                    } else {
                        if let failure {
                            Text(failure)
                                .font(Theme.caption).foregroundColor(Theme.accent)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, Theme.spaceMD)
                        }
                        if !requests.incoming.isEmpty {
                            overline("ASKING TO FOLLOW YOU")
                            ForEach(requests.incoming) { request in
                                row(request) {
                                    RequestPill(title: "Accept", filled: true,
                                                disabled: busy.contains(request.id)) { accept(request) }
                                    RequestPill(title: "Decline",
                                                disabled: busy.contains(request.id)) { decline(request) }
                                    // Report or block whoever is asking. A block drops the
                                    // request on the server too, so the row goes.
                                    ModerationMenu(target: requestModerationTarget(request), circled: false) {
                                        removeRequests(from: request.id)
                                    }
                                }
                            }
                        }
                        if !requests.sent.isEmpty {
                            overline("SENT BY YOU")
                            ForEach(requests.sent) { request in
                                row(request) {
                                    RequestPill(title: "Cancel",
                                                disabled: busy.contains(request.id)) { cancel(request) }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }
            .loaderFades(loading)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Follow requests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { isPresented = false }.foregroundColor(Theme.accent)
                }
            }
        }
        // Presented from here, not from a row: answering a request removes its row.
        .friendProfileHost()
        .task { await load() }
        // An answer given on someone's profile page changes these lists too.
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followRequestsChanged)) { _ in
            Task { await load() }
        }
        .failureHaptic(failure)
    }

    // MARK: Rows

    private func overline(_ text: String) -> some View {
        Text(text)
            .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            .padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceXS)
    }

    private func row<Actions: View>(_ request: FollowRequest,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        FollowRequestRow(request: request, actions: actions())
    }

    private func emptyState(text: String, retry: (() -> Void)? = nil) -> some View {
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: "person.badge.plus").font(Theme.display).foregroundColor(Theme.border)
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

    // MARK: Actions

    /// After a block: the server deletes requests either way between the two of you.
    private func removeRequests(from userId: String) {
        let key = userId.lowercased()
        requests.incoming.removeAll { $0.id.lowercased() == key }
        requests.sent.removeAll { $0.id.lowercased() == key }
    }

    @MainActor
    private func load() async {
        do {
            while true {
                let ticket = loads.startLoad()
                let fresh = try await SupabaseAPI.shared.fetchFollowRequests()
                let answer = loads.answer(ticket)
                if answer == .askAgain { continue }
                // A newer load is on screen, or an answer is out and loads the lists when it ends.
                guard answer == .apply else { return }
                requests = fresh
                break
            }
            loadFailed = false
        } catch {
            // A refresh that fails leaves the lists that are already on screen.
            if loading { loadFailed = true }
        }
        loading = false
    }

    private func accept(_ request: FollowRequest) {
        answer(request, incoming: true) {
            try await SupabaseAPI.shared.acceptFollowRequest(from: request.id)
        }
    }

    private func decline(_ request: FollowRequest) {
        answer(request, incoming: true) {
            try await SupabaseAPI.shared.declineFollowRequest(from: request.id)
        }
    }

    private func cancel(_ request: FollowRequest) {
        answer(request, incoming: false) {
            try await SupabaseAPI.shared.cancelFollowRequest(to: request.id)
        }
    }

    /// Runs one answer and takes the row off its list when it worked.
    private func answer(_ request: FollowRequest, incoming: Bool,
                        _ work: @escaping () async throws -> Void) {
        let key = request.id
        guard !busy.contains(key) else { return }
        busy.insert(key)
        failure = nil
        loads.beginChange()
        Task { @MainActor in
            do {
                try await work()
                if incoming {
                    requests.incoming.removeAll { $0.id == key }
                } else {
                    requests.sent.removeAll { $0.id == key }
                }
            } catch {
                failure = followFailureMessage(error)
            }
            busy.remove(key)
            if loads.endChange() { await load() }
        }
    }
}

/// One request: the person, then the answer pills.
///
/// Side by side when the name and @username fit on one line beside the pills. When they
/// don't (a long name, or a narrow phone), the pills move under the person so the name wraps
/// instead of being cut to "Alexandra M…". Always stacked at the accessibility sizes.
struct FollowRequestRow<Actions: View>: View {
    let request: FollowRequest
    let actions: Actions

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 44

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Theme.spaceMD) {
                        person(wraps: false)
                        Spacer(minLength: Theme.spaceSM)
                        pills
                    }
                    stacked
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Theme.spaceMD)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            person(wraps: true)
            pills
        }
    }

    private var pills: some View {
        HStack(spacing: Theme.spaceMD) { actions }
    }

    /// `wraps` false: one line each, used only when that already fits (ViewThatFits checks).
    private func person(wraps: Bool) -> some View {
        let user = request.profile
        let name = user.displayName?.isEmpty == false ? user.displayName! : user.username
        return ProfileLink(ref: FriendRef(user)) {
            HStack(spacing: Theme.spaceMD) {
                // Capped so the avatar doesn't crowd out the name at the largest sizes.
                AvatarView(url: user.avatarUrl,
                           initial: String(user.username.prefix(1)).uppercased(),
                           size: min(avatarSize, 56), bg: personFaceColor(user.id))
                VStack(alignment: .leading, spacing: 2) {
                    if wraps {
                        Text(name)
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        // "@alexmw · 12m" on one line when it fits, as in the other layout. When it
                        // doesn't, the handle wraps on its own and the time sits on its own line,
                        // so "· 2h" never trails a broken handle.
                        ViewThatFits(in: .horizontal) {
                            Text("@\(user.username) · \(timeAgo(request.createdAt))")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                .lineLimit(1)
                            VStack(alignment: .leading, spacing: 2) {
                                WrappingText("@\(user.username)")
                                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                                Text(timeAgo(request.createdAt))
                                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            }
                        }
                    } else {
                        Text(name)
                            .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                            .lineLimit(1)
                        Text("@\(user.username) · \(timeAgo(request.createdAt))")
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                .multilineTextAlignment(.leading)
            }
        }
    }
}
