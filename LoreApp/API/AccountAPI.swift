import Foundation
import LoreCore

/// The signed-in account: username, email, password, phone, privacy switches, deleting it.
protocol AccountAPI: AnyObject {
    func fetchMyUsername() async throws -> UsernameChange.Status?
    func changeUsername(to name: String) async throws
    var myInviteCode: String? { get }
    func fetchMyInviteCode() async -> String?
    func fetchAccountLogIn() async throws -> AccountLogIn?
    func changeEmail(to email: String, password: String) async throws -> AccountLogIn
    func changePassword(from current: String, to new: String) async throws
    func deleteAccount() async throws
    func fetchMyPhone() async throws -> SupabaseAPI.SBMyPhone?
    func setMyPhone(_ number: String?) async throws
    func fetchAccountPrivate() async throws -> Bool?
    func setAccountPrivate(_ isPrivate: Bool) async throws -> Bool
    func fetchShareInTrends() async throws -> Bool?
    func setShareInTrends(_ on: Bool) async throws -> Bool
    func fetchFindableByNumber() async throws -> Bool?
    func setFindableByNumber(_ on: Bool) async throws -> Bool
    func fetchAutoLinkNights(for uid: String) async throws -> Bool?
    func setAutoLinkNights(_ on: Bool, for uid: String) async throws -> Bool
}

extension SupabaseAPI: AccountAPI {}

extension SupabaseAPI {
    /// Your username and whether you can change it. Nil when the server has no such function yet
    /// (20261229110000_change_username.sql): then Edit profile only shows it.
    func fetchMyUsername() async throws -> UsernameChange.Status? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/my_username", method: "POST", body: [String: Any]())
            let status = try decode(UsernameChange.Status?.self, data)
            if let status { keepUsername(status.username, of: uid) }
            return status
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Changes your own username. Throws a line to show when the server says no. Sending the same one
    /// again after a lost reply is a success.
    func changeUsername(to name: String) async throws {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        guard PostFilter.allows(name) else { throw Err.api(PostFilter.refusal) }
        let data = try await call("/rest/v1/rpc/change_username", method: "POST", body: ["p_username": name])
        guard let answer = UsernameChange.Answer(rawValue: try decode(String.self, data)) else {
            throw Err.api(UsernameChange.failed)
        }
        if let problem = answer.problem { throw Err.api(problem) }
        keepUsername(name, of: uid)
    }

    /// The one copy of your username this phone keeps for itself (your invite links, "you" on a night,
    /// a new night's name).
    func keepUsername(_ name: String, of uid: String) {
        guard userId == uid, !name.isEmpty, name != storedUsername else { return }
        UserDefaults.standard.set(name, forKey: kUsername)
        NotificationCenter.default.post(name: .loreUsernameChanged, object: nil)
    }

    var myInviteCode: String? { UserDefaults.standard.string(forKey: kInviteCode) }

