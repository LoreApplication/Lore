import Foundation

// MARK: - Who was there: everyone on the night, as icons
//
// "Who was there?" shows everyone added as a row of avatar circles. The night's saved data
// doesn't change shape: Lore users are night tags, and everyone else is a name in the typed
// person ("with") text, exactly as before, so the feed, cards and recap read it as they always
// have. `WhoPeople` is the one place that turns (person, tagged) into the icons and back.

/// The people on a night being edited: the tagged Lore accounts, then the names of people who
/// aren't on Lore (from the typed person).
public struct WhoPeople: Equatable {
    public private(set) var tagged: [SBFriend]
    /// Names in the typed person that aren't a tagged account's name, in order.
    public private(set) var pending: [String]

    /// Reads a night's typed person and tags. A name in the typed person that is also a tagged
    /// account's name is that account, not a second person ("Sam, jo_r and Maya" with Sam and
    /// jo_r tagged is one pending person, Maya).
    public init(person: String, tagged: [SBFriend]) {
        var seen = Set<String>()
        let unique = tagged.filter { seen.insert($0.id).inserted }
        let taken = Set(unique.map { whoKey(whoName(of: $0)) })
        var names: [String] = []
        var keys = Set<String>()
        for name in personNames(person) {
            let k = whoKey(name)
            if taken.contains(k) || !keys.insert(k).inserted { continue }
            names.append(name)
        }
        self.tagged = unique
        self.pending = names
    }

    /// The typed person to save. With nobody pending it is empty, so the night's person comes
    /// from its tags (`resolvedPerson`). Otherwise it is every name, tagged first, in full
    /// (`joinedPersonNames`): for someone who isn't on Lore it is the night's only record of
    /// them. This is the same text "From contacts" wrote before the icons.
    public var person: String {
        pending.isEmpty ? "" : joinedPersonNames(tagged.map(whoName(of:)) + pending)
    }

    /// The typed person after the tags changed from `old` to `new` somewhere else (the friend
    /// search sheet edits the tags directly): the names of anyone untagged come out, anyone newly
    /// tagged goes in, and the people who aren't on Lore stay. Unchanged tags give the same text.
    public static func person(_ person: String, retaggedFrom old: [SBFriend], to new: [SBFriend]) -> String {
        let pending = WhoPeople(person: person, tagged: old + new).pending
        var people = WhoPeople(person: "", tagged: new)
        for name in pending { people.addPending(name) }
        return people.person
    }

    /// Whether this name is already on the night, tagged or pending (case and spacing ignored).
    public func contains(name: String) -> Bool {
        let k = whoKey(name)
        guard !k.isEmpty else { return false }
        return pending.contains { whoKey($0) == k } || tagged.contains { whoKey(whoName(of: $0)) == k }
    }

    /// Tags an account (once). Returns false when they were already tagged. A pending person
    /// with the same name stays: two people can share a first name.
    @discardableResult
    public mutating func tag(_ friend: SBFriend) -> Bool {
        guard !tagged.contains(where: { $0.id == friend.id }) else { return false }
        tagged.append(friend)
        return true
    }

    /// Adds someone who isn't on Lore. Returns false for a blank name or one already on the night.
    @discardableResult
    public mutating func addPending(_ name: String) -> Bool {
        let n = whoSpaced(name)
        guard !n.isEmpty, !contains(name: n) else { return false }
        pending.append(n)
        return true
    }

    public mutating func untag(id: String) {
        tagged.removeAll { $0.id == id }
    }

    public mutating func removePending(_ name: String) {
        let k = whoKey(name)
        pending.removeAll { whoKey($0) == k }
    }

    /// Removes whoever an icon stands for.
    public mutating func remove(_ icon: WhoIcon) {
        switch icon.kind {
        case .lore(let friend): untag(id: friend.id)
        case .pending: removePending(icon.name)
        }
    }

