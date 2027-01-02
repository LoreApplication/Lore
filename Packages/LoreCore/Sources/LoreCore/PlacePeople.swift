import Foundation

// Who was at each place of your own night (`LaunchFlags.peopleAtPlaces`). Everyone on a night is at every
// place to start with; someone with a tag on any one place was only at the places they're tagged at, which
// is the server's own rule (`set_stop_people`, `shared_night`). Account ids are compared, and answered, in
// lower case. People who are only a name have no tag, so they're on the whole night.

public enum PlacePeople {
    /// Who was at each of `stops`. A tag on a place that's gone says nothing.
    public static func at(_ stops: [String], tags: [NightTag]) -> [String: Set<String>] {
        var byPerson: [String: Set<String>] = [:]
        let here = Dictionary(stops.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for tag in tags {
            let places = tag.stopId.flatMap { here[$0.lowercased()] }.map { Set([$0]) } ?? []
            byPerson[tag.friend.id.lowercased(), default: []].formUnion(places)
        }
        return stops.reduce(into: [:]) { out, stop in
            out[stop] = Set(byPerson.filter { $0.value.isEmpty || $0.value.contains(stop) }.keys)
        }
    }

    /// The night's tags once exactly `there` were at `stop`, as `set_stop_people` leaves them. Someone with no tag
    /// yet gets one there if they're in `adding`, and nobody it leaves with no place at all is on the night any more.
    public static func setting(_ there: Set<String>, at stop: String, of stops: [String], in tags: [NightTag],
                               adding: [SBFriend] = []) -> [NightTag] {
        let now = at(stops, tags: tags)
        let wanted = Set(there.map { $0.lowercased() })
        var seen = Set<String>()
        let known = Set(tags.map { $0.friend.id.lowercased() })
        let new = adding.filter { wanted.contains($0.id.lowercased()) && !known.contains($0.id.lowercased()) }
            .map { NightTag(friend: $0, stopId: stop) }
        return new + tags.flatMap { tag -> [NightTag] in
            let who = tag.friend.id.lowercased()
            guard wanted.contains(who) != (now[stop]?.contains(who) ?? false) else { return [tag] }
            guard seen.insert(who).inserted else { return [] }
            return stops.filter { $0 == stop ? wanted.contains(who) : now[$0]?.contains(who) ?? false }
                .map { NightTag(friend: tag.friend, stopId: $0) }
        }
    }

    /// Before the night is saved a place only knows who wasn't there (`missing`, one for each place). Someone
    /// left with no place, as when the only one they were at is taken off, is at all of them again.
    public static func isAt(_ i: Int, _ who: String, missing: [Set<String>]) -> Bool {
        let who = who.lowercased()
        return !missing[i].contains(who) || missing.allSatisfy { $0.contains(who) }
    }

    /// After places come off a night: who was only at those, and so would go with them.
    public static func stranded(was: [String: Set<String>], left: [String]) -> Set<String> {
        let everyone = was.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let still = left.reduce(into: Set<String>()) { $0.formUnion(was[$1] ?? []) }
        return everyone.subtracting(still)
    }

    // MARK: Words

    public static func title(_ place: String) -> String { "Who was at \(place)?" }
    public static let allTitle = "Who was where?"
    public static let justYou = "Just you."

    /// Under the faces, for the people who can't be kept by place.
    public static func wholeNight(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let isOne = names.count == 1
        return "\(sharedNightNameList(names)) \(isOne ? "isn’t" : "aren’t") on Lore yet, so they’re on the whole night."
    }

    /// The last place someone has is where they stay: coming off it would take them off the night.
    public static func onlyHere(_ name: String) -> String {
        "\(name) wasn’t anywhere else. “Who was there?” takes them off the night."
    }

    /// Why a tap can't take someone off: their own night, or a friend's, has them there.
    public static func says(_ name: String, at place: String, night owner: String?) -> String {
        owner.map { "\(name) is at \(place) on \(possessiveName($0)) night." } ?? "\(name) has \(place) on their own night."
    }

    /// The same under their face.
    public static func saysShort(night owner: String?) -> String { owner.map { "\(possessiveName($0)) night" } ?? "own night" }

    /// What VoiceOver reads for the faces at a place: "At Dante: Sam and Ava".
    public static func spoken(_ place: String, names: [String]) -> String {
        "At \(place): \(names.isEmpty ? "just you" : sharedNightNameList(names))"
    }
}

/// Someone is at one of your places because a night that isn't yours says so: their own, when `night` is them, or
/// the friend's who has them there. Ids in lower case.
public struct PlaceSaid: Equatable {
    public let stopId: String
    public let who: String
    public let night: String

    public init(stopId: String, who: String, night: String) {
        self.stopId = stopId.lowercased()
        self.who = who.lowercased()
        self.night = night.lowercased()
    }
}

/// Your own night's places, and everyone who could have been at them: who was, and who is there whatever you say.
public struct NightPlaces: Equatable {
    public struct Place: Identifiable, Equatable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    public let places: [Place]
    /// On your night, then the others on the nights linked to it.
    public let people: [SBFriend]
    public let there: [String: Set<String>]
    /// By place: the people another night has there, and whose night that is.
    public let said: [String: [String: String]]
    /// By place: the people your own night has there.
    private let mine: [String: Set<String>]
    /// Only on the others' nights: coming off your place takes them off nothing else.
    private let guests: Set<String>

