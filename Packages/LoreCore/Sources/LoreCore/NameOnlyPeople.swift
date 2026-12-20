import Foundation

// MARK: - Name-only people: one Theo, linked once
//
// Someone added to a night as just a name ("Theo") has no account and no contact card. These
// rules keep that the last resort and stop Theo being a new person on every night:
//   1. Your own Theo from past nights is found and reused (`whoSearch`'s "From your nights").
//   2. When Theo Lam is added by contact or account, the Theo on your other nights can be linked
//      to him in one tap (`nameOnlyLinkPlans`, `personLinking`).
//   3. When Theo joins through one night's link, you're asked whether he is the Theo on your
//      other nights (`joinedLinkOffers`). You confirm; nothing links on its own.
//   4. A friend who was there can be asked for his number (`askForNumberFriend`).
// Everything here reads only your own nights, on your phone. Nothing looks at anyone else's
// nights or contacts, and nothing is matched across accounts.

/// The key two name-only people share when they're the same name: case, accents, width and
/// spacing ignored ("theo", "Théo" and " THEO " are one Theo).
public func nameOnlyKey(_ name: String) -> String { whoFold(name) }

/// One name-only person on one of your nights.
public struct NameOnlyEntry: Equatable {
    public let nightId: String
    /// The name as that night spells it.
    public let name: String
    public let nightTitle: String
    /// "yyyy-MM-dd".
    public let date: String

    public init(nightId: String, name: String, nightTitle: String, date: String) {
        self.nightId = nightId
        self.name = name
        self.nightTitle = nightTitle
        self.date = date
    }

    public var key: String { nameOnlyKey(name) }
}

/// Every name-only person on your nights: the names in a night's "with" text that aren't a
/// tagged account's name (as "Who was there?" reads them, `WhoPeople`), and that name a person
/// (not "2 more"). Newest night first.
public func nameOnlyEntries(evenings: [Evening], nightTags: [String: [NightTag]]) -> [NameOnlyEntry] {
    var out: [(Int, NameOnlyEntry)] = []
    for e in evenings {
        let people = WhoPeople(person: e.person, tagged: (nightTags[e.id] ?? []).map(\.friend))
        var seen = Set<String>()
        for name in people.pending where isPersonName(name) && seen.insert(nameOnlyKey(name)).inserted {
            out.append((out.count, NameOnlyEntry(nightId: e.id, name: name, nightTitle: e.title, date: e.date)))
        }
    }
    return out.sorted { a, b in
        if a.1.date != b.1.date { return a.1.date > b.1.date }
        if a.1.nightId != b.1.nightId { return a.1.nightId < b.1.nightId }
        return a.0 < b.0
    }.map { $0.1 }
}

/// Whether a name-only person could be the person with this full name (a contact card or an
/// account's display name) or handle: the same name ("Theo Lam" and "theo lam"), the first name
/// alone ("Theo" for "Theo Lam"), or the handle ("theol" for @theol). Only ever compared within
/// your own nights.
public func nameOnlyMatches(_ name: String, fullName: String, handle: String? = nil) -> Bool {
    let k = nameOnlyKey(name)
    guard !k.isEmpty else { return false }
    let full = nameOnlyKey(fullName)
    if k == full { return true }
    if !k.contains(" "), let first = full.split(separator: " ").first, k == first { return true }
    if let handle {
        var h = nameOnlyKey(handle)
        if h.hasPrefix("@") { h.removeFirst() }
        if !h.isEmpty, k == h { return true }
    }
    return false
}

// MARK: 2. Upgrade once, sync everywhere

/// The name-only "Theo" on your other nights, ready to become Theo Lam in one tap.
public struct NameOnlyLinkPlan: Equatable, Identifiable {
    /// The name as your nights spell it (the most recent spelling).
    public let name: String
    /// Those nights, newest first.
    public let nights: [NameOnlyEntry]

    public init(name: String, nights: [NameOnlyEntry]) {
        self.name = name
        self.nights = nights
    }

    public var id: String { nameOnlyKey(name) }
    public var count: Int { nights.count }
    public var nightIds: [String] { nights.map(\.nightId) }
}

