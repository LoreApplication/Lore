import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): what each kind of viewer may see. The one place the
// privacy rules live; the draft SQL's `crawl_page` mirrors it (supabase/drafts/universe/bar-crawls).
// docs/universe/bar-crawls.md, sections 3 and 5.6.
//
// The rules:
// - Signed out: the route, the host line, the cap and whether it's full. Nobody who's going.
// - The host (whoever made it): names in Going, Waitlist and Asked.
// - Someone going: who else is going. On a bar's crawl, only the ones they follow, as `plan_invite`.
// - Waiting, asked, left, or just holding the link: their own place, and nobody else.
// - Turned down: reads as still asked. A no is silent.
// - A bar on the route (host or partner): a number. Never a name, a face or a list. Not the organizer either.
// - Whoever speaks for a bar that hosts: what the bar sees, plus the friends anyone going would see
//   (`organizerOfABarsCrawlSees`, below: the one place that reading lives).
// - Someone waiting is told when they're first in line, in words. Nobody but the host sees the line.
// - Where the crawl is, and who tapped "I'm here": only for people going, only while it's on.
// - A partner bar's own link code: the host and that bar. A bar that's only been asked shows to nobody else.

/// How much of who's coming the person who set a crawl up may see.
public enum CrawlOrganizerView: Equatable, Sendable {
    /// Everyone by name, in Going, Waitlist and Asked.
    case everyone
    /// What the bar sees, a headcount, plus the friends anyone going would see. Never who asked to
    /// join, and never who's waiting.
    case asTheBar
}

public enum CrawlVisibility {

    // MARK: The host-visibility rule for a bar's crawl (G5)

    /// THE ONE PLACE THIS RULE LIVES. On a crawl hosted by a bar, the host (the person who set it
    /// up, who speaks for the bar) sees what the bar sees: friends by name plus a headcount, and
    /// never join requests or the waitlist. Ben's decision, kept as built (Jan 2 2027).
    ///
    /// To change the reading, change this one value to `.everyone`: the snapshot, the roster
    /// sheet (`CrawlRosterSheet`), the page's first look (`CrawlRSVPEngine.preview`) and the copy
    /// (`CrawlRosterContent`) all ask `organizerSees(_:)`. The draft SQL's `crawl_page`
    /// (0002_crawl_rsvps.sql, "v_sees_all") is its written twin, and says so.
    public static let organizerOfABarsCrawlSees: CrawlOrganizerView = .asTheBar

    /// What whoever set this crawl up may see of who's coming. A person's own crawl: everyone.
    /// A bar's crawl: `organizerOfABarsCrawlSees`.
    public static func organizerSees(_ plan: CrawlPlan,
                                     onABarsCrawl rule: CrawlOrganizerView = organizerOfABarsCrawlSees) -> CrawlOrganizerView {
        plan.host.venue == nil ? .everyone : rule
    }

    // MARK: The crawl, as each viewer may see it

    /// The crawl as `viewer` may see it at `now`. Nil for a bar that has nothing to do with it.
    /// `onABarsCrawl` is the host-visibility rule above, passed in only so a test can see both sides.
    public static func snapshot(of plan: CrawlPlan, in world: CrawlWorld, for viewer: CrawlViewer, now: Date,
                                onABarsCrawl rule: CrawlOrganizerView = organizerOfABarsCrawlSees) -> CrawlSnapshot? {
        let roster = world.roster(of: plan.id)
        let going = roster.going
        let isFull = plan.spotCap.map { going.count >= $0 } ?? false

        switch viewer {
        case .signedOut:
            return CrawlSnapshot(plan: shown(plan, to: .guest), isFull: isFull)

        case .venue(let venueId):
            guard plan.involves(venueId: venueId) else { return nil }
            return CrawlSnapshot(plan: shown(plan, to: .venue(venueId)), isFull: isFull,
                                 headcount: plan.isCancelled ? nil : CrawlRules.headcount(going.count))

        case .person(let personId):
            let isHost = crawlSameId(plan.organizerId, personId)
            let mine = roster.rsvp(for: personId).map(masked)
            let isGoing = roster.isGoing(personId)
            let byBar = plan.host.venue != nil
            // Nil for anyone but whoever set it up.
            let organizer = isHost ? organizerSees(plan, onABarsCrawl: rule) : nil
            var snapshot = CrawlSnapshot(plan: shown(plan, to: isHost ? .host : .guest), mine: mine, isHost: isHost,
                                         isFull: isFull)
            guard !plan.isCancelled else { return snapshot }
            // First in line is said in words. It tells nothing about anyone else.
            snapshot.isNext = mine?.status == .waitlisted
                && (roster.waitlist.first.map { crawlSameId($0.person.id, personId) } ?? false)
            if isHost || isGoing {
                // On a bar's crawl, who's in stays private: friends only, for the organizer too
                // (unless the rule above says the organizer sees everyone).
                let seen = byBar && organizer != .everyone
                    ? going.filter { crawlSameId($0.person.id, personId) || world.follows(personId, $0.person.id) }
                    : going
                snapshot.people = seen.map(\.person)
                snapshot.live = live(of: plan, in: world, seenIds: seen.map(\.person.id), now: now)
            }
            if let organizer {
                // Whoever speaks for a bar that hosts gets the number the bar gets.
                if byBar { snapshot.headcount = CrawlRules.headcount(going.count) }
                if organizer == .everyone {
                    snapshot.asked = roster.asked
                    snapshot.waitlist = roster.waitlist
                }
            }
            return snapshot
        }
    }

