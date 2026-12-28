import Foundation

/// Remembers, for a few hours, what `match_contacts` said about each contact number: the Lore
/// accounts it found, or nobody. Feed suggestions, "Who was there?" and Find Friends all check
/// the whole address book, and Feed does it every time the tab appears. Since
/// 20261217220100_match_contacts_daily_cap.sql the server counts every number sent toward a daily
/// cap (and a weekly one, 20261228201000_numbers_and_homes.sql), repeats included, and once it is used up every contact "matches nobody" for the
/// rest of the day: friends already on Lore show up as people to invite, and "On Lore · from your
/// contacts" goes empty. With this memo a number is sent again only after `ttl`.
///
/// Kept per account: a different signed-in user starts empty. Only answers that name the number
/// they matched (`matched_phone`) are kept; an older server's answer without it is not stored,
/// so nothing is ever pinned to the wrong number.
public struct ContactMatchMemo<Match> {
    public let ttl: TimeInterval
    private var owner: String?
    private var entries: [String: (matches: [Match], at: Date)] = [:]

    public init(ttl: TimeInterval = 3 * 60 * 60) {
        self.ttl = ttl
    }

    /// The numbers still to ask the server about (each once, in order) and the matches already
    /// known for the rest. A different `owner` than last time forgets everything first.
    public mutating func lookup(_ phones: [String], owner: String, now: Date) -> (known: [Match], unknown: [String]) {
        adopt(owner)
        var known: [Match] = []
        var unknown: [String] = []
        var seen = Set<String>()
        for phone in phones where seen.insert(phone).inserted {
            if let entry = entries[phone], now.timeIntervalSince(entry.at) < ttl, now >= entry.at {
                known += entry.matches
            } else {
                unknown.append(phone)
            }
        }
        return (known, unknown)
    }

    /// Stores one answer: every number in `asked` matched exactly the accounts in `found` whose
    /// phone is that number (none: nobody). If any match doesn't say which number found it, the
    /// whole answer is left out.
    public mutating func record(asked: [String], found: [(phone: String?, match: Match)], owner: String, now: Date) {
        adopt(owner)
        guard found.allSatisfy({ $0.phone != nil }) else { return }
        var byPhone: [String: [Match]] = [:]
        for f in found { if let p = f.phone { byPhone[p, default: []].append(f.match) } }
        for phone in asked { entries[phone] = (byPhone[phone] ?? [], now) }
    }

    /// Forgets everything (log out).
    public mutating func clear() {
        owner = nil
        entries = [:]
    }

    private mutating func adopt(_ newOwner: String) {
        if owner != newOwner {
            owner = newOwner
            entries = [:]
        }
    }
}
