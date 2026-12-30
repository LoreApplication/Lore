import SwiftUI
import UIKit
import LoreCore

// The one search (Explore v1, mockups/people-search "Search: one screen, people first"; behind
// `LaunchFlags.exploreTab`). People first, by real name or username; then your nights; then
// places. Before typing: Recent and People you may know. Contacts and invites are quiet rows
// inside it (they replace the Find friends sheet). It opens from Explore's floating bar, and in a
// sheet from onboarding and the empty feed.

struct PeopleSearchView: View {
    /// Your nights and places, searched on the phone.
    var nights: [SearchNight] = []
    var places: [SearchPlace] = []
    /// Starts on the contacts list (asking for access if it hasn't been asked).
    var startWithContacts = false
    /// Drawn without its own close control (Explore's overlay has Cancel in the bar).
    var onClose: () -> Void
    var onNight: ((String) -> Void)? = nil
    var onPlace: ((SearchPlace) -> Void)? = nil
    /// Screenshot fixtures: skip the network and show these.
    var fixture: PeopleSearchFixture? = nil

    @State private var query = ""
    @FocusState private var focused: Bool
    @State private var results: [SearchPerson] = []
    @State private var searching = false
    @State private var searchFailed = false
    @State private var showAllPeople = false
    @State private var searchTask: Task<Void, Never>? = nil
    @State private var suggestions: [SearchPerson] = []
    @State private var suggestionsLoaded = false
    @State private var recent: [RecentSearch] = []
    @State private var following: Set<String> = []
    @State private var requested: Set<String> = []
    @State private var followBusy: Set<String> = []
    @State private var confirmUnfollow: UnfollowPrompt?
    @State private var failure: String?
    // Contacts
    @State private var contactsOpen = false
    @State private var contactState: ContactPermission = .notDetermined
    /// iOS's own list, to let Lore see more contacts.
    @State private var pickingMore = false
    @State private var syncing = false
    @State private var contactMatches: [SearchPerson] = []
    @State private var invitable: [DeviceContact] = []
    /// The last contact match didn't get an answer, so `invitable` is everyone, unchecked.
    @State private var matchFailed = false
    @State private var invited: Set<String> = []
    // Invites
    @State private var inviteDraft: SearchInviteDraft?
    @State private var inviteNote: String?
    @ObservedObject private var blocks = BlockList.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL

