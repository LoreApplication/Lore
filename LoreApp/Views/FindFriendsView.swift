import SwiftUI

struct FindFriendsView: View {
    @State private var query = ""
    @State private var results: [SBProfile] = []
    @State private var suggested: [SBProfile] = []
    @State private var following: Set<String> = []
    @State private var loading = false
    @State private var contactState: ContactPermission = .notDetermined
    @State private var syncing = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Search box
                ZStack(alignment: .trailing) {
                    AppTextField(placeholder: "Search by username…", text: $query)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .onChange(of: query) { _, q in runSearch(q) }
                    if loading { ProgressView().scaleEffect(0.7).padding(.trailing, 10) }
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 12)

                if let error = error {
                    Text(error).font(.system(size: 12.5)).foregroundColor(Theme.rose)
                        .padding(.horizontal, 16).padding(.bottom, 8)
                }

                // Following someone is when a notification starts to mean something.
                if !following.isEmpty {
                    NotificationPrompt(dismissible: false)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }

                // Search results take over when typing
                if !query.isEmpty {
                    if results.isEmpty && !loading {
                        emptyState(icon: "person.slash", text: "No users found for \"\(query)\"")
                    } else {
                        ForEach(results) { user in row(user) }
                    }
                } else {
                    // Suggested-from-contacts section
                    contactsSection
                }
            }
        }
        .background(Theme.paper)
        .onAppear {
            contactState = ContactSync.permissionStatus()
            if contactState == .granted { Task { await syncContacts() } }
        }
    }

    // MARK: Contacts section

    @ViewBuilder
    private var contactsSection: some View {
        HStack(spacing: 6) {
            Image(systemName: "person.2.fill").font(.system(size: 12)).foregroundColor(Theme.rose)
            Text("SUGGESTED FROM CONTACTS")
                .font(.system(size: 11, weight: .bold)).foregroundColor(Theme.muted)
            Spacer()
            if syncing { ProgressView().scaleEffect(0.6) }
        }
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)

        switch contactState {
        case .notDetermined:
            VStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.system(size: 30)).foregroundColor(Theme.line)
                Text("Find friends already on Lore from your contacts.")
                    .font(.system(size: 13.5)).foregroundColor(Theme.muted)
                    .multilineTextAlignment(.center)
                Button(action: { Task { await requestAndSync() } }) {
                    Text("Sync contacts")
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Theme.rose).cornerRadius(22)
                }
                Text("Your contacts are matched privately and never posted.")
                    .font(.system(size: 10.5)).foregroundColor(Theme.muted)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 24)

        case .denied:
            VStack(spacing: 8) {
                Image(systemName: "person.crop.circle.badge.xmark")
                    .font(.system(size: 26)).foregroundColor(Theme.line)
                Text("Contact access is off. Enable it in Settings → Lore → Contacts to find friends.")
                    .font(.system(size: 13)).foregroundColor(Theme.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, 24)

        case .granted:
            if suggested.isEmpty && !syncing {
                emptyState(icon: "sparkles", text: "No contacts on Lore yet — invite a friend!")
            } else {
                ForEach(suggested) { user in row(user) }
            }
        }
    }

    // MARK: Row

    @ViewBuilder
    private func row(_ user: SBProfile) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: user.avatarUrl,
                       initial: String(user.username.prefix(1)).uppercased(),
                       size: 38, bg: Theme.wine)
            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName?.isEmpty == false ? user.displayName! : user.username)
                    .font(.system(size: 14.5, weight: .semibold)).foregroundColor(Theme.ink)
                Text("@\(user.username)").font(.system(size: 12)).foregroundColor(Theme.muted)
            }
            Spacer()
            let isF = following.contains(user.id)
            Button(action: { toggleFollow(user) }) {
                Text(isF ? "Following" : "Follow")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(isF ? Theme.muted : .white)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(isF ? Theme.line : Theme.rose)
                    .cornerRadius(20)
            }
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 26)).foregroundColor(Theme.line)
            Text(text).font(.system(size: 13.5)).foregroundColor(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 24)
    }

    // MARK: Actions

    private func requestAndSync() async {
        let granted = await ContactSync.requestAccess()
        contactState = granted ? .granted : .denied
        if granted { await syncContacts() }
    }

    private func syncContacts() async {
        syncing = true; error = nil
        let phones = await ContactSync.fetchNormalizedPhones()
        do {
            let matches = try await SupabaseAPI.shared.matchContacts(phones: phones)
            suggested = matches
            following = (try? await SupabaseAPI.shared.followingAmong(matches.map { $0.id })) ?? []
        } catch let e {
            error = e.localizedDescription
        }
        syncing = false
    }

    private func runSearch(_ q: String) {
        searchTask?.cancel()
        let trimmed = q.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { results = []; loading = false; return }
        loading = true; error = nil
        searchTask = Task {
            do {
                let r = try await SupabaseAPI.shared.searchUsers(trimmed)
                if !Task.isCancelled {
                    results = r
                    let f = (try? await SupabaseAPI.shared.followingAmong(r.map { $0.id })) ?? []
                    following.formUnion(f)
                    loading = false
                }
            } catch let e {
                if !Task.isCancelled { error = e.localizedDescription; loading = false }
            }
        }
    }

    private func toggleFollow(_ user: SBProfile) {
        Task {
            do {
                if following.contains(user.id) {
                    try await SupabaseAPI.shared.unfollow(user.id)
                    following.remove(user.id)
                } else {
                    try await SupabaseAPI.shared.follow(user.id)
                    following.insert(user.id)
                }
            } catch let e { error = e.localizedDescription }
        }
    }
}
