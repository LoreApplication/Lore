import Foundation

// MARK: - Who was there: people picked from Contacts
//
// "From contacts" on "Who was there?" lets someone add people they aren't connected with on
// Lore yet. Each picked contact's numbers are matched with `match_contacts`, as Find Friends
// does, and then:
//   * on Lore, and you follow them: tagged on the night (see `nightTagNeedsFollow`);
//   * on Lore, and you don't: asked first, with their photo, name and @username. Numbers on Lore
//     aren't checked, so an account with your friend's number isn't always your friend;
//   * not on Lore: their name goes in the typed person, and "Invite <Name> to Lore" is offered.
// The numbers of the picked contacts are sent to be matched, and aren't stored. For someone not on
// Lore, the night keeps the name and a keyed hash of the number (`pending_night_tags`).

/// Whether the server needs you to follow someone before you can tag them on your night.
/// It doesn't: `night_tags_insert` (supabase/migrations/20261208060000_night_tags.sql) only
/// checks that you are the tagger and that the night (and stop) is yours. The one other
/// rule is `blocks_no_tag`, which silently drops a tag between two accounts with a block.
/// Find a friend lists only people you follow; that is the app's choice, not the server's.
public let nightTagNeedsFollow = false

/// What happens to one contact picked on "Who was there?".
public enum ContactPickOutcome: Equatable {
    /// On Lore: tagged on the night. `following` is false when you don't follow them yet, so
    /// their row offers Follow.
    case tag(SBFriend, following: Bool)
    /// An account you don't follow has one of their numbers: not on the night until you say it's
    /// them. If you don't, `name` goes on instead, like anyone not on Lore.
    case confirm(SBFriend, name: String)
    /// On Lore, but tagging needs a follow first (only if `nightTagNeedsFollow`): their name
    /// goes in the typed person for now, and their row offers Follow.
    case follow(SBFriend, name: String)
    /// Not on Lore: their name goes in the typed person, and their row offers an invite.
    case invite(name: String)
}

/// Decides what a picked contact becomes. `account` is their Lore account when one of their
/// numbers matched; `followedIds` are the accounts you can tag today (the people you follow).
public func contactPickOutcome(name: String, account: SBFriend?, followedIds: Set<String>,
                               tagNeedsFollow: Bool = nightTagNeedsFollow) -> ContactPickOutcome {
    guard let account else { return .invite(name: name) }
    let following = followedIds.contains(account.id)
    if following { return .tag(account, following: true) }
    return tagNeedsFollow ? .follow(account, name: name) : .confirm(account, name: name)
}

/// The question over an account you don't follow that has a picked contact's number: "Is this Jo?".
public func contactMatchTitle(_ name: String) -> String {
    let n = singleSpaced(name)
    return n.isEmpty ? "Is this them?" : "Is this \(n)?"
}

/// Who it is, beside their photo: "Jo Reyes · @jo_r has this number on Lore."
public func contactMatchDetail(_ account: SBFriend) -> String {
    let shown = singleSpaced(account.displayName ?? "")
    return (shown.isEmpty ? "" : "\(shown) · ") + "@\(account.username) has this number on Lore."
}

public let contactMatchYes = "Yes, add them"
public let contactMatchNo = "Someone else"

/// The name a picked contact goes by on a night: their nickname, else their first name, else
/// the first word of their full name, else "" (a card with only a number on it).
public func contactShortName(nickname: String, givenName: String, fullName: String) -> String {
    for candidate in [nickname, givenName] {
        let n = singleSpaced(candidate)
        if !n.isEmpty { return n }
    }
    return singleSpaced(fullName).split(separator: " ").first.map(String.init) ?? ""
}

private func singleSpaced(_ s: String) -> String {
    s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}

// MARK: Names in the typed person

/// The names in a typed person, split where `personFromNames` joins them: at commas, " and "
/// and " & ". "Sam, Nia and Maya" gives ["Sam", "Nia", "Maya"]; "the crew" stays whole.
public func personNames(_ typed: String) -> [String] {
    var text = " " + singleSpaced(typed) + " "
    for joiner in [" and ", " And ", " AND ", " & "] {
        text = text.replacingOccurrences(of: joiner, with: ",")
    }
    return text.split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
}

/// Every name, joined as `personFromNames` joins them ("Sam", "Sam and Maya",
/// "Sam, Nia and Maya"), but never shortened to "and 2 more": for someone who isn't on Lore,
/// the typed person is the night's only record of them.
public func joinedPersonNames(_ names: [String]) -> String {
    let n = names.map(singleSpaced).filter { !$0.isEmpty }
    switch n.count {
    case 0: return ""
    case 1: return n[0]
    default: return n.dropLast().joined(separator: ", ") + " and " + n[n.count - 1]
    }
}

/// The typed person after a picked contact's name is added. A typed name wins over the tagged
/// friends' names (`resolvedPerson`), so when nothing is typed yet the tagged names go in
/// first and nobody already shown drops off. A name that's already there isn't added twice.
public func personAdding(_ name: String, typed: String, taggedNames: [String]) -> String {
    let new = singleSpaced(name)
    guard !new.isEmpty else { return typed }
    let typedNow = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    var names = typedNow.isEmpty ? taggedNames.map(singleSpaced).filter { !$0.isEmpty }
                                 : personNames(typedNow)
    if names.contains(where: { $0.caseInsensitiveCompare(new) == .orderedSame }) { return typed }
    names.append(new)
    return joinedPersonNames(names)
}

/// "Who was there?" after some picked contacts are applied: tags added (each once), and the
/// names of people who aren't tagged added to the typed person. Tags go first, so a name
/// added to an empty person line starts with everyone already tagged.
public func applyingContactPicks(_ outcomes: [ContactPickOutcome], person: String,
                                 tagged: [SBFriend]) -> (person: String, tagged: [SBFriend]) {
    var tagged = tagged
    for case .tag(let friend, _) in outcomes where !tagged.contains(where: { $0.id == friend.id }) {
        tagged.append(friend)
    }
    let taggedNames = tagged.map { f -> String in
        if let d = f.displayName, !d.trimmingCharacters(in: .whitespaces).isEmpty { return d }
        return f.username
    }
    var person = person
    for outcome in outcomes {
        switch outcome {
        case .tag, .confirm: continue
        case .follow(_, let name), .invite(let name):
            person = personAdding(name, typed: person, taggedNames: taggedNames)
        }
    }
    return (person, tagged)
}

// MARK: Inviting a picked contact

/// The button on a picked contact who isn't on Lore: "Invite Maya to Lore".
public func contactInviteTitle(_ name: String) -> String {
    let n = singleSpaced(name)
    return n.isEmpty ? "Invite them to Lore" : "Invite \(n) to Lore"
}

/// What "Invite Maya to Lore" does: exactly what every Invite button does
/// (`inviteShareAction`), with the text opening on their name. No code, no text.
public func contactInviteAction(code: String?, name: String) -> InviteShareAction {
    switch inviteShareAction(code: code) {
    case .failed(let line):
        return .failed(line)
    case .share(let message):
        let n = singleSpaced(name)
        return .share(message: n.isEmpty ? message : "Hey \(n)! \(message)")
    }
}