    private var trimmed: String { PeopleSearch.cleaned(query) }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let failure {
                        Text(failure).font(Theme.caption).foregroundColor(Theme.accent)
                            .padding(.horizontal, 24).padding(.top, 8)
                    }
                    if contactsOpen {
                        contactsSection
                    } else if trimmed.isEmpty {
                        beforeTyping
                    } else {
                        typed
                    }
                }
                .padding(.bottom, 40)
            }
            .loaderFades(syncing || (searching && results.isEmpty))
            .scrollDismissesKeyboard(.interactively)
            .keyboardRoom()
        }
        .background(Theme.background.ignoresSafeArea())
        .friendProfileHost()
        .unfollowConfirmation($confirmUnfollow) { prompt in
            runFollow(prompt.userId) {
                try await SupabaseAPI.shared.unfollow(prompt.userId)
                return FollowState.none
            }
        }
        .sheet(item: $inviteDraft) { draft in
            if draft.viaMessages {
                MessageComposer(recipients: draft.contact.map { [$0.phone] } ?? [], message: draft.message) { outcome in
                    inviteDraft = nil
                    if outcome == .sent, let c = draft.contact { invited.insert(c.id) }
                }
                .ignoresSafeArea()
            } else {
                ShareSheet(items: [draft.message])
            }
        }
        .onChange(of: query) { _, q in
            // Typing is a search: its results take the contacts list's place.
            if fixture == nil, !PeopleSearch.cleaned(q).isEmpty { contactsOpen = false }
            runSearch(q)
        }
        .onChange(of: blocks.ids) { _, _ in
            results.removeAll { blocks.contains($0.id) }
            suggestions.removeAll { blocks.contains($0.id) }
            contactMatches.removeAll { blocks.contains($0.id) }
            recent = RecentSearchStore.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: SupabaseAPI.followStateChanged)) { note in
            guard let change = followStateChange(note) else { return }
            setState(change.state, for: change.userId)
        }
        .task { await start() }
        .task { await showContactsOnLore() }
        .failureHaptic(failure ?? inviteNote)
    }

    // MARK: Bar

    /// The field and Cancel side by side; at the accessibility sizes Cancel goes under the field,
    /// so what you type keeps the whole width.
    @ViewBuilder private var searchBar: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .trailing, spacing: 6) {
                    searchField
                    cancelButton
                }
            } else {
                HStack(spacing: 10) {
                    searchField
                    cancelButton
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
    }

    private var cancelButton: some View {
        Button("Cancel") {
            focused = false
            onClose()
        }
        .font(Theme.body)
        .foregroundColor(Theme.text)
    }

    /// The field's hint: the full line, or "Search" at the accessibility sizes.
    static func hint(_ size: DynamicTypeSize) -> String {
        size.isAccessibilitySize ? "Search" : ExplorePeekCopy.searchPlaceholder
    }

    private var searchField: some View {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(Theme.textSecondary)
                    .accessibilityHidden(true)
                // The hint is drawn by us at the field's size, in textSecondary (6.5:1 dark, 5.1:1
                // light on the box); iOS's own placeholder grey is about 2.6:1 and doesn't scale here.
                // At the accessibility sizes the hint is the one word, so iOS never shrinks it to fit.
                TextField(text: $query, prompt: Text(Self.hint(typeSize))
                            .font(Theme.fieldBody(at: typeSize))
                            .foregroundColor(Theme.textSecondary)) {
                    Text(ExplorePeekCopy.searchPlaceholder)
                }
                    .font(Theme.fieldBody(at: typeSize))
                    .foregroundColor(Theme.text)
                    .focused($focused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { if trimmed.count >= PeopleSearch.minimumQueryLength { remember(.query(trimmed)) } }
                if !query.isEmpty {
                    Button(action: { query = "" }) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(Theme.textSecondary)
                            .minTapTarget()
                    }
                    // 44 pt to tap, reaching into the field's own padding so the field keeps its size.
                    .padding(.vertical, -11).padding(.trailing, -14)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: Before typing

    @ViewBuilder private var beforeTyping: some View {
        // A place opens only where the search was given somewhere to open it.
        let recent = self.recent.filter { onPlace != nil || !$0.isPlace }
        let coldStart = suggestionsLoaded && suggestions.isEmpty && recent.isEmpty && contactMatches.isEmpty
        let mayKnow = suggestions.filter { s in !contactMatches.contains { $0.id == s.id } }
        if coldStart {
            VStack(alignment: .leading, spacing: 10) {
                Text("Find the people you go out with")
                    .font(Theme.title).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text(contactState == .notDetermined
                     ? "See which of your contacts are on Lore, and follow their nights."
                     : "See their nights on your map and in your feed.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                // Before iOS has asked, the tap brings up its prompt (App Review 5.1.1(iv)).
                PrimaryButton(title: contactState == .notDetermined ? FirstRunCopy.continueAction
                                                                    : "Check my contacts") { openContacts() }
                    .padding(.top, 8)
            }
            .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 12)
            inviteRow(title: "Invite friends to Lore", detail: nil, contact: nil)
        } else {
            // Your contacts who are here already, first and with nothing to tap (Noah, Dec 23).
            if !contactMatches.isEmpty {
                header("On Lore")
                ForEach(contactMatches) { personRow($0, highlight: nil) }
            }
            if !recent.isEmpty {
                header("Recent", trailing: "Clear") {
                    RecentSearchStore.clear()
                    self.recent = []
                }
                ForEach(recent) { recentRow($0) }
            }
            if !mayKnow.isEmpty {
                header("People you may know")
                ForEach(mayKnow) { personRow($0, highlight: nil) }
            }
            contactsRow
            inviteRow(title: "Invite friends to Lore", detail: nil, contact: nil)
        }
    }

    @ViewBuilder private func recentRow(_ item: RecentSearch) -> some View {
        switch item {
        case .person(let id, let username, let displayName, let avatarURL):
            let person = SearchPerson(id: id, username: username, displayName: displayName, avatarURL: avatarURL)
            ProfileLink(ref: FriendRef(id: id, username: username, displayName: displayName, avatarURL: avatarURL)) {
                rowShell {
                    AvatarView(url: avatarURL, initial: person.initial, size: 40,
                               bg: personFaceColor(id))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(person.name).font(.system(.body, design: .serif, weight: .semibold))
                            .foregroundColor(Theme.text)
                        Text("@\(username)").font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        case .query(let q):
            Button(action: { query = q }) {
                rowShell {
                    iconTile("magnifyingglass")
                    Text(q).font(Theme.body).foregroundColor(Theme.text)
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
        case .place(let name, let meta, let lat, let lng):
            Button(action: {
                let c = (lat != nil && lng != nil) ? ExploreCoordinate(latitude: lat!, longitude: lng!) : nil
                openPlace(SearchPlace(id: "recent:" + name, name: name, category: meta, coordinate: c))
            }) {
                rowShell {
                    iconTile("mappin.and.ellipse")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.system(.body, design: .serif, weight: .semibold)).foregroundColor(Theme.text)
                        Text(meta).font(Theme.caption).foregroundColor(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Typed

    @ViewBuilder private var typed: some View {
        let people = PeopleSearch.rank(results, query: trimmed, following: following,
                                       excluding: SupabaseAPI.shared.blockedIds)
        let myNights = LocalSearch.nights(nights, query: trimmed)
        let myPlaces = LocalSearch.places(places, query: trimmed)
        if !people.isEmpty {
            header("People")
            let shown = showAllPeople ? people : Array(people.prefix(PeopleSearch.peopleShown))
            ForEach(shown) { personRow($0, highlight: trimmed) }
            if !showAllPeople && people.count > PeopleSearch.peopleShown {
                Button(action: { showAllPeople = true }) {
                    Text("See all \(people.count) people")
                        .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 24).padding(.vertical, 10)
                }
            }
        }
        if !myNights.isEmpty {
            header("Your nights")
            ForEach(myNights) { night in
                Button(action: {
                    FaceliftHaptics.play(.open)
                    remember(.query(trimmed))
                    onNight?(night.id)
                }) {
                    rowShell {
                        iconTile("moon.stars")
                        VStack(alignment: .leading, spacing: 2) {
                            highlighted(night.title, query: trimmed)
                                .font(.system(.body, design: .serif, weight: .semibold))
                            OnlyMeDated(nightId: night.id) {
                                Text(nightLine(night)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                            }
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .disabled(onNight == nil)
            }
        }
        if !myPlaces.isEmpty {
            header("Places")
            ForEach(myPlaces) { place in
                Button(action: { openPlace(place) }) {
                    rowShell {
                        iconTile("mappin.and.ellipse")
                        VStack(alignment: .leading, spacing: 2) {
                            highlighted(place.name, query: trimmed)
                                .font(.system(.body, design: .serif, weight: .semibold))
                            Text(place.metaLine).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        if searching && people.isEmpty {
            ScreenLoading(screen: .search, padding: 24)
        } else if PeopleSearch.showsNoResults(query: trimmed, found: people.count + myNights.count + myPlaces.count) {
            noResults
        }
    }

    private func nightLine(_ n: SearchNight) -> String {
        var parts: [String] = []
        let with = n.person.trimmingCharacters(in: .whitespaces)
        if !with.isEmpty { parts.append("with \(with)") }
        let date = formatDateLabel(n.date)
        if !date.isEmpty { parts.append(date) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var noResults: some View {
        let name = trimmed
        VStack(alignment: .leading, spacing: 6) {
            Text(searchFailed ? "Couldn't search right now." : "No results for \u{201C}\(name)\u{201D}")
                .font(Theme.title).foregroundColor(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if searchFailed {
                Button("Try again") { runSearch(query) }
                    .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            }
        }
        .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 8)
        if !searchFailed {
            inviteRow(title: "Invite friends to Lore", detail: "Sends your invite link", contact: nil)
            contactsRow
        }
    }

    // MARK: Contacts

    private var contactsRow: some View {
        Button(action: openContacts) {
            rowShell {
                iconTile("person.crop.rectangle")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Friends from your contacts").font(Theme.body).foregroundColor(Theme.text)
                    Text("Matched privately, never posted").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                if contactState == .notDetermined {
                    Text(FirstRunCopy.continueAction).font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
                } else {
                    Image(systemName: "chevron.right").font(Theme.caption).foregroundColor(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var contactsSection: some View {
        Button(action: { contactsOpen = false }) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                Text("Back")
            }
            .font(Theme.caption.weight(.semibold)).foregroundColor(Theme.accent)
            .padding(.horizontal, 24).padding(.vertical, 8)
        }
        .accessibilityLabel("Back to search")
        // Nothing is matched while contact access is off.
        if contactState != .denied {
            Text(LocalizedStringKey(ContactsCopy.matching))
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .padding(.horizontal, 24).padding(.bottom, 8)
                .fixedSize(horizontal: false, vertical: true)
                .tint(Theme.accent)
        }
        switch contactState {
        case .notDetermined:
            VStack(alignment: .leading, spacing: 10) {
                Text("Find friends already on Lore from your contacts, and invite the ones who aren't.")
                    .font(Theme.body).foregroundColor(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: FirstRunCopy.continueAction) { Task { await requestAndSync() } }
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
        case .denied:
            VStack(alignment: .leading, spacing: 4) {
                Text("Contact access is off. Turn on Contacts in Settings to find friends already on Lore.")
                    .font(Theme.body).foregroundColor(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextLinkButton(title: "Open Settings", action: openSettings)
            }
            .padding(.horizontal, 24).padding(.vertical, 12)
            // Not a dead end: your invite link works without contacts.
            inviteRow(title: "Invite friends to Lore", detail: nil, contact: nil)
        case .granted, .limited:
            if contactState == .limited {
                Text("Lore sees only the contacts you picked.")
                    .font(Theme.caption).foregroundColor(Theme.textSecondary)
                    .padding(.horizontal, 24).padding(.bottom, 4)
                TextLinkButton(title: WhoContactsRow.addMore.title) { pickingMore = true }
                    .accessibilityIdentifier("search.addContacts")
                    .modifier(WhoAddMoreContacts(isPresented: $pickingMore) { Task { await syncContacts() } })
                    .padding(.horizontal, 24)
            }
            if syncing {
                ScreenLoading(screen: .search, padding: 24, line: "Looking through your contacts.")
            } else {
                if matchFailed {
                    TextLinkButton(title: "Try again") { Task { await syncContacts() } }
                        .padding(.horizontal, 24)
                }
                // An invite that couldn't be made says so here: the contacts' own rows don't.
                if !invitable.isEmpty, let inviteNote {
                    Text(inviteNote).font(Theme.caption).foregroundColor(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 24).padding(.top, 8)
                }
                if !contactMatches.isEmpty {
                    header("On Lore")
                    ForEach(contactMatches) { personRow($0, highlight: nil) }
                }
                if !invitable.isEmpty {
                    // Nobody was checked: some of them may well be on Lore.
                    header(matchFailed ? "Your contacts" : "Not on Lore yet")
                    ForEach(invitable) { contact in
                        inviteRow(title: contact.name, detail: nil, contact: contact)
                    }
                }
                if contactMatches.isEmpty && invitable.isEmpty && !matchFailed {
                    Text("None of your contacts are on Lore yet.")
                        .font(Theme.body).foregroundColor(Theme.textSecondary)
                        .padding(.horizontal, 24).padding(.vertical, 12)
                    inviteRow(title: "Invite friends to Lore", detail: nil, contact: nil)
                }
            }
        }
    }

    /// Lore's own page in the Settings app, where the Contacts switch is.
    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    // MARK: Rows

    /// At the accessibility sizes the Follow pill goes under the name, so a name never breaks
    /// mid-word for want of width.
    private func personRow(_ p: SearchPerson, highlight: String?) -> some View {
        let link = ProfileLink(ref: FriendRef(id: p.id, username: p.username, displayName: p.displayName, avatarURL: p.avatarURL)) {
            HStack(spacing: 12) {
                AvatarView(url: p.avatarURL, initial: p.initial, size: Self.faceSize,
                           bg: personFaceColor(p.id))
                VStack(alignment: .leading, spacing: 2) {
                    highlighted(p.name, query: highlight)
                        .font(.system(.body, design: .serif, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(Self.personLine(p)).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .simultaneousGesture(TapGesture().onEnded {
            remember(.person(id: p.id, username: p.username, displayName: p.displayName, avatarURL: p.avatarURL))
        })
        let pill = FollowPill(state: state(for: p.id), busy: followBusy.contains(p.id), name: p.name) { toggleFollow(p) }
        return Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    link
                    // Under the name, not under the picture.
                    pill.padding(.leading, Self.faceSize + 12)
                }
            } else {
                HStack(spacing: 12) {
                    link
                    pill
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 9)
    }

    private static let faceSize: CGFloat = 40

    /// "@jordanlee · 3 mutual friends". Not "Following": the button beside it says so. The dot
    /// stays with the handle, so a wrapped line never starts with one.
    static func personLine(_ p: SearchPerson) -> String {
        var parts = ["@\(p.username)"]
        if let reason = p.reason, !reason.isEmpty { parts.append(reason) }
        return parts.joined(separator: "\u{00A0}· ")
    }

    private func inviteRow(title: String, detail: String?, contact: DeviceContact?) -> some View {
        let done = contact.map { invited.contains($0.id) } ?? false
        return Button(action: { invite(contact) }) {
            rowShell {
                iconTile(contact == nil ? "envelope" : "person")
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Theme.body).foregroundColor(Theme.text)
                    if let detail { Text(detail).font(Theme.caption).foregroundColor(Theme.textSecondary) }
                    if contact == nil, let inviteNote {
                        Text(inviteNote).font(Theme.caption).foregroundColor(Theme.accent)
                    }
                }
                Spacer(minLength: 0)
                if contact != nil {
                    Text(done ? "Invited" : "Invite")
                        .font(Theme.caption.weight(.semibold))
                        .foregroundColor(Theme.textSecondary)
                        .fixedSize()
                } else {
                    // It opens the share sheet, as the contacts row's arrow opens a list.
                    Image(systemName: "square.and.arrow.up").font(Theme.caption)
                        .foregroundColor(Theme.textSecondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(done)
    }

    private func rowShell<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 12, content: content)
            .padding(.horizontal, 24).padding(.vertical, 9)
            .contentShape(Rectangle())
    }

    private func iconTile(_ name: String) -> some View {
        Image(systemName: name)
            .font(Theme.body)
            .foregroundColor(Theme.textSecondary)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(width: 40, height: 40)
            .background(Theme.surface)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }

    private func header(_ title: String, trailing: String? = nil, action: (() -> Void)? = nil) -> some View {
        HStack {
            Text(title).font(Theme.caption).foregroundColor(Theme.textSecondary)
            Spacer()
            if let trailing, let action {
                Button(action: action) {
                    Text(trailing).font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .minTapTarget(alignment: .trailing)
                }
                // The tap area reaches past the row, which keeps its height.
                .padding(.vertical, -14)
            }
        }
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 4)
        .accessibilityAddTraits(.isHeader)
    }

    /// The matched letters in the accent.
    private func highlighted(_ text: String, query: String?) -> Text {
        guard let query, let r = PeopleSearch.highlight(in: text, query: query) else {
            return Text(text).foregroundColor(Theme.text)
        }
        return Text(String(text[..<r.lowerBound])).foregroundColor(Theme.text)
            + Text(String(text[r])).foregroundColor(Theme.accent)
            + Text(String(text[r.upperBound...])).foregroundColor(Theme.text)
    }

    // MARK: Loading

    private func start() async {
        recent = RecentSearchStore.load()
        contactState = ContactSync.permissionStatus()
        if let fixture {
            recent = fixture.recent
            suggestions = fixture.suggestions
            suggestionsLoaded = true
            results = fixture.results
            following = fixture.following
            query = fixture.query
            if let contacts = fixture.contacts {
                contactState = contacts
                contactsOpen = true
            }
            return
        }
        if startWithContacts { openContacts() } else { focused = true }
        let rows = (try? await SupabaseAPI.shared.fetchSuggestedFollows(limit: 8)) ?? []
        suggestions = rows.filter { !SupabaseAPI.shared.isBlocked($0.userId) }.map {
            SearchPerson(id: $0.userId, username: $0.username, displayName: $0.displayName,
                         avatarURL: $0.avatarUrl, reason: $0.reason)
        }
        suggestionsLoaded = true
    }

    /// With contacts already on, the ones on Lore show before you type. Never asks.
    private func showContactsOnLore() async {
        guard fixture == nil, !startWithContacts, ContactSync.permissionStatus().canRead else { return }
        await WhoContactBook.shared.load()
        let found = WhoContactBook.shared.accounts.filter { !SupabaseAPI.shared.isBlocked($0.id) }
        // The contacts list may have been opened, and matched, meanwhile.
        guard !Task.isCancelled, !found.isEmpty, contactMatches.isEmpty, !syncing else { return }
        let states = await SupabaseAPI.shared.followStates(among: found.map(\.id))
        states.apply(following: &following, requested: &requested)
        guard contactMatches.isEmpty, !syncing else { return }
        contactMatches = found.map {
            SearchPerson(id: $0.id, username: $0.username, displayName: $0.displayName, avatarURL: $0.avatarUrl,
                         reason: "In your contacts")
        }
    }

    private func runSearch(_ q: String) {
        guard fixture == nil else { return }
        searchTask?.cancel()
        showAllPeople = false
        searchFailed = false
        let cleaned = PeopleSearch.cleaned(q)
        guard cleaned.count >= PeopleSearch.minimumQueryLength else { results = []; searching = false; return }
        searching = true
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            do {
                let rows = try await SupabaseAPI.shared.searchUsers(cleaned)
                guard !Task.isCancelled else { return }
                results = rows.map { SearchPerson(id: $0.id, username: $0.username, displayName: $0.displayName,
                                                  avatarURL: $0.avatarUrl) }
                let ids = rows.map(\.id)
                let states = await SupabaseAPI.shared.followStates(among: ids)
                // A newer search is out: it brings its own people's buttons.
                guard !Task.isCancelled else { return }
                states.apply(following: &following, requested: &requested)
            } catch {
                if !Task.isCancelled { searchFailed = true; results = [] }
            }
            if !Task.isCancelled { searching = false }
        }
    }

    private func remember(_ item: RecentSearch) {
        guard fixture == nil else { return }
        RecentSearchStore.add(item)
    }

    private func openPlace(_ place: SearchPlace) {
        FaceliftHaptics.play(.open)
        remember(.place(name: place.name, meta: place.metaLine, latitude: place.coordinate?.latitude,
                        longitude: place.coordinate?.longitude))
        onPlace?(place)
    }

    private func openContacts() {
        FaceliftHaptics.play(.open)
        contactsOpen = true
        focused = false
        contactState = ContactSync.permissionStatus()
        if contactState.canRead {
            Task { await syncContacts() }
        } else if contactState == .notDetermined {
            Task { await requestAndSync() }
        }
    }

    private func requestAndSync() async {
        let granted = await ContactSync.requestAccess()
        contactState = granted ? (ContactSync.permissionStatus() == .limited ? .limited : .granted) : .denied
        if granted { await syncContacts() }
    }

    private func syncContacts() async {
        guard !syncing else { return }
        syncing = true
        failure = nil
        matchFailed = false
        defer { syncing = false }
        let contacts = await ContactSync.fetchContacts()
        do {
            let found = try await SupabaseAPI.shared.matchContacts(phones: ContactSync.normalizedPhones(of: contacts))
            // Someone you blocked isn't "On Lore" here either, as in search and suggestions.
            let matches = found.filter { !SupabaseAPI.shared.isBlocked($0.id) }
            contactMatches = matches.map {
                SearchPerson(id: $0.id, username: $0.username, displayName: $0.displayName,
                             avatarURL: $0.avatarUrl, reason: "In your contacts")
            }
            let mine = (try? await SupabaseAPI.shared.fetchMyProfile())?.phone
            // Everyone found, blocked or not: a blocked person isn't "Not on Lore yet".
            invitable = ContactSync.invitableContacts(contacts, matches: found, myPhone: mine)
            let ids = matches.map(\.id)
            let states = await SupabaseAPI.shared.followStates(among: ids)
            states.apply(following: &following, requested: &requested)
        } catch {
            failure = plainMessage(error, fallback: "Couldn't check your contacts. Try again.")
            matchFailed = true
            contactMatches = []
            invitable = contacts
        }
    }

    private func invite(_ contact: DeviceContact?) {
        guard inviteDraft == nil else { return }
        FaceliftHaptics.play(.open)
        inviteNote = nil
        Task {
            var code = SupabaseAPI.shared.myInviteCode
            if code == nil { code = await SupabaseAPI.shared.fetchMyInviteCode() }
            switch inviteShareAction(code: code, username: SupabaseAPI.shared.storedUsername) {
            case .failed(let text):
                inviteNote = text
            case .share(let message):
                inviteDraft = SearchInviteDraft(contact: contact, message: message,
                                                viaMessages: contact != nil && MessageComposer.canSendText)
            }
        }
    }

    // MARK: Following

    private func state(for id: String) -> FollowState {
        if following.contains(id) { return .following }
        return requested.contains(id) ? .requested : .none
    }

    private func setState(_ s: FollowState, for id: String) {
        if s == .following { following.insert(id) } else { following.remove(id) }
        if s == .requested { requested.insert(id) } else { requested.remove(id) }
    }

    private func toggleFollow(_ p: SearchPerson) {
        guard fixture == nil, !followBusy.contains(p.id) else { return }
        switch state(for: p.id) {
        case .following:
            followBusy.insert(p.id)
            Task { @MainActor in
                let isPrivate = await accountIsPrivate(p.id)
                followBusy.remove(p.id)
                if unfollowNeedsConfirm(state: state(for: p.id), isPrivate: isPrivate) {
                    confirmUnfollow = UnfollowPrompt(userId: p.id, username: p.username, isPrivate: isPrivate)
                } else if state(for: p.id) == .following {
                    runFollow(p.id) {
                        try await SupabaseAPI.shared.unfollow(p.id)
                        return FollowState.none
                    }
                }
            }
        case .requested:
            runFollow(p.id) { try await SupabaseAPI.shared.cancelFollowRequest(to: p.id) }
        case .none:
            runFollow(p.id) { try await SupabaseAPI.shared.follow(p.id) }
        }
    }

    private func runFollow(_ id: String, _ work: @escaping () async throws -> FollowState?) {
        guard !followBusy.contains(id) else { return }
        followBusy.insert(id)
        Task { @MainActor in
            do {
                // Nil: a cancelled request whose check failed. The button stays as it is.
                if let state = try await work() { setState(state, for: id) }
                failure = nil
            } catch {
                failure = followFailureMessage(error)
            }
            followBusy.remove(id)
        }
    }
}

/// An invite on its way out.
struct SearchInviteDraft: Identifiable {
    let id = UUID()
    let contact: DeviceContact?
    let message: String
    let viaMessages: Bool
}

/// Made-up search state for PR screenshots. Nothing goes over the network with it.
struct PeopleSearchFixture {
    var query = ""
    var recent: [RecentSearch] = []
    var suggestions: [SearchPerson] = []
    var results: [SearchPerson] = []
    var following: Set<String> = []
    /// Open on the contacts list with this access and no contacts (empty-state screenshots).
    var contacts: ContactPermission? = nil
}

/// The search in its own sheet: from onboarding ("Find friends first") and the empty feed.
struct PeopleSearchSheet: View {
    var startWithContacts = false
    var nights: [SearchNight] = []
    var places: [SearchPlace] = []
    var onNight: ((String) -> Void)? = nil
    var onPlace: ((SearchPlace) -> Void)? = nil
    /// Screenshot fixtures: skip the network and show these.
    var fixture: PeopleSearchFixture? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PeopleSearchView(nights: nights, places: places, startWithContacts: startWithContacts,
                         onClose: { dismiss() }, onNight: onNight, onPlace: onPlace, fixture: fixture)
            .closesForRanking()
    }
}

// MARK: - Whoever sent an invite link

/// RootView: a friend's invite link opened by someone who has an account opens that friend's
/// profile, where Follow is, or says in one line why it can't. Waits, as a night link does, until
/// nothing else is on screen.
struct InviterHost: ViewModifier {
    @ObservedObject var auth: AuthModel
    let isBusy: () -> Bool
    @State private var inviter: FriendRef?
    @State private var notice: String?
    /// The link to open again from "Try again".
    @State private var retry: PlainInvite?

    enum Answer: Equatable {
        case open(FriendRef)
        case say(String)
        /// No answer (offline, server trouble): "Try again".
        case failed(String)
    }

    func body(content: Content) -> some View {
        content
            .task(id: auth.pendingInvite) { await openPending() }
            .task(id: auth.inviteNotice) { await sayPending() }
            .sheet(item: $inviter) { FriendProfileSheet(root: $0) }
            .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                if let retry {
                    Button("Try again") { auth.pendingInvite = retry }
                    Button("Cancel", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            }
    }

    @MainActor
    private func openPending() async {
        guard let invite = auth.pendingInvite, await screenIsFree() else { return }
        let answer = await Self.answer(invite)
        // Another link, or a log out, while the server was answering: not for this screen.
        guard !Task.isCancelled, await screenIsFree() else { return }
        retry = nil
        switch answer {
        case .open(let ref): inviter = ref
        case .say(let line): notice = line
        case .failed(let line):
            retry = invite
            notice = line
        }
        // Last: clearing it restarts (cancels) this task.
        auth.pendingInvite = nil
    }

    @MainActor
    private func sayPending() async {
        guard let line = auth.inviteNotice, await screenIsFree() else { return }
        retry = nil
        notice = line
        auth.inviteNotice = nil
    }

    /// Waits until nothing else is on screen. False when cancelled.
    @MainActor
    private func screenIsFree() async -> Bool {
        repeat {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return false }
        } while isBusy() || UIApplication.shared.applicationState != .active
        return true
    }

    static func answer(_ invite: PlainInvite, myCode: String? = SupabaseAPI.shared.myInviteCode,
                       myUsername: String? = SupabaseAPI.shared.storedUsername,
                       myId: String? = SupabaseAPI.shared.userId,
                       find: (String) async throws -> SBProfile? = { try await SupabaseAPI.shared.fetchProfile(username: $0) })
        async -> Answer {
        if invite.isFrom(code: myCode, username: myUsername) { return .say(InviteNotice.ownLink) }
        guard let username = invite.username else { return .say(InviteNotice.alreadyOnLore) }
        do {
            guard let person = try await find(username) else { return .say(InviteNotice.notFound(username)) }
            // Your own, from before you changed your username.
            if person.id.lowercased() == myId?.lowercased() { return .say(InviteNotice.ownLink) }
            return .open(FriendRef(person))
        } catch {
            return .failed(InviteNotice.failed(username))
        }
    }
}
