import Foundation
import LoreCore

/// Signing up, signing in (email or Apple) and resetting a forgotten password.
protocol AuthAPI: AnyObject {
    func usernameIsFree(_ name: String, asMe: Bool) async -> Bool?
    func signUp(email: String, password: String, username: String, phone: String?, inviteCode: String) async throws
    func revokeSession(_ token: String) async
    func storedSessionHasProfile() async -> Bool?
    func signIn(email: String, password: String) async throws
    func signInWithApple(idToken: String, nonce: String) async throws -> SupabaseAPI.AppleSignUp?
    func finishAppleSignUp(_ held: SupabaseAPI.AppleSignUp, username: String, phone: String?,
                           inviteCode: String) async throws
    func dropAppleSignUp(_ held: SupabaseAPI.AppleSignUp) async
    func revokeApple(code: String) async throws -> Bool
    func sendPasswordResetEmail(email: String) async throws
    func beginPasswordRecovery(code: String) async throws
    func discardPasswordRecovery()
    func setNewPassword(_ password: String, willSignIn: @MainActor (_ userId: String) async -> Void) async throws
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension AuthAPI {
    func usernameIsFree(_ name: String) async -> Bool? {
        await usernameIsFree(name, asMe: false)
    }
    func setNewPassword(_ password: String) async throws {
        try await setNewPassword(password, willSignIn: { _ in })
    }
}

extension SupabaseAPI: AuthAPI {}

extension SupabaseAPI {
    // MARK: Auth

    private func generateInviteCode(_ username: String) -> String {
        let clean = username.uppercased().filter { $0.isLetter || $0.isNumber }
        let prefix = String(clean.prefix(5))
        let suffix = String(format: "%04d", Int.random(in: 0...9999))
        return "\(prefix.isEmpty ? "LORE" : prefix)\(suffix)"
    }

    /// Someone waits for the username check: on a dead connection it gives up in seconds, not a minute.
    static let usernameCheckTimeout: TimeInterval = 6

    /// Whether `name` is free, for the username that fills itself in. Nil when it couldn't ask;
    /// `signUp` asks again before anything is made. `asMe`: signed in, so a username you had before
    /// is free to you.
    func usernameIsFree(_ name: String, asMe: Bool = false) async -> Bool? {
        guard let data = try? await call("/rest/v1/rpc/username_is_available", method: "POST",
                                         body: ["name": name], authd: asMe, timeout: Self.usernameCheckTimeout) else { return nil }
        switch usernameAvailability(fromRPCBody: data) {
        case .available: return true
        case .taken: return false
        default: return nil
        }
    }

    /// Open sign-up (20261220050000_open_signup.sql): anyone can make an account. `inviteCode` is
    /// the code a friend's invite link brought, or "" for someone who came on their own. It only
    /// credits that friend (`redeem_invite`); it is never a gate.
    func signUp(email: String, password: String, username: String, phone: String?,
                inviteCode: String) async throws {
        let email = Self.cleanEmail(email)
        let codeUsed = inviteCode.trimmingCharacters(in: .whitespaces).uppercased()

        // The users table is closed to anonymous reads; ask the server instead.
        // No answer in time stops here, before anything is made: trying again starts clean.
        // Argument name is `name` and the body is a JSON boolean. A missing function
        // used to surface as a raw server error, and a non-boolean body was reported
        // as "already taken", so no username could get through.
        let availData: Data
        do {
            availData = try await call("/rest/v1/rpc/username_is_available", method: "POST",
                                       body: ["name": username], authd: false, timeout: Self.usernameCheckTimeout)
        } catch let error as Err {
            if error.isMissingUsernameCheck {
                throw Err.api(usernameCheckUnavailableMessage)
            }
            throw error
        }
        let availability = usernameAvailability(fromRPCBody: availData)
        // Taken by you: an earlier try made the whole account and every reply after it was lost.
        if availability == .taken,
           try await signInIfAlreadyWhole(email: email, password: password) { return }
        if let message = usernameAvailabilityMessage(availability, username: username) {
            throw Err.api(message)
        }

        // The new session is held in memory until the account is whole (invite redeemed and
        // profile row inserted). Only then is it stored, so a sign-up that fails partway never
        // leaves this phone signed in to a login with no profile.
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/signup", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err where error.isUserAlreadyRegistered {
            // An earlier try created the login and then failed. Sign in with the same email
            // and password and finish the steps it missed.
            try await resumeSignUp(email: email, password: password, username: username,
                                   phone: phone, codeUsed: codeUsed)
            return
        }
        try await finishSignUp(auth, username: username, phone: phone, codeUsed: codeUsed)
    }