    /// Whether a crawl is on the viewer's own list ("Your crawls"): the ones they host or are going
    /// on, until the crawl is gone; the ones they wait or asked for, until it starts. Never a
    /// cancelled one, and never one they left or were taken off.
    public static func isListed(_ plan: CrawlPlan, in world: CrawlWorld, for viewer: CrawlViewer, now: Date) -> Bool {
        guard !plan.isCancelled, !plan.isGone(now: now) else { return false }
        switch viewer {
        case .signedOut:
            return false
        case .venue(let venueId):
            return plan.involves(venueId: venueId)
        case .person(let personId):
            if crawlSameId(plan.organizerId, personId) { return true }
            switch world.roster(of: plan.id).rsvp(for: personId)?.status {
            case .going: return true
            case .waitlisted, .asked, .turnedDown: return now < plan.startsAt
            case .left, .takenOff, nil: return false
            }
        }
    }

    /// Whether the crawl is on: it has started (by the clock, or by the host's tap), and isn't over.
    /// Over is the host's "That's the night", or the clock's: three hours after the last stop's
    /// time, or twelve after the start (`CrawlLiveEngine.endsAt`, Part 4). From then nobody is
    /// handed where it was or who tapped "I'm here".
    public static func isOn(_ plan: CrawlPlan, state: CrawlLiveState?, now: Date) -> Bool {
        guard !plan.isCancelled, !plan.isOver(now: now), now < CrawlLiveEngine.endsAt(plan) else { return false }
        switch state?.phase {
        case .over: return false
        case .at, .walking: return true
        case .notStarted, nil: return now >= plan.startsAt
        }
    }

    // MARK: The pieces

    private enum Audience {
        case host, guest
        case venue(String)
    }

    /// A no is silent: someone turned down reads as still asked.
    private static func masked(_ rsvp: CrawlRSVP) -> CrawlRSVP {
        guard rsvp.status == .turnedDown else { return rsvp }
        var shown = rsvp
        shown.status = .asked
        return shown
    }

    /// The crawl with what this audience mustn't hold taken out.
    private static func shown(_ plan: CrawlPlan, to audience: Audience) -> CrawlPlan {
        if case .host = audience { return plan }
        var out = plan
        // The link's code is the host's to pass on, as on a plan (`PlanInvite.token`).
        out.token = ""
        var ownVenue: String?
        if case .venue(let id) = audience {
            ownVenue = id
            // A bar gets a time and a number: not the organizer, and not a person who hosts.
            out.organizerId = ""
            if case .person = plan.host { out.host = .person(CrawlPerson(id: "", name: "")) }
        }
        for i in out.stops.indices {
            guard var slot = out.stops[i].partner else { continue }
            if let ownVenue, crawlSameId(slot.venue.id, ownVenue) { continue }   // its own slot, code and all
            if slot.status == .confirmed {
                slot.token = ""
                out.stops[i].partner = slot
            } else {
                // Only been asked: it says nothing, so nobody else holds it.
                out.stops[i].partner = nil
            }
        }
        return out
    }

    /// Where the crawl is, for someone going, while it's on. Check-ins and "running late" only
    /// from the people this viewer may see.
    private static func live(of plan: CrawlPlan, in world: CrawlWorld, seenIds: [String], now: Date) -> CrawlLiveState? {
        let stored = world.live.first { crawlSameId($0.key, plan.id) }?.value
        guard isOn(plan, state: stored, now: now) else { return nil }
        var state = stored ?? CrawlLiveState(phase: .notStarted, since: plan.startsAt)
        let seen = Set(seenIds.map { $0.lowercased() })
        state.checkIns = state.checkIns.filter { seen.contains($0.personId.lowercased()) }
        state.late = state.late.filter { seen.contains($0.personId.lowercased()) }
        return state
    }
}
