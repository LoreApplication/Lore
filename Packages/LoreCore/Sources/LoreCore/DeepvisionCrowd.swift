import Foundation

// MARK: - What Lore knows about a stop's block (Deepvision's crowd and friends hints)
//
// One batched RPC, `public.deepvision_signals`
// (supabase/migrations/20261219140000_deepvision_signals.sql), answers three things for each of a
// night's stops in a single round trip:
//
//   crowd     the places Lore's crowd logged around the spot, with how busy each is (a bucket,
//             never a count) and how many of your friends have logged it. In a dense block this
//             breaks ties, and it gives the scorer real places Apple Maps may not have returned.
//   friends   friends with a posted stop within about 50 m at about the same time: tags to offer.
//   venue     the venue those friends logged, pooled: each has one vote, weighed by how clearly
//             they chose it. The best vote rides along (`weight`), so one friend's clean match
//             counts for everyone who was there.
//
// The server decides who counts (friends only, no blocks, no private nights, the crowd rules of
// Explore) and sends names only: no times, no ids of nights, and nothing about who the crowd is.
//
// Here: the question (`DeepvisionCrowdQuery`), the answer (`DeepvisionCrowd`), how it counts in a
// guess (`CrowdVenue.boost`, `VenueConsensus.boost`) and which friends to offer as tags
// (`suggestedTags`). The server's rules are here too (`ColocationRules`), so they can be tested
// without a database.
//
// Asking is a product decision, not only wiring: for a night that isn't saved yet, the spot comes
// from a visit or a photo, which until now stayed on the phone. So the app asks only behind
// `LaunchFlags.deepvisionCrowd` (on since Dec 19, Ben's call), and docs/privacy-policy.md says so.
// The spot is rounded to about 11 m, which is all the server's 50 m needs.

/// The arguments of `deepvision_signals`: up to `maxStops` of one night's stops.
public struct DeepvisionCrowdQuery: Equatable, Sendable {
    /// One stop to ask about.
    public struct Stop: Equatable, Sendable {
        /// Names the stop in the answer. Made up by the caller; means nothing to the server.
        public let key: String
        public let latitude: Double
        public let longitude: Double
        /// The night's date, "yyyy-MM-dd".
        public let nightDate: String
        /// Minutes since local midnight, 0 to 1439.
        public let fromMinutes: Int
        public let toMinutes: Int

        /// Nil when the spot isn't a real one. `calendar` is in the stop's own time zone.
        public init?(key: String, latitude: Double, longitude: Double, arrival: Date, departure: Date? = nil,
                     calendar: Calendar) {
            guard ImportSpot(latitude: latitude, longitude: longitude).isReal else { return nil }
            func minutes(_ date: Date) -> Int {
                let c = calendar.dateComponents([.hour, .minute], from: date)
                return (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }
            self.key = key
            self.latitude = PlaceHistory.rounded(latitude)
            self.longitude = PlaceHistory.rounded(longitude)
            nightDate = visitNightDate(arrivedAt: arrival, calendar: calendar)
            fromMinutes = minutes(arrival)
            toMinutes = minutes(max(arrival, departure ?? arrival))
        }

        var json: [String: Any] {
            ["key": key, "lat": latitude, "lng": longitude, "date": nightDate,
             "from_minutes": fromMinutes, "to_minutes": toMinutes]
        }
    }

    /// The most stops in one call. A night has a handful.
    public static let maxStops = 12
    public let stops: [Stop]

    /// The first `maxStops` of `stops`.
    public init(_ stops: [Stop]) {
        self.stops = Array(stops.prefix(Self.maxStops))
    }

    /// The RPC's JSON body.
    public var body: [String: Any] { ["p_stops": stops.map(\.json)] }
}

/// A place Lore's crowd or your friends logged near a stop.
public struct CrowdVenue: Decodable, Equatable, Sendable {
    public let name: String
    /// "Drinks", "Dinner": a `Category`'s name. Anything else is read as Other.
    public let category: String?
    /// Rounded to about 100 m by the server.
    public let latitude: Double
    public let longitude: Double
    /// How busy with Lore's crowd: 1 to 3, as Explore's heat. 0: only your friends logged it.
    public let strength: Int
    /// How many of your friends have logged it.
    public let friends: Int

    public init(name: String, category: String? = nil, latitude: Double, longitude: Double, strength: Int = 1,
                friends: Int = 0) {
        self.name = name
        self.category = category
        self.latitude = latitude
        self.longitude = longitude
        self.strength = strength
        self.friends = friends
    }

    enum CodingKeys: String, CodingKey { case name, category, latitude, longitude, strength, friends }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        latitude = try c.decode(Double.self, forKey: .latitude)
        longitude = try c.decode(Double.self, forKey: .longitude)
        strength = try c.decodeIfPresent(Int.self, forKey: .strength) ?? 0
        friends = try c.decodeIfPresent(Int.self, forKey: .friends) ?? 0
    }