/// Who a linked "Theo" becomes on each night.
public enum NameOnlyTarget: Equatable {
    /// A Lore account: tagged on the night.
    case account(SBFriend)
    /// A contact who isn't on Lore (`name`: the card's full name). Each night keeps its name for
    /// them and gets a waiting invite (a `pending_night_tags` row, no text sent), so the night
    /// is ready for them when they join.
    case contact(name: String)

    /// The name shown for them: the account's name, or the card's.
    public var fullName: String {
        switch self {
        case .account(let f): return whoName(of: f)
        case .contact(let name): return whoSpaced(name)
        }
    }

    var handle: String? {
        if case .account(let f) = self { return f.username }
        return nil
    }
}

/// The name-only people on your other nights who could be `target`, one plan per name (most
/// nights first). `excludingNight` is the night being edited (its own people are on screen).
/// Nights already linked are left out: the account is tagged there, or (`alreadyLinked`) the
/// contact already has a waiting invite there.
public func nameOnlyLinkPlans(for target: NameOnlyTarget, entries: [NameOnlyEntry],
                              nightTags: [String: [NightTag]], excludingNight: String? = nil,
                              alreadyLinked: Set<String> = []) -> [NameOnlyLinkPlan] {
    var linkedNights = alreadyLinked
    if case .account(let f) = target {
        for (night, tags) in nightTags where tags.contains(where: { $0.friend.id == f.id }) { linkedNights.insert(night) }
    }
    var byKey: [String: [NameOnlyEntry]] = [:]
    var order: [String] = []
    for e in entries where e.nightId != excludingNight && !linkedNights.contains(e.nightId)
        && nameOnlyMatches(e.name, fullName: target.fullName, handle: target.handle) {
        if byKey[e.key] == nil { order.append(e.key) }
        byKey[e.key, default: []].append(e)
    }
    return order.compactMap { k -> NameOnlyLinkPlan? in
        guard let nights = byKey[k], let newest = nights.first else { return nil }
        return NameOnlyLinkPlan(name: newest.name, nights: nights)
    }
    .sorted { a, b in a.count != b.count ? a.count > b.count : nameOnlyKey(a.name) < nameOnlyKey(b.name) }
}

/// "Link Theo on 3 other nights?", "Link Theo on 1 other night?".
public func nameOnlyLinkTitle(_ plan: NameOnlyLinkPlan) -> String {
    let first = WhoIcon(pending: plan.name).name
    return "Link \(first) on \(plan.count) other \(plan.count == 1 ? "night" : "nights")?"
}

/// The nights, so you can tell it's him: "Karaoke for Kemi.", "Karaoke for Kemi and Rooftop
/// till sunrise.", "Karaoke for Kemi, Rooftop till sunrise and 1 more."
public func nameOnlyLinkDetail(_ plan: NameOnlyLinkPlan) -> String {
    let titles = plan.nights.map { whoSpaced($0.nightTitle) }.map { $0.isEmpty ? "A night" : $0 }
    switch titles.count {
    case 0: return ""
    case 1: return titles[0] + "."
    case 2: return "\(titles[0]) and \(titles[1])."
    default: return "\(titles[0]), \(titles[1]) and \(titles.count - 2) more."
    }
}

/// The line once linked: "Theo is Theo Lam on 3 more nights.", "Theo is Theo Lam on 1 more night."
public func nameOnlyLinkedLine(_ plan: NameOnlyLinkPlan, target: NameOnlyTarget) -> String {
    "\(WhoIcon(pending: plan.name).name) is \(target.fullName) on \(plan.count) more \(plan.count == 1 ? "night" : "nights")."
}

/// A night's people after its name-only `name` becomes `target`: for an account, the name comes
/// out of the "with" text and the account is tagged; for a contact, the text stays as it is
/// (the night gets a waiting invite instead). Nil when the night has no such name. The `person`
/// is what the night saves (`resolvedPerson`: the tagged names when nobody else is left).
public func personLinking(person: String, tagged: [SBFriend], name: String,
                          to target: NameOnlyTarget) -> (person: String, tagged: [SBFriend])? {
    var people = WhoPeople(person: person, tagged: tagged)
    let key = nameOnlyKey(name)
    guard let spelled = people.pending.first(where: { nameOnlyKey($0) == key }) else { return nil }
    guard case .account(let friend) = target else { return (person, people.tagged) }
    people.removePending(spelled)
    people.tag(friend)
    return (resolvedPerson(typed: people.person, taggedNames: people.tagged.map(whoName(of:))), people.tagged)
}

