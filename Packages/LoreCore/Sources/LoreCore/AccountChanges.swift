import Foundation

// Changing your username (Edit profile), and your email and password (Settings, Account). The rules
// and the words. The username's server half is supabase/migrations/20261229110000_change_username.sql;
// the email and password go through Supabase Auth (docs/password-reset.md).

// MARK: - Username

public enum UsernameChange {
    /// What `my_username` answers. Without that function there's no change to offer.
    public struct Status: Decodable, Equatable, Sendable {
        public let username: String
        public let changesLeft: Int
        /// When there will be one again. Only there when none are left.
        public let nextChangeAt: Date?

        public init(username: String, changesLeft: Int, nextChangeAt: Date? = nil) {
            self.username = username
            self.changesLeft = changesLeft
            self.nextChangeAt = nextChangeAt
        }

        enum CodingKeys: String, CodingKey {
            case username, changesLeft = "changes_left", nextChangeAt = "next_change_at"
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            username = try c.decode(String.self, forKey: .username)
            changesLeft = try c.decode(Int.self, forKey: .changesLeft)
            nextChangeAt = try c.decodeIfPresent(String.self, forKey: .nextChangeAt).flatMap(ActivityEvent.parseTimestamp)
        }
    }

    public static let failed = "Couldn't change your username. Try again."
    static let invalid = "Use 3 to 20 letters, numbers, dots or underscores."
    static let limit = "You can't change it again yet."

    /// What `change_username` answers.
    public enum Answer: String, Sendable {
        case saved, taken, invalid, limit

        /// The line to show, or nil when it's done.
        public var problem: String? {
            switch self {
            case .saved: return nil
            case .taken: return "That username's taken. Try another."
            case .invalid: return UsernameChange.invalid
            case .limit: return UsernameChange.limit
            }
        }
    }

    /// Still your username. The field takes no capitals and 1.0 did: "SamNYC" typed back in is "samnyc",
    /// which the server says is taken, by you.
    public static func isUnchanged(_ status: Status, typed: String) -> Bool {
        typed.lowercased() == status.username.lowercased()
    }

    /// The line under the field. `typed` is what's in it, `state` what the check says about that.
    public static func note(_ status: Status, typed: String, state: FirstRunHandle.State,
                            timeZone: TimeZone = .current) -> String {
        guard status.changesLeft > 0 else {
            guard let next = status.nextChangeAt else { return limit }
            // The day after: at the start of the day itself it may not be time yet.
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US")
            f.timeZone = timeZone
            f.dateFormat = "MMMM d"
            return "You can change it again after \(f.string(from: next))."
        }
        guard !isUnchanged(status, typed: typed) else {
            let often: String
            switch status.changesLeft {
            case 1: often = "You can change it once more for now."
            case 2: often = "You can change it twice in 30 days."
            default: often = "You can change it \(status.changesLeft) times in 30 days."
            }
            return often + " No one else can take your old one."
        }
        switch state {
        case .empty: return "Choose a username."
        case .short: return invalid
        case .checking: return "Checking…"
        case .free: return "@\(typed) is free. Tap Save to change it."
        case .taken: return Answer.taken.problem ?? ""
        case .unknown: return "Couldn't check that one yet. You can still try to save it."
        }
    }

    /// What stops Save before the server is asked, or nil. An unchanged one never does.
    public static func problem(_ status: Status, typed: String, state: FirstRunHandle.State) -> String? {
        guard !isUnchanged(status, typed: typed) else { return nil }
        if status.changesLeft <= 0 { return limit }
        if typed.isEmpty { return "Choose a username." }
        // As it's typed (`FirstRunHandle.slug`), so only the length is left to be wrong.
        guard FirstRunHandle.slug(typed) == typed, typed.count >= FirstRunHandle.minLength else { return invalid }
        if state == .taken { return Answer.taken.problem }
        return PostFilter.allows(typed) ? nil : PostFilter.refusal
    }
}

// MARK: - Email and password

/// How the signed-in account logs in, for Settings.
public struct AccountLogIn: Equatable, Sendable {
    public var email: String?
    /// A new address whose link hasn't been opened yet. `email` is the one that counts until then.
    public var pendingEmail: String?
    /// Continue with Apple and nothing else: there's no Lore password, and the email is Apple's.
    public var onlyApple: Bool