    /// The icons, tagged first. `invited` holds the keys (`whoKey`) of pending people who were
    /// sent an invite.
    public func icons(invited: Set<String> = []) -> [WhoIcon] {
        tagged.map { WhoIcon(lore: $0) }
            + pending.map { WhoIcon(pending: $0, invited: invited.contains(whoKey($0))) }
    }
}

/// One avatar circle on "Who was there?".
public struct WhoIcon: Identifiable, Equatable {
    public enum Kind: Equatable {
        case lore(SBFriend)
        /// Not on Lore yet. `invited` once an invite was sent.
        case pending(invited: Bool)
    }

    public let id: String
    /// Their name in full: the account's display name (else username), or the typed name.
    public let name: String
    public let kind: Kind

    public init(lore friend: SBFriend) {
        id = "lore:" + friend.id
        name = whoName(of: friend)
        kind = .lore(friend)
    }

    public init(pending name: String, invited: Bool = false) {
        id = "name:" + whoKey(name)
        self.name = whoSpaced(name)
        kind = .pending(invited: invited)
    }

    /// The name under the circle: the first word ("Priya" for "Priya Shah").
    public var shortName: String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    /// Up to two letters: first and last word's first letter ("PS"), one for a single word, "#"
    /// for a name without letters.
    public var initials: String { whoInitials(name) }

    public var isOnLore: Bool {
        if case .lore = kind { return true }
        return false
    }

    /// What VoiceOver reads for the circle, which removes them when tapped:
    /// "Sam, on Lore, remove", "Jordan, invited, not on Lore yet, remove".
    public var accessibilityLabel: String {
        switch kind {
        case .lore: return "\(name), on Lore, remove"
        case .pending(invited: true): return "\(name), invited, not on Lore yet, remove"
        case .pending(invited: false): return "\(name), not on Lore yet, remove"
        }
    }
}

/// The name a tagged account goes by on a night: display name, else username (as `shownName`).
public func whoName(of friend: SBFriend) -> String {
    if let d = friend.displayName, !d.trimmingCharacters(in: .whitespaces).isEmpty { return whoSpaced(d) }
    return friend.username
}

/// A name as compared on a night: single-spaced, case-folded.
public func whoKey(_ name: String) -> String {
    whoSpaced(name).lowercased()
}

