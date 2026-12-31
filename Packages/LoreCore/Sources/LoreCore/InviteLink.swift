import Foundation

/// An invite that reaches the app from the web: a Universal Link to Lore's invite page, or the
/// same address pasted from the page's "Copy invite" button after installing Lore from the App
/// Store (the deferred deep link, `DeferredInvite`).
///
/// Only Lore's own invite page counts: `https://loreapplication.github.io/Lore/invite.html`
/// (or `/Lore/invite`, which GitHub Pages serves as the same page). The site file
/// (`.well-known/apple-app-site-association` in the `loreapplication.github.io` repo) sends
/// `/Lore/invite*` to the app. The query names are the ones the app's links and the page use:
/// `code` (invite code), `t` (claim token for a night someone added them to) and `night`.
public struct InviteLink: Equatable {
    /// The invite code, uppercased. Letters, digits and dashes, 1 to 40 of them, as the page allows.
    public let code: String?
    /// The claim token, 32 hex characters, lowercased (`Invite.normalizedClaimToken`).
    public let claimToken: String?
    /// A night link's night id, lowercased.
    public let nightId: String?
    /// The share token (`s`) of a night's own share link: its holder can ask to be added.
    public let shareToken: String?
    /// They tapped "I was there" on the web page already (`was=1`), so Lore doesn't ask again. Only ever
    /// skips a question: the claim token still decides who is on the night.
    public let saidThere: Bool

    /// The query name of `saidThere`. Versions before 1.1 ignore it.
    public static let saidThereParam = "was"

    public static let host = "loreapplication.github.io"
    public static let pagePath = "/Lore/invite.html"
    /// Paths that are the invite page. `URL.path` drops a trailing slash, so `/Lore/invite/` is
    /// `/Lore/invite` here.
    static let pagePaths: Set<String> = [pagePath, "/Lore/invite"]

    /// Anything that isn't a valid code, token or night id is dropped (nil), never kept half-read.
    public init(code: String?, claimToken: String?, nightId: String?, shareToken: String? = nil, saidThere: Bool = false) {
        self.code = code.flatMap(Self.normalizedCode)
        self.claimToken = claimToken.flatMap(Invite.normalizedClaimToken)
        self.nightId = nightId.flatMap { UUID(uuidString: $0)?.uuidString.lowercased() }
        self.shareToken = shareToken.flatMap(Invite.normalizedClaimToken)
        self.saidThere = saidThere && self.claimToken != nil
    }

    /// Whether a link carries "I was there": the invite page's address, or `lore://invite/CODE?t=…&was=1`.
    /// Never without a claim token, which only someone tagged has.
    public static func saidThere(from url: URL) -> Bool {
        guard Invite.claimToken(from: url) != nil else { return false }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name.lowercased() == saidThereParam })?.value == "1"
    }

    /// Nothing to act on: the page opened with no code, token or night.
    public var isEmpty: Bool { code == nil && claimToken == nil && nightId == nil }

    /// A code as the invite page accepts it: letters, digits and dashes, at most 40, uppercased.
    public static func normalizedCode(_ raw: String) -> String? {
        let c = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...40).contains(c.count),
              c.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") })
        else { return nil }
        return c.uppercased()
    }

    /// The invite a Universal Link carries, or nil when the address isn't Lore's invite page
    /// (another host, another path, http, a port, or a user name in it). Unknown query items are
    /// ignored. When a name is repeated, the first one counts, as in `Invite.code(from:)`.
    public static func parse(_ url: URL) -> InviteLink? {
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == host,
              url.port == nil, url.user == nil, url.password == nil,
              pagePaths.contains(url.path),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = comps.queryItems ?? []
        func first(_ name: String) -> String? {
            items.first(where: { $0.name.lowercased() == name })?.value
        }
        return InviteLink(code: first("code"), claimToken: first("t"), nightId: first("night"),
                          shareToken: first(NightShareLink.tokenParam), saidThere: first(saidThereParam) == "1")
    }

    /// Characters a link in a sentence is often wrapped in or followed by.
    static let wrapping = CharacterSet(charactersIn: "()<>[]{}\"'.,;:!?\u{201C}\u{201D}\u{2018}\u{2019}")

    /// The invite in pasted text: the invite page's address on its own (what "Copy invite" puts
    /// on the pasteboard), or inside a longer message (the text a friend sends). Only an invite
    /// with a code counts, because sign-up needs the code. Nil for anything else, including long
    /// text, which is never searched.
    public static func parse(pasted text: String) -> InviteLink? {
        guard text.utf8.count <= 2_000 else { return nil }
        for word in text.split(whereSeparator: { $0.isWhitespace }) {
            let candidate = String(word).trimmingCharacters(in: wrapping)
            guard candidate.lowercased().hasPrefix("https://"),
                  let url = URL(string: candidate),
                  let link = parse(url), link.code != nil else { continue }
            return link
        }
        return nil
    }

    /// The invite page address for this invite, with only the parts it has. Handing this to the
    /// app's link handling does what tapping the Universal Link would.
    public var webURL: URL {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = Self.host
        comps.path = Self.pagePath
        var items: [URLQueryItem] = []
        if let nightId { items.append(URLQueryItem(name: "night", value: nightId)) }
        if let code { items.append(URLQueryItem(name: "code", value: code)) }
        if let claimToken { items.append(URLQueryItem(name: "t", value: claimToken)) }
        if let shareToken { items.append(URLQueryItem(name: NightShareLink.tokenParam, value: shareToken)) }
        if saidThere { items.append(URLQueryItem(name: Self.saidThereParam, value: "1")) }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url ?? URL(string: Invite.baseURL)!
    }
}