    /// Redeems the invite (when there is a code) and inserts the profile with the new login's
    /// token, then stores the session. If either request fails nothing is stored and the new
    /// session is signed out. `keepsSessionIfTaken`: not when only the username was taken, for a
    /// caller that tries another one with the same `auth`.
    private func finishSignUp(_ auth: SBAuthResponse, username: String, phone: String?,
                              codeUsed: String, keepsSessionIfTaken: Bool = false) async throws {
        let token = auth.accessToken
        let created: Data
        var insertSent = false
        do {
            // With a code, the server looks up the inviter, records who brought whom, and makes
            // us follow the inviter (or ask to, when their account is private). It runs before the profile insert, as it always has, so the
            // switch back to invite-only (app_config.signup_requires_invite) still works for
            // link sign-ups. A code it can't use (an old link) answers false: the sign-up goes
            // on without the credit. A failed request still stops here, so a retry can redeem.
            if !codeUsed.isEmpty {
                _ = try await call("/rest/v1/rpc/redeem_invite", method: "POST",
                                   body: ["code": codeUsed], bearer: token)
            }

            // The server replaces invite_code with its own long random code; cache that one.
            var profile: [String: Any] = ["id": auth.user.id, "username": username,
                                          "invite_code": generateInviteCode(username)]
            if let ph = phone, !ph.trimmingCharacters(in: .whitespaces).isEmpty { profile["phone"] = ph }
            insertSent = true
            created = try await call("/rest/v1/users", method: "POST", params: ["select": "invite_code"],
                                     body: profile, prefer: "return=representation", bearer: token)
        } catch {
            // The profile can be there with only the reply lost (or be there from an earlier try):
            // the account is whole, so it signs in. Told "unfinished", the person tried again and
            // was told their own username was taken.
            if insertSent, let existing = try? await profileUsername(userId: auth.user.id, bearer: token) {
                save(auth, username: existing)
                return
            }
            if keepsSessionIfTaken, (error as? Err)?.isUniqueViolation == true { throw Err.api(usernameTakenMessage) }
            await revokeSession(token)
            if let e = error as? Err {
                if case .api = e { throw e }
                if e.isUniqueViolation { throw Err.api(usernameTakenMessage) }
            }
            throw Err.api(signUpUnfinishedMessage)
        }

        save(auth, username: username)
        OfflineCopies.startEmptyLibrary(owner: auth.user.id)
        struct CodeOnly: Codable { let invite_code: String? }
        if let code = (try? decode([CodeOnly].self, created))?.first?.invite_code {
            UserDefaults.standard.set(code, forKey: kInviteCode)
        }
    }

    /// Sign-up said this email already has a login. If the password signs in and the account
    /// has no profile row (an earlier sign-up failed partway), finish it. If the account is
    /// already complete, this is a normal sign-in.
    private func resumeSignUp(email: String, password: String, username: String, phone: String?,
                              codeUsed: String) async throws {
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err {
            if case .http = error { throw Err.api(accountAlreadyExistsMessage) }
            throw Err.api(signUpUnfinishedMessage)
        } catch {
            throw Err.api(signUpUnfinishedMessage)
        }

        let existing: String?
        do {
            existing = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            await revokeSession(auth.accessToken)
            throw Err.api(signUpUnfinishedMessage)
        }
        if let existing {
            save(auth, username: existing)
            return
        }
        try await finishSignUp(auth, username: username, phone: phone, codeUsed: codeUsed)
    }