func whoSpaced(_ s: String) -> String {
    s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

/// "Priya Shah" -> "PS", "Dev" -> "D", "the crew" -> "TC", "42" -> "#".
public func whoInitials(_ name: String) -> String {
    let words = whoSpaced(name).split(separator: " ")
    let letters = words.compactMap { $0.first(where: { $0.isLetter }) }
    guard let first = letters.first else { return "#" }
    if letters.count == 1 { return String(first).uppercased() }
    return (String(first) + String(letters[letters.count - 1])).uppercased()
}

// MARK: - Phone numbers typed on "Add by phone number"

public enum PhoneNumber {
    /// The number in E.164 ("+15552010001"), or nil when it can't be one. Ten digits are a US
    /// number; eleven starting with 1 are too. Anything else needs its country code, typed with
    /// a leading "+". US area and exchange codes never start with 0 or 1.
    public static func e164(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only digits and the usual punctuation; a letter means it isn't a number.
        // Contact cards can carry invisible direction marks and non-breaking hyphens around a number.
        let allowed = CharacterSet(charactersIn: "0123456789+()-. \u{00A0}\u{2011}\u{2012}\u{2013}\u{200E}\u{200F}\u{202A}\u{202C}\u{2060}")
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let digits = trimmed.filter { $0.isASCII && $0.isNumber }
        let plus = trimmed.hasPrefix("+")
        if plus && !digits.hasPrefix("1") {
            // International: E.164 allows up to 15 digits; under 8 is too short to be real.
            return (8...15).contains(digits.count) ? "+" + digits : nil
        }
        let national: Substring
        if digits.count == 11 && digits.hasPrefix("1") {
            national = digits.dropFirst()
        } else if digits.count == 10 && !plus {
            national = Substring(digits)
        } else {
            return nil
        }
        let chars = Array(national)
        guard chars[0] >= "2", chars[3] >= "2" else { return nil }
        return "+1" + national
    }

    /// The sentence under the Phone field, or nil when the number is fine.
    public static func problem(_ raw: String) -> String? {
        let digits = raw.filter { $0.isASCII && $0.isNumber }
        if digits.isEmpty { return "Add their phone number." }
        if e164(raw) != nil { return nil }
        if !raw.trimmingCharacters(in: .whitespaces).hasPrefix("+") && digits.count != 10 && digits.count != 11 {
            return "That number doesn't look complete. For a number outside the US, start with + and the country code."
        }
        return "That doesn't look like a phone number. Check it and try again."
    }

    /// What the Phone field shows as someone types: "(555) 201-0001", "+1 (555) 201-0001",
    /// "+44 2079460958". Only the digits (and a leading "+") are kept, so the result never ends
    /// in punctuation and deleting always removes a digit.
    public static func formatted(_ typed: String) -> String {
        let plus = typed.trimmingCharacters(in: .whitespaces).hasPrefix("+")
        let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(15))
        if plus {
            if digits.hasPrefix("1") {
                let rest = String(digits.dropFirst())
                return rest.isEmpty ? "+1" : "+1 " + us(String(rest.prefix(10))) + String(rest.dropFirst(10))
            }
            return "+" + digits
        }
        if digits.count == 11 && digits.hasPrefix("1") {
            return "1 " + us(String(digits.dropFirst()))
        }
        if digits.count > 10 { return digits }
        return us(digits)
    }

    /// Up to ten digits as a US number, growing as typed: "555", "(555) 201", "(555) 201-0001".
    private static func us(_ d: String) -> String {
        let c = Array(d)
        switch c.count {
        case 0...3: return d
        case 4...6: return "(\(String(c[0..<3]))) \(String(c[3...]))"
        default: return "(\(String(c[0..<3]))) \(String(c[3..<6]))-\(String(c[6...]))"
        }
    }

    /// Whether two numbers, typed any way, are the same line: the same E.164 when both have one,
    /// else the same last ten digits (seven or more digits needed).
    public static func same(_ a: String, _ b: String) -> Bool {
        if let x = e164(a), let y = e164(b) { return x == y }
        let da = a.filter { $0.isASCII && $0.isNumber }, db = b.filter { $0.isASCII && $0.isNumber }
        guard da.count >= 7, db.count >= 7 else { return false }
        return da.suffix(10) == db.suffix(10)
    }
}

/// What "Add" on the phone sheet does with what was typed.
public enum PhoneAddCheck: Equatable {
    /// Go ahead: `name` tidied, `e164` the number to match and hash.
    case ok(name: String, e164: String)
    /// Don't add; show this sentence in the sheet.
    case problem(String)
}

/// Checks the phone sheet before anything is sent. Your own number is refused (`myPhone`, from
/// your profile), as is a number or a name already on the night.
public func phoneAddCheck(name: String, phone: String, myPhone: String?, people: WhoPeople,
                          addedPhones: [String]) -> PhoneAddCheck {
    let n = whoSpaced(name)
    if n.isEmpty { return .problem("Add their name.") }
    if n.count > 80 { return .problem("That name is too long. Use 80 characters or fewer.") }
    if let p = PhoneNumber.problem(phone) { return .problem(p) }
    guard let e164 = PhoneNumber.e164(phone) else { return .problem("That doesn't look like a phone number. Check it and try again.") }
    if let mine = myPhone, PhoneNumber.same(mine, e164) {
        return .problem("That's your own number. Add someone else's.")
    }
    if addedPhones.contains(where: { PhoneNumber.same($0, e164) }) {
        return .problem("That number is already on this night.")
    }
    if people.contains(name: n) {
        return .problem("\(n) is already on this night. Add a last name or initial to tell them apart.")
    }
    return .ok(name: n, e164: e164)
}

// MARK: - The invite that carries the night

