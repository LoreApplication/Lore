import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the words for planning a crawl, its route and its
// page. docs/universe/bar-crawls.md, section 10, Part 2. Joining, the night and the morning after
// have their own (`CrawlRSVPCopy`, `CrawlLiveCopy`, `CrawlRecapCopy`, Parts 3 to 5).
//
// The rules these follow (section 3): one row on Explore and no more; a walk is a fact about the
// route, never a hurry; nothing here counts people; a partner bar is a name and a mark, never a deal.
public enum CrawlCopy {

    // MARK: Explore

    public static let make = "Plan a crawl"
    public static let makeLine = "Three to eight bars, and the walk between"
    public static let sectionKicker = "people join from the link"
    public static let sectionTitle = "Your crawls"
    public static let rowHint = "Opens the crawl"

    /// Under a crawl's name on Explore: whose it is, and how many bars. Never how many people.
    public static func rowLine(_ snapshot: CrawlSnapshot) -> String {
        let whose: String
        if let venue = snapshot.plan.host.venue {
            whose = PlanInviteCopy.hosted(venue.name)
        } else if snapshot.isHost {
            whose = "Your crawl"
        } else if let person = snapshot.plan.host.person, !person.name.isEmpty {
            whose = "\(person.firstName)'s crawl"
        } else {
            whose = "A bar crawl"
        }
        return "\(whose) \u{00B7} \(bars(snapshot.plan.stops.count))"
    }

    /// "4 bars".
    public static func bars(_ count: Int) -> String { count == 1 ? "1 bar" : "\(count) bars" }

    // MARK: Making one

    public static let nameLabel = "Name"
    public static let theRoute = "the route"
    public static let theSky = PlanInviteCopy.theSky
    public static let addBar = "Add a bar"
    /// While the route is short of a crawl: what it still needs. A fact, said quietly.
    public static func barsToGo(have count: Int) -> String? {
        let more = CrawlRules.minStops - count
        guard more > 0 else { return nil }
        return count == 0 ? "A crawl is three bars or more." : more == 1 ? "One more bar makes it a crawl." : "Two more bars make it a crawl."
    }
    public static let routeFull = "Eight bars is as long as a crawl gets."
    /// Someone's place can't be a stop: one line, and the search stays open.
    public static let privatePlace = "Someone's place can't be on a crawl. Pick a bar."
    public static let findingWalk = "Finding the walk\u{2026}"
    public static let send = PlanInviteCopy.send
    public static let sending = PlanInviteCopy.sending
    public static let save = PlanInviteCopy.save
    public static let saving = "Saving\u{2026}"
    public static let saveFailed = "Couldn't save the crawl. Try again."
    public static let nobodyToSave = "Sign in to plan a crawl."
    public static let moveUp = "Move up"
    public static let moveDown = "Move down"
    public static let stopHint = "Changes its time, or takes it off"

    // MARK: A stop

    public static let arriveKicker = "be there at"
    public static let startKicker = "it starts at"
    public static let takeOff = PlanInviteCopy.takeOffStop
    public static let done = "Done"
    public static let partnerBar = "Partner bar"
    /// What naming a partner does, before the switch is turned on (G5, G9).
    public static let partnerLine = "The bar gets its own link to say yes. It sees when you'll arrive and how many are coming, never who."
    public static let partnerAsked = "Asked. It shows as a partner once the bar says yes."
    public static let partnerConfirmed = "The bar said yes."

    // MARK: The walk

    /// "6 min walk". An estimate says so: "about 6 min walk".
    public static func walk(_ leg: CrawlLeg) -> String {
        leg.source == .estimate ? "about \(leg.walkMinutes) min walk" : "\(leg.walkMinutes) min walk"
    }

    /// For VoiceOver: "a 6 minute walk", "about a 6 minute walk", "an 8 minute walk".
    public static func walkSpoken(_ leg: CrawlLeg) -> String {
        let walk = minuteWalk(leg.walkMinutes)
        return leg.source == .estimate ? "about " + walk : walk
    }

