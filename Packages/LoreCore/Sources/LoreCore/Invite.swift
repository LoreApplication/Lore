import Foundation

/// Lore's one invite mechanism: a personal code carried in a link.
/// `LoreApp.handleInvite` reads the code back out of the link, and signup checks it.
/// Every place that sends an invite (share sheet, Messages) builds its text here.
public enum Invite {
    public static let baseURL = "https://loreapplication.github.io/Lore/invite.html"

    public static func link(code: String?) -> String {
        guard let code = code, !code.isEmpty else { return baseURL }
        return "\(baseURL)?code=\(code)"
    }

    /// The message a friend receives. The code is spelled out as well as linked,
    /// because signup asks for it and a text is often read before the link is tapped.
    public static func message(code: String?) -> String {
        var lines = ["Join me on Lore — log your nights out and see your friends' too.", ""]
        if let code = code, !code.isEmpty {
            lines.append("Sign up with my invite code: \(code)")
        }
        lines.append(link(code: code))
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

/// What tapping Invite does once the invite code has been asked for.
public enum InviteShareAction: Equatable {
    /// Open the share sheet (or Messages) with this text.
    case share(message: String)
    /// Don't open anything; show this line where the tap was.
    case failed(String)
}

/// Signup needs the code, so an invite without one would be a dead end: with no code it
/// says so and opens nothing. Used by every Invite button (Feed and Find Friends).
public func inviteShareAction(code: String?) -> InviteShareAction {
    guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
        return .failed(inviteCodeMissingMessage)
    }
    return .share(message: Invite.message(code: code))
}

/// Shown under an Invite button when the code couldn't be loaded.
public let inviteCodeMissingMessage = "Couldn't load your invite code. Try again."