    /// Always asks the server; falls back to the cached code only if that request fails.
    func fetchMyInviteCode() async -> String? {
        guard let uid = userId else { return nil }
        struct CodeOnly: Codable { let invite_code: String? }
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "invite_code"])
            let code = try decode([CodeOnly].self, data).first?.invite_code
            if let c = code {
                UserDefaults.standard.set(c, forKey: kInviteCode)
            } else {
                UserDefaults.standard.removeObject(forKey: kInviteCode)
            }
            return code
        } catch {
            return myInviteCode
        }
    }

    /// How the signed-in account logs in, for Settings to show. Read-only: it reads Supabase Auth's
    /// user record and stores nothing. Nil when there is no session.
    func fetchAccountLogIn() async throws -> AccountLogIn? {
        guard isLoggedIn else { return nil }
        return try accountLogIn(try await call("/auth/v1/user"))
    }

    private func accountLogIn(_ data: Data) throws -> AccountLogIn {
        struct AuthUser: Decodable {
            let email: String?
            /// Asked for, and its link not opened yet.
            let new_email: String?
            let email_change_sent_at: String?
        }
        func filled(_ s: String?) -> String? {
            let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return t.isEmpty ? nil : t
        }
        let user = try decode(AuthUser.self, data)
        return AccountLogIn(email: filled(user.email), pendingEmail: AccountLogIn.pending(newEmail: filled(user.new_email),
                                                              sentAt: user.email_change_sent_at),
                            onlyApple: AccountLogIn.onlyApple(providers: accessToken.map(Self.providers) ?? []))
    }

    // MARK: Changing the email and password (docs/password-reset.md)

    /// Where the email's link goes: the reset page, with a word that says what it's for. Its own entry
    /// under Supabase's Redirect URLs.
    static let emailChangeRedirect = PasswordResetLink.webLink + "?for=email"

    /// Asks Supabase Auth to move the account to `email`. It sends the link; the email stays as it is
    /// until that's opened. The password first: an unlocked phone alone mustn't be enough to take an
    /// account. Returns how the account logs in now.
    ///
    /// The link comes back with a one-time code that could be swapped for a session. Nobody needs it
    /// (this phone is signed in already), so its verifier is thrown away here and the code is worth nothing.
    func changeEmail(to email: String, password: String) async throws -> AccountLogIn {
        try await signInAgain(password: password)
        do {
            let data = try await call("/auth/v1/user", method: "PUT", params: ["redirect_to": Self.emailChangeRedirect],
                                      body: ["email": Self.cleanEmail(email),
                                             "code_challenge": PKCE.challenge(for: PKCE.makeVerifier()),
                                             "code_challenge_method": "s256"])
            return try accountLogIn(data)
        } catch let error as Err where error.isUserAlreadyRegistered {
            throw Err.api(EmailChange.taken)
        }
    }

    /// Sets a new password for the signed-in account, once the current one is right. Supabase ends the
    /// account's other sessions; this phone stays signed in.
    func changePassword(from current: String, to new: String) async throws {
        do {
            try await signInAgain(password: current)
        } catch Err.api(PasswordChange.wrongCurrent) where unansweredPassword == new {
            // The last try did set it; only its reply was lost.
            try await signInAgain(password: new)
            unansweredPassword = nil
            return
        }
        do {
            _ = try await call("/auth/v1/user", method: "PUT", body: ["password": new, "current_password": current])
        } catch let error as Err where error.isSamePassword {
            throw Err.api(PasswordChange.same)
        } catch {
            if error is URLError { unansweredPassword = new }
            throw error
        }
        unansweredPassword = nil
    }

    /// Checks the password by signing in with it, and goes on with that session. Works whatever the
    /// project's settings are: Supabase only checks a current password itself with one switch on, and
    /// with another it wants a session less than a day old. Nothing changes when the password is wrong.
    private func signInAgain(password: String) async throws {
        guard let uid = userId, let email = try await fetchAccountLogIn()?.email else { throw Err.api("Not signed in.") }
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch Err.http(_, let code, _) where code == "invalid_credentials" || code == "invalid_grant" {
            throw Err.api(PasswordChange.wrongCurrent)
        }
        // Only over this account's own session: a log out meanwhile stays a log out.
        let before = vault.tokens
        guard auth.user.id.caseInsensitiveCompare(uid) == .orderedSame, let before,
              vault.replace(refreshToken: before.refresh, with: Self.tokens(auth)) else {
            await revokeSession(auth.accessToken)
            throw CancellationError()
        }
        await revokeSession(before.access)
    }

    // MARK: Delete account

    /// One Storage file in the signed-in account's own folder.
    struct SBAccountFile: Decodable, Equatable {
        let bucketId: String
        let name: String
        enum CodingKeys: String, CodingKey {
            case name
            case bucketId = "bucket_id"
        }
    }

    /// Permanently deletes the signed-in account on the server. The `delete_my_account` database
    /// function does the deleting, and can only ever touch the caller's own account; the app has no
    /// key that could delete anyone. See docs/delete-account.md.
    ///
    /// 1. Dry run. The function runs every delete and undoes it. An account that can't be deleted
    ///    (expired session, migration not applied, a table still pointing at it) stops here with
    ///    nothing touched.
    /// 2. Files. SQL can't remove Storage objects, so the account's own files (avatars, night and
    ///    stop photos, saved cards) go through the Storage API, as this user.
    /// 3. The real call. Every row and then the login, in one transaction. It refuses while any
    ///    file is left, so an account is never deleted with photos left behind.
    ///
    /// Throws `DeleteAccountError`. The stored session is left alone: the caller clears this phone
    /// once this returns.
    func deleteAccount() async throws {
        guard isLoggedIn, let startedUser = userId else { throw DeleteAccountError.sessionExpired }
        // A fresh session for the steps below. If the server refused it (`refresh_token_already_used`
        // means Auth revoked the session, though its access token may have most of an hour left),
        // or the session went away meanwhile, nothing is deleted (#298 review, finding 7).
        let refresh = await refreshSessionShared()
        guard SessionRefreshRecovery.mayGoAhead(refreshRefused: refresh == .rejected, startedUser: startedUser,
                                                storedRefresh: vault.tokens?.refresh,
                                                storedUser: userId) else {
            throw DeleteAccountError.sessionExpired
        }
        var filesRemoved = false
        do {
            _ = try await call("/rest/v1/rpc/delete_my_account", method: "POST", body: ["p_dry_run": true])

            // The list is capped per reply, so ask again until it comes back empty.
            var previous: [SBAccountFile]? = nil
            var passes = 0
            while true {
                let data = try await call("/rest/v1/rpc/list_my_account_files", method: "POST",
                                          body: [String: Any]())
                let files = try decode([SBAccountFile].self, data)
                if let before = previous, before != files { filesRemoved = true }
                if files.isEmpty { break }
                // A whole pass that changed nothing means Storage is refusing. Stop instead of looping.
                passes += 1
                guard files != previous, passes <= 200 else { throw DeleteAccountError.filesRemain }
                for (bucket, group) in Dictionary(grouping: files, by: { $0.bucketId }) {
                    let path = bucket.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bucket
                    for names in chunked(group.map { $0.name }, size: 100) {
                        // "prefixes" are whole object names here, not prefixes.
                        let reply: Data
                        do {
                            reply = try await call("/storage/v1/object/\(path)", method: "DELETE",
                                                   body: ["prefixes": names])
                        } catch {
                            // No reply, or a server error partway, is not "nothing happened":
                            // Storage may already have removed some of these. Only a plain refusal
                            // (4xx) is sure to have removed none, so only then can the message
                            // still say nothing was deleted.
                            var unclear = error is URLError
                            if case .http(let status, _, _)? = error as? Err, status >= 500 { unclear = true }
                            if unclear { filesRemoved = true }
                            throw error
                        }
                        if let removed = (try? JSONSerialization.jsonObject(with: reply)) as? [Any],
                           !removed.isEmpty {
                            filesRemoved = true
                        }
                    }
                }
                previous = files
            }

            do {
                _ = try await call("/rest/v1/rpc/delete_my_account", method: "POST", body: ["p_dry_run": false])
            } catch {
                // An error the database itself sent back means the transaction rolled back.
                if case .http(_, .some(_), _)? = error as? Err { throw error }
                // Anything else (dropped connection, timeout, gateway error) can arrive after the
                // delete already went through. Ask before telling anyone their account is still here.
                switch await accountStillExists() {
                case .some(false): return
                case .some(true): throw error
                case .none: throw DeleteAccountError.unconfirmed
                }
            }
        } catch let error as DeleteAccountError {
            throw error
        } catch {
            throw deleteAccountError(error, filesRemoved: filesRemoved)
        }
    }

    /// Whether the signed-in account's profile row is still there. Nil when the server can't be
    /// asked. A person can always read their own row, so an empty answer means it is gone.
    private func accountStillExists() async -> Bool? {
        guard let uid = userId,
              // iOS's own wait: "is the account gone?" is worth a minute.
              let data = try? await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "id"], timeout: 60),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        return !rows.isEmpty
    }

    private func deleteAccountError(_ error: Error, filesRemoved: Bool) -> DeleteAccountError {
        // Stopped, not "offline" (#298-16): a cancelled request must not read as a lost connection.
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return .stopped }
        if error is URLError { return .offline(filesRemoved: filesRemoved) }
        if case .notSignedIn? = error as? Err { return .sessionExpired }
        if case .http(let status, let code, _)? = error as? Err {
            // PGRST301/303: the token is expired or not accepted.
            if status == 401 || code == "PGRST301" || code == "PGRST303" { return .sessionExpired }
            // PGRST202: no such function, so the migration hasn't been applied.
            if code == "PGRST202" { return .notAvailable }
            // LORE1 is raised by delete_my_account while Storage still has this account's files.
            if code == "LORE1" { return .filesRemain }
        }
        return .failed(filesRemoved: filesRemoved)
    }

    /// `number` is nil when you have none.
    struct SBMyPhone { let number: String? }

    /// Your own phone number, from `my_phone()` (supabase/migrations/20261227200000_my_phone.sql). Nil
    /// until that's on the server.
    func fetchMyPhone() async throws -> SBMyPhone? {
        guard isLoggedIn else { return nil }
        do {
            let data = try await call("/rest/v1/rpc/my_phone", method: "POST", body: [String: Any]())
            return SBMyPhone(number: try decode(String?.self, data))
        } catch let error as Err where error.isMissingFunction {
            return nil
        }
    }

    /// Changes your own number, or removes it (nil). Throws a line to show when the server says no.
    func setMyPhone(_ number: String?) async throws {
        guard isLoggedIn else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/rpc/set_my_phone", method: "POST",
                                  body: ["p_phone": number.map { $0 as Any } ?? NSNull()])
        guard let answer = MyPhone.Answer(rawValue: try decode(String.self, data)) else { throw Err.api(MyPhone.failed) }
        if let problem = answer.problem { throw Err.api(problem) }
    }
}

