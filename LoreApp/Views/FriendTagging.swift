import SwiftUI
import LoreCore

// Friend tags: real Lore accounts (people you follow) tagged on a night. The typed
// "Who with?" name stays as it is; tags are extra.

extension SBFriend {
    /// Display name when set, otherwise the username.
    var shownName: String {
        if let name = displayName, !name.isEmpty { return name }
        return username
    }
    var initial: String { String(username.prefix(1)).uppercased() }
}

// MARK: - Showing a night's tags

/// Server tags for a list of nights, fetched in their own request.
enum NightTagFetch {
    /// Not fetched yet, or the request failed: nights show their local tags.
    case idle
    case loaded([String: [NightTag]])
    /// PGRST205: night_tags doesn't exist yet (migration not applied). Nights
    /// still show their local tags, as with `idle`.
    case tableMissing

    static func load(nightIds: [String]) async -> NightTagFetch {
        do {
            let byNight = try await SupabaseAPI.shared.fetchNightTags(nightIds: nightIds)
            return .loaded(byNight)
        } catch SupabaseAPI.Err.missingTable(_) {
            return .tableMissing
        } catch {
            return .idle
        }
    }

    /// This answer, or `last` when it's no answer: offline, a reload took everyone's tags off nights
    /// that were showing them.
    func keeping(_ last: NightTagFetch) -> NightTagFetch {
        if case .idle = self { return last }
        return self
    }

    /// Who a night's tag row shows. A night whose id isn't a uuid only has
    /// local tags. A server-backed night shows the server's tags once they've
    /// loaded, plus local ones whose insert may still be in flight. Local tags
    /// always show, so a night tagged this session keeps its row even when
    /// the fetch failed or the table is missing.
    func friends(on nightId: String, local: [NightTag]) -> [SBFriend] {
        var tags = local
        if SupabaseAPI.isUUID(nightId), case .loaded(let byNight) = self {
            tags = (byNight[nightId] ?? []) + local
        }
        var seen = Set<String>()
        // A tag made earlier this session can outlive a block made since; the server's can't.
        return tags.map(\.friend).filter {
            !SupabaseAPI.shared.isBlocked($0.id) && seen.insert($0.id).inserted
        }
    }
}

/// The Lore accounts tagged on a night: avatar and @username each.
struct TaggedFriendsRow: View {
    let friends: [SBFriend]
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption {
                Text(caption).font(.caption).foregroundStyle(Color.secondary)
            }
            ChipFlow(spacing: 5) {
                ForEach(friends) { FriendChip(friend: $0) }
            }
        }
    }
}

/// A row of chips that flows onto more lines (`WrapHStack`). At the accessibility sizes the
/// chips go one per line instead, each offered the full width, so a long @username wraps
/// inside its chip rather than running off the edge or ending in "…".
struct ChipFlow<Content: View>: View {
    var spacing: CGFloat = 6
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: spacing) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            WrapHStack(spacing: spacing) { content() }
        }
    }
}

// MARK: - Picker

/// Searchable list of the accounts you follow, filtered as you type. With
/// `single`, tapping someone picks just them and closes the sheet.
struct FriendPicker: View {
    let title: String
    @Binding var selection: [SBFriend]
    var single = false

    @Environment(\.dismiss) private var dismiss
    @State private var friends: [SBFriend] = []
    @State private var query = ""
    @State private var loading = true
    @State private var loadFailed = false

    private var shown: [SBFriend] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return friends }
        return friends.filter {
            $0.username.localizedCaseInsensitiveContains(q)
                || ($0.displayName?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List(shown) { friend in
                Button { pick(friend) } label: {
                    FriendRow(friend: friend, selected: isSelected(friend))
                }
            }
            .listStyle(.plain)
            .overlay { ZStack { placeholder }.loaderFades(loading && friends.isEmpty) }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search people you follow")
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Text(single ? "Cancel" : "Done") }
                }
            }
        }
        .task { await load() }
    }

    @ViewBuilder private var placeholder: some View {
        if loading && friends.isEmpty {
            ScreenLoading(screen: .people)
        } else if loadFailed, friends.isEmpty {
            ContentUnavailableView {
                Label("Couldn't load who you follow", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Check your connection and try again.")
            } actions: {
                Button("Try again") { Task { await load() } }
                    .accessibilityIdentifier("tags.retry")
            }
        } else if friends.isEmpty {
            ContentUnavailableView("No one to tag yet", systemImage: "person.2",
                                   description: Text("Follow friends on Lore to tag them on your nights."))
        } else if shown.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private func load() async {
        loading = true
        do {
            friends = try await SupabaseAPI.shared.fetchTaggableFriends()
            loadFailed = false
        } catch {
            loadFailed = true
        }
        loading = false
    }

    private func isSelected(_ friend: SBFriend) -> Bool {
        selection.contains { $0.id == friend.id }
    }

    private func pick(_ friend: SBFriend) {
        if single {
            selection = [friend]
            dismiss()
        } else if let i = selection.firstIndex(where: { $0.id == friend.id }) {
            selection.remove(at: i)
        } else {
            selection.append(friend)
        }
    }
}

private struct FriendRow: View {
    let friend: SBFriend
    let selected: Bool
    /// Grows with the text, capped so the name keeps most of the row.
    @ScaledMetric(relativeTo: .body) private var avatarSize: CGFloat = 36

    var body: some View {
        HStack(spacing: 12) {
            FriendAvatar(friend: friend, size: min(avatarSize, 56))
            VStack(alignment: .leading, spacing: 1) {
                Text(friend.shownName).foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                WrappingText("@\(friend.username)").font(.footnote).foregroundStyle(Color.secondary)
            }
            Spacer()
            if selected {
                Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.tint)
            }
        }
        .contentShape(Rectangle())
    }
}

// MARK: - Pieces

/// A tagged friend: avatar and @username, with an optional remove button.
struct FriendChip: View {
    let friend: SBFriend
    var onRemove: (() -> Void)? = nil
    /// Sized to the footnote text beside it, so the avatar keeps pace with the @username.
    @ScaledMetric(relativeTo: .footnote) private var avatarSize: CGFloat = 20
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if onRemove == nil {
            // A read-only chip opens that friend's profile. One with a remove button is
            // being edited, so it stays a plain chip.
            ProfileLink(ref: FriendRef(friend)) { chip }
        } else {
            chip
        }
    }

    private var chip: some View {
        HStack(spacing: 5) {
            FriendAvatar(friend: friend, size: avatarSize)
            // Wraps at "_" and "." inside the chip when it doesn't fit; never "…".
            WrappingText("@\(friend.username)")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.primary)
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove @\(friend.username)")
            }
        }
        .padding(.leading, 3)
        .padding(.trailing, onRemove == nil ? 9 : 5)
        .padding(.vertical, 3)
        // A capsule on two lines of text would clip their corners, so a wrapped chip at the
        // accessibility sizes gets a rounded rectangle.
        .background(Color(uiColor: .secondarySystemBackground),
                     in: typeSize.isAccessibilitySize
                        ? AnyShape(RoundedRectangle(cornerRadius: Theme.radiusMD, style: .continuous))
                        : AnyShape(Capsule()))
    }
}

/// A friend's avatar, or their initial on their own colour.
struct FriendAvatar: View {
    let friend: SBFriend
    var size: CGFloat = 20

    var body: some View {
        AvatarView(url: friend.avatarUrl, initial: friend.initial, size: size,
                   bg: personFaceColor(friend.id))
    }
}
