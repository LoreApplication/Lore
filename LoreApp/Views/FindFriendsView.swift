import SwiftUI
import LoreCore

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

/// One person in Find friends: avatar and name (they open the profile), the follow pill, and the
/// "…" menu.
///
/// One line at normal text sizes. At accessibility sizes the pill and menu go under the person:
/// beside them the name had about 100pt left, and broke mid-word ("Alexa" / "ndra").
struct FindFriendRow<Menu: View>: View {
    let user: SBProfile
    let state: FollowState
    var busy = false
    let onFollow: () -> Void
    @ViewBuilder var menu: () -> Menu

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scaledAvatar: CGFloat = 38

    private var name: String { user.displayName?.isEmpty == false ? user.displayName! : user.username }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: Theme.spaceSM) {
                    ProfileLink(ref: FriendRef(user)) { largePerson }
                    HStack(spacing: Theme.spaceMD) {
                        FollowPill(state: state, busy: busy, action: onFollow)
                            .buttonStyle(MinTapTargetButtonStyle())
                        Spacer(minLength: 0)
                        menu()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(spacing: Theme.spaceMD) {
                    ProfileLink(ref: FriendRef(user)) {
                        HStack(spacing: Theme.spaceMD) {
                            avatar(38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.text)
                                Text("@\(user.username)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                            }
                        }
                    }
                    Spacer()
                    FollowPill(state: state, busy: busy, action: onFollow)
                    menu()
                }
            }
        }
        .padding(.vertical, Theme.spaceMD).padding(.horizontal, Theme.spaceLG)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    private func avatar(_ size: CGFloat) -> some View {
        AvatarView(url: user.avatarUrl, initial: String(user.username.prefix(1)).uppercased(),
                   size: size, bg: Theme.accent)
    }

    /// The first of these whose width holds the name's longest word: avatar beside the name,
    /// avatar above it, then above it in smaller text, for a very long word at the largest sizes.
    private var largePerson: some View {
        // Capped so the avatar doesn't crowd out the name at the largest sizes.
        let face = avatar(min(scaledAvatar, 56))
        let above = VStack(alignment: .leading, spacing: Theme.spaceSM) {
            face
            UnbrokenName(name: name, username: user.username)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Theme.spaceMD) {
                face
                UnbrokenName(name: name, username: user.username)
            }
            above
            above.dynamicTypeSize(...DynamicTypeSize.accessibility3)
            above.dynamicTypeSize(...DynamicTypeSize.accessibility1)
            above.dynamicTypeSize(...DynamicTypeSize.xLarge)
        }
        .multilineTextAlignment(.leading)
    }
}

/// A name over its @username, wrapping between words. Its ideal width is the name's longest word,
/// so a `ViewThatFits` around it passes over any width that would break one.
private struct UnbrokenName: View {
    let name: String
    let username: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ZStack(alignment: .topLeading) {
                ForEach(Array(TextBreaks.nameParts(name).enumerated()), id: \.offset) { _, part in
                    Text(part).fixedSize().frame(height: 0).hidden()
                }
                Text(name)
                    .foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .font(Theme.body.weight(.semibold))
            // Wraps after "_" and "." with no hyphen, like `WrappingText`. Twelve letters in a row
            // (not ten) stay together: they fit beside the avatar at the largest size.
            Text(verbatim: TextBreaks.wrappable("@\(username)", longRun: 12))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("@\(username)")
        }
        // Never wider than the space offered: a word longer than the screen even in the smallest
        // text breaks, rather than pushing the row off the screen. The ideal width is unchanged.
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
}