    /// Score for this place in a guess (`Deepvision.rank`): busier counts for more, and so does a
    /// place your friends go.
    var boost: Double {
        let crowd = strength >= 1 ? Deepvision.crowdBoost[min(strength, Deepvision.crowdBoost.count) - 1] : 0
        let been = friends >= 1 ? Deepvision.friendsBeenBoost[min(friends, Deepvision.friendsBeenBoost.count) - 1] : 0
        return crowd + been
    }

    /// The same place as one called `name` at `latitude`, `longitude`: the crowd's pin is rounded,
    /// so the name decides, within `Deepvision.crowdSameMeters`.
    func isSame(name other: String, latitude lat: Double, longitude lon: Double) -> Bool {
        PlaceGuess.sameName(name, other) && distanceMeters(latitude, longitude, lat, lon) <= Deepvision.crowdSameMeters
    }

    /// As a place a guess can pick.
    var known: KnownPlace {
        KnownPlace(name: name, category: Category(rawValue: category ?? "") ?? .other, latitude: latitude,
                   longitude: longitude)
    }
}

/// A friend who was at the stop: a tag to suggest.
public struct ColocatedFriend: Decodable, Equatable, Sendable {
    public let userId: String
    public let username: String
    public let displayName: String?
    public let avatarUrl: String?
    /// Their stop is the venue in `DeepvisionCrowd.consensus`.
    public let atVenue: Bool

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", username, displayName = "display_name", avatarUrl = "avatar_url", atVenue = "at_venue"
    }

    public init(userId: String, username: String, displayName: String? = nil, avatarUrl: String? = nil,
                atVenue: Bool = true) {
        self.userId = userId
        self.username = username
        self.displayName = displayName
        self.avatarUrl = avatarUrl
        self.atVenue = atVenue
    }
}

/// The venue friends at the stop logged.
public struct VenueConsensus: Decodable, Equatable, Sendable {
    public let name: String
    /// How many friends logged it.
    public let people: Int
    /// Two friends or more, or one who clearly chose it themselves.
    public let confident: Bool
    /// The heaviest single vote behind it (`FriendStopVote.weight`): the group's surest member.
    public let weight: Int

    public init(name: String, people: Int = 1, confident: Bool = false, weight: Int = 0) {
        self.name = name
        self.people = people
        self.confident = confident
        self.weight = weight
    }

    enum CodingKeys: String, CodingKey { case name, people, confident, weight }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        people = try c.decodeIfPresent(Int.self, forKey: .people) ?? 1
        confident = try c.decodeIfPresent(Bool.self, forKey: .confident) ?? false
        weight = try c.decodeIfPresent(Int.self, forKey: .weight) ?? 0
    }

    /// One friend's vote is as clear as they come: their own night, their photo there, and ranked.
    public var strongVote: Bool { weight >= ColocationRules.strongVoteWeight }

    /// Score for the place friends logged (`Deepvision.rank`). The group shares its surest
    /// member's answer: a strong vote adds to it, however many friends there were.
    var boost: Double {
        (confident ? Deepvision.confidentColocationBoost : Deepvision.colocationBoost)
            + (strongVote ? Deepvision.strongVoteBoost : 0)
    }
}

/// What `deepvision_signals` answers for one stop.
public struct DeepvisionCrowd: Decodable, Equatable, Sendable {
    /// Places the crowd or your friends logged around the stop.
    public let venues: [CrowdVenue]
    /// Friends who were there at about the same time.
    public let friends: [ColocatedFriend]
    /// The venue those friends logged, pooled. Nil for nobody, or an even split.
    public let consensus: VenueConsensus?

    /// Nothing known, or the call didn't work: the guess and the tags stay as they were.
    public static let none = DeepvisionCrowd()

    public init(venues: [CrowdVenue] = [], friends: [ColocatedFriend] = [], consensus: VenueConsensus? = nil) {
        self.venues = venues
        self.friends = friends
        self.consensus = consensus
    }

    enum CodingKeys: String, CodingKey { case venues = "crowd", friends, consensus = "venue" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        venues = try c.decodeIfPresent([CrowdVenue].self, forKey: .venues) ?? []
        friends = try c.decodeIfPresent([ColocatedFriend].self, forKey: .friends) ?? []
        consensus = try c.decodeIfPresent(VenueConsensus.self, forKey: .consensus)
    }

    public var isEmpty: Bool { venues.isEmpty && friends.isEmpty && consensus == nil }

    private struct Row: Decodable {
        let key: String
        let crowd: DeepvisionCrowd

        enum CodingKeys: String, CodingKey { case key }

