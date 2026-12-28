import SwiftUI
import UIKit
@preconcurrency import Contacts
import ContactsUI
import LoreCore

// What "Who was there?" searches besides Lore: your contacts, and your own past nights. Lore's own
// search replaces Apple's contacts page (Noah, Dec 23). Contacts are read on the phone, once, off
// the main thread, and searched in memory. Only their normalized numbers leave the phone, for
// `match_contacts`, exactly as Find Friends sends them; names never do.

// MARK: - Which contacts are on Lore

/// Your contacts' accounts, and which card each belongs to.
struct WhoContactMatches {
    var accounts: [SBFriend] = []
    /// By the card's id.
    var byCard: [String: SBFriend] = [:]
}

/// Not on the main actor: normalizing a long address book takes a moment.
enum ContactsOnLore {
    typealias Matcher = ([String]) async throws -> [SBProfile]

    /// Nothing is sent without contacts. Throws when matching fails.
    static func matches(for contacts: [WhoContact],
                        match: Matcher = { try await SupabaseAPI.shared.matchContacts(phones: $0) }) async throws -> WhoContactMatches {
        let cards = contacts.map { DeviceContact(id: $0.id, name: $0.name, phone: $0.phone, allPhones: $0.allPhones) }
        let phones = ContactSync.normalizedPhones(of: cards)
        guard !phones.isEmpty else { return WhoContactMatches() }
        var out = WhoContactMatches()
        var byNumber: [String: SBFriend] = [:]
        for found in try await match(phones) {
            let friend = SBFriend(id: found.id, username: found.username, displayName: found.displayName,
                                  avatarUrl: found.avatarUrl)
            out.accounts.append(friend)
            guard let sent = found.matchedPhone else { continue }
            for spelling in ContactSync.normalizeVariants(sent) + [sent] { byNumber[spelling] = friend }
        }
        guard !byNumber.isEmpty else { return out }
        for card in cards {
            let spellings = card.allPhones.flatMap(ContactSync.normalizeVariants)
            if let friend = spellings.lazy.compactMap({ byNumber[$0] }).first { out.byCard[card.id] = friend }
        }
        return out
    }

    /// How long the Feed goes on with the last answer. Every number sent counts toward the server's
    /// limits, and the Feed asked about the whole address book each time Lore opened.
    static let feedAge: TimeInterval = 2 * 24 * 60 * 60

    /// Contacts on Lore for the Feed's people you may know. Empty when it can't ask.
    static func forFeed(phones: () async -> [String] = ContactSync.fetchNormalizedPhones,
                        match: Matcher = { try await SupabaseAPI.shared.matchContacts(phones: $0) }) async -> [SBProfile] {
        if let kept = OfflineCopies.load([SBProfile].self, .contacts, maxAge: feedAge) { return kept }
        let owner = SupabaseAPI.shared.userId
        guard let found = try? await match(await phones()) else { return [] }
        keepForFeed(found, owner: owner)
        return found
    }

    /// Who they are, never a number.
    static func keepForFeed(_ found: [SBProfile], owner: String?) {
        OfflineCopies.save(found.map {
            SBProfile(id: $0.id, username: $0.username, phone: nil, displayName: $0.displayName, bio: nil,
                      avatarUrl: $0.avatarUrl, tasteTags: nil, inviteCode: nil)
        }, .contacts, owner: owner)
    }

    /// The cards, ready to search.
    static func index(_ cards: [DeviceContact]) async -> WhoContactIndex {
        WhoContactIndex(cards.map { WhoContact(id: $0.id, name: $0.name, phone: $0.phone, allPhones: $0.allPhones) })
    }
}

// MARK: - The address book, read once

/// Your contacts for every "Who was there?" screen: read once and kept in memory until they change
/// on the phone. It never asks for access by itself; `ask()` is the contacts row's tap.
@MainActor
final class WhoContactBook: ObservableObject {
    static let shared = WhoContactBook()

    @Published private(set) var access: ContactPermission
    @Published private(set) var index: WhoContactIndex
    @Published private var matches: WhoContactMatches

    private let source: ContactSource
    private let match: ContactsOnLore.Matcher
    private let owner: () -> String?
    /// Screenshots: made-up people, nothing read.
    private let isFixed: Bool
    /// Goes up when the phone's contacts change; the cards are read again when they're behind it.
    private var version = 0
    private var readVersion: Int?
    /// Whose matches these are. Another account on this phone never sees them.
    private var matchedFor: String?
    private var loading: Task<Void, Never>?