extension Invite {
    /// The invite link, with a claim token when there is one:
    /// invite.html?code=CODE&t=TOKEN. The page passes `t` on to lore://invite/CODE?t=TOKEN.
    public static func link(code: String?, claimToken: String?) -> String {
        let base = link(code: code)
        guard let t = claimToken.flatMap(normalizedClaimToken) else { return base }
        return base + (base.contains("?") ? "&" : "?") + "t=" + t
    }

    /// A claim token is 32 hex characters (128 bits, as `pending_night_tags` makes them).
    /// Returns it lowercased, or nil for anything else.
    public static func normalizedClaimToken(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard t.count == 32, t.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return t
    }

    /// The claim token a link carries (`t`), from lore://invite/CODE?t=TOKEN or the invite page.
    public static func claimToken(from url: URL) -> String? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let t = comps.queryItems?.first(where: { $0.name.lowercased() == "t" })?.value else { return nil }
        return normalizedClaimToken(t)
    }
}

/// The text sent to someone added to a night who isn't on Lore yet. With a claim token it
/// names the night and carries the token, so they get the night when they join:
///   "Hey Priya! I added you to Friday at Trick Dog on Lore — join to see it and rank it too:
///    <link>" and the invite code on its own line.
/// Without a token (the server can't make one yet) it is the plain contact invite from before
/// (`contactInviteAction`). With no invite code it fails, as every invite does.
public func pendingInviteAction(code: String?, name: String, nightTitle: String,
                                claimToken: String?) -> InviteShareAction {
    guard let token = claimToken.flatMap(Invite.normalizedClaimToken) else {
        return contactInviteAction(code: code, name: name)
    }
    guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
        return .failed(inviteCodeMissingMessage)
    }
    let n = whoSpaced(name)
    let title = whoSpaced(nightTitle)
    let night = title.isEmpty ? "a night" : title
    let hello = n.isEmpty ? "" : "Hey \(n)! "
    return .share(message: "\(hello)I added you to \(night) on Lore — join to see it and rank it too: "
                  + Invite.link(code: code, claimToken: token)
                  + "\n\nSign up with my invite code: \(code)")
}

/// The button on someone added who isn't on Lore yet: "Text Priya an invite".
public func pendingInviteTitle(_ name: String) -> String {
    let n = whoSpaced(name)
    return n.isEmpty ? "Text them an invite" : "Text \(n) an invite"
}

// MARK: - Claiming a night after joining

/// What `claim_pending_night_tag` answered.
public enum NightClaimStatus: Equatable {
    case claimed(nightTitle: String?)
    /// Unknown, someone else's, expired, your own link, or a block: nothing to show.
    case refused
}

public func nightClaimStatus(status: String, nightTitle: String?) -> NightClaimStatus {
    status == "claimed" ? .claimed(nightTitle: nightTitle) : .refused
}

/// The line shown once a link's night is yours: "You were added to Friday at Trick Dog".
public func nightClaimNotice(_ status: NightClaimStatus) -> String? {
    guard case .claimed(let title) = status else { return nil }
    let t = whoSpaced(title ?? "")
    return t.isEmpty ? "You were added to a night" : "You were added to \(t)"
}

// MARK: - Adding someone by name

/// People you follow whose name or username contains what was typed, best first: a name that
/// starts with it before one that only contains it. Empty for under two characters.
public func friendsMatching(_ typed: String, in friends: [SBFriend], limit: Int = 3) -> [SBFriend] {
    let q = whoKey(typed)
    guard q.count >= 2 else { return [] }
    func score(_ f: SBFriend) -> Int? {
        let name = whoKey(whoName(of: f)), user = f.username.lowercased()
        if name.hasPrefix(q) || user.hasPrefix(q) { return 0 }
        if name.contains(q) || user.contains(q) { return 1 }
        return nil
    }
    return friends.compactMap { f in score(f).map { (f, $0) } }
        .enumerated()
        .sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }
        .prefix(limit).map { $0.element.0 }
}

/// What a name search of the address book found.
public enum ContactNameLookup: Equatable {
    /// Nobody, or Contacts is off: straight to the other ways to add them.
    case noMatch
    /// One card: "Jordan Lee · (555) 123-4567 — use this?"
    case one
    /// Several cards: pick one.
    case several
}

