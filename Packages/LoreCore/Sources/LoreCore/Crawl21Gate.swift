import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): "I'm 21 or older". docs/universe/bar-crawls.md,
// section 5.6, rule 1, and G6.
//
// A crawl that asks (`CrawlPlan.asks21`, on unless turned off) lets nobody on until they've said
// so. What's kept is a yes and a time (`CrawlRSVP.confirmed21At`): never a birthday, never an ID.
// Separate from `AgeGate`, which is Lore's own 18 and up, asked once at sign up. This one is
// asked per crawl.
//
// It also takes the lower bound of an age band, so Apple's Declared Age Range can answer for the
// person later (section 11, item 5) without a caller changing: a band of 21 and up passes with no
// tap, and anything lower, or no band at all, still needs the tap.
public enum Crawl21Gate {
    /// The age a crawl asks for.
    public static let age = 21

    /// Where one person stands with one crawl.
    public enum Standing: Equatable, Sendable {
        /// The crawl doesn't ask.
        case notAsked
        /// They said so (a tap, now or earlier on this crawl), or their age band says so for them.
        case confirmed
        /// The crawl asks, and nothing has answered yet: show "I'm 21 or older".
        case needsTap
    }

    /// `confirmed` is the tap, now or kept from before. `ageBandLowerBound` is the youngest the
    /// person's shared age band says they can be, when the phone knows one.
    public static func standing(asks21: Bool, confirmed: Bool, ageBandLowerBound: Int? = nil) -> Standing {
        guard asks21 else { return .notAsked }
        if confirmed { return .confirmed }
        if let ageBandLowerBound, ageBandLowerBound >= age { return .confirmed }
        return .needsTap
    }

    /// Whether they may go on to join.
    public static func passes(asks21: Bool, confirmed: Bool, ageBandLowerBound: Int? = nil) -> Bool {
        standing(asks21: asks21, confirmed: confirmed, ageBandLowerBound: ageBandLowerBound) != .needsTap
    }

    /// Whether joining this crawl has to show the tap first, for someone whose place on it is
    /// `mine` (nil: not on it). A yes given earlier on the same crawl is kept, so someone who left
    /// and comes back isn't asked twice.
    public static func needsTap(plan: CrawlPlan, mine: CrawlRSVP?, ageBandLowerBound: Int? = nil) -> Bool {
        standing(asks21: plan.asks21, confirmed: mine?.confirmed21At != nil, ageBandLowerBound: ageBandLowerBound) == .needsTap
    }

    /// The time kept on the RSVP: the first yes on this crawl. Nil on a crawl that doesn't ask.
    public static func confirmedAt(asks21: Bool, earlier: Date?, now: Date) -> Date? {
        earlier ?? (asks21 ? now : nil)
    }
}
