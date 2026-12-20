import Foundation

// MARK: - Who was there: faster tagging
//
// Three small speed-ups on "Who was there?", in the app's current look:
//   * "On Lore · from your contacts" at the top: contacts whose number matched a Lore account
//     (`match_contacts`, the same check Find Friends uses), read only when Lore already has
//     Contacts access. One tap tags them; Save writes the tag and the usual tag push goes out.
//   * "Not on Lore yet": each person added who isn't on Lore gets a one-tap Text that opens
//     Messages with their invite written (one message per person, each with their own link).
//   * Auto-claim on join: anyone added by number gets the night when they join Lore with that
//     number, once the number is verified (claim_pending_night_tags_by_phone).
// Everything here is pure: the app hands in what it has and draws the result.

/// The heading over contacts who are on Lore.
public let whoContactsOnLoreTitle = "On Lore · from your contacts"

/// The heading over people on the night who aren't on Lore yet.
public let whoNotOnLoreTitle = "Not on Lore yet"

/// The line under "Not on Lore yet".
public let whoByNumberLine = "Anyone you tag by number gets the night when they join."

/// Whether that line shows. Off until sign-up verifies phone numbers: today no account has a
/// verified number, so a night can't be claimed by number yet (only through the texted link),
/// and the line would promise something that can't happen. Turn it on with phone verification;
/// claim_pending_night_tags_by_phone already runs after every sign-in.
public let whoShowsByNumberLine = false

/// The note under "Not on Lore yet", or nil while it is hidden.
public func whoNotOnLoreNote(showsByNumberLine: Bool = whoShowsByNumberLine) -> String? {
    showsByNumberLine ? whoByNumberLine : nil
}

/// The contacts on Lore to show at the top, best first: people you've been out with most, then
/// people you follow, then by name. One row per account; you never appear (`match_contacts`
/// leaves you out, and `excluding` drops your id too). Who is already tagged doesn't change the
/// order, so a row stays put when it's tapped.
public func whoContactsOnLore(_ accounts: [SBFriend], followedIds: Set<String>, past: [WhoPastPerson],
                              excluding: Set<String> = [], limit: Int = 5) -> [SBFriend] {
    var nights: [String: Int] = [:]
    for p in past { if let f = p.friend { nights[f.id] = max(nights[f.id] ?? 0, p.nights) } }
    var seen = Set<String>()
    let unique = accounts.filter { !excluding.contains($0.id) && seen.insert($0.id).inserted }
    let sorted = unique.sorted { a, b in
        let na = nights[a.id] ?? 0, nb = nights[b.id] ?? 0
        if na != nb { return na > nb }
        let fa = followedIds.contains(a.id), fb = followedIds.contains(b.id)
        if fa != fb { return fa }
        let c = whoFold(whoName(of: a)).compare(whoFold(whoName(of: b)))
        if c != .orderedSame { return c == .orderedAscending }
        return a.id < b.id
    }
    return Array(sorted.prefix(max(0, limit)))
}

/// The button on a contact who is on Lore: "Tag", then "Tagged" once they're on the night.
public func whoTagButtonTitle(tagged: Bool) -> String { tagged ? "Tagged" : "Tag" }

/// What VoiceOver reads for that button: "Tag Ben Wilson", or "Untag Ben Wilson" once tagged
/// (a second tap takes them off, with Undo).
public func whoTagButtonLabel(name: String, tagged: Bool) -> String {
    let n = whoSpaced(name)
    return (tagged ? "Untag " : "Tag ") + (n.isEmpty ? "them" : n)
}

/// What VoiceOver reads for a "Not on Lore yet" row's Text button: "Text Sam an invite".
public func whoTextButtonLabel(name: String) -> String { pendingInviteTitle(name) }

/// The same button's words: "Text", then "Text again" once their invite went out (beside
/// "Invite sent", a plain "Text" read as if nothing had been sent).
public func whoTextButtonTitle(invited: Bool) -> String { invited ? "Text again" : "Text" }

/// What VoiceOver reads for it: "Text Sam an invite", then "Text Sam an invite again".
public func whoTextButtonLabel(name: String, invited: Bool) -> String {
    invited ? whoTextButtonLabel(name: name) + " again" : whoTextButtonLabel(name: name)
}

// MARK: Claimed by number

/// The line once nights were claimed by number when someone joined: "You were added to WV
/// Holiday Bar Crawl" for one night, "You were added to 2 nights" for more. Nil for none.
/// A title is nil when the night isn't public (the server leaves it out).
public func nightsClaimedByPhoneNotice(_ titles: [String?]) -> String? {
    switch titles.count {
    case 0: return nil
    case 1: return nightClaimNotice(.claimed(nightTitle: titles[0]))
    default: return "You were added to \(titles.count) nights"
    }
}
