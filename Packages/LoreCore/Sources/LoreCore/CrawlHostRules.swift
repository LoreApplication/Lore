import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): who may pick a bar as host, and which stops carry a
// mark. docs/universe/bar-crawls.md, section 10, Part 2, and G5 and G9 in section 3.
//
// - A person hosts their own crawl. A bar hosts one only when the person making it may speak for
//   the bar (`CrawlWorld.managers`).
// - A bar that hosts is a stop on the route, and its crawl is always a link crawl: a bar never
//   sees who asks, so it can't say yes to anyone.
// - A partner bar is a bar Lore knows (a venue) at one of the stops. It isn't the host bar. Its stop
//   says "Partner" only once the bar has confirmed; one that's only been asked says nothing.
public enum CrawlHostRules {

    // MARK: Who may host

    /// Whether this person may name this bar as a crawl's host.
    public static func canHost(personId: String, venue: CrawlVenue, in world: CrawlWorld) -> Bool {
        world.venue(id: venue.id) != nil && world.speaks(personId, for: venue.id)
    }

    /// The bars a person may pick, in the world's own order.
    public static func bars(for personId: String, in world: CrawlWorld) -> [CrawlVenue] {
        world.venues.filter { world.speaks(personId, for: $0.id) }
    }

    /// What the host picker lists: the person themselves, then each bar they speak for.
    public static func choices(for person: CrawlPerson, bars: [CrawlVenue]) -> [CrawlHost] {
        [.person(person)] + bars.map { .bar($0) }
    }

    /// With no bar to pick there's nothing to choose: the picker isn't shown, and the host is you.
    public static func showsPicker(bars: [CrawlVenue]) -> Bool { !bars.isEmpty }

    /// Sets who hosts. A bar host makes the crawl a link crawl, and can't be its own partner.
    public static func pick(_ host: CrawlHost, for draft: inout CrawlDraft) {
        draft.host = host
        guard let venue = host.venue else { return }
        draft.access = .link
        for stop in draft.stops where stop.partner.map({ crawlSameId($0.venue.id, venue.id) }) ?? false {
            draft.setPartner(nil, at: stop.id)
        }
    }

    /// Whether the host bar is one of the stops. Always true for a person.
    public static func isOnRoute(_ host: CrawlHost, stops: [CrawlPlace]) -> Bool {
        guard let venue = host.venue else { return true }
        return stops.contains { venue.isAt($0) }
    }

    // MARK: Partner bars

    /// The bar Lore knows at this stop, which can be named a partner there. Nil for a place that
    /// isn't a known bar, and for the host bar itself.
    public static func partnerVenue(at place: CrawlPlace, host: CrawlHost, venues: [CrawlVenue]) -> CrawlVenue? {
        guard let venue = venues.first(where: { $0.isAt(place) }) else { return nil }
        if let hostVenue = host.venue, crawlSameId(hostVenue.id, venue.id) { return nil }
        return venue
    }

    // MARK: The marks

    /// What a stop says beside its name.
    public enum Mark: Equatable, Sendable { case host, partner }

    /// The host bar's stop says so. A partner's says so only once the bar has confirmed.
    public static func mark(for stop: CrawlStop, host: CrawlHost) -> Mark? {
        if let venue = host.venue, venue.isAt(stop.place) { return .host }
        if stop.partner?.status == .confirmed { return .partner }
        return nil
    }

    public static func mark(for stop: CrawlStop, in plan: CrawlPlan) -> Mark? { mark(for: stop, host: plan.host) }
}
