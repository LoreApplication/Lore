import SwiftUI
import LoreCore

// "You and Ben both go out with Jake and Sam" on someone else's profile (mockups 6A and 6B):
// one line under the bio, above Follow, with two small faces. Hidden when there's nobody in
// common, while it loads, and if it couldn't load. A tap opens a sheet listing them; a tap on a
// name opens that profile (pushed in a profile sheet, with its breadcrumb). The "Mutual" tag in
// the circle list stays as it is. Words and filtering: `ProfileMutualsCopy` and `mutualsShown`
// in LoreCore.

/// The people you and this profile's person both go out with. A failed call (no connection, the
/// function not on the server yet) is nobody: never an error on screen.
@MainActor
final class MutualsModel: ObservableObject {
    @Published private(set) var mutuals: ProfileMutuals = .empty

    private let fetch: (String) async throws -> ProfileMutuals?
    private var isFixture = false

    init(fetch: @escaping (String) async throws -> ProfileMutuals? = {
        try await SupabaseAPI.shared.fetchProfileMutuals(userId: $0, limit: ProfileMutualsCopy.fetchLimit)
    }) {
        self.fetch = fetch
    }

    var people: [MutualPerson] { mutuals.people }

    /// Screenshot screens: these people, and nothing loads.
    func useFixture(_ people: [MutualPerson], owner: String) {
        isFixture = true
        mutuals = ProfileMutuals(userId: owner, people: people, total: people.count).shown(me: nil, owner: owner)
    }

    /// The people you and `owner` both go out with. Nobody on your own page or signed out.
    func load(me: String?, owner: String) async {
        guard !isFixture else { return }
        guard let me, me.lowercased() != owner.lowercased() else {
            mutuals = .empty
            return
        }
        let result: ProfileMutuals?
        // Coming back offline keeps the people who had loaded.
        do { result = try await fetch(owner) } catch { return }
        guard !Task.isCancelled else { return }
        mutuals = (result ?? .empty).shown(me: me, owner: owner)
    }
}

/// The line itself. Nothing at all when nobody is in common. `FriendHeaderTop` owns and loads
/// the model, so the load runs even while the line draws nothing.
struct ProfileMutualsLine: View {
    @ObservedObject var model: MutualsModel
    let friendFirstName: String
    @Binding var showList: Bool

    /// A name tapped in the sheet: opened once the sheet has closed.
    @State private var pending: FriendRef?
    /// A name tapped where nobody above pushes profiles (outside a profile sheet).
    @State private var shownProfile: FriendRef?
    @Environment(\.openFriendProfile) private var openProfile
    @Environment(\.nightScoresVisible) private var showScores

    var body: some View {
        if let parts = ProfileMutualsCopy.line(friendFirstName: friendFirstName, mutuals: model.mutuals) {
            Button { showList = true } label: { row(parts) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(parts.map(\.text).joined())
                .accessibilityHint("Shows who you both go out with")
                .accessibilityAddTraits(.isButton)
                .sheet(isPresented: $showList, onDismiss: openPending) {
                    MutualsSheet(friendFirstName: friendFirstName, mutuals: model.mutuals) { person in
                        pending = FriendRef(person)
                        showList = false
                    }
                }
                .sheet(item: $shownProfile) { ref in
                    FriendProfileSheet(root: ref)
                        .environment(\.nightScoresVisible, showScores)
                }
        }
    }

    private func openPending() {
        guard let ref = pending else { return }
        pending = nil
        if let openProfile { openProfile(ref) } else { shownProfile = ref }
    }

    /// The words, with the names in bold in the text color and the rest in grey.
    static func lineText(_ parts: [MutualsLinePart]) -> Text {
        var line = Text(verbatim: "")
        for part in parts {
            let piece: Text = part.isName
                ? Text(verbatim: part.text).fontWeight(.semibold).foregroundColor(Theme.text)
                : Text(verbatim: part.text).foregroundColor(Theme.textSecondary)
            line = line + piece
        }
        return line
    }

    private func row(_ parts: [MutualsLinePart]) -> some View {
        HStack(spacing: Theme.spaceSM) {
            MutualFaces(people: Array(model.people.prefix(ProfileMutualsCopy.namedLimit)))
            Self.lineText(parts)
                .font(Theme.meta)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: Theme.minTarget)
        .contentShape(Rectangle())
    }
}

/// Two small faces, the second tucked under the first's edge.
struct MutualFaces: View {
    let people: [MutualPerson]
    var size: CGFloat = 24

    var body: some View {
        HStack(spacing: -size / 3) {
            ForEach(people) { person in
                AvatarView(url: person.avatarUrl, initial: person.initial, size: size,
                           bg: personFaceColor("u:" + person.userId.lowercased()))
                    .overlay(Circle().stroke(Theme.background, lineWidth: 2))
            }
        }
        .accessibilityHidden(true)
    }
}

/// 6B: who you both go out with. Each row opens that person's profile.
struct MutualsSheet: View {
    let friendFirstName: String
    let mutuals: ProfileMutuals
    let onOpen: (MutualPerson) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(ProfileMutualsCopy.sheetTitle(friendFirstName: friendFirstName))
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, Theme.spaceSM)
                ForEach(mutuals.people) { person in
                    Button { onOpen(person) } label: { personRow(person) }
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(person.shownName)
                        .accessibilityHint("Opens their profile")
                        .accessibilityAddTraits(.isButton)
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
                if let more = ProfileMutualsCopy.moreLine(mutuals) {
                    Text(more)
                        .font(Theme.meta).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.spaceMD)
                }
                Text(ProfileMutualsCopy.sheetFootnote)
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Theme.spaceMD)
            }
            .padding(.horizontal, Theme.pageEdge).padding(.top, Theme.spaceXL).padding(.bottom, Theme.spaceXL)
        }
        .background(Theme.surface.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func personRow(_ person: MutualPerson) -> some View {
        HStack(spacing: Theme.spaceMD) {
            AvatarView(url: person.avatarUrl, initial: person.initial, size: 44,
                       bg: personFaceColor("u:" + person.userId.lowercased()))
            VStack(alignment: .leading, spacing: 2) {
                Text(person.shownName)
                    .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ProfileMutualsCopy.rowSubtitle(friendFirstName: friendFirstName))
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Theme.spaceSM)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }
}

extension FriendRef {
    /// Someone you both go out with, to open their profile.
    init(_ person: MutualPerson) {
        self.init(id: person.userId, username: person.username, displayName: person.displayName,
                  avatarURL: person.avatarUrl)
    }
}
