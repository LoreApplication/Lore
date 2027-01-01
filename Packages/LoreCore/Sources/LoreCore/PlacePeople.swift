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

    /// The night's tags once exactly `there` were at `stop`, as `set_stop_people` leaves them. Nobody new comes
    /// on the night, and nobody it leaves with no place at all is on it any more.
    public static func setting(_ there: Set<String>, at stop: String, of stops: [String], in tags: [NightTag]) -> [NightTag] {
        let now = at(stops, tags: tags)
        let wanted = Set(there.map { $0.lowercased() })
        var seen = Set<String>()
        return tags.flatMap { tag -> [NightTag] in
            let who = tag.friend.id.lowercased()
            guard wanted.contains(who) != (now[stop]?.contains(who) ?? false) else { return [tag] }
            guard seen.insert(who).inserted else { return [] }
            return stops.filter { $0 == stop ? wanted.contains(who) : now[$0]?.contains(who) ?? false }
                .map { NightTag(friend: tag.friend, stopId: $0) }
        }
    }

    /// Whether someone could come off `stop` and still be on the night.
    public static func isElsewhere(_ who: String, than stop: String, in places: [String: Set<String>]) -> Bool {
        places.contains { $0.key != stop && $0.value.contains(who.lowercased()) }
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

    /// Friends at each of your places from a night of their own, who aren't tagged on yours. The night's own
    /// screens don't list them, and a place's people are sent whole: left out, their night would come apart
    /// from yours there.
    public static func linkedOnly(_ night: OverlapNight, tagged: Set<String>) -> [String: [String]] {
        let tagged = Set(tagged.map { $0.lowercased() })
        let linked = Set(night.people.filter { !$0.isMe && !$0.isPrivateCopy && $0.hasOwnNight }.map { $0.id.lowercased() })
            .subtracting(tagged)
        return night.stops.reduce(into: [:]) { out, stop in
            let here = stop.peopleIds.map { $0.lowercased() }.filter(linked.contains)
            if !here.isEmpty { out[(stop.myStopId ?? stop.id).lowercased()] = here }
        }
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

    /// What VoiceOver reads for the faces at a place: "At Dante: Sam and Ava".
    public static func spoken(_ place: String, names: [String]) -> String {
        "At \(place): \(names.isEmpty ? "just you" : sharedNightNameList(names))"
    }
}

public extension SharedNightDisplay {
    /// The route with your own places as they are on this phone now. `places` is by your stops' ids, `tagged`
    /// everyone those know about: anyone else at a place is there from their own night.
    func setting(places: [String: Set<String>], tagged: Set<String>) -> SharedNightDisplay {
        let byId = Dictionary(places.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        let known = Set(tagged.map { $0.lowercased() })
        return SharedNightDisplay(meId: meId, title: title, date: date, people: people, anonymousCount: anonymousCount,
                                  stops: stops.map { stop in
            guard let mine = stop.myStopId, let here = byId[mine.lowercased()] else { return stop }
            var out = stop
            out.peopleIds = stop.peopleIds.filter { !known.contains($0.lowercased()) }
                + people.map(\.id).filter { here.contains($0.lowercased()) && known.contains($0.lowercased()) }
            return out
        })
    }
}