    /// Whether this email and password already have a whole account (a login and a profile), and if
    /// so signs in to it. False when they don't sign in, or the login has no profile yet: then the
    /// username is someone else's. Throws `signUpUnfinishedMessage` when the server couldn't be asked,
    /// so nobody is told their own name is taken.
    private func signInIfAlreadyWhole(email: String, password: String) async throws -> Bool {
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                      body: ["email": email, "password": password], authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err {
            if case .http(let status, _, _) = error, status < 500, status != 429 { return false }
            throw Err.api(signUpUnfinishedMessage)
        } catch {
            throw Err.api(signUpUnfinishedMessage)
        }
        let existing: String?
        do {
            existing = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            await revokeSession(auth.accessToken)
            throw Err.api(signUpUnfinishedMessage)
        }
        guard let existing else {
            await revokeSession(auth.accessToken)
            return false
        }
        save(auth, username: existing)
        return true
    }

    /// The account's username, or nil when it has no `users` row. Throws when it can't tell.
    private func profileUsername(userId: String, bearer: String? = nil) async throws -> String? {
        let data = try await call("/rest/v1/users", params: ["id": "eq.\(userId)", "select": "username"],
                                  bearer: bearer)
        struct UsernameOnly: Codable { let username: String }
        return try decode([UsernameOnly].self, data).first?.username
    }

    /// Best effort: ends one session on the server (`scope=local`, so the account's other
    /// sessions are left alone). Never throws; nothing on this phone changes.
    func revokeSession(_ token: String) async {
        _ = try? await call("/auth/v1/logout", method: "POST", params: ["scope": "local"], bearer: token)
    }

    /// Whether the stored session's account has a `users` row. Nil when it couldn't tell
    /// (offline, server trouble, no session): callers must then leave the session alone.
    func storedSessionHasProfile() async -> Bool? {
        guard isLoggedIn, let uid = userId else { return nil }
        guard let data = try? await call("/rest/v1/users", params: ["id": "eq.\(uid)", "select": "id"]) else {
            return nil
        }
        struct IdOnly: Codable { let id: String }
        guard let rows = try? JSONDecoder().decode([IdOnly].self, from: data) else { return nil }
        return !rows.isEmpty
    }

    func signIn(email: String, password: String) async throws {
        let email = Self.cleanEmail(email)
        let data = try await call("/auth/v1/token?grant_type=password", method: "POST",
                                  body: ["email": email, "password": password], authd: false)
        let auth = try decode(SBAuthResponse.self, data)
        try await finishSignIn(auth)
    }

    // MARK: Sign in with Apple

    /// Signed in with Apple with no profile yet: someone new, or a sign-up that stopped partway.
    /// Held in memory until `finishAppleSignUp`, never stored, so the phone is never signed in to an
    /// account with no profile.
    struct AppleSignUp {
        fileprivate let auth: SBAuthResponse
        #if DEBUG
        /// ScreenshotHarness and tests: a login with no profile yet, with made-up tokens.
        static var madeUp: AppleSignUp {
            AppleSignUp(auth: SBAuthResponse(accessToken: "new-access", refreshToken: "new-refresh",
                                             user: SBUser(id: "55555555-5555-4555-8555-555555555555")))
        }
        #endif
    }

    /// Swaps Apple's identity token for a session, as the App Clip does (`ClipAPI`). Nil: signed in to
    /// an account that was already there, from the clip or the app. Otherwise it still needs a username.
    func signInWithApple(idToken: String, nonce: String) async throws -> AppleSignUp? {
        let auth: SBAuthResponse
        do {
            let data = try await call("/auth/v1/token?grant_type=id_token", method: "POST",
                                      body: ["provider": "apple", "id_token": idToken, "nonce": nonce],
                                      authd: false)
            auth = try decode(SBAuthResponse.self, data)
        } catch let error as Err {
            // "Too many tries" helps. The rest ("Provider is not enabled") is for us.
            if case .http(let status, _, _) = error, status == 429 { throw error }
            throw Err.api(appleSignInFailedMessage)
        }
        let existing: String?
        do {
            existing = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            await revokeSession(auth.accessToken)
            if error is URLError { throw error }
            throw Err.api(signInUnfinishedMessage)
        }
        guard let existing else { return AppleSignUp(auth: auth) }
        save(auth, username: existing)
        return nil
    }