/// What linking does to one night: the name as that night spells it (a contact's invite row
/// carries it), its "with" text before and after, and the account it tags (nil for a contact,
/// or an account already tagged there).
public struct NameOnlyLinkChange: Equatable {
    public let nightId: String
    public let name: String
    public let oldPerson: String
    public let newPerson: String
    public let tag: SBFriend?

    public init(nightId: String, name: String, oldPerson: String, newPerson: String, tag: SBFriend?) {
        self.nightId = nightId
        self.name = name
        self.oldPerson = oldPerson
        self.newPerson = newPerson
        self.tag = tag
    }
}

/// The changes "Link" makes, one per night of the plan that still has the name (a night edited
/// since, or gone, is skipped).
public func nameOnlyLinkChanges(_ plan: NameOnlyLinkPlan, to target: NameOnlyTarget,
                                evenings: [String: Evening], nightTags: [String: [NightTag]]) -> [NameOnlyLinkChange] {
    plan.nights.compactMap { entry -> NameOnlyLinkChange? in
        guard let e = evenings[entry.nightId] else { return nil }
        var seen = Set<String>()
        let tagged = (nightTags[entry.nightId] ?? []).map(\.friend).filter { seen.insert($0.id).inserted }
        guard let linked = personLinking(person: e.person, tagged: tagged, name: entry.name, to: target) else { return nil }
        var tag: SBFriend?
        if case .account(let friend) = target, !seen.contains(friend.id) { tag = friend }
        return NameOnlyLinkChange(nightId: entry.nightId, name: entry.name, oldPerson: e.person,
                                  newPerson: linked.person, tag: tag)
    }
}

// MARK: 3. When Theo joins

/// One of your own invite rows (`pending_night_tags`) that someone claimed.
public struct ClaimedNightInvite: Equatable {
    public let id: String
    public let nightId: String
    /// The name you gave them on that night.
    public let displayName: String
    /// Their account.
    public let claimedBy: String

    public init(id: String, nightId: String, displayName: String, claimedBy: String) {
        self.id = id
        self.nightId = nightId
        self.displayName = displayName
        self.claimedBy = claimedBy
    }
}

/// "Is this the Theo from your other 2 nights?", for you only.
public struct JoinedLinkOffer: Equatable, Identifiable {
    public let claim: ClaimedNightInvite
    /// Their account, as tagged on the night they claimed.
    public let friend: SBFriend
    /// The night they joined from.
    public let nightTitle: String
    public let plan: NameOnlyLinkPlan

    public init(claim: ClaimedNightInvite, friend: SBFriend, nightTitle: String, plan: NameOnlyLinkPlan) {
        self.claim = claim
        self.friend = friend
        self.nightTitle = nightTitle
        self.plan = plan
    }

    public var id: String { claim.id + "|" + plan.id }
}

