import Foundation

/// Lore's one invite mechanism: a personal code carried in a link.
/// `AuthModel.holdLink` reads the code back out of the link, so joining through it connects the two.
/// Every place that sends an invite (share sheet, Messages) builds its text here.
public enum Invite {
    public static let baseURL = "https://loreapplication.github.io/Lore/invite.html"

    /// `username` is whose link it is, after the `#` (never sent to the web page's server): someone who
    /// has Lore already opens that profile (`PlainInvite`).
    public static func link(code: String?, username: String? = nil) -> String {
        guard let code = code, !code.isEmpty else { return baseURL }
        let link = "\(baseURL)?code=\(code)"
        return username.flatMap(PlainInvite.validUsername).map { "\(link)#\(PlainInvite.usernameParam)=\($0)" } ?? link
    }

    /// The message a friend receives. Sign-up is open and has no code box, so the message
    /// points at the link, which carries the code.
    public static func message(code: String?, username: String? = nil) -> String {
        var lines = ["Join me on Lore — log your nights out and see your friends' too.", ""]
        if let code = code, !code.isEmpty {
            lines.append("Tap my link to join:")
        }
        lines.append(link(code: code, username: username))
        return lines.joined(separator: "\n")
    }

    /// The invite code a link carries, uppercased, or nil when it has none. Reads
    /// `lore://invite/CODE` and any web link with `?code=CODE` (the invite page).
    public static func code(from url: URL) -> String? {
        var code: String?
        if let host = url.host, host.lowercased() == "invite" {
            code = url.pathComponents.last(where: { $0 != "/" })
        }
        if code == nil,
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let q = comps.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value {
            code = q
        }
        guard let c = code, !c.isEmpty else { return nil }
        return c.uppercased()
    }
}

/// An "Invite friends" link: a code and no night. For someone new it's credited at sign-up; for
/// someone who has an account it opens whoever sent it, when the link says who (`#user=noah`). The
/// server never says whose a code is, so a link without the name can't be opened.
public struct PlainInvite: Equatable {
    public let code: String
    public let username: String?

    static let usernameParam = "user"

    public init(code: String, username: String?) {
        self.code = code
        self.username = username
    }

    /// Nil for anything with a night or someone's spot on one in it, and with no usable code.
    public static func from(_ url: URL) -> PlainInvite? {
        guard Invite.claimToken(from: url) == nil, NightLink.nightId(from: url) == nil,
              let code = Invite.code(from: url).flatMap(InviteLink.normalizedCode) else { return nil }
        let pairs = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedFragment?.split(separator: "&") ?? []
        let user = pairs.first { $0.hasPrefix(usernameParam + "=") }
            .flatMap { validUsername(String($0.dropFirst(usernameParam.count + 1))) }
        return PlainInvite(code: code, username: user)
    }

    /// Your own link, opened by you.
    public func isFrom(code myCode: String?, username myUsername: String?) -> Bool {
        if let username, let myUsername, username.lowercased() == myUsername.lowercased() { return true }
        return myCode?.uppercased() == code
    }

    /// Letters, digits, "_" and ".", as the server keeps usernames.
    static func validUsername(_ raw: String) -> String? {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.")
        return (1...40).contains(raw.count) && raw.unicodeScalars.allSatisfy(allowed.contains) ? raw : nil
    }
}

/// What opening an invite says when there's no profile or night to open.
public enum InviteNotice {
    /// Signed in already, and the link doesn't say who sent it.
    public static let alreadyOnLore = "You're already on Lore. To follow whoever sent this, search for their name."
    public static let ownLink = "This is your own invite link."
    /// A night invite the server refused. It doesn't say why.
    public static let refused = "This invite can't be used. It may have expired or already been used."
    public static func notFound(_ username: String) -> String { "Couldn't find @\(username) on Lore." }
    public static func failed(_ username: String) -> String { "Couldn't open @\(username)'s profile. Try again." }
}

/// What tapping Invite does once the invite code has been asked for.
public enum InviteShareAction: Equatable {
    /// Open the share sheet (or Messages) with this text.
    case share(message: String)
    /// Don't open anything; show this line where the tap was.
    case failed(String)
}

/// The code in the link is what connects the friend, so with no code it says so and opens
/// nothing. Used by every Invite button (Feed and Find Friends).
public func inviteShareAction(code: String?, username: String? = nil) -> InviteShareAction {
    guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
        return .failed(inviteCodeMissingMessage)
    }
    return .share(message: Invite.message(code: code, username: username))
}

/// Shown under an Invite button when the code its link needs couldn't be loaded.
public let inviteCodeMissingMessage = "Couldn't get your invite link. Try again."
