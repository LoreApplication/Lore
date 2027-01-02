import Foundation

// Bar crawls (universe/bar-crawls, not in 1.1): the one question every entry point asks.
// docs/universe/bar-crawls.md, section 4.

/// The five pieces of bar crawls, each behind its own flag.
public enum CrawlFeature: CaseIterable, Sendable { case planning, hosts, rsvp, live, recap }

/// The flags as values, so a test can see both sides (the repo's pattern: `MainNav(exploreTab:profileV2:)`).
public struct CrawlFlags: Equatable, Sendable {
    public var planning, hosts, rsvp, live, recap: Bool

    public init(planning: Bool, hosts: Bool, rsvp: Bool, live: Bool, recap: Bool) {
        self.planning = planning
        self.hosts = hosts
        self.rsvp = rsvp
        self.live = live
        self.recap = recap
    }

    /// What ships: LaunchFlags, every one of them off.
    public static let launch = CrawlFlags(planning: LaunchFlags.barCrawls, hosts: LaunchFlags.barCrawlHosts,
                                          rsvp: LaunchFlags.barCrawlRSVP, live: LaunchFlags.barCrawlLive,
                                          recap: LaunchFlags.barCrawlRecap)
    public static let allOn = CrawlFlags(planning: true, hosts: true, rsvp: true, live: true, recap: true)
    public static let allOff = CrawlFlags(planning: false, hosts: false, rsvp: false, live: false, recap: false)

    /// A feature's own flag, whatever the master switch says.
    public subscript(feature: CrawlFeature) -> Bool {
        switch feature {
        case .planning: return planning
        case .hosts: return hosts
        case .rsvp: return rsvp
        case .live: return live
        case .recap: return recap
        }
    }
}

public enum CrawlGate {
    /// A feature is on only with the master switch (`planning`) and its own flag.
    /// `debugOverride` is the Debug-only launch argument: it turns all five on, for a walk through on a simulator.
    public static func isOn(_ feature: CrawlFeature, flags: CrawlFlags = .launch, debugOverride: Bool = false) -> Bool {
        if debugOverride { return true }
        return flags.planning && flags[feature]
    }
}
