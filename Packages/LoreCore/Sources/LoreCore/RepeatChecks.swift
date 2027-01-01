import Foundation

// Two checks Lore used to repeat far more than it needed: the bell's dot, asked of `my_activity`
// every time Lore came forward, and the recount of your badges before every look at them.

/// When the bell's dot was last checked, and as whom. Coming back to Lore soon after keeps that
/// answer. A push, a pull down and opening Activity ask whatever this says.
public struct BellCheck: Equatable, Sendable {
    /// How long an answer does for.
    public static let window: TimeInterval = 45

    let account: String?
    /// When it was asked, not answered: what happened while it was out may not be in it.
    public let at: Date

    public init(account: String?, at: Date) {
        self.account = account?.lowercased()
        self.at = at
    }

    /// The answer still does for `account`, coming back at `now`.
    public func stillDoes(account: String?, now: Date) -> Bool {
        let age = now.timeIntervalSince(at)
        return self.account != nil && self.account == account?.lowercased() && age >= 0 && age < Self.window
    }

    /// Asked after that push came, so what it was about is in the answer already.
    public func covers(pushAt date: Date) -> Bool { at > date }
}

/// The recount of your badges (`refresh_my_badges`) this session made, and as whom. The server
/// recounts by itself when a night, stop, tag, photo or follow is added, so once a session does, and again
/// after something you did that may earn one. What a badge shows is read live either way
/// (`my_badge_progress`).
public struct BadgeRecount: Equatable, Sendable {
    let account: String?
    /// How many requests that may earn a badge had ended when it was asked. One still on its way
    /// then counts afterwards, so the next load recounts.
    let activity: Int

    public init(account: String?, activity: Int) {
        self.account = account?.lowercased()
        self.activity = activity
    }

    /// Nothing that may earn a badge has happened since, for the same account.
    public func stillDoes(for next: BadgeRecount) -> Bool { account != nil && self == next }

    /// Whether a request may earn a badge, or change what one counts: nights, stops, tags, photos
    /// and follows (`lore_private.badge_metrics`). A function that isn't known not to counts.
    public static func mayEarn(method: String, path: String) -> Bool {
        guard OwnNightsRead.mayChange(method: method, path: path) else { return false }
        let rest = "/rest/v1/", rpc = "/rest/v1/rpc/"
        if path.hasPrefix(rpc) { return !unrelatedFunctions.contains(String(path.dropFirst(rpc.count))) }
        return tables.contains(String(path.dropFirst(rest.count)))
    }

    private static let tables: Set<String> = ["follows", "night_photos", "night_tags", "nights", "stops"]

    /// They write, or may, but nothing a badge counts.
    private static let unrelatedFunctions: Set<String> = [
        "ambassador_welcomed", "change_username", "deepvision_feedback", "deepvision_signals",
        "list_my_account_files", "my_phone", "my_private_night_card_files", "night_share_token",
        "release_device_token", "set_my_phone", "set_reaction",
    ]
}
