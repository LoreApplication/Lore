import Foundation

/// A bar crawl's link (universe/bar-crawls, not in 1.1): a sibling of `PlanLink`, with the same token rule.
///
/// Two forms count: the crawl page, `https://loreapplication.github.io/Lore/crawl.html?t=TOKEN`
/// (or `/Lore/crawl`), and `lore://crawl?t=TOKEN`, the page's way into the app. The link says nothing
/// else about the crawl. A crawl is never listed or searchable: the link is the only way in.
public struct CrawlLink: Equatable, Sendable {
    /// 32 hex characters, lowercased (`PlanJoinRules.isToken`).
    public let token: String

    public static let host = PlanLink.host
    public static let pagePath = "/Lore/crawl.html"
    /// Paths that are the crawl page. `URL.path` drops a trailing slash, as for `PlanLink`.
    static let pagePaths: Set<String> = [pagePath, "/Lore/crawl"]

    /// Nil when the token isn't one a crawl can have.
    public init?(token raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard PlanJoinRules.isToken(t) else { return nil }
        token = t
    }

    /// An id as a token: its hex digits, when there are exactly 32 of them (a UUID without its dashes).
    public static func token(fromId id: String) -> String? {
        let hex = id.lowercased().filter { $0.isHexDigit }
        return PlanJoinRules.isToken(hex) ? hex : nil
    }

    /// Whether a link is to the crawl page at all, even with its token missing or cut short.
    public static func isCrawlLink(_ url: URL) -> Bool {
        guard url.port == nil, url.user == nil, url.password == nil else { return false }
        let linkHost = url.host?.lowercased()
        switch url.scheme?.lowercased() {
        case "https": return linkHost == host && pagePaths.contains(url.path)
        case "lore": return linkHost == "crawl" && (url.path.isEmpty || url.path == "/")
        default: return false
        }
    }

    /// The crawl a link carries, or nil when it isn't a crawl link (another host, another path,
    /// http, a port, or a user name in it) or has no valid token. Unknown query items are
    /// ignored. When `t` is repeated, the first one counts, as in `PlanLink`.
    public static func parse(_ url: URL) -> CrawlLink? {
        guard isCrawlLink(url) else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return items.first(where: { $0.name.lowercased() == "t" })?.value.flatMap(CrawlLink.init(token:))
    }

    /// The crawl page's address, as it goes out in the crawl's text.
    public var urlString: String { "https://\(Self.host)\(Self.pagePath)?t=\(token)" }

    /// The token is hex only, so this is always a valid address.
    public var webURL: URL { URL(string: urlString)! }

    /// The page's way into the app.
    public var appURL: URL { URL(string: "lore://crawl?t=\(token)")! }
}