    /// "a 6 minute walk", "an 8 minute walk": an eight, an eleven, an eighteen, an eighty.
    static func minuteWalk(_ minutes: Int) -> String {
        let article = minutes == 8 || minutes == 11 || minutes == 18 || (80...89).contains(minutes) ? "an" : "a"
        return "\(article) \(minutes) minute walk"
    }

    public static let metersPerMile = 1609.344

    /// "1.1 miles on foot": the whole route, to one decimal. Nil when there's no walk to add up.
    public static func distance(meters: Double) -> String? {
        guard meters > 0 else { return nil }
        let miles = max(0.1, (meters / metersPerMile * 10).rounded() / 10)
        if miles == 1 { return "1 mile on foot" }
        return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), miles) + " miles on foot"
    }

    // MARK: Who hosts

    public static let hostKicker = "the host"
    public static let hostTitle = "Who's hosting?"
    public static let hostYou = "You"
    public static let hostedByYou = "Hosted by you"
    public static let hostBarLine = "A bar that hosts is a stop on the route, and people join from the link."
    public static let hostMark = "Host"
    public static let partnerMark = "Partner"
    /// On the maker only, which is the host's own: a partner that hasn't answered yet.
    public static let partnerAskedMark = "Partner, asked"

    public static func hosted(_ host: CrawlHost) -> String {
        switch host {
        case .bar(let venue): return PlanInviteCopy.hosted(venue.name)
        case .person: return hostedByYou
        }
    }

    /// The mark beside a stop, as anyone reads it.
    public static func mark(_ mark: CrawlHostRules.Mark?) -> String? {
        switch mark {
        case .host: return hostMark
        case .partner: return partnerMark
        case nil: return nil
        }
    }

    // MARK: Why it can't be sent yet

    /// One line for what stops a crawl being sent, naming the bar it's about.
    public static func line(for problem: CrawlDraftProblem, in draft: CrawlDraft) -> String {
        func name(_ id: String) -> String { draft.stops.first { $0.id == id }?.place.name ?? "That stop" }
        switch problem {
        case .tooFewStops:
            return "A crawl is three bars or more. Add another."
        case .tooManyStops:
            return routeFull
        case .outOfOrder(let id):
            return "\(name(id)) is set before the bar before it. Give it a later time, or move it up."
        case .notEnoughTimeToWalk(let id, let minutes):
            return "\(name(id)) is \(minuteWalk(minutes)) from the bar before it. Give it a little longer."
        case .noSpot(let id):
            return "\(name(id)) has no spot on the map, so there's no walk to it. Pick it from the search."
        case .capBelowGoing(_, let going):
            return "\(going) are going already, so there has to be room for them."
        case .capOutOfRange:
            return "Room is for \(CrawlRules.minCap) to \(CrawlRules.maxCap)."
        case .hostNotOnRoute:
            return "\(draft.host.name) hosts this crawl, so it has to be one of the stops."
        case .barHostNeedsLink:
            return "A bar's crawl is joined from the link."
        case .hostIsSet:
            return "People are on this crawl already, so who hosts it stays as it is."
        }
    }

    // MARK: A crawl's page

    public static let change = PlanInviteCopy.change
    public static let sendAgain = "Send again"
    public static let showCode = "Show a code"
    public static let codeTitle = "Scan to open the crawl"
    public static let codeLine = "Anyone who scans it can open the crawl."
    public static let openInMaps = "Open in Apple Maps"
    public static let cancel = "Cancel the crawl"
    public static let cancelTitle = "Cancel this crawl?"
    public static let cancelMessage = "It closes for everyone who has the link."
    public static let keep = "Keep it"
    public static let cancelFailed = "Couldn't cancel that. Try again."
    public static let over = "This crawl has been."
    public static let calledOff = "This crawl was called off."
    public static let notACrawl = "This link isn't a crawl."
    public static let close = "Close"
    public static let more = "More"

    /// Over the name: "your crawl", "noah's planning a crawl". A bar's crawl has its host line instead.
    public static func kicker(_ plan: CrawlPlan, isHost: Bool) -> String {
        if isHost { return "your crawl" }
        if let person = plan.host.person, !person.name.isEmpty { return "\(person.firstName)'s planning a crawl".lowercased() }
        return "a bar crawl"
    }
}