    /// The rest of a new Apple account: the invite and the profile, as in `signUp`. After
    /// `usernameTakenMessage` the same `held` works with another name. After any other failure its
    /// session is over, and Apple is asked again.
    func finishAppleSignUp(_ held: AppleSignUp, username: String, phone: String?, inviteCode: String) async throws {
        if await usernameIsFree(username) == false { throw Err.api(usernameTakenMessage) }
        do {
            try await finishSignUp(held.auth, username: username, phone: phone,
                                   codeUsed: inviteCode.trimmingCharacters(in: .whitespaces).uppercased(),
                                   keepsSessionIfTaken: true)
        } catch Err.api(let message) where message == signUpUnfinishedMessage {
            throw Err.api(appleSignUpUnfinishedMessage)
        }
    }

    /// They went back to log in another way.
    func dropAppleSignUp(_ held: AppleSignUp) async { await revokeSession(held.auth.accessToken) }

    /// Takes Lore off the person's Apple Account, with the one-time code Apple's sheet just gave
    /// (`supabase/functions/apple-revoke`). False when it didn't work for any reason but being
    /// offline, which throws: the delete that follows couldn't work either.
    func revokeApple(code: String) async throws -> Bool {
        do {
            _ = try await call("/functions/v1/apple-revoke", method: "POST", body: ["code": code], timeout: 25)
            return true
        } catch let error as URLError where error.code == .notConnectedToInternet || error.code == .dataNotAllowed {
            throw DeleteAccountError.offline(filesRemoved: false)
        } catch {
            return false
        }
    }

    // MARK: Password reset

    /// Where the reset email's link sends people: a Universal Link, which iOS opens in the app.
    /// Must be listed under Supabase → Authentication → URL Configuration → Redirect URLs, and
    /// needs the site file and page described in docs/password-reset.md.
    static let passwordResetRedirect = PasswordResetLink.webLink

    /// Emails a password-reset link. Supabase answers the same way whether or not the address
    /// has an account, so this never reveals who is signed up.
    ///
    /// PKCE: only the verifier's hash goes to the server, so the link only works in this app on
    /// this phone. The verifier is kept before the request is sent: if the reply gets lost, the
    /// email may still arrive, and its link has to work.
    func sendPasswordResetEmail(email: String) async throws {
        let email = Self.cleanEmail(email)
        let previous = resetVerifiers.pending
        let request = resetVerifiers.begin()
        do {
            _ = try await call("/auth/v1/recover", method: "POST",
                               params: ["redirect_to": Self.passwordResetRedirect],
                               body: ["email": email,
                                      "code_challenge": PKCE.challenge(for: request.verifier),
                                      "code_challenge_method": "s256"],
                               authd: false)
        } catch {
            // Refused ("wait a minute") or never sent: no new email, so the last one's link is
            // still the one.
            if Self.sentNoResetEmail(error) { resetVerifiers.undo(request, restoring: previous) }
            throw error
        }
    }