public func contactNameLookup(matches: Int) -> ContactNameLookup {
    matches == 0 ? .noMatch : (matches == 1 ? .one : .several)
}

/// A number as the app shows it: formatted when it is only digits and phone punctuation, else
/// as written ("ext 12").
public func displayPhone(_ raw: String) -> String {
    let phoneChars = CharacterSet(charactersIn: "0123456789+()-. \u{00A0}\u{2011}\u{2012}\u{2013}\u{200E}\u{200F}\u{202A}\u{202C}\u{2060}")
    let digits = raw.filter { $0.isASCII && $0.isNumber }
    guard !digits.isEmpty, raw.unicodeScalars.allSatisfy({ phoneChars.contains($0) }) else { return whoSpaced(raw) }
    return PhoneNumber.formatted(raw)
}

/// The confirm line for one address-book match: "Jordan Lee · (555) 123-4567 — use this?".
public func contactConfirmLine(name: String, phone: String?) -> String {
    let n = whoSpaced(name)
    guard let phone, !phone.trimmingCharacters(in: .whitespaces).isEmpty else { return "\(n) — use this?" }
    return "\(n) · \(displayPhone(phone)) — use this?"
}

/// The text a friend who was there gets, to pass the invite on: "Can you invite Jordan to Lore?
/// <link>". The link carries Jordan's own claim token when there is one.
public func askFriendToInviteMessage(name: String, code: String?, claimToken: String?) -> InviteShareAction {
    guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
        return .failed(inviteCodeMissingMessage)
    }
    let n = whoSpaced(name)
    return .share(message: "Can you invite \(n.isEmpty ? "them" : n) to Lore? "
                  + Invite.link(code: code, claimToken: claimToken))
}

// MARK: - The invite step after saving

/// "Invite Priya", "Invite Priya and Dev", "Invite Priya, Dev and Sam".
public func batchInviteTitle(_ names: [String]) -> String {
    let joined = joinedPersonNames(names)
    return joined.isEmpty ? "Invite them" : "Invite \(joined)"
}

/// One text per person, one after another: each carries that person's own claim token, so the
/// night can only go to the person whose link it is. A group text can't do that (everyone would
/// get every link). `next` is who the next compose is for; `finish` records how it went.
public struct BatchInviteQueue: Equatable {
    public enum Result: Equatable { case sent, skipped, failed }

    public let names: [String]
    public private(set) var results: [Result] = []

    public init(names: [String]) { self.names = names }

    /// The index of the next person to text, or nil when everyone has had their turn.
    public var next: Int? { results.count < names.count ? results.count : nil }
    public var isDone: Bool { next == nil }
    public var sentCount: Int { results.filter { $0 == .sent }.count }

    public mutating func finish(_ result: Result) {
        guard next != nil else { return }
        results.append(result)
    }

    /// Everyone not yet texted is skipped (Skip on the step).
    public mutating func skipRest() {
        while next != nil { results.append(.skipped) }
    }

    /// "Sent 1 of 2", shown while the texts go out.
    public var progressLine: String { "Sent \(sentCount) of \(names.count)" }
}

// MARK: - Ways to add someone who isn't in your contacts

public enum AddPersonOption: Equatable {
    case typeNumber, shareLink, qrCode, askFriend, nameOnly
}

/// What "Add by name" offers when the person isn't in your contacts. The QR code and asking a
/// friend are behind `FeatureFlags` (off); asking a friend also needs a Lore user on the night.
public func addPersonOptions(friendsOnNight: Bool,
                             qrCode: Bool = FeatureFlags.inviteQRCode,
                             askFriend: Bool = FeatureFlags.askFriendToInvite) -> [AddPersonOption] {
    var out: [AddPersonOption] = [.typeNumber, .shareLink]
    if qrCode { out.append(.qrCode) }
    if askFriend && friendsOnNight { out.append(.askFriend) }
    out.append(.nameOnly)
    return out
}
