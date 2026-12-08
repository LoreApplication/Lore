import SwiftUI

/// An invite on its way out: who it's for (nil means "pick in Messages") and how it leaves.
private struct InviteDraft: Identifiable {
    let id = UUID()
    let contact: DeviceContact?
    let message: String
    let viaMessages: Bool
}

/// A line shown under the invite row it belongs to, so it appears where the tap was.
private struct InviteNote {
    let rowId: String
    let text: String
    let blocking: Bool
}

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

    // Invites
    @State private var invitable: [DeviceContact] = []
    @State private var invited: Set<String> = []
    @State private var inviteCode: String? = SupabaseAPI.shared.myInviteCode
    @State private var inviteDraft: InviteDraft?
    @State private var inviteBusy: String?
    @State private var inviteNote: InviteNote?
    /// Whether this device can text. Checked on appear; false means the share sheet stands in.
    @State private var canText = true

    /// Row id for the invite that isn't tied to a contact.
    private static let anyoneRow = "anyone"

    var body: some View {
        ScrollView {
            // Lazy, because the invite list can run to a whole address book.
            LazyVStack(alignment: .leading, spacing: 0) {
                // Search box
                ZStack(alignment: .trailing) {
                    AppTextField(placeholder: invitable.isEmpty ? "Search by username…"
                                                               : "Search a username or contact…",
                                 text: $query)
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

                // Anyone who isn't on Lore yet; typing narrows the contacts here too
                inviteSection
            }
        }
        .background(Theme.paper)
        .onAppear {
            canText = MessageComposer.canSendText
            contactState = ContactSync.permissionStatus()
            if contactState == .granted { Task { await syncContacts() } }
        }
        .task {
            if inviteCode == nil { inviteCode = await SupabaseAPI.shared.fetchMyInviteCode() }
        }
        .sheet(item: $inviteDraft) { draft in
            if draft.viaMessages {
                MessageComposer(recipients: draft.contact.map { [$0.phone] } ?? [],
                                message: draft.message) { outcome in
                    inviteDraft = nil
                    finishInvite(draft, outcome)
                }
                .ignoresSafeArea()
            } else {
                ShareSheet(items: [draft.message])
            }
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
                Text("Find friends already on Lore from your contacts, and invite the ones who aren't.")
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
                emptyState(icon: "sparkles", text: "None of your contacts are on Lore yet. Invite a few below.")
            } else {
                ForEach(suggested) { user in row(user) }
            }
        }
    }

    // MARK: Invite section

    /// Contacts who aren't on Lore, narrowed by whatever is in the search box.
    private var filteredInvitable: [DeviceContact] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return invitable }
        return invitable.filter { $0.name.localizedCaseInsensitiveContains(q) }
    }

    @ViewBuilder
    private var inviteSection: some View {
        HStack(spacing: 6) {
            Image(systemName: "envelope.fill").font(.system(size: 12)).foregroundColor(Theme.rose)
            Text("INVITE TO LORE")
                .font(.system(size: 11, weight: .bold)).foregroundColor(Theme.muted)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 4)

        // Works with or without contact access: recipients are picked in Messages.
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { invite(nil) }) {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold)).foregroundColor(Theme.rose)
                        .frame(width: 38, height: 38)
                        .background(Theme.blush).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(canText ? "Text an invite" : "Share your invite")
                            .font(.system(size: 14.5, weight: .semibold)).foregroundColor(Theme.ink)
                        if let code = inviteCode {
                            Text("Invite code \(code)")
                                .font(.system(size: 12)).foregroundColor(Theme.muted)
                        }
                    }
                    Spacer()
                    if inviteBusy == Self.anyoneRow { ProgressView().scaleEffect(0.6) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            noteLine(for: Self.anyoneRow)
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)

        ForEach(filteredInvitable) { contact in contactRow(contact) }
    }

    @ViewBuilder
    private func contactRow(_ contact: DeviceContact) -> some View {
        let done = invited.contains(contact.id)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                // Not a Lore avatar: this person isn't on Lore yet.
                Text(String(contact.name.first(where: { $0.isLetter }) ?? "#").uppercased())
                    .font(.system(size: 38 * 0.4, weight: .bold, design: .serif))
                    .foregroundColor(Theme.rose)
                    .frame(width: 38, height: 38)
                    .background(Theme.blush).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.name)
                        .font(.system(size: 14.5, weight: .semibold)).foregroundColor(Theme.ink)
                    if contact.name != contact.phone {
                        Text(contact.phone)
                            .font(.system(size: 12)).foregroundColor(Theme.muted)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if inviteBusy == contact.id {
                    ProgressView().scaleEffect(0.6)
                } else {
                    Button(action: { invite(contact) }) {
                        Text(done ? "Invited" : "Invite")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(done ? Theme.muted : Theme.rose)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(done ? Theme.line : Theme.blush)
                            .clipShape(Capsule())
                            .fixedSize()
                    }
                }
            }
            noteLine(for: contact.id)
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .overlay(Rectangle().fill(Theme.line).frame(height: 1), alignment: .bottom)
    }

    @ViewBuilder
    private func noteLine(for rowId: String) -> some View {
        if let note = inviteNote, note.rowId == rowId {
            Text(note.text)
                .font(.system(size: 12.5))
                .foregroundColor(note.blocking ? Theme.rose : Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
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
        let contacts = await ContactSync.fetchContacts()
        let phones = ContactSync.normalizedPhones(of: contacts)
        do {
            let matches = try await SupabaseAPI.shared.matchContacts(phones: phones)
            suggested = matches
            // Listed only once matching is back, so a friend who's already here
            // never flashes up as someone to invite. Your own card is left out too.
            var onLore = matches.compactMap { $0.phone }
            if let mine = (try? await SupabaseAPI.shared.fetchMyProfile())?.phone { onLore.append(mine) }
            invitable = ContactSync.contacts(contacts, notMatching: onLore)
            following = (try? await SupabaseAPI.shared.followingAmong(matches.map { $0.id })) ?? []
        } catch let e {
            error = e.localizedDescription
            invitable = contacts   // matching failed, but inviting still works
        }
        syncing = false
    }

    /// Opens an invite addressed to one contact, or to nobody yet when `contact` is nil.
    /// Nothing is sent from here: the person sends it themselves from Messages.
    private func invite(_ contact: DeviceContact?) {
        // A second tap before the sheet is up would swap the draft and re-present it.
        guard inviteBusy == nil, inviteDraft == nil else { return }
        let rowId = contact?.id ?? Self.anyoneRow
        inviteNote = nil
        Task {
            if inviteCode == nil {
                inviteBusy = rowId
                inviteCode = await SupabaseAPI.shared.fetchMyInviteCode()
                inviteBusy = nil
            }
            // Signup needs the code, so an invite without one would be a dead end.
            guard let code = inviteCode else {
                inviteNote = InviteNote(rowId: rowId, text: "Couldn't load your invite code. Try again.",
                                        blocking: true)
                return
            }
            inviteDraft = InviteDraft(contact: contact, message: Invite.message(code: code),
                                      viaMessages: canText)
        }
    }

    private func finishInvite(_ draft: InviteDraft, _ outcome: MessageComposer.Outcome) {
        let rowId = draft.contact?.id ?? Self.anyoneRow
        switch outcome {
        case .sent:
            if let contact = draft.contact {
                invited.insert(contact.id)   // the pill turning to "Invited" is the confirmation
            } else {
                inviteNote = InviteNote(rowId: rowId, text: "Invite sent.", blocking: false)
            }
        case .failed:
            inviteNote = InviteNote(rowId: rowId, text: "Couldn't send the text. Try again.",
                                    blocking: true)
        case .cancelled:
            break
        }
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