    init(source: ContactSource = ContactSource(),
         match: @escaping ContactsOnLore.Matcher = { try await SupabaseAPI.shared.matchContacts(phones: $0) },
         owner: @escaping () -> String? = { SupabaseAPI.shared.userId }) {
        self.source = source
        self.match = match
        self.owner = owner
        isFixed = false
        access = source.status()
        index = WhoContactIndex()
        matches = WhoContactMatches()
        _ = NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.version += 1 }
        }
    }

    /// Made-up contacts (screenshots and tests): nothing is read or matched.
    init(fixed contacts: [WhoContact], accounts: [SBFriend] = [], access: ContactPermission = .granted) {
        source = ContactSource()
        match = { _ in [] }
        owner = { nil }
        isFixed = true
        self.access = access
        index = WhoContactIndex(contacts)
        matches = WhoContactMatches(accounts: accounts)
    }

    private var isMine: Bool { isFixed || (matchedFor != nil && matchedFor == owner()) }
    /// Contacts who are on Lore.
    var accounts: [SBFriend] { isMine ? matches.accounts : [] }
    /// The same, by card.
    var accountByCard: [String: SBFriend] { isMine ? matches.byCard : [:] }

    var rowAccess: WhoContactsRow.Access {
        switch access {
        case .granted: return .on
        case .limited: return .limited
        case .notDetermined: return .notAsked
        case .denied: return .refused
        }
    }

    /// Reads and matches what isn't in memory yet. Quick when nothing changed. A failed match (offline)
    /// leaves the cards searchable, and is tried again the next time the screen opens.
    func load() async {
        guard !isFixed else { return }
        while let running = loading { await running.value }
        let task = Task { @MainActor in
            await self.read()
            self.loading = nil
        }
        loading = task
        await task.value
    }

    private func read() async {
        access = source.status()
        guard access.canRead else {
            index = WhoContactIndex()
            matches = WhoContactMatches()
            readVersion = nil
            matchedFor = nil
            return
        }
        if readVersion != version {
            let reading = version
            index = await ContactsOnLore.index(await source.fetch())
            readVersion = reading
            matchedFor = nil
        }
        guard let me = owner(), matchedFor != me else { return }
        guard let found = try? await ContactsOnLore.matches(for: index.contacts, match: match), owner() == me else { return }
        matches = found
        matchedFor = me
    }

    /// The row's tap: iOS asks, once. Then the contacts are there to search.
    func ask() async {
        guard !isFixed else { return }
        _ = await source.request()
        await load()
    }

    /// More contacts were picked for Lore to see.
    func reload() async {
        version += 1
        await load()
    }
}

// MARK: - Your past nights

/// Who you usually go out with, for the faces. Drawn at once from this phone, then again with the
/// server's tags: the phone only keeps the tags added since launch, so without them a friend on Lore
/// would come back as just a name.
@MainActor
final class WhoHistory: ObservableObject {
    @Published private(set) var past: [WhoPastPerson] = []
    @Published private(set) var usual: [WhoPastPerson] = []

    init() {}

    /// Made-up people (screenshots).
    init(fixed usual: [WhoPastPerson]) {
        past = usual
        self.usual = usual
    }

    /// How many of your latest nights are asked about.
    static let nightsAsked = 60

    func load(evenings: [Evening], nightTags: [String: [NightTag]], excludingNight: String?, nightDate: String,
              fetch: ([String]) async -> NightTagFetch = { await NightTagFetch.load(nightIds: $0) }) async {
        show(evenings, nightTags, excludingNight, nightDate)
        let ids = evenings.sorted { $0.date > $1.date }.map(\.id)
            .filter { $0 != excludingNight && SupabaseAPI.isUUID($0) }.prefix(Self.nightsAsked)
        guard !ids.isEmpty, case .loaded(let server) = await fetch(Array(ids)), !Task.isCancelled else { return }
        show(evenings, nightTags.merging(server) { local, server in server + local }, excludingNight, nightDate)
    }

    private func show(_ evenings: [Evening], _ tags: [String: [NightTag]], _ night: String?, _ date: String) {
        past = whoPastPeople(evenings: evenings, nightTags: tags, excludingNight: night)
        usual = UsualPeople.people(evenings: evenings, nightTags: tags, excludingNight: night, nightDate: date)
    }
}

// MARK: - The contacts row

/// "Search your contacts too", "Turn on contacts in Settings" or "Add more contacts"
/// (`WhoContactsRow` decides which, and whether it shows).
struct WhoContactsNudge: View {
    let row: WhoContactsRow
    @ObservedObject var book: WhoContactBook
    @State private var asking = false
    @State private var pickingMore = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        WhoActionRow(symbol: "person.crop.circle.badge.plus", title: row.title,
                     trailing: row == .ask ? FirstRunCopy.continueAction : nil) {
            switch row {
            case .ask:
                guard !asking else { return }
                asking = true
                Task { @MainActor in
                    await book.ask()
                    asking = false
                }
            case .settings:
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            case .addMore:
                pickingMore = true
            }
        }
        .modifier(WhoAddMoreContacts(isPresented: $pickingMore) { Task { await book.reload() } })
        .accessibilityIdentifier("who.contacts")
    }
}

/// iOS 18's own list for limited access, showing only the contacts Lore can't see yet. No app can
/// widen limited access any other way.
struct WhoAddMoreContacts: ViewModifier {
    @Binding var isPresented: Bool
    let onDone: () -> Void

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.contactAccessPicker(isPresented: $isPresented) { _ in onDone() }
        } else {
            content
        }
    }
}