    /// A night only you have, or one still being added.
    public init(places: [Place], people: [SBFriend], there: [String: Set<String>]) {
        self.places = places
        self.people = people
        self.there = there
        mine = there
        said = [:]
        guests = []
    }

    /// A saved night. `linked` is the route as it's shown, with friends' nights in it. `said` nil: what they say
    /// couldn't be read, so anyone with a night of their own stays where they are.
    public init(places: [Place], tags: [NightTag], linked: SharedNightDisplay?, said: [PlaceSaid]?) {
        self.places = places
        var seen = Set<String>()
        let tagged = tags.map(\.friend).filter { seen.insert($0.id.lowercased()).inserted }
        let others = (linked?.people ?? []).filter { !$0.isMe && !$0.isPrivateCopy && !seen.contains($0.id.lowercased()) }
        people = tagged + others.map { SBFriend(id: $0.id, username: $0.firstName.lowercased(), displayName: $0.name, avatarUrl: $0.avatarUrl) }
        guests = Set(others.map { $0.id.lowercased() })
        let mine = PlacePeople.at(places.map(\.id), tags: tags)
        self.mine = mine
        let known = Set(people.map { $0.id.lowercased() })
        var why: [String: [String: String]] = [:]
        if let linked {
            for place in places {
                let id = place.id.lowercased()
                if let said {
                    // Their own word before someone else's.
                    let here = said.filter { $0.stopId == id && known.contains($0.who) }
                    let own = here.filter { $0.night == $0.who } + here.filter { $0.night != $0.who }
                    why[place.id] = Dictionary(own.map { ($0.who, $0.night) }, uniquingKeysWith: { a, _ in a })
                } else if let row = linked.stops.first(where: { $0.myStopId?.lowercased() == id }) {
                    let own = linked.people(at: row).filter { !$0.isMe && ($0.hasOwnNight || others.contains($0)) }
                    why[place.id] = Dictionary(own.map { ($0.id.lowercased(), $0.id.lowercased()) }, uniquingKeysWith: { a, _ in a })
                }
            }
        }
        self.said = why
        there = places.reduce(into: [:]) { $0[$1.id] = (mine[$1.id] ?? []).union((why[$1.id] ?? [:]).keys) }
    }

    /// Why someone stays at a place, in full and as the line under their face. Nil: it's yours to say.
    public func stays(_ friend: SBFriend, at place: Place) -> (why: String, short: String)? {
        let who = friend.id.lowercased()
        guard let night = said[place.id]?[who] else { return nil }
        let owner = night == who ? nil : people.first { $0.id.lowercased() == night }.map { WhoIcon(lore: $0).shortName } ?? "A friend"
        return (PlacePeople.says(WhoIcon(lore: friend).shortName, at: place.name, night: owner), PlacePeople.saysShort(night: owner))
    }

    /// Whether your night would still have them without this place.
    public func canComeOff(_ who: String, _ place: String, in now: [String: Set<String>]) -> Bool {
        guests.contains(who.lowercased()) || places.contains { other in
            other.id != place && now[other.id]?.contains(who.lowercased()) == true
                && (said[other.id]?[who.lowercased()] == nil || mine[other.id]?.contains(who.lowercased()) == true)
        }
    }

    /// What your night says once the sheet closes on `now`: nobody is put on it for what another night says.
    public func toSave(_ now: [String: Set<String>]) -> [String: Set<String>] {
        places.reduce(into: [:]) { out, place in
            let kept = Set((said[place.id] ?? [:]).keys)
            guard let here = now[place.id], here != there[place.id] else { return }
            out[place.id] = here.subtracting(kept).union((mine[place.id] ?? []).intersection(kept))
        }
    }

    /// The route with your own places as they are now.
    public func route(_ shown: SharedNightDisplay) -> SharedNightDisplay {
        let onIt = Set(shown.people.map { $0.id.lowercased() })
        let new = people.filter { !onIt.contains($0.id.lowercased()) }
            .map { OverlapPerson(id: $0.id.lowercased(), name: whoName(of: $0), avatarUrl: $0.avatarUrl, hasOwnNight: false) }
        let everyone = shown.people + new
        let byId = Dictionary(there.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        return SharedNightDisplay(meId: shown.meId, title: shown.title, date: shown.date, people: everyone,
                                  anonymousCount: shown.anonymousCount, stops: shown.stops.map { stop in
            guard let id = stop.myStopId, let here = byId[id.lowercased()] else { return stop }
            var out = stop
            out.peopleIds = everyone.filter { $0.isMe ? stop.peopleIds.contains($0.id) : here.contains($0.id.lowercased()) }.map(\.id)
            return out
        })
    }
}
