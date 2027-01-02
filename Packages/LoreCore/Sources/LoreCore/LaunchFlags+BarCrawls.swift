import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1). An extension in its own file, so it can never conflict
// with an edit to LaunchFlags.swift on another branch. Every flag is off: the day one is turned on,
// `CrawlFlagsTests` is the test that has to change, on purpose. docs/universe/bar-crawls.md, section 4.
public extension LaunchFlags {
    /// Bar crawls (universe/bar-crawls, not in 1.1). The master switch: "Plan a crawl" on Explore,
    /// Your crawls, a crawl's page and its link. Off: none of it exists.
    static let barCrawls = false
    /// A bar can host a crawl ("Hosted by"), and a stop can name a partner bar. Needs barCrawls.
    static let barCrawlHosts = false
    /// A cap, the waitlist, the 21+ confirmation and asking to join. Needs barCrawls.
    /// Off: a crawl is joined like any night people can join.
    static let barCrawlRSVP = false
    /// The night itself: the status card, check-ins, "Time to move", "Running late". Needs barCrawls.
    static let barCrawlLive = false
    /// The morning after: the log filled from the crawl, the photo roll, the recap card. Needs barCrawls.
    static let barCrawlRecap = false
}
