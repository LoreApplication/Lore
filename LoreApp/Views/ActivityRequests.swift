import SwiftUI
import LoreCore

/// Follow requests at the top of Activity, answered right there: Accept or Decline on each row,
/// no sheet to open first. More than `shown` waiting: the rest are one tap away ("See all").
struct ActivityRequestsSection: View {
    /// Screenshots: draw what's given without loading.
    var loads = true
    var preview: [FollowRequest]? = nil
    /// Goes up on a pull to refresh, to load again.
    var reloads = 0
    /// The screen already says it couldn't load, with its own Try again.
    var hidesFailure = false
    /// Tests pass their own.
    var fetch: () async throws -> [FollowRequest] = { try await SupabaseAPI.shared.fetchFollowRequests().incoming }
    let onSeeAll: () -> Void

    static let loadFailedMessage = "Couldn't load your follow requests."

    static let shown = 3

    /// The requests drawn inline: the newest few.
    static func visible(_ incoming: [FollowRequest]) -> [FollowRequest] { Array(incoming.prefix(shown)) }

    /// "See all 5" when some are hidden, else nil.
    static func seeAllTitle(_ count: Int) -> String? { count > shown ? "See all \(count)" : nil }

    @State private var incoming: [FollowRequest] = []
    @State private var busy: Set<String> = []
    @State private var failure: String?
    /// The last load didn't get an answer.
    @State private var loadFailed = false
    /// Loads of the list, and answers on their way: an older load never brings a request back.
    @State private var freshLoads = FreshLoads()

    var body: some View {
        let requests = preview ?? incoming
        if !requests.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    // The facelift: a mono section label, the requests on a dark card.
                    FaceliftSectionLabel(title: "Follow requests")
                    Spacer()
                    if let title = Self.seeAllTitle(requests.count) {
                        Button(action: { FaceliftHaptics.play(.open); onSeeAll() }) {
                            Text(title)
                                .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                                .minTapTarget(alignment: .trailing)
                        }
                        .buttonStyle(.plain)
                    }
                }
                // The same height with and without "See all".
                .frame(minHeight: 44)
                if let failure {
                    Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.visible(requests)) { request in
                        FollowRequestRow(request: request, actions: HStack(spacing: Theme.spaceSM) {
                            RequestPill(title: "Accept", filled: true, disabled: busy.contains(request.id)) {
                                answer(request) { try await SupabaseAPI.shared.acceptFollowRequest(from: request.id) }
                            }
                            RequestPill(title: "Decline", disabled: busy.contains(request.id)) {
                                answer(request) { try await SupabaseAPI.shared.declineFollowRequest(from: request.id) }
                            }
                        })
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .faceliftCard(radius: Facelift.Radius.card)
                .padding(.horizontal, -8)
            }
            .padding(.horizontal, 24).padding(.top, 4)
        } else if loadFailed && !hidesFailure {
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.loadFailedMessage)
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextLinkButton(title: "Try again") { Task { await load() } }
                    .accessibilityIdentifier("activity.requests.retry")
            }
            .padding(.horizontal, 24).padding(.top, 4)
        }
        Color.clear.frame(height: 0)
            .task(id: reloads) { if loads && preview == nil { await load() } }
            .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followRequestsChanged)) { _ in
                guard loads, preview == nil else { return }
                Task { await load() }
            }
            .failureHaptic(failure)
    }

    @MainActor
    private func load() async {
        // A failed refresh keeps what's on screen. With nothing there, it says so.
        while true {
            let ticket = freshLoads.startLoad()
            guard let fresh = try? await fetch() else {
                if !Task.isCancelled { loadFailed = true }
                return
            }
            loadFailed = false
            let answer = freshLoads.answer(ticket)
            if answer == .askAgain { continue }
            // Dropped: a newer load is on screen, or an answer is out and loads the list when it ends.
            if answer == .apply { arriveCalmly { incoming = fresh } }
            return
        }
    }

    private func answer(_ request: FollowRequest, _ work: @escaping () async throws -> Void) {
        let key = request.id
        guard !busy.contains(key) else { return }
        busy.insert(key)
        failure = nil
        freshLoads.beginChange()
        Task { @MainActor in
            do {
                try await work()
                incoming.removeAll { $0.id == key }
            } catch {
                failure = followFailureMessage(error)
            }
            busy.remove(key)
            if freshLoads.endChange() { await load() }
        }
    }
}
