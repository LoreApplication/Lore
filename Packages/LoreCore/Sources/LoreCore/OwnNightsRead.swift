import Foundation

/// When your own nights were last read from the server, and as whom. Coming back to a tab reads them
/// again only when something may be different; pull to refresh and Try again always do.
public struct OwnNightsRead: Equatable, Sendable {
    /// Nights change on other phones too, so an answer is only trusted this long.
    public static let maxAge: TimeInterval = 10 * 60

    let account: String?
    /// How many changes this phone had finished sending when it asked. One still on its way then
    /// counts afterwards, so the answer that may have missed it isn't kept.
    let writes: Int
    /// The feed's day: which of your nights its cards show goes by it.
    let day: String
    let at: Date

    /// Noted before asking.
    public init(account: String?, writes: Int, now: Date, calendar: Calendar) {
        self.account = account?.lowercased()
        self.writes = writes
        day = WeekRhythm.dayString(now, calendar: calendar)
        at = now
    }

    /// The answer to this read still does for one that would be made now.
    public func stillDoes(for next: OwnNightsRead) -> Bool {
        let age = next.at.timeIntervalSince(at)
        return account != nil && account == next.account && writes == next.writes && day == next.day
            && age >= 0 && age < Self.maxAge
    }

    /// Whether a request may change your nights. A function that isn't known to only read counts.
    public static func mayChange(method: String, path: String) -> Bool {
        guard path.hasPrefix("/rest/v1/"), !["GET", "HEAD"].contains(method.uppercased()) else { return false }
        let rpc = "/rest/v1/rpc/"
        guard path.hasPrefix(rpc) else { return true }
        let name = String(path.dropFirst(rpc.count))
        return !ReadLimits.readFunctions.contains(name) && !unrelated.contains(name)
    }

    /// They write, but nothing about a night, and run on their own as Lore is used.
    private static let unrelated: Set<String> = [
        "match_contact_hashes", "match_contacts", "refresh_my_badges", "register_device_token",
        "username_is_available",
    ]
}
