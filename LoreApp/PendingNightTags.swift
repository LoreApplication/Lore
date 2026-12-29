import Foundation
import CryptoKit
import LoreCore

// Someone added to a night who isn't on Lore yet gets the night when they join, through a claim
// token in their invite link (supabase/migrations/20261213225931_pending_night_tags.sql).
// Phone numbers on profiles aren't verified, so nothing is ever claimed by a profile's number:
// the number is kept on the server only as a SHA-256 hash, and the night goes to whoever opens
// the link and signs in. The one exception is a number the account verified with Supabase Auth
// (an SMS code): claim_pending_night_tags_by_phone matches that against the hashes, so someone
// added by number gets the night with no link (20261217210000; `NightClaimRunner.runByPhone`).

// MARK: - The number's hash

enum PhoneHash {
    /// Lowercase hex SHA-256 of the E.164 number ("+15552010001"). The raw number never leaves
    /// the phone for this; `pending_night_tags.phone_hash` only accepts this shape.
    static func sha256Hex(_ e164: String) -> String {
        SHA256.hash(data: Data(e164.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Someone waiting to join

/// A person on the night who isn't on Lore yet, as "Who was there?" keeps them while it is open.
/// Only in memory: the number is never uploaded (only its hash, with the claim row).
struct PendingPerson: Equatable {
    /// What the night calls them (the typed person's name).
    let name: String
    /// The number to text, as typed or as on the contact card. Nil for a name on its own.
    var phone: String?
    /// The claim token, once the server made one for them.
    var token: String?
    /// An invite went out (a text was sent, or the link was shared).
    var invited = false
    /// The night this person's invite is about, when it isn't the batch's one night (the invite
    /// inbox on Activity sends many people at once, each for their own night).
    var nightId: String?
    var nightTitle: String?

    var key: String { whoKey(name) }
    var e164: String? { phone.flatMap(PhoneNumber.e164) }
    var phoneHash: String? { e164.map(PhoneHash.sha256Hex) }
}

/// Everyone on a night while "Who was there?" is open: the people (tags and names, as saved),
/// what is known about those who aren't on Lore, and the matched contacts and numbers (for
/// Follow). The screen's decisions, kept out of the view so they can be tested.
struct WhoNightState {
    var people: WhoPeople
    /// By `whoKey` of their name.
    var pending: [String: PendingPerson] = [:]
    /// Matched cards and numbers, newest last.
    var results: [ContactPickResult] = []

    /// Tags whoever is on Lore and adds everyone else by name, with the number to text. Returns a
    /// sentence when someone couldn't be added.
    @discardableResult
    mutating func apply(_ new: [ContactPickResult]) -> String? {
        var kept: [ContactPickResult] = []
        var problem: String?
        for r in new {
            switch r.outcome {
            case .tag(let friend, _):
                people.tag(friend)
                kept.append(r)
            case .confirm(let friend, _):
                // On the night already: there's nothing to ask.
                let isOn = people.tagged.contains { $0.id == friend.id }
                kept.append(isOn ? ContactPickResult(contact: r.contact, outcome: .tag(friend, following: false)) : r)
            case .follow(_, let name), .invite(let name):
                guard let added = add(r.contact, as: name) else {
                    problem = "\(WhoIcon(pending: name).name) is already on this night."
                    continue
                }
                if case .invite = r.outcome, added != name {
                    kept.append(ContactPickResult(contact: r.contact, outcome: .invite(name: added)))
                } else {
                    kept.append(r)
                }
            }
        }
        let ids = Set(new.map(\.id))
        results = results.filter { !ids.contains($0.id) } + kept
        return problem
    }

    /// Accounts with a picked card's number that you haven't said yes or no to.
    var unconfirmed: [ContactPickResult] {
        results.filter { r in
            guard case .confirm(let friend, _) = r.outcome else { return false }
            return !people.tagged.contains { $0.id == friend.id }
        }
    }

    /// "Yes, add them".
    mutating func confirm(_ r: ContactPickResult) {
        guard case .confirm(let friend, _) = r.outcome else { return }
        apply([ContactPickResult(contact: r.contact, outcome: .tag(friend, following: false))])
    }

    /// "Someone else", or saved without an answer: on the night by name, with their number.
    @discardableResult
    mutating func decline(_ r: ContactPickResult) -> String? {
        guard case .confirm(_, let name) = r.outcome else { return nil }
        return apply([ContactPickResult(contact: r.contact, outcome: .invite(name: name))])
    }

    /// Adds a card by the name the night calls them, and returns that name. A second Sam goes on by
    /// their full name (they were dropped without a word); a Sam who was only a name gets this
    /// card's number. Nil when both names are taken.
    private mutating func add(_ contact: PickedContact, as name: String) -> String? {
        for wanted in [name, contact.title] {
            let clean = WhoIcon(pending: wanted).name
            if people.addPending(clean) {
                pending[whoKey(clean)] = PendingPerson(name: clean, phone: contact.textPhone)
                return clean
            }
            guard people.pending.contains(where: { whoKey($0) == whoKey(clean) }) else { continue }
            let there = pending[whoKey(clean)] ?? PendingPerson(name: clean)
            if there.phone == nil, !there.invited {
                pending[whoKey(clean)] = PendingPerson(name: clean, phone: contact.textPhone)
                return clean
            }
            if there.phone != nil, there.phone == contact.textPhone { return clean }
        }
        return nil
    }

    /// Undo: puts back the one person who was just taken off, as they were `before`. Everything
    /// changed since stays.
    mutating func putBack(_ icon: WhoIcon, from before: WhoNightState) {
        switch icon.kind {
        case .lore(let friend):
            people.tag(friend)
            results += before.results.filter { $0.account?.id == friend.id && !results.map(\.id).contains($0.id) }
        case .pending:
            people.addPending(icon.name)
            let key = whoKey(icon.name)
            if pending[key] == nil { pending[key] = before.pending[key] }
            let have = Set(results.map(\.id))
            results += before.results.filter { r in
                guard case .invite(let name) = r.outcome else { return false }
                return whoKey(name) == key && !have.contains(r.id)
            }
        }
    }

    /// "+ Add 'Theo'": a name on its own. Returns a sentence when they can't be added.
    mutating func addNameOnly(_ name: String) -> String? {
        let clean = WhoIcon(pending: name).name
        if clean.isEmpty { return "Add their name." }
        guard people.addPending(clean) else { return "\(clean) is already on this night." }
        pending[whoKey(clean)] = PendingPerson(name: clean)
        return nil
    }

    /// Takes someone off the night (and their matched card).
    mutating func remove(_ icon: WhoIcon) {
        people.remove(icon)
        switch icon.kind {
        case .lore(let friend):
            results.removeAll { $0.account?.id == friend.id }
        case .pending:
            let key = whoKey(icon.name)
            pending[key] = nil
            results.removeAll { r in
                if case .invite(let name) = r.outcome { return whoKey(name) == key }
                return false
            }
        }
    }

    /// Numbers already on the night, so the same one isn't added twice.
    var addedPhones: [String] {
        pending.values.compactMap(\.phone) + results.compactMap(\.contact.textPhone)
    }

    var invitedKeys: Set<String> { Set(pending.values.filter(\.invited).map(\.key)) }

    /// Everyone on the night who isn't on Lore yet, in order.
    var waiting: [PendingPerson] {
        people.pending.map { pending[whoKey($0)] ?? PendingPerson(name: $0) }
    }

    /// Who "Send the night to …" goes to after saving: everyone not on Lore who hasn't had their
    /// invite yet. Those with a number get a text; a name on its own gets the share sheet.
    var invitees: [PendingPerson] { waiting.filter { !$0.invited } }
}

/// Makes (once) and remembers each pending person's claim token for one night. Without a night
/// on the server, or before the migration is applied, it makes none, and every invite falls
/// back to the plain link (`pendingInviteAction` with no token). Its methods run on the main actor.
final class PendingTokenMaker {
    typealias Create = (_ nightId: String, _ name: String, _ phoneHash: String?) async throws -> String

    let nightId: String?
    private let create: Create
    /// Set once the server said it has no `pending_night_tags` yet: stop asking this session.
    private(set) var unavailable = false
    /// Tokens made, by person (`whoKey` of their name).
    private(set) var tokens: [String: String] = [:]
    private var inFlight: [String: Task<String?, Never>] = [:]
    /// People whose last try got no answer: the row may be there, with only its reply lost.
    private var unanswered: Set<String> = []
    /// People whose spot isn't held yet: the night hasn't reached the server, or there was no answer.
    private var notHeld: Set<String> = []
    /// The night's own save can still be on its way when the first invite goes out, and until it lands
    /// the server refuses the row: asked again after each of these. Tests shorten it.
    var waitsForTheNight: [UInt64] = [1_000_000_000, 1_500_000_000, 2_500_000_000]
    /// Set for a night saved before: a person on it may have a row already, with a link out. It's looked
    /// for before one is made, and never taken back here (`editPeople` does that, once saved).
    var usesRowsOnTheNight = false
    /// People whose row was on the night already.
    private var alreadyThere: Set<String> = []
    /// The token of a row already on the night for this name. Tests swap it.
    var find: (_ nightId: String, _ name: String) async -> String? = { night, name in
        await SupabaseAPI.shared.fetchPendingNightTags(nightId: night)
            .last { whoKey($0.displayName) == whoKey(name) }
            .flatMap { Invite.normalizedClaimToken($0.token) }
    }

    init(nightId: String?,
         create: @escaping Create = { try await SupabaseAPI.shared.createPendingNightTag(nightId: $0, displayName: $1, phoneHash: $2) }) {
        self.nightId = nightId
        self.create = create
    }

    /// The token for this person: theirs already, else a new one (one request per person, even
    /// when asked twice at once). Nil when none can be made.
    @MainActor
    func token(for person: PendingPerson) async -> String? {
        if let t = person.token ?? tokens[person.key] { return t }
        if let running = inFlight[person.key] { return await running.value }
        // Their own night when they have one, else the one this maker was made for.
        guard !unavailable, let nightId = person.nightId ?? self.nightId, SupabaseAPI.isUUID(nightId) else { return nil }
        let create = self.create
        let find = self.find
        let retrying = unanswered.contains(person.key)
        let askFirst = retrying || usesRowsOnTheNight
        let task = Task<String?, Never> { @MainActor in
            // Asked again after a lost reply: use the row it made instead of adding them twice.
            if askFirst, let made = await find(nightId, person.name) {
                self.unanswered.remove(person.key)
                if !retrying { self.alreadyThere.insert(person.key) }
                return made
            }
            var waits = self.waitsForTheNight[...]
            while true {
                do {
                    let token = try await create(nightId, person.name, person.phoneHash)
                    self.unanswered.remove(person.key)
                    return token
                } catch let error as SupabaseAPI.Err {
                    if case .missingTable = error { self.unavailable = true }
                    if case .http(let status, _, _) = error, status == 404 { self.unavailable = true }
                    guard Self.meansNoNightYet(error) else { return nil }
                    guard let wait = waits.popFirst() else {
                        self.notHeld.insert(person.key)
                        return nil
                    }
                    try? await Task.sleep(nanoseconds: wait)
                } catch {
                    self.unanswered.insert(person.key)
                    self.notHeld.insert(person.key)
                    return nil
                }
            }
        }
        notHeld.remove(person.key)
        inFlight[person.key] = task
        let token = await task.value
        inFlight[person.key] = nil
        if let token { tokens[person.key] = token }
        return token
    }

    /// Why their invite can't go yet, or nil when it can. Sent now it would say "you were there" with a
    /// link that has no night in it, and they'd join to an empty Lore. (Before the migration, or when the
    /// server won't make a row at all, the plain link still goes.)
    @MainActor
    func holdUp(for person: PendingPerson) -> String? { notHeld.contains(person.key) ? Self.notHeldLine : nil }

    /// Not your night (42501) or no such night (23503): how the server answers about one it doesn't have.
    private static func meansNoNightYet(_ error: SupabaseAPI.Err) -> Bool {
        if case .http(_, let code, _) = error { return code == "42501" || code == "23503" }
        return false
    }

    static let notHeldLine = "Your night is still saving, so their link isn't ready. Try again in a moment."

    /// Takes them off the night on the server too (their row), if one was made.
    @MainActor
    func forget(_ name: String, delete: (String) async -> Void = { await SupabaseAPI.shared.deletePendingNightTag(token: $0) }) async {
        let key = whoKey(name)
        if let running = inFlight[key] { _ = await running.value }
        guard !alreadyThere.contains(key), let token = tokens.removeValue(forKey: key) else { return }
        await delete(token)
    }

    /// Every row this session made is taken back (Skip on "Who was there?"), except those of
    /// people already texted from the screen (`keeping`, by `whoKey`): their link is out, so it
    /// keeps working.
    @MainActor
    func forgetAll(keeping: Set<String> = [],
                   delete: (String) async -> Void = { await SupabaseAPI.shared.deletePendingNightTag(token: $0) }) async {
        for (key, running) in inFlight where !keeping.contains(key) { _ = await running.value }
        for key in Array(tokens.keys) where !keeping.contains(key) && !alreadyThere.contains(key) {
            if let token = tokens.removeValue(forKey: key) { await delete(token) }
        }
    }
}

// MARK: - The token from a link, until it is claimed

/// The claim token an invite link brought, kept on this phone until it is claimed after sign-up
/// or log-in. Thirty days at most, as the server's tokens.
struct PendingClaimStore {
    static let tokenKey = "lore.pendingClaim.token"
    static let savedKey = "lore.pendingClaim.savedAt"
    /// Whose it is: the account that opened the link, or the first one to try to claim it. Empty while
    /// it was opened signed out and nobody has. Missing for one saved before this was kept.
    static let accountKey = "lore.pendingClaim.account"
    static let keepFor: TimeInterval = 30 * 24 * 60 * 60

    var defaults: UserDefaults = .standard

    /// `openedBy` nil: signed out. (The last account's id can still be on the phone then.)
    func save(_ raw: String, now: Date = Date(),
              openedBy: String? = SupabaseAPI.shared.isLoggedIn ? SupabaseAPI.shared.userId : nil) {
        guard let token = Invite.normalizedClaimToken(raw) else { return }
        defaults.set(openedBy?.lowercased() ?? "", forKey: Self.accountKey)
        defaults.set(token, forKey: Self.tokenKey)
        defaults.set(now.timeIntervalSince1970, forKey: Self.savedKey)
    }

    /// The token, unless it is older than `keepFor` (then it is dropped).
    func current(now: Date = Date()) -> String? {
        guard let token = defaults.string(forKey: Self.tokenKey) else { return nil }
        let saved = defaults.double(forKey: Self.savedKey)
        if saved > 0, now.timeIntervalSince1970 - saved > Self.keepFor {
            clear()
            return nil
        }
        return Invite.normalizedClaimToken(token)
    }

    /// The token, if `account` may claim it: it is theirs, or it waits for whoever signs in next.
    /// Then it becomes theirs, so a try that couldn't reach the server never leaves it for the next
    /// account on this phone.
    func claimable(by account: String?, now: Date = Date()) -> String? {
        guard let token = current(now: now) else { return nil }
        let owner = defaults.string(forKey: Self.accountKey) ?? ""
        guard owner.isEmpty || owner == account?.lowercased() else { return nil }
        if owner.isEmpty, let account { defaults.set(account.lowercased(), forKey: Self.accountKey) }
        return token
    }

    /// A token waits that `account` may claim.
    func waits(for account: String?, now: Date = Date()) -> Bool {
        guard current(now: now) != nil else { return false }
        let owner = defaults.string(forKey: Self.accountKey) ?? ""
        return owner.isEmpty || owner == account?.lowercased()
    }

    /// Opened signed out and not yet anyone's: it is for the person signing up or in now, not for
    /// the account that was on this phone before them.
    var waitsForNextSignIn: Bool { defaults.string(forKey: Self.accountKey) == "" }

    func clear() {
        defaults.removeObject(forKey: Self.accountKey)
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.savedKey)
    }
}

/// Claims the stored token once someone is signed in.
enum NightClaimRunner {
    enum Outcome: Equatable {
        /// No token waiting.
        case nothing
        /// The night is theirs now: "Noah added you to a night" opens on `nightId` (this line
        /// when the night can't be shown).
        case claimed(notice: String, nightId: String? = nil)
        /// The server said no (used, expired, their own link, a block): one line, without saying which.
        case refused
        /// Couldn't ask (offline, or `claim_pending_night_tag` isn't deployed yet): the token is
        /// kept and tried again at the next launch or sign-in.
        case keptForLater
    }

    typealias Claim = (String) async throws -> NightClaimStatus

    static func run(store: PendingClaimStore = PendingClaimStore(),
                    account: String? = SupabaseAPI.shared.userId,
                    claim: Claim = { try await SupabaseAPI.shared.claimPendingNightTag(token: $0) }) async -> Outcome {
        guard let token = store.claimable(by: account) else { return .nothing }
        do {
            let status = try await claim(token)
            // A second invite link opened while this one was out waits its own turn.
            if store.current() == token { store.clear() }
            if let notice = nightClaimNotice(status) {
                guard case .claimed(_, let nightId) = status else { return .refused }
                return .claimed(notice: notice, nightId: nightId)
            }
            return .refused
        } catch let error as SupabaseAPI.Err where error.isMissingFunction {
            // The migration isn't applied yet: quietly keep it for later.
            return .keptForLater
        } catch {
            return .keptForLater
        }
    }

    typealias ClaimByPhone = () async throws -> [String?]

    /// Nights this account was added to by phone number (no link needed), once its number is
    /// verified: the server matches it to the invite rows' number hashes. Nothing to keep on the
    /// phone, so any failure (offline, or the function not deployed yet) is `.nothing` and the
    /// next launch or sign-in asks again.
    static func runByPhone(claim: ClaimByPhone = { try await SupabaseAPI.shared.claimPendingNightTagsByPhone() })
        async -> Outcome {
        guard let titles = try? await claim(), let notice = nightsClaimedByPhoneNotice(titles) else { return .nothing }
        return .claimed(notice: notice)
    }
}

// MARK: - The night in the invite (InviteNightPreview.swift in LoreCore)

extension InviteNightPreview.Stop {
    /// A stop as logged or edited: its name, subtype (someone's place) and map spot.
    init(_ draft: StopDraft) {
        self.init(name: draft.name, subtype: draft.subtype, latitude: draft.latitude, longitude: draft.longitude)
    }
}

extension InviteNightPreview {
    /// The night's preview as the phone has it. Privacy is left unknown (so nothing shows) until
    /// `InvitePreviewLoader.resolved` reads it from the server.
    init(title: String, date: String, drafts: [StopDraft]) {
        self.init(title: title, date: date, isPrivate: nil, stops: drafts.map(InviteNightPreview.Stop.init))
    }
}

enum InvitePreviewLoader {
    /// The preview with the night's privacy read fresh from the server, just before the text goes
    /// out: a night made private a minute ago shows nothing. When it can't be read (offline, or
    /// the night isn't on the server), it stays unknown, which shows nothing either.
    @MainActor
    static func resolved(_ preview: InviteNightPreview?, nightId: String?,
                         visibility: OwnNightVisibility = .shared,
                         photoCount: (String) async -> Int? = { await SupabaseAPI.shared.myPhotoCount(nightId: $0) })
        async -> InviteNightPreview? {
        guard let preview else { return nil }
        var isPrivate: Bool?
        var photos: Int?
        if let nightId, SupabaseAPI.isServerNightId(nightId) {
            // This answer only, never the shared cache: a failed read leaves the cache as it was
            // (`OwnNightVisibility.load`), and a night made private on another phone isn't in it, so
            // a night loaded as public and then made private went out with its title and stops on a
            // flaky connection.
            isPrivate = await visibility.fetch([nightId])?[nightId.lowercased()]
            // Only what has reached the server: a photo still on this phone isn't there to see.
            if isPrivate == false { photos = await photoCount(nightId) }
        }
        return InviteNightPreview(title: preview.title, date: preview.date, isPrivate: isPrivate, stops: preview.stops,
                                  photoCount: photos)
    }
}

// MARK: - An invite link pasted into sign-up

enum PastedInviteHandler {
    /// Not used by sign-up since open sign-up removed its Invite code box (20261220050000); kept
    /// for a code entry that may come back. An invite link pasted into that box:
    /// its claim token is kept for after sign-up (`PendingClaimStore`), and the code it carries is
    /// returned for the box ("" when the link has none). Nil for anything that isn't an invite
    /// link, a typed code included: then the box keeps what was typed.
    ///
    /// Lore's invite page address with a code (`InviteLink.parse(pasted:)`, the Universal Link
    /// form, #319) is read first: it also takes `/Lore/invite` and a link wrapped in a sentence's
    /// punctuation. Anything else `Invite.pasted` reads (#308: `lore://invite/…`, a link with only
    /// a claim token) comes next.
    static func take(_ typed: String, store: PendingClaimStore = PendingClaimStore()) -> String? {
        if let link = InviteLink.parse(pasted: typed), let code = link.code {
            if let token = link.claimToken { store.save(token) }
            return code
        }
        guard let pasted = Invite.pasted(typed) else { return nil }
        if let token = pasted.claimToken { store.save(token) }
        return pasted.code ?? ""
    }
}

// MARK: - Name-only people: linking Theo once (NameOnlyPeople.swift in LoreCore)

/// What "Link" changed, for Undo: each night's change, the waiting-invite tokens it made (for
/// a contact) and its server writes, so Undo can wait for them before taking them back.
final class NameOnlyLinkUndo {
    let changes: [NameOnlyLinkChange]
    var tokens: [String] = []
    /// The card's number hash, for a contact link (its invites are remembered by it).
    var phoneHash: String?
    var writes: Task<Void, Never>?
    /// Undo was tapped: a link still waiting for its night's first save isn't sent.
    var undone = false

    init(changes: [NameOnlyLinkChange]) { self.changes = changes }
}

/// The server writes a link makes, swappable in tests (which never touch the network). Each
/// returns a sentence for the sync banner when it fails.
struct NameOnlyLinkWriter {
    var person: (_ nightId: String, _ person: String) async -> String?
    var tag: (_ nightId: String, _ friendId: String) async -> String?
    /// A waiting invite row for a contact (no text is sent). Returns its token.
    var invite: (_ nightId: String, _ name: String, _ phoneHash: String?) async -> String?
    var untag: (_ nightId: String, _ friendId: String) async -> String?
    var uninvite: (_ token: String) async -> Void
    /// Once they're tagged by account: the night's waiting invite rows for that name go.
    var clearInvites: (_ nightId: String, _ name: String) async -> Void

    static let live = NameOnlyLinkWriter(
        person: { night, person in
            guard SupabaseAPI.isUUID(night) else { return nil }
            do {
                try await SupabaseAPI.shared.updateNightPerson(id: night, person: person)
                return nil
            } catch {
                return saveFailureMessage(error, lead: "Who you were with didn't save.")
            }
        },
        tag: { night, friend in await SupabaseAPI.shared.addNightTags(friendIds: [friend], nightId: night) },
        invite: { night, name, hash in
            guard SupabaseAPI.isUUID(night) else { return nil }
            return try? await SupabaseAPI.shared.createPendingNightTag(nightId: night, displayName: name, phoneHash: hash)
        },
        untag: { night, friend in
            do {
                try await SupabaseAPI.shared.removeNightTag(nightId: night, friendId: friend)
                return nil
            } catch {
                // They stay tagged on the server, and can see the night: never silent.
                return "Undo didn't untag your friend. \(plainMessage(error, fallback: "Try again."))"
            }
        },
        uninvite: { token in await SupabaseAPI.shared.deletePendingNightTag(token: token) },
        clearInvites: { night, name in
            let key = nameOnlyKey(name)
            for row in await SupabaseAPI.shared.fetchPendingNightTags(nightId: night) where nameOnlyKey(row.displayName) == key {
                await SupabaseAPI.shared.deletePendingNightTag(token: row.token)
            }
        })

    /// Writes nothing (tests and screenshots).
    static let none = NameOnlyLinkWriter(person: { _, _ in nil }, tag: { _, _ in nil }, invite: { _, _, _ in nil },
                                         untag: { _, _ in nil }, uninvite: { _ in }, clearInvites: { _, _ in })
}

/// The "Is this the Theo…?" questions you answered (Link or Someone else), so none is asked twice.
/// Only on this phone.
struct NameOnlyAnswerStore {
    static let key = "lore.nameOnly.answeredOffers"
    var defaults: UserDefaults = .standard

    var answered: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }

    func answer(_ id: String) {
        var ids = defaults.stringArray(forKey: Self.key) ?? []
        guard !ids.contains(id) else { return }
        ids.append(id)
        // Old answers can go: their invite rows expire after 30 days anyway.
        defaults.set(Array(ids.suffix(200)), forKey: Self.key)
    }

    static let invitesKey = "lore.nameOnly.contactInvites"

    /// Nights where a linked card (by its number's hash) already has a waiting invite, so the
    /// same link isn't offered twice.
    func invitedNights(phoneHash: String) -> Set<String> {
        Set((defaults.stringArray(forKey: Self.invitesKey) ?? []).compactMap { entry in
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            return parts.count == 2 && parts[1] == phoneHash ? parts[0] : nil
        })
    }

    func recordInvite(nightId: String, phoneHash: String) {
        var all = defaults.stringArray(forKey: Self.invitesKey) ?? []
        let entry = nightId + "|" + phoneHash
        guard !all.contains(entry) else { return }
        all.append(entry)
        defaults.set(Array(all.suffix(500)), forKey: Self.invitesKey)
    }

    func forgetInvite(nightId: String, phoneHash: String) {
        let entry = nightId + "|" + phoneHash
        defaults.set((defaults.stringArray(forKey: Self.invitesKey) ?? []).filter { $0 != entry }, forKey: Self.invitesKey)
    }
}
