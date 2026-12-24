import Foundation

// MARK: - Saving "Who was there?" more than once
//
// The add flow can save who was there twice: "Search for someone" saves, then Done saves again.
// The second save says who was there, not who else was: someone taken off in between has to leave
// the night, on the phone and on the server. `WhoSaved` remembers what the first save put there, so
// only that is ever taken off. A tag this screen didn't add or show (a friend's linked night) stays.
// A night opened again later starts from everyone on it: they count as saved, so they can come off.

/// What "Who was there?" has put on a night so far.
public struct WhoSaved: Equatable {
    /// The night's "with" text.
    public var person: String
    /// The friends it tagged on the whole night.
    public var friendIds: [String]

    public init(person: String, friendIds: [String] = []) {
        self.person = person
        self.friendIds = friendIds
    }
}

/// One save of "Who was there?": what changes on the night.
public struct WhoSave: Equatable {
    /// The new "with" text, or nil when it stays as it is.
    public let person: String?
    /// Friends to tag, not on the night yet.
    public let added: [SBFriend]
    /// Friends to take off the night.
    public let removed: [String]
    /// What the screen has put on the night after this save, for the next one.
    public let saved: WhoSaved

    public var isEmpty: Bool { person == nil && added.isEmpty && removed.isEmpty }

    /// `tags` are the night's tags now and `current` its "with" text. `replacing` is what an earlier
    /// save from the same screen put there. With nil this only adds: nobody comes off, and an empty
    /// text never clears a night's own.
    public init(person typed: String, friends: [SBFriend], tags: [NightTag], current: String,
                replacing: WhoSaved?) {
        let who = singleLineText(typed)
        let wanted = Set(friends.map { $0.id.lowercased() })
        let onNight = Set(tags.filter { $0.stopId == nil }.map { $0.friend.id.lowercased() })
        let mine = replacing?.friendIds ?? []
        // On the night already: tagged on it here, or known to be on it when the screen opened (a tag
        // only the server had, or one on a stop). Those aren't sent again.
        var seen = onNight.union(mine.map { $0.lowercased() })
        added = friends.filter { seen.insert($0.id.lowercased()).inserted }
        removed = mine.filter { !wanted.contains($0.lowercased()) }
        if let replacing {
            // Nothing typed: the tagged friends' names, or nobody once an earlier text is all gone.
            let names = replacing.person.isEmpty ? "" : resolvedPerson(typed: who, taggedNames: friends.map(whoName(of:)))
            let next = who.isEmpty ? names : who
            person = next == current || (next.isEmpty && replacing.person.isEmpty) ? nil : next
        } else {
            person = who.isEmpty ? nil : who
        }
        saved = WhoSaved(person: person ?? (replacing?.person ?? current),
                         friendIds: mine.filter { wanted.contains($0.lowercased()) } + added.map(\.id))
    }
}

/// `tags` without anyone taken off the night, at any stop.
public func nightTagsWithout(_ friendIds: [String], in tags: [NightTag]) -> [NightTag] {
    let gone = Set(friendIds.map { $0.lowercased() })
    return tags.filter { !gone.contains($0.friend.id.lowercased()) }
}