        init(from decoder: Decoder) throws {
            key = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .key)
            crowd = try DeepvisionCrowd(from: decoder)
        }
    }

    /// The RPC's JSON by stop key, or nothing when it isn't that (an older server, an error page).
    public static func decodingBatch(_ data: Data) -> [String: DeepvisionCrowd] {
        guard let rows = try? JSONDecoder().decode([Row].self, from: data) else { return [:] }
        return Dictionary(rows.map { ($0.key, $0.crowd) }, uniquingKeysWith: { first, _ in first })
    }

    /// The friends to offer as tags once the stop's place is `place`, leaving out anyone tagged
    /// already. When friends agreed on a venue and the stop turned out to be somewhere else, the
    /// ones at that venue were next door, so they aren't offered. Suggestions only: nothing is
    /// tagged until the person taps.
    public func suggestedTags(place: String?, alreadyTagged: Set<String> = []) -> [ColocatedFriend] {
        let elsewhere = consensus.map { v in place.map { !PlaceGuess.sameName(v.name, $0) } ?? false } ?? false
        var seen = alreadyTagged
        return friends.filter { !(elsewhere && $0.atVenue) && seen.insert($0.userId).inserted }
    }
}

/// One friend's stop near yours, as the pooled venue counts it.
public struct FriendStopVote: Equatable, Sendable {
    public let userId: String
    public let venue: String
    /// They logged the night themselves; false for a copy of somebody else's ("Rank it too").
    public var ownNight = true
    public var hasPhoto = false
    public var ranked = false
    /// They chose the place by hand rather than keeping a guess. Nil: not known (the server doesn't
    /// store it today).
    public var pickedByHand: Bool?
    /// Meters: how good their location was. Nil: not known (the server doesn't store it today).
    public var fixAccuracy: Double?

    public init(userId: String, venue: String, ownNight: Bool = true, hasPhoto: Bool = false, ranked: Bool = false,
                pickedByHand: Bool? = nil, fixAccuracy: Double? = nil) {
        self.userId = userId
        self.venue = venue
        self.ownNight = ownNight
        self.hasPhoto = hasPhoto
        self.ranked = ranked
        self.pickedByHand = pickedByHand
        self.fixAccuracy = fixAccuracy
    }

    /// How much the vote weighs: as in the migration, plus the two things only a phone knows.
    var weight: Int {
        var w = ownNight ? 2 : 1
        if hasPhoto { w += 1 }
        if ranked { w += 1 }
        if pickedByHand == true { w += 2 }
        if let fixAccuracy, fixAccuracy > 0, fixAccuracy <= ColocationRules.cleanFixMeters { w += 1 }
        return w
    }
}

/// The server's rules for "at the same stop" and "the venue they agree on".
public enum ColocationRules {
    /// Two stops this close are the same one.
    public static let sameStopMeters = 50.0
    /// A stop only says when it began, so someone who arrived this long before you may still be there.
    public static let slackMinutes = 60
    /// A location this good (meters) is a phone with a clear view of the sky.
    public static let cleanFixMeters = 15.0
    /// A vote this heavy is one friend's clean match: their own night, a photo there, and ranked.
    public static let strongVoteWeight = 4

    /// Whether a friend's stop at `theirs` (minutes since midnight) and `meters` away overlaps yours
    /// from `from` to `to`. Before 7 AM counts as late that night, so 11:30 PM to 1 AM holds 12:15 AM.
    public static func overlaps(meters: Double, theirs: Int, from: Int, to: Int) -> Bool {
        func late(_ m: Int) -> Int { m < nightAfterMidnightEndHour * 60 ? m + 24 * 60 : m }
        let start = late(from), end = max(start, late(to))
        return meters <= sameStopMeters && (start - slackMinutes...end + slackMinutes).contains(late(theirs))
    }

    /// The venue with the most weight behind it, then the most people. Nil for no votes, and for a
    /// tie: friends who disagree evenly say nothing. One vote a person, their first.
    public static func consensus(_ votes: [FriendStopVote]) -> VenueConsensus? {
        struct Tally { var name: String; var weight = 0; var people = 0; var best = 0 }
        var tallies: [Tally] = []
        var voted = Set<String>()
        for v in votes where !v.venue.trimmingCharacters(in: .whitespaces).isEmpty && voted.insert(v.userId).inserted {
            let i = tallies.firstIndex { NightDraftRules.placeKey($0.name) == NightDraftRules.placeKey(v.venue) }
                ?? { tallies.append(Tally(name: v.venue)); return tallies.count - 1 }()
            tallies[i].weight += v.weight
            tallies[i].people += 1
            if v.weight > tallies[i].best {
                tallies[i].best = v.weight
                tallies[i].name = v.venue.trimmingCharacters(in: .whitespaces)
            }
        }
        let ranked = tallies.sorted { ($0.weight, $0.people) > ($1.weight, $1.people) }
        guard let first = ranked.first else { return nil }
        if ranked.count > 1, (ranked[1].weight, ranked[1].people) == (first.weight, first.people) { return nil }
        return VenueConsensus(name: first.name, people: first.people,
                              confident: first.people >= 2 || (ranked.count == 1 && first.weight >= 3),
                              weight: first.best)
    }
}