/// The deferred deep link: an invite that has to survive installing Lore from the App Store.
/// The invite page's "Copy invite and get Lore" button copies the invite address; on the first
/// launch after installing, signed out, Lore looks at the pasteboard once. A found invite is kept
/// here (code and claim token, a week at most) so it still fills in sign-up if Lore is closed
/// before the account is made, and is cleared once someone signs up or logs in.
public struct DeferredInvite {
    public static let checkedKey = "lore.deferredInvite.checked"
    public static let codeKey = "lore.deferredInvite.code"
    public static let tokenKey = "lore.deferredInvite.token"
    public static let savedKey = "lore.deferredInvite.savedAt"
    public static let saidThereKey = "lore.deferredInvite.saidThere"
    /// How long a found invite is kept. Claim tokens last longer on the server (30 days), and
    /// `PendingClaimStore` keeps those for as long; this only decides how long sign-up is prefilled.
    public static let keepFor: TimeInterval = 7 * 24 * 60 * 60

    public let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether to look at the pasteboard now. True once per install at most: the first time it is
    /// asked, and only signed out. Signed in, the check is marked done without looking, so someone
    /// who already has an account (an update, not a new install) is never asked to paste.
    public func pasteboardCheckDue(signedIn: Bool) -> Bool {
        guard !defaults.bool(forKey: Self.checkedKey) else { return false }
        defaults.set(true, forKey: Self.checkedKey)
        return !signedIn
    }

    /// The invite on the pasteboard. `read` runs only when `looksLikeWebURL` is true: the app
    /// gets that from `UIPasteboard.detectPatterns`, which doesn't show iOS's paste prompt, so
    /// the pasteboard is only read when it holds a web address.
    public static func invite(looksLikeWebURL: Bool, read: () -> String?) -> InviteLink? {
        guard looksLikeWebURL, let text = read() else { return nil }
        return InviteLink.parse(pasted: text)
    }

    /// Keeps an invite that has a code. One without a code isn't kept.
    public func save(_ link: InviteLink, now: Date = Date()) {
        guard let code = link.code else { return }
        defaults.set(code, forKey: Self.codeKey)
        if let token = link.claimToken {
            defaults.set(token, forKey: Self.tokenKey)
        } else {
            defaults.removeObject(forKey: Self.tokenKey)
        }
        defaults.set(link.saidThere, forKey: Self.saidThereKey)
        defaults.set(now.timeIntervalSince1970, forKey: Self.savedKey)
    }

    /// The kept invite, unless it is older than `keepFor` or the clock went back past when it was
    /// saved (then it is dropped).
    public func current(now: Date = Date()) -> InviteLink? {
        guard let code = defaults.string(forKey: Self.codeKey) else { return nil }
        let saved = defaults.double(forKey: Self.savedKey)
        let age = now.timeIntervalSince1970 - saved
        guard saved > 0, age >= 0, age <= Self.keepFor else {
            clear()
            return nil
        }
        let link = InviteLink(code: code, claimToken: defaults.string(forKey: Self.tokenKey), nightId: nil,
                              saidThere: defaults.bool(forKey: Self.saidThereKey))
        guard link.code != nil else { clear(); return nil }
        return link
    }

    /// The kept invite, then forgets it: a second call returns nil.
    public func consume(now: Date = Date()) -> InviteLink? {
        let link = current(now: now)
        clear()
        return link
    }

    public func clear() {
        defaults.removeObject(forKey: Self.codeKey)
        defaults.removeObject(forKey: Self.tokenKey)
        defaults.removeObject(forKey: Self.savedKey)
        defaults.removeObject(forKey: Self.saidThereKey)
    }
}

/// SwiftUI can hand one Universal Link to both `onContinueUserActivity` and `onOpenURL`. A
/// password-reset code works only once, so the same address arriving again within `window`
/// seconds is dropped.
public struct RepeatedLinkFilter {
    public let window: TimeInterval
    private var last: (url: String, at: Date)?

    public init(window: TimeInterval = 2) {
        self.window = window
    }

    /// True the first time an address arrives; false for the same address again within `window`.
    public mutating func isNew(_ url: URL, now: Date = Date()) -> Bool {
        let key = url.absoluteString
        if let last, last.url == key, now.timeIntervalSince(last.at) >= 0,
           now.timeIntervalSince(last.at) < window {
            return false
        }
        last = (key, now)
        return true
    }
}