extension SupabaseAPI {
    /// Whether the signed-in account is private. Nil when nobody is signed in or the server has no
    /// `is_private` column (the live one does): the switch then says the setting couldn't load.
    func fetchAccountPrivate() async throws -> Bool? {
        guard let uid = userId else { return nil }
        let asked = await MyAccountPrivacy.shared.changes
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "is_private"])
            struct Row: Decodable { let is_private: Bool? }
            let row = try decode([Row].self, data).first
            // The words about who can see your nights go by it too.
            if let row { await MyAccountPrivacy.shared.read(row.is_private ?? false, for: uid, asked: asked) }
            return row?.is_private ?? false
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Switches the signed-in account between private and public, and returns the setting
    /// the server ended on. Going public accepts every request still waiting. A refusal is an
    /// `Err.http`, which the switch shows as `AccountPrivacyModel.saveFailed`.
    func setAccountPrivate(_ isPrivate: Bool) async throws -> Bool {
        let uid = userId
        await MyAccountPrivacy.shared.changing()
        let data = try await call("/rest/v1/rpc/set_account_private", method: "POST",
                                  body: ["p_private": isPrivate])
        await announceRequestsChanged()
        let ended = (try? decode(Bool.self, data)) ?? isPrivate
        if let uid { await MyAccountPrivacy.shared.changed(to: ended, for: uid) }
        return ended
    }

    // MARK: Anonymous trends (`users.share_in_trends`)

    /// Whether the signed-in person's nights count toward Explore's anonymous trends (popular
    /// spots, heat, crowd routes, trend lines). On unless they turned it off. Nil when nobody is
    /// signed in, there's no row, or the server has no `share_in_trends` column yet
    /// (20261214045056_explore_v2_data.sql adds it).
    func fetchShareInTrends() async throws -> Bool? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/users",
                                      params: ["id": "eq.\(uid)", "select": "share_in_trends"])
            struct Row: Decodable { let share_in_trends: Bool? }
            guard let row = try decode([Row].self, data).first else { return nil }
            return row.share_in_trends ?? true
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Turns anonymous trends on or off for the signed-in person (`PATCH users?id=eq.<me>`), and
    /// returns what the server saved. Row level security lets this touch only your own row; the
    /// column grant is 20261215190000_share_in_trends_opt_out.sql. Throws when nothing was saved.
    func setShareInTrends(_ on: Bool) async throws -> Bool {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/users", method: "PATCH",
                                  params: ["id": "eq.\(uid)", "select": "share_in_trends"],
                                  body: ["share_in_trends": on],
                                  prefer: "return=representation")
        struct Row: Decodable { let share_in_trends: Bool }
        guard let saved = try decode([Row].self, data).first?.share_in_trends else {
            throw Err.api(await AnonymousTrendsModel.saveFailed)
        }
        return saved
    }

    // MARK: People with my number can find me (`users.findable_by_number`)

    /// Whether people with your number find your account from their contacts. On unless you turned it
    /// off. Nil when signed out, or before 20261228201000_numbers_and_homes.sql is applied.
    func fetchFindableByNumber() async throws -> Bool? {
        guard let uid = userId else { return nil }
        do {
            let data = try await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "findable_by_number"])
            struct Row: Decodable { let findable_by_number: Bool }
            return try decode([Row].self, data).first?.findable_by_number
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Changes it for the signed-in person only, and returns what the server saved.
    func setFindableByNumber(_ on: Bool) async throws -> Bool {
        guard let uid = userId else { throw Err.api("Not signed in.") }
        let data = try await call("/rest/v1/users", method: "PATCH",
                                  params: ["id": "eq.\(uid)", "select": "findable_by_number"],
                                  body: ["findable_by_number": on], prefer: "return=representation")
        struct Row: Decodable { let findable_by_number: Bool }
        guard let saved = try decode([Row].self, data).first?.findable_by_number else {
            throw Err.api(FindableByNumberModel.saveFailed)
        }
        return saved
    }
}

