import Foundation

/// Lore's one invite mechanism: a personal code carried in a link.
/// `LoreApp.handleInvite` reads the code back out of the link, and signup checks it.
/// Every place that sends an invite (share sheet, Messages) builds its text here.
enum Invite {
    static let baseURL = "https://loreapplication.github.io/Lore/invite.html"

    static func link(code: String?) -> String {
        guard let code = code, !code.isEmpty else { return baseURL }
        return "\(baseURL)?code=\(code)"
    }

    /// The invite code a link carries, uppercased, or nil when it carries none.
    /// Accepts `lore://invite/CODE`, `lore://invite?code=CODE` and the web page
    /// `…/invite.html?code=CODE`. A bare `lore://invite/` (path "/") has no code: without
    /// this check the "/" path component was taken as the code and prefilled into signup.
    static func code(from url: URL) -> String? {
        var candidates: [String] = []
        if let host = url.host, host.lowercased() == "invite", let last = url.pathComponents.last {
            candidates.append(last)
        }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let q = comps.queryItems?.first(where: { $0.name.lowercased() == "code" })?.value {
            candidates.append(q)
        }
        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != "/" else { continue }
            return trimmed.uppercased()
        }
        return nil
    }

    /// The message a friend receives. The code is spelled out as well as linked,
    /// because signup asks for it and a text is often read before the link is tapped.
    static func message(code: String?) -> String {
        var lines = ["Join me on Lore — log your nights out and see your friends' too.", ""]
        if let code = code, !code.isEmpty {
            lines.append("Sign up with my invite code: \(code)")
        }
        lines.append(link(code: code))
        return lines.joined(separator: "\n")
    }
}
