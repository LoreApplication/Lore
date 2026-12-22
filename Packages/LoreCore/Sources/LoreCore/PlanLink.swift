import Foundation

/// A plan someone sent ("Send the plan", the week's rhythm): the link that opens Lore to join it.
///
/// Two forms count: the plan page, `https://loreapplication.github.io/Lore/plan.html?t=TOKEN`
/// (or `/Lore/plan`, which GitHub Pages serves as the same page), and `lore://plan?t=TOKEN`, the
/// page's way into the app. `t` is the share token the server made for the plan
/// (`night_plans.share_token`). The link says nothing else about the plan: `plan_by_token` shows
/// it only to people who can join.
public struct PlanLink: Equatable, Sendable {
    /// 32 hex characters, lowercased (`PlanJoinRules.isToken`).
    public let token: String

    public static let host = "loreapplication.github.io"
    public static let pagePath = "/Lore/plan.html"
    /// Paths that are the plan page. `URL.path` drops a trailing slash, as for `InviteLink`.
    static let pagePaths: Set<String> = [pagePath, "/Lore/plan"]

    /// Nil when the token isn't one the server makes.
    public init?(token raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard PlanJoinRules.isToken(t) else { return nil }
        token = t
    }

    /// Whether a link is to the plan page at all, even with its token missing or cut short: those
    /// are answered with "This plan isn't open to join", not ignored.
    public static func isPlanLink(_ url: URL) -> Bool {
        guard url.port == nil, url.user == nil, url.password == nil else { return false }
        let linkHost = url.host?.lowercased()
        switch url.scheme?.lowercased() {
        case "https": return linkHost == host && pagePaths.contains(url.path)
        case "lore": return linkHost == "plan" && (url.path.isEmpty || url.path == "/")
        default: return false
        }
    }

    /// The plan a link carries, or nil when it isn't a plan link (another host, another path,
    /// http, a port, or a user name in it) or has no valid token. Unknown query items are
    /// ignored. When `t` is repeated, the first one counts, as in `InviteLink`.
    public static func parse(_ url: URL) -> PlanLink? {
        guard isPlanLink(url) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.first(where: { $0.name.lowercased() == "t" })?.value.flatMap(PlanLink.init(token:))
    }

    /// The plan page's address, as it goes out in the plan's text.
    public var urlString: String { "https://\(Self.host)\(Self.pagePath)?t=\(token)" }

    /// The token is hex only, so this is always a valid address.
    public var webURL: URL { URL(string: urlString)! }
}

/// What opening a plan link says: one alert, after `join_plan` answered.
public struct PlanJoinNotice: Equatable, Sendable {
    public let title: String
    public let message: String
    /// You're on the plan now, so the alert can offer Leave plan.
    public let canLeave: Bool

    /// `status` is `join_plan`'s answer. The plan's title and owner are nil when it can't be
    /// shown. The server answers "unavailable" to a plan's own owner too, but shows them the
    /// plan, so "unavailable" with a title is your own plan.
    public init(status: String, planTitle: String?, ownerName: String?) {
        let plan = [planTitle, ownerName.map { "from \($0)" }].compactMap { $0 }.joined(separator: ", ")
        let about = plan.isEmpty ? "" : plan + ". "
        switch status {
        case "joined":
            self.init(title: "You're on the plan", message: about + "Whoever sent it confirms who came when they log the night.",
                      canLeave: true)
        case "already":
            self.init(title: "You're already on this plan", message: about + "Whoever sent it confirms who came when they log the night.",
                      canLeave: true)
        default:
            if let planTitle {
                self.init(title: "This is your plan", message: "\(planTitle). Friends you follow can join it from this link.")
            } else {
                self.init(title: "This plan isn't open to join", message: "It may have ended, or it was sent to someone else.")
            }
        }
    }

    /// `join_plan`'s answer when the plan itself couldn't be read (`planRead` false). A refusal then
    /// says nothing certain: it could be your own plan. Anything else reads as `init` does.
    public static func answer(status: String, planRead: Bool, planTitle: String?, ownerName: String?) -> PlanJoinNotice {
        let onIt = status == "joined" || status == "already"
        guard planRead || onIt else { return .failed }
        return PlanJoinNotice(status: status, planTitle: planTitle, ownerName: ownerName)
    }

    private init(title: String, message: String, canLeave: Bool = false) {
        self.title = title
        self.message = message
        self.canLeave = canLeave
    }

    /// The server couldn't be asked.
    public static let failed = PlanJoinNotice(title: "Couldn't open that plan",
                                              message: "Check your connection, then open the link again.")

    /// Leave plan, from the alert, didn't reach the server.
    public static let leaveFailed = PlanJoinNotice(title: "Couldn't leave the plan",
                                                   message: "You're still on it. Leave it from Your plans on Explore.")
}
