import Foundation
import CryptoKit
import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
@preconcurrency import Contacts
import LoreCore

// Someone added to a night who isn't on Lore yet gets the night when they join, through a claim
// token in their invite link (supabase/migrations/20261212190000_pending_night_tags.sql).
// Phone numbers on profiles aren't verified, so nothing is ever claimed by phone number: the
// number is kept on the server only as a SHA-256 hash, and the night goes to whoever opens the
// link and signs in.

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

    /// Tags whoever is on Lore and adds everyone else by name, with the number to text.
    mutating func apply(_ new: [ContactPickResult]) {
        for r in new {
            switch r.outcome {
            case .tag(let friend, _):
                people.tag(friend)
            case .follow(_, let name), .invite(let name):
                if people.addPending(name) {
                    let clean = WhoIcon(pending: name).name
                    pending[whoKey(clean)] = PendingPerson(name: clean, phone: r.contact.textPhone)
                }
            }
        }
        let ids = Set(new.map(\.id))
        results = results.filter { !ids.contains($0.id) } + new
    }

    /// "Just add their name". Returns a sentence when they can't be added.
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

    /// Who the invite step after saving texts: people with a number not invited yet.
    var invitees: [PendingPerson] { waiting.filter { $0.phone != nil && !$0.invited } }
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
        guard !unavailable, let nightId, SupabaseAPI.isUUID(nightId) else { return nil }
        let create = self.create
        let task = Task<String?, Never> {
            do {
                return try await create(nightId, person.name, person.phoneHash)
            } catch let error as SupabaseAPI.Err {
                if case .missingTable = error { self.unavailable = true }
                if case .http(let status, _, _) = error, status == 404 { self.unavailable = true }
                return nil
            } catch {
                return nil
            }
        }
        inFlight[person.key] = task
        let token = await task.value
        inFlight[person.key] = nil
        if let token { tokens[person.key] = token }
        return token
    }

    /// Takes them off the night on the server too (their row), if one was made.
    @MainActor
    func forget(_ name: String, delete: (String) async -> Void = { await SupabaseAPI.shared.deletePendingNightTag(token: $0) }) async {
        let key = whoKey(name)
        if let running = inFlight[key] { _ = await running.value }
        guard let token = tokens.removeValue(forKey: key) else { return }
        await delete(token)
    }

    /// Every row this session made is taken back (Skip on "Who was there?").
    @MainActor
    func forgetAll(delete: (String) async -> Void = { await SupabaseAPI.shared.deletePendingNightTag(token: $0) }) async {
        for key in Array(tokens.keys) {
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
    static let keepFor: TimeInterval = 30 * 24 * 60 * 60

    var defaults: UserDefaults = .standard

    func save(_ raw: String, now: Date = Date()) {
        guard let token = Invite.normalizedClaimToken(raw) else { return }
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

    func clear() {
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.savedKey)
    }
}

/// Claims the stored token once someone is signed in.
enum NightClaimRunner {
    enum Outcome: Equatable {
        /// No token waiting.
        case nothing
        /// The night is theirs now; show this line.
        case claimed(notice: String)
        /// The server said no (used, expired, their own link, a block). Nothing to show.
        case refused
        /// Couldn't ask (offline, or `claim_pending_night_tag` isn't deployed yet): the token is
        /// kept and tried again at the next launch or sign-in.
        case keptForLater
    }

    typealias Claim = (String) async throws -> NightClaimStatus

    static func run(store: PendingClaimStore = PendingClaimStore(),
                    claim: Claim = { try await SupabaseAPI.shared.claimPendingNightTag(token: $0) }) async -> Outcome {
        guard let token = store.current() else { return .nothing }
        do {
            let status = try await claim(token)
            store.clear()
            if let notice = nightClaimNotice(status) { return .claimed(notice: notice) }
            return .refused
        } catch let error as SupabaseAPI.Err where error.isMissingFunction {
            // The migration isn't applied yet: quietly keep it for later.
            return .keptForLater
        } catch {
            return .keptForLater
        }
    }
}

// MARK: - QR code

enum InviteQR {
    /// The link as a QR code, drawn sharp at any size (black on white, as scanners expect).
    /// Made on the phone with CoreImage, so it works offline.
    static func image(for text: String, scale: CGFloat = 12) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Address book search by name

enum ContactNameSearch {
    /// Cards whose name matches what was typed and that have a number, at most 20. Nil when
    /// Contacts is off (denied, or the person said no just now): the caller goes straight to
    /// the other ways to add someone. Asks for access in context the first time.
    static func search(_ name: String) async -> [PickedContact]? {
        switch ContactSync.permissionStatus() {
        case .denied: return nil
        case .notDetermined:
            guard await ContactSync.requestAccess() else { return nil }
        case .granted: break
        }
        let q = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return await withCheckedContinuation { (cont: CheckedContinuation<[PickedContact], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let keys: [CNKeyDescriptor] = [
                    CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
                    CNContactNicknameKey as CNKeyDescriptor,
                    CNContactGivenNameKey as CNKeyDescriptor,
                    CNContactPhoneNumbersKey as CNKeyDescriptor,
                ]
                let predicate = CNContact.predicateForContacts(matchingName: q)
                let found = (try? CNContactStore().unifiedContacts(matching: predicate, keysToFetch: keys)) ?? []
                let picks = found.map { PickedContact($0) }.filter { !$0.phones.isEmpty }
                cont.resume(returning: Array(picks.prefix(20)))
            }
        }
    }
}
