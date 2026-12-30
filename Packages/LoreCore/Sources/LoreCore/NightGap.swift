import Foundation

/// A long stretch between two stops of a suggested night with nothing in it. Lore finds stops from
/// photos, so a place nobody took one at leaves a hole: the card asks "Anywhere in between?" right there.
public struct NightGap: Equatable, Identifiable, Sendable {
    /// The stops on either side.
    public let from: MatchedStop
    public let to: MatchedStop

    /// Shorter than this is one stop's stay and the walk to the next.
    public static let least: TimeInterval = 90 * 60
    /// At most this many are asked about on one night, the longest ones.
    public static let most = 2

    public var id: String { "\(from.id)>\(to.id)" }

    /// When the first stop was over, as far as Lore knows: its last photo or its plan's end, else when it
    /// began (also when it was moved to a later time by hand).
    var start: Date { max(from.arrivedAt, from.endsAt ?? from.arrivedAt) }
    var length: TimeInterval { to.arrivedAt.timeIntervalSince(start) }

    /// The middle, where a place added here goes.
    public var middle: Date { start.addingTimeInterval(length / 2) }

    /// The middle on the first stop's clock, rounded down to a quarter hour as stops' times are.
    public var minutes: Int {
        let c = storedDayCalendar(timeZone: from.timeZone).dateComponents([.hour, .minute], from: middle)
        return (c.hour ?? 0) * 60 + ((c.minute ?? 0) / 15) * 15
    }

    /// Where to look for places: halfway, when the stops are a walk or a short ride apart, then at each
    /// stop. Any closer and halfway is the same places; any further and it's nowhere in particular.
    public var searchSpots: [ImportSpot] {
        let ends = [from.place.spot, to.place.spot].filter(\.isReal)
        guard ends.count == 2 else { return ends }
        let apart = distanceMeters(ends[0].latitude, ends[0].longitude, ends[1].latitude, ends[1].longitude)
        if apart < 100 { return [ends[0]] }
        guard (300...5_000).contains(apart) else { return ends }
        return [ImportSpot(latitude: (ends[0].latitude + ends[1].latitude) / 2,
                           longitude: (ends[0].longitude + ends[1].longitude) / 2)] + ends
    }
}

/// The gaps to ask about on a night whose stops are in order (`inNightOrder`): the longest `most`, as they
/// come in the night. `putAway`: the middles of the ones the person closed.
///
/// Picked from the stops Lore found, before those closed or filled are left out, so answering one never
/// brings up another. Never beside someone's place, and never into the morning after.
public func nightGaps(_ stops: [MatchedStop], putAway: [Date] = []) -> [NightGap] {
    func isPrivate(_ s: MatchedStop) -> Bool { PrivatePlace.isPrivate(subtype: s.place.subtype) }
    let found = stops.indices.filter { !stops[$0].isAddedByHand }
    let long = zip(found, found.dropFirst())
        .map { (gap: NightGap(from: stops[$0], to: stops[$1]), filled: $1 - $0 > 1) }
        .filter { !$0.gap.to.isNextDay && !isPrivate($0.gap.from) && !isPrivate($0.gap.to) && $0.gap.length >= NightGap.least }
    return long.enumerated()
        .sorted { ($1.element.gap.length, $0.offset) < ($0.element.gap.length, $1.offset) }
        .prefix(NightGap.most)
        .sorted { $0.offset < $1.offset }
        .map(\.element)
        .filter { one in
            !one.filled && !putAway.contains { $0 >= one.gap.start && $0 <= one.gap.to.arrivedAt }
        }
        .map(\.gap)
}

extension MatchedStop {
    /// From "Add a place": no photo and no plan behind it (`MatchedStop.added`).
    var isAddedByHand: Bool { pickedByHand && photoCount == 0 && eventTitle == nil }
}