/// What to ask you after people joined from your links. A claim is offered when its account
/// is still tagged on the night it claimed (you may have removed a wrong one) and your other
/// nights have a name-only person with the name you gave them, or their first name. Offers
/// you answered (`answered`, by `JoinedLinkOffer.id`) aren't asked again. One offer per
/// account: the claim with the most nights to link.
public func joinedLinkOffers(claims: [ClaimedNightInvite], evenings: [Evening], nightTags: [String: [NightTag]],
                             answered: Set<String> = []) -> [JoinedLinkOffer] {
    let entries = nameOnlyEntries(evenings: evenings, nightTags: nightTags)
    let titles = Dictionary(evenings.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
    var best: [String: JoinedLinkOffer] = [:]
    for claim in claims {
        guard let friend = nightTags[claim.nightId]?.first(where: { $0.friend.id == claim.claimedBy })?.friend else { continue }
        let named = nameOnlyKey(claim.displayName)
        var tagged = Set<String>()
        for (n, tags) in nightTags where tags.contains(where: { $0.friend.id == friend.id }) { tagged.insert(n) }
        // The name you gave them, or their account's name or handle.
        var byKey: [String: [NameOnlyEntry]] = [:]
        for e in entries where e.nightId != claim.nightId && !tagged.contains(e.nightId)
            && (nameOnlyMatches(e.name, fullName: claim.displayName)
                || nameOnlyMatches(e.name, fullName: whoName(of: friend), handle: friend.username)) {
            byKey[e.key, default: []].append(e)
        }
        // The name you gave them leads; then the name with the most nights.
        let candidates = byKey.map { NameOnlyLinkPlan(name: $0.value[0].name, nights: $0.value) }
            .sorted { a, b in
                let an = a.id == named, bn = b.id == named
                if an != bn { return an }
                return a.count != b.count ? a.count > b.count : a.id < b.id
            }
        guard let plan = candidates.first else { continue }
        let offer = JoinedLinkOffer(claim: claim, friend: friend, nightTitle: titles[claim.nightId] ?? "", plan: plan)
        guard !answered.contains(offer.id) else { continue }
        if let current = best[friend.id], current.plan.count >= plan.count { continue }
        best[friend.id] = offer
    }
    return best.values.sorted { a, b in a.plan.count != b.plan.count ? a.plan.count > b.plan.count : a.id < b.id }
}

/// "Theo Lam joined from Karaoke for Kemi", or "Theo Lam joined from your night".
public func joinedLinkTitle(_ offer: JoinedLinkOffer) -> String {
    let title = whoSpaced(offer.nightTitle)
    let name = whoName(of: offer.friend)
    return title.isEmpty || isAutoNightTitle(title) ? "\(name) joined from your night" : "\(name) joined from \(title)"
}

/// "Is this the Theo from your other 2 nights?", "Is this the Theo from your other night?".
public func joinedLinkQuestion(_ offer: JoinedLinkOffer) -> String {
    let n = WhoIcon(pending: offer.plan.name).name
    return offer.plan.count == 1 ? "Is this the \(n) from your other night?"
        : "Is this the \(n) from your other \(offer.plan.count) nights?"
}

/// The night they claimed, tidied: the name you gave them comes out of its "with" text, since
/// the claim tagged their account there. That night only; the claim itself is the link. Nil
/// when there's nothing to tidy.
public func personAfterClaim(person: String, tagged: [SBFriend], displayName: String) -> String? {
    var people = WhoPeople(person: person, tagged: tagged)
    let key = nameOnlyKey(displayName)
    guard let spelled = people.pending.first(where: { nameOnlyKey($0) == key }) else { return nil }
    people.removePending(spelled)
    return resolvedPerson(typed: people.person, taggedNames: people.tagged.map(whoName(of:)))
}

// MARK: 4. Ask a friend for the number

/// Who to ask for a name-only person's number: of the friends tagged on this night, the one
/// who's been out with them on the most of your other nights; on a tie (or with no history),
/// the first tagged. Nil with nobody tagged.
public func askForNumberFriend(for name: String, tagged: [SBFriend], evenings: [Evening],
                               nightTags: [String: [NightTag]], excludingNight: String? = nil) -> SBFriend? {
    guard !tagged.isEmpty else { return nil }
    let key = nameOnlyKey(name)
    var together: [String: Int] = [:]
    for e in evenings where e.id != excludingNight {
        let tags = (nightTags[e.id] ?? []).map(\.friend)
        let people = WhoPeople(person: e.person, tagged: tags)
        guard people.pending.contains(where: { nameOnlyKey($0) == key }) else { continue }
        for id in Set(tags.map(\.id)) { together[id, default: 0] += 1 }
    }
    var best = tagged[0]
    for f in tagged.dropFirst() where (together[f.id] ?? 0) > (together[best.id] ?? 0) { best = f }
    return best
}

/// "Ask Sam for Theo's number": first names.
public func askForNumberTitle(friend: SBFriend, name: String) -> String {
    "Ask \(WhoIcon(lore: friend).shortName) for \(WhoIcon(pending: name).shortName)'s number"
}

/// The text the share sheet opens with:
/// "Hey Sam, do you have Theo's number? I logged our night on Lore and want to send it to Theo."
public func askForNumberMessage(friend: SBFriend, name: String) -> String {
    let f = WhoIcon(lore: friend).shortName, n = WhoIcon(pending: name).shortName
    return "Hey \(f), do you have \(n)'s number? I logged our night on Lore and want to send it to \(n)."
}
