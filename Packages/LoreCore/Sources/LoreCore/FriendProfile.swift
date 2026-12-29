import Foundation

// Someone else's profile (Noah, Dec 24 2026). A tap on their name or face opens a small sheet with
// your nights together; pulled up, or with "View full profile", the same sheet is their whole
// profile: the header as on yours, one card for the two of you, then people, nights and gallery.

/// How a tap on a person opens their profile.
public enum ProfileOpening: Equatable, Sendable {
    /// Your nights together first, in a sheet you can pull up.
    case popup
    /// Their whole profile straight away.
    case full

    /// Decided once, from what's already on the phone, so the sheet never opens small and then
    /// jumps. `asked`: they tapped "View full profile".
    public static func of(nightsTogether: Int, asked: Bool, isMe: Bool = false, blocked: Bool = false) -> ProfileOpening {
        nightsTogether > 0 && !asked && !isMe && !blocked ? .popup : .full
    }

    /// The small sheet needs room for its text and a pull upward: never at accessibility text
    /// sizes or with VoiceOver.
    public static func popupFits(accessibilitySize: Bool, voiceOver: Bool) -> Bool {
        !accessibilitySize && !voiceOver
    }
}

/// The card for the two of you on their full profile: its words, and what a tap does.
public struct TogetherSummary: Equatable, Sendable {
    public enum Phase: Equatable, Sendable { case loading, ready, failed }
    public enum Tap: Equatable, Sendable { case nothing, allNights, onlyNight, logNight, retry }

    public let title: String
    public let caption: String
    /// At the end of the card ("See all").
    public let action: String?
    public let tap: Tap

    /// `nights`: what is known so far, never a guess. While it loads, or after a failed try, nothing
    /// says there are none. `lastDate` and `onlyTitle` are the newest night's, when it's loaded.
    public init(friendFirstName: String, phase: Phase, nights: Int, lastDate: String? = nil,
                onlyTitle: String? = nil, mutualFirstNames: [String] = []) {
        let pair = "You & \(friendFirstName)"
        if phase == .loading {
            title = pair; caption = PeopleSharedCopy.loading; action = nil; tap = .nothing
        } else if nights > 1 {
            title = PeopleSharedCopy.title(nights: nights)
            caption = PeopleWebCopy.shortDate(lastDate).map { "\(pair) · last on \($0)" } ?? pair
            action = PeopleSharedCopy.seeAll; tap = .allNights
        } else if nights == 1 {
            let name = onlyTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            title = PeopleSharedCopy.title(nights: 1)
            caption = name.isEmpty ? pair : name
            action = "See it"; tap = .onlyNight
        } else if phase == .failed {
            title = pair; caption = PeopleSharedCopy.failed; action = "Try again"; tap = .retry
        } else {
            title = PeopleSharedCopy.zeroTitle(mutualFirstNames: mutualFirstNames)
            caption = PeopleSharedCopy.logWith(friendFirstName: friendFirstName)
            action = nil; tap = .logNight
        }
    }
}

/// What someone likes, as one quiet line in their header: the first few, in the order they picked
/// them, so a long list doesn't push their people and nights off the first screen.
public enum ProfileTastes {
    public static let limit = 3

    public static func shown(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        let all = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return Array(all.prefix(limit))
    }

    /// "Cocktail bars · Jazz · Late dinners"; nil with none. A dot stays with the tag before it, so
    /// a wrapped line never starts with one.
    public static func line(_ tags: [String]) -> String? {
        let few = shown(tags)
        return few.isEmpty ? nil : few.joined(separator: "\u{00A0}· ")
    }

    /// What VoiceOver reads, without the dots.
    public static func spoken(_ tags: [String]) -> String {
        "Taste tags: " + shown(tags).joined(separator: ", ")
    }
}

public enum FriendProfileCopy {
    /// Over the small sheet's nights: "12 nights together"; before they have all loaded, no number.
    public static func popupTitle(nights: Int?) -> String {
        nights.map { PeopleSharedCopy.title(nights: $0) } ?? "Your nights together"
    }

    // Their empty tabs, as Gallery says it.
    public static let noPeople = "Nobody on their nights yet."
    public static let noNights = "Nights they post show up here."
}

public extension CirclePayload {
    /// Someone's people with you among them, when you two have nights together and the server left you
    /// out: `circle` only names people with two nights or more this year. Unchanged otherwise.
    func including(you id: String?, nightsTogether nights: Int) -> CirclePayload {
        guard let id, !id.isEmpty, nights > 0,
              !members.contains(where: { $0.userId.lowercased() == id.lowercased() }) else { return self }
        let you = CircleMember(userId: id, username: "", nightsTogether: nights, weight: nights)
        return CirclePayload(userId: userId, members: members + [you], edges: edges, privateCount: privateCount)
    }

    /// The most people someone's People tab lists (`profile_people`'s own limit).
    static let everyoneLimit = 200

    /// Everyone in the reply, each once and never the profile's own person: for the list. The web
    /// draws the closest of them by itself.
    func everyone(owner: String? = nil) -> CirclePayload { normalized(owner: owner, limit: Self.everyoneLimit) }
}