/// Gives a button whose label is shorter than 44pt a tap area of at least 44 x 44pt, from outside
/// the button.
struct MinTapTargetButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .minTapTarget(alignment: .leading)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct FindFriendsView: View {
    /// Starts contact sync on open, asking for access if it hasn't been asked yet
    /// ("Sync" on the empty feed). Otherwise the screen waits for "Sync contacts".
    var syncContactsOnAppear = false
    var contacts = ContactSource()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    /// Contacts couldn't be checked against Lore. Not the same as finding nobody.
    @State private var matchFailed = false
    @State private var query = ""
    @State private var results: [SBProfile] = []
    @State private var suggested: [SBProfile] = []
    @State private var following: Set<String> = []
    /// Private accounts asked but not answered yet. Their pill reads "Requested".
    @State private var requested: Set<String> = []
    @State private var loading = false
    @State private var contactState: ContactPermission = .notDetermined
    @State private var syncing = false
    @State private var error: String?
    @State private var searchTask: Task<Void, Never>? = nil
    /// Rows with a follow change on its way, so a second tap can't race the first.
    @State private var followBusy: Set<String> = []
    /// "Unfollow @name?", for a private account (or one whose privacy couldn't be checked).
    @State private var confirmUnfollow: UnfollowPrompt?
    /// Blocked accounts never show here. Unblocking is on Profile, under Blocked users.
    @ObservedObject private var blocks = BlockList.shared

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
                .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceMD).padding(.bottom, Theme.spaceMD)

                if let error = error {
                    Text(error).font(Theme.caption).foregroundColor(Theme.accent)
                        .padding(.horizontal, Theme.spaceLG).padding(.bottom, Theme.spaceSM)
                }

                // Following someone is when a notification starts to mean something.
                if !following.isEmpty {
                    NotificationPrompt(dismissible: false)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                }

                // Search results take over when typing
                if !query.isEmpty {
                    if Self.showsNoMatch(query: query, hasResults: !results.isEmpty, loading: loading,
                                         failed: error != nil) {
                        emptyState(icon: "person.slash", text: Self.noMatchText(query))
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
        .background(Theme.background)
        // This screen is always in a sheet, so it presents profiles itself.
        .friendProfileHost()
        .unfollowConfirmation($confirmUnfollow) { prompt in
            runFollow(prompt.userId) {
                try await SupabaseAPI.shared.unfollow(prompt.userId)
                return .none
            }
        }
        .onAppear {
            #if DEBUG
            // Screenshot runs show made-up people and never ask for or read contacts.
            if let demo = ScreenshotHarness.suggestedPeople {
                suggested = demo
                requested = Set(demo.dropFirst().prefix(1).map { $0.id })
                contactState = .granted
                return
            }
            #endif
            canText = MessageComposer.canSendText
            contactState = contacts.status()
            if contactState.canRead {
                Task { await syncContacts() }
            } else if syncContactsOnAppear && contactState == .notDetermined {
                Task { await requestAndSync() }
            }
        }
        // Back from iOS Settings, where contact access may have been turned on.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            #if DEBUG
            // The screenshot's made-up people stay; the phone's own contact access isn't read.
            if ScreenshotHarness.suggestedPeople != nil { return }
            #endif
            let now = contacts.status()
            guard now != contactState else { return }
            contactState = now
            if now.canRead { Task { await syncContacts() } }
        }
        .task {
            if inviteCode == nil { inviteCode = await SupabaseAPI.shared.fetchMyInviteCode() }
        }
        // A follow made on someone's profile page shows on their row here too.
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
            guard let change = followStateChange(note) else { return }
            setState(change.state, for: change.userId)
        }
        // Blocking from a row's menu takes that row away. The block also ended the follow.
        .onChange(of: blocks.ids) { _, _ in
            results.removeAll { blocks.contains($0.id) }
            suggested.removeAll { blocks.contains($0.id) }
            following = following.filter { !blocks.contains($0) }
            requested = requested.filter { !blocks.contains($0) }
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
            Image(systemName: "person.2.fill").font(Theme.caption).foregroundColor(Theme.accent)
            Text("SUGGESTED FROM CONTACTS")
                .font(Theme.caption).bold().foregroundColor(Theme.textSecondary)
            Spacer()
            if syncing { ProgressView().scaleEffect(0.6) }
        }
        .padding(.horizontal, Theme.spaceLG).padding(.top, Theme.spaceSM).padding(.bottom, Theme.spaceXS)

        switch contactState {
        case .notDetermined:
            VStack(spacing: Theme.spaceMD) {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(Theme.display).foregroundColor(Theme.border)
                Text("Find friends already on Lore from your contacts, and invite the ones who aren't.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                Button(action: { Task { await requestAndSync() } }) {
                    Text("Sync contacts")
                        .font(Theme.body).fontWeight(.semibold).foregroundColor(Theme.onAccent)
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Theme.accent).cornerRadius(Theme.radiusLG)
                }
                Text("Your contacts are matched privately and never posted.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, Theme.spaceXL)

        case .denied:
            VStack(spacing: Theme.spaceSM) {
                Image(systemName: "person.crop.circle.badge.xmark")
                    .font(Theme.display).foregroundColor(Theme.border)
                    .accessibilityHidden(true)
                Text("Contact access is off. Turn it on in Settings, or search for a friend's username above.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                TextLinkButton(title: "Open Settings", action: openSettings)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, Theme.spaceXL)

        case .granted, .limited:
            if matchFailed && !syncing {
                VStack(spacing: Theme.spaceXS) {
                    Text("Couldn't check your contacts.")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    TextLinkButton(title: "Try again") { Task { await syncContacts() } }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30).padding(.horizontal, Theme.spaceXL)
            } else if suggested.isEmpty && !syncing {
                emptyState(icon: "sparkles", text: Self.nobodyText(contactState))
            } else {
                ForEach(suggested) { user in row(user) }
            }
            if contactState == .limited {
                TextLinkButton(title: "Share more contacts", action: openSettings)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    // MARK: Copy

    /// Only after a search ran and found nobody: one letter isn't searched, and an error has
    /// its own line.
    static func showsNoMatch(query: String, hasResults: Bool, loading: Bool, failed: Bool) -> Bool {
        query.trimmingCharacters(in: .whitespaces).count >= searchMinimum && !hasResults && !loading && !failed
    }

    static func noMatchText(_ query: String) -> String {
        "No one on Lore matches \"\(query.trimmingCharacters(in: .whitespaces))\". Check the spelling."
    }

    /// Nobody found, and which contacts that covers.
    static func nobodyText(_ access: ContactPermission) -> String {
        access == .limited
            ? "None of the contacts you picked are on Lore yet. Lore can only check those."
            : "None of your contacts are on Lore yet. Invite a few below."
    }

    /// Fewer letters than this aren't searched.
    private static let searchMinimum = 2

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
            Image(systemName: "envelope.fill").font(Theme.caption).foregroundColor(Theme.accent)
            Text("INVITE TO LORE")
                .font(Theme.caption.weight(.bold)).foregroundColor(Theme.textSecondary)
            Spacer()
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 4)

        // Works with or without contact access: recipients are picked in Messages.
        VStack(alignment: .leading, spacing: 6) {
            Button(action: { invite(nil) }) {
                HStack(spacing: 12) {
                    Image(systemName: "square.and.arrow.up")
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.accent)
                        // Fixed-size clipped frame: cap so the glyph isn't cut off at large text sizes.
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .frame(width: 38, height: 38)
                        .background(Theme.accentWash).clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(canText ? "Text an invite" : "Share your invite")
                            .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                        if let code = inviteCode {
                            Text("Invite code \(code)")
                                .font(Theme.caption).foregroundColor(Theme.textSecondary)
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
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)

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
                    .foregroundColor(Theme.accent)
                    .frame(width: 38, height: 38)
                    .background(Theme.accentWash).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(contact.name)
                        .font(Theme.body.weight(.semibold)).foregroundColor(Theme.text)
                    if contact.name != contact.phone {
                        Text(contact.phone)
                            .font(Theme.caption).foregroundColor(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if inviteBusy == contact.id {
                    ProgressView().scaleEffect(0.6)
                } else {
                    Button(action: { invite(contact) }) {
                        Text(done ? "Invited" : "Invite")
                            .font(Theme.caption.weight(.semibold))
                            .foregroundColor(done ? Theme.textSecondary : Theme.accent)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(done ? Theme.border : Theme.accentWash)
                            .clipShape(Capsule())
                            .fixedSize()
                    }
                }
            }
            noteLine(for: contact.id)
        }
        .padding(.vertical, 12).padding(.horizontal, 16)
        .overlay(Rectangle().fill(Theme.border).frame(height: 1), alignment: .bottom)
    }

    @ViewBuilder
    private func noteLine(for rowId: String) -> some View {
        if let note = inviteNote, note.rowId == rowId {
            Text(note.text)
                .font(Theme.caption)
                .foregroundColor(note.blocking ? Theme.accent : Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Row

    private func row(_ user: SBProfile) -> some View {
        FindFriendRow(user: user, state: state(for: user.id), busy: followBusy.contains(user.id),
                      onFollow: { toggleFollow(user) }) {
            ModerationMenu(target: .user(id: user.id, name: user.username), circled: false)
        }
    }

    private func emptyState(icon: String, text: String) -> some View {
        VStack(spacing: Theme.spaceSM) {
            Image(systemName: icon).font(Theme.display).foregroundColor(Theme.border)
                .accessibilityHidden(true)
            Text(text).font(Theme.body).foregroundColor(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, Theme.spaceXL)
    }

    // MARK: Actions

    private func requestAndSync() async {
        let granted = await contacts.request()
        // Allowed can still mean only some contacts.
        contactState = !granted ? .denied : (contacts.status() == .limited ? .limited : .granted)
        if granted { await syncContacts() }
    }

    private func syncContacts() async {
        syncing = true; matchFailed = false
        let contacts = await self.contacts.fetch()
        let phones = ContactSync.normalizedPhones(of: contacts)
        do {
            let matches = try await SupabaseAPI.shared.matchContacts(phones: phones)
            suggested = matches
            // Listed only once matching is back, so a friend who's already here
            // never flashes up as someone to invite. Your own card is left out too.
            let mine = (try? await SupabaseAPI.shared.fetchMyProfile())?.phone
            invitable = ContactSync.invitableContacts(contacts, matches: matches, myPhone: mine)
            following = (try? await SupabaseAPI.shared.followingAmong(matches.map { $0.id })) ?? []
            requested.formUnion((try? await SupabaseAPI.shared.requestedAmong(matches.map { $0.id })) ?? [])
        } catch {
            matchFailed = true
            invitable = contacts  // matching failed, but inviting still works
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
            switch inviteShareAction(code: inviteCode) {
            case .failed(let text):
                inviteNote = InviteNote(rowId: rowId, text: text, blocking: true)
            case .share(let message):
                inviteDraft = InviteDraft(contact: contact, message: message, viaMessages: canText)
            }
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
        guard trimmed.count >= Self.searchMinimum else { results = []; loading = false; error = nil; return }
        loading = true; error = nil
        searchTask = Task {
            do {
                let r = try await SupabaseAPI.shared.searchUsers(trimmed)
                if !Task.isCancelled {
                    results = r
                    let f = (try? await SupabaseAPI.shared.followingAmong(r.map { $0.id })) ?? []
                    following.formUnion(f)
                    requested.formUnion((try? await SupabaseAPI.shared.requestedAmong(r.map { $0.id })) ?? [])
                    loading = false
                }
            } catch let e {
                if !Task.isCancelled { error = plainMessage(e, fallback: "Couldn't search right now. Try again."); loading = false }
            }
        }
    }

    private func state(for userId: String) -> FollowState {
        if following.contains(userId) { return .following }
        return requested.contains(userId) ? .requested : .none
    }

    private func setState(_ state: FollowState, for userId: String) {
        if state == .following { following.insert(userId) } else { following.remove(userId) }
        if state == .requested { requested.insert(userId) } else { requested.remove(userId) }
    }

    /// Follow, unfollow, or take back a request, whichever the pill is showing. A private
    /// account answers a follow with "Requested"; the server decides which it is. Unfollowing
    /// a private account asks first, as it does on their profile page.
    private func toggleFollow(_ user: SBProfile) {
        guard !followBusy.contains(user.id) else { return }
        switch state(for: user.id) {
        case .following:
            followBusy.insert(user.id)
            Task { @MainActor in
                // Search rows don't carry privacy, so ask the profile before deciding.
                let isPrivate = await accountIsPrivate(user.id)
                followBusy.remove(user.id)
                if unfollowNeedsConfirm(state: state(for: user.id), isPrivate: isPrivate) {
                    confirmUnfollow = UnfollowPrompt(userId: user.id, username: user.username,
                                                     isPrivate: isPrivate)
                } else if state(for: user.id) == .following {
                    runFollow(user.id) {
                        try await SupabaseAPI.shared.unfollow(user.id)
                        return .none
                    }
                }
            }
        case .requested:
            runFollow(user.id) { try await SupabaseAPI.shared.cancelFollowRequest(to: user.id) }
        case .none:
            runFollow(user.id) { try await SupabaseAPI.shared.follow(user.id) }
        }
    }

    /// One follow change, with the same one-line failure a profile page shows.
    private func runFollow(_ userId: String, _ work: @escaping () async throws -> FollowState) {
        guard !followBusy.contains(userId) else { return }
        followBusy.insert(userId)
        Task { @MainActor in
            do {
                setState(try await work(), for: userId)
                error = nil
            } catch let e {
                error = plainMessage(e, fallback: "Couldn't save that. Try again.")
            }
            followBusy.remove(userId)
        }
    }
}