    public init(email: String? = nil, pendingEmail: String? = nil, onlyApple: Bool = false) {
        self.email = email
        self.pendingEmail = pendingEmail
        self.onlyApple = onlyApple
    }

    /// `providers` is Supabase's list in the access token: "email", "apple".
    public static func onlyApple(providers: [String]) -> Bool {
        providers.contains("apple") && !providers.contains("email")
    }

    /// The new address Supabase still has, when its link may still be good. Supabase never forgets one
    /// nobody confirmed (a typo, say), and a new password ends its link and clears `sentAt`.
    public static func pending(newEmail: String?, sentAt: String?, now: Date = Date()) -> String? {
        guard let newEmail, let sent = sentAt.flatMap(ActivityEvent.parseTimestamp),
              now.timeIntervalSince(sent) < 24 * 60 * 60 else { return nil }
        return newEmail
    }

    /// Under Account. Nil when there's nothing to say.
    public var footer: String? {
        if onlyApple { return "You log in with Apple, so there's no Lore password to change. Your email is the one Apple gave us." }
        return pendingEmail.map(EmailChange.waiting)
    }
}

public enum EmailChange {
    public static let title = "Change email"
    public static let newField = "New email"
    public static let passwordField = "Your password"
    public static let send = "Send link"
    public static let note = "We'll send a link to the new address. Your email doesn't change until it's opened."
    public static let failed = "Couldn't change your email. Try again."
    /// Supabase Auth's `email_exists`.
    public static let taken = "Another Lore account uses that email."

    public static func waiting(_ email: String) -> String {
        "\(email) isn't confirmed yet. Open the link in the email we sent there, or send a new one."
    }
    public static func sent(to new: String, from old: String) -> String {
        "We sent a link to \(new). Open it to finish. Until then, log in with \(old)."
    }
    public static func done(_ email: String) -> String { "You log in to Lore with \(email)." }

    /// What to fix before asking the server, or nil.
    public static func problem(current: String?, typed: String, password: String) -> String? {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return "Enter your new email." }
        // Something on both sides of one "@", a dot after it, no spaces. The server has the last word.
        let parts = typed.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, parts[1].contains("."), !parts[1].hasPrefix("."),
              !parts[1].hasSuffix("."), !typed.contains(where: \.isWhitespace) else {
            return "That email address doesn't look right. Check it and try again."
        }
        if typed.caseInsensitiveCompare(current ?? "") == .orderedSame { return "That's already your email." }
        return password.isEmpty ? "Enter your password." : nil
    }

    // MARK: The link in the email

    static let expired = "That link has expired or was already used."

    /// What to say once the link has opened Lore. Anyone can write a link, so this only ever says what
    /// the server does. `account` is nil when it couldn't be asked.
    public static func linkNotice(failed: Bool, signedIn: Bool, account: AccountLogIn?) -> String {
        guard signedIn else {
            return failed ? expired + " If your new email doesn't work, log in with your old one."
                          : "If you just confirmed a new email, log in with it."
        }
        guard let account, let email = account.email else {
            return (failed ? expired + " " : "") + "Couldn't check your email. Look in Settings when you're back online."
        }
        if let pending = account.pendingEmail {
            return failed ? expired + " You still log in with \(email). You can send a new link in Settings."
                          : "\(pending) isn't confirmed yet. Open the link in every email we sent about it."
        }
        return (failed ? expired + " " : "") + "You log in to Lore with \(email)."
    }
}

public enum PasswordChange {
    public static let title = "Change password"
    public static let currentField = "Current password"
    public static let newField = "New password"
    public static let confirmField = "Confirm new password"
    public static let forgot = "Forgot your password?"
    public static let failed = "Couldn't change your password. Try again."
    public static let wrongCurrent = "That isn't your current password."
    /// Supabase Auth's `same_password`.
    public static let same = "That's already your password. Choose a different one."
    public static let done = "Your password is changed. Anywhere else you use Lore, you'll need to log in again with the new one."

    /// What to fix before asking the server, or nil. `minimum` is Supabase Auth's.
    public static func problem(current: String, new: String, confirm: String, minimum: Int) -> String? {
        if current.isEmpty { return "Enter your current password." }
        if new.count < minimum { return "Use at least \(minimum) characters." }
        if new != confirm { return "The two passwords don't match." }
        return new == current ? same : nil
    }
}