    /// True when a failed reset request certainly sent no email: the server said no, or the phone
    /// never reached it. A timeout, a dropped connection or server trouble can come after the
    /// email went out, so those are false.
    private static func sentNoResetEmail(_ error: Error) -> Bool {
        if case .http(let status, _, _)? = error as? Err { return (400..<500).contains(status) }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
             .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: return true
        default: return false
        }
    }

    /// The session a reset link carried, held in memory only until the new password is set.
    /// It is kept apart from the stored session on purpose: someone already signed in who opens a
    /// reset link and then cancels (or whose link fails) stays signed in exactly as before.
    struct RecoverySession { let access: String; let refresh: String; let uid: String }
    private var recovery: RecoverySession? {
        get { recoveryLock.withLock { recoverySession } }
        set { recoveryLock.withLock { recoverySession = newValue } }
    }

    /// Why a reset link's code couldn't be turned into a session.
    enum PasswordRecoveryError: Error {
        /// No reset is waiting on this phone: asked for elsewhere, too long ago, or already used.
        case notRequestedHere
        /// The server said no to the code.
        case refused
        /// No answer about the code (offline, server trouble). Sending the same code again can work.
        case offline, serverTrouble
    }

    /// The reset link opened the app with a one-time code. Swaps it, with the verifier this phone
    /// kept, for a short-lived session and holds that so `setNewPassword` can use it. The stored
    /// session is not touched: nothing in the app treats the reset session as signed in until the
    /// new password is set. Throws `PasswordRecoveryError`, leaving any reset already under way.
    func beginPasswordRecovery(code: String) async throws {
        guard let request = resetVerifiers.take() else { throw PasswordRecoveryError.notRequestedHere }
        let data: Data
        do {
            data = try await call("/auth/v1/token?grant_type=pkce", method: "POST",
                                  body: ["auth_code": code, "code_verifier": request.verifier], authd: false)
        } catch {
            if case .http(let status, _, _)? = error as? Err, status < 500, status != 429 {
                throw PasswordRecoveryError.refused
            }
            // The code was never judged, so it may still be good.
            resetVerifiers.putBack(request)
            throw error is URLError ? PasswordRecoveryError.offline : .serverTrouble
        }
        guard let auth = try? decode(SBAuthResponse.self, data) else { throw PasswordRecoveryError.refused }
        recovery = RecoverySession(access: auth.accessToken, refresh: auth.refreshToken, uid: auth.user.id)
        passwordSetByReset = false
    }

    /// Drops the reset session (Cancel, or a link that didn't work). The stored session, if any,
    /// is left as it was.
    func discardPasswordRecovery() {
        recovery = nil
        passwordSetByReset = false
    }

    /// Sets the new password with the reset session, then signs in with it, replacing any
    /// stored session. If the password can't be set, the stored session is left as it was.
    /// `willSignIn` runs once the password is set, with the reset account's id, while the stored
    /// session is still the old one: AuthModel ends the old account there when the link was for
    /// another account (removing this phone's push token needs the old session).
    func setNewPassword(_ password: String,
                        willSignIn: @MainActor (_ userId: String) async -> Void = { _ in }) async throws {
        guard let r = recovery else {
            // The password did change, and only the sign-in after it failed: the link isn't to blame.
            throw Err.api(passwordSetByReset ? passwordChangedMessage
                                             : "That reset link has expired. Ask for a new one.")
        }
        do {
            _ = try await call("/auth/v1/user", method: "PUT", body: ["password": password], bearer: r.access)
        } catch let error as Err where error.isSamePassword && unansweredPassword == password {
            // The last try with this password did set it; only its reply was lost.
        } catch {
            if error is URLError { unansweredPassword = password }
            throw error
        }
        unansweredPassword = nil
        recovery = nil
        passwordSetByReset = true
        await willSignIn(r.uid)
        do {
            try await finishSignIn(SBAuthResponse(accessToken: r.access, refreshToken: r.refresh,
                                                  user: SBUser(id: r.uid)))
        } catch let error as Err where error.errorDescription == unfinishedSignUpNotice {
            throw error
        } catch {
            throw Err.api(passwordChangedMessage)
        }
    }

    /// Stores the session, then looks up the username for it.
    private func finishSignIn(_ auth: SBAuthResponse) async throws {
        // Read with the new token, before anything is kept: the email used to be saved as the
        // username meanwhile, and it stayed when iOS closed Lore before the answer.
        let username: String?
        do {
            username = try await profileUsername(userId: auth.user.id, bearer: auth.accessToken)
        } catch {
            // After a password reset someone can still be signed in here: not any more.
            clearSession()
            // Offline stays a URLError ("No connection. Try again."). The users table's own reply
            // ("HTTP 503", a PostgREST body) is not a sentence for the login screen.
            if error is URLError { throw error }
            throw Err.api(signInUnfinishedMessage)
        }
        guard let username else {
            // The login exists but its sign-up stopped before the profile row: don't open a
            // signed-in app with no profile. Signing up again with the same details finishes it.
            clearSession()
            await revokeSession(auth.accessToken)
            throw Err.api(unfinishedSignUpNotice)
        }
        save(auth, username: username)
    }
}