extension SupabaseAPI {
    /// Settings > Privacy > "Link my nights with friends automatically" (`users.auto_link_nights`,
    /// default on) for account `uid`. Nil while the server has no such column yet.
    /// #292 N4: only sent while `uid` is the account signed in, and it asks for that account's
    /// own row by id, so an answer is never another account's. No row back (not this session's
    /// to read) is a failure, not the default.
    func fetchAutoLinkNights(for uid: String) async throws -> Bool? {
        guard !uid.isEmpty, isStillSignedIn(as: uid) else { throw Err.api("Signed in as someone else.") }
        do {
            let data = try await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "auto_link_nights"])
            struct Row: Decodable { let auto_link_nights: Bool? }
            guard let row = try decode([Row].self, data).first else { throw Err.api("Couldn't load that.") }
            return row.auto_link_nights ?? true
        } catch let error as Err where error.isMissingColumn {
            return nil
        }
    }

    /// Switches automatic linking for account `uid`, and returns the value the server ended on.
    /// Only sent while `uid` is the account signed in (#292 N4); only your own row can change (RLS).
    func setAutoLinkNights(_ on: Bool, for uid: String) async throws -> Bool {
        guard !uid.isEmpty, isStillSignedIn(as: uid) else { throw Err.api("Signed in as someone else.") }
        let data = try await call("/rest/v1/users", method: "PATCH",
                                  params: ["id": "eq.\(uid)", "select": "auto_link_nights"],
                                  body: ["auto_link_nights": on], prefer: "return=representation")
        struct Row: Decodable { let auto_link_nights: Bool? }
        guard let saved = try decode([Row].self, data).first?.auto_link_nights else {
            throw Err.api("Couldn't save that. Try again.")
        }
        return saved
    }
}
