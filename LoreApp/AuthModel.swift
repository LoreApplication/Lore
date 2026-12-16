import Foundation
import LoreCore

/// The sentence a login, sign-up, password or delete-account screen shows for a failure. Pure, so
/// it can be tested. Auth's own sentences (`SupabaseAPI.errorMessage`, BB-2) and the app's
/// (`DeleteAccountError`, sign-up messages) show as they are; offline is "No connection. Try again.";
/// anything raw ("HTTP 503", JSON, a decode error) is `fallback`.
func authFailureMessage(_ error: Error, fallback: String) -> String {
    if let e = error as? URLError { return e.code == .cancelled ? fallback : "No connection. Try again." }
    if let e = error as? DeleteAccountError { return e.localizedDescription }
    if let e = error as? SupabaseAPI.Err, let text = e.errorDescription, isPlainSentence(text) { return text }
    return fallback
}

final class AuthModel: ObservableObject {
    @Published var isLoggedIn: Bool = false
    @Published var currentUsername: String = ""
    /// Set when the app is opened via an invite link, so the signup form can prefill.
    @Published var pendingInviteCode: String = ""
    /// The night a link asked for, until RootView can open it: after signing in when the link
    /// arrived signed out, or once whatever is on screen closes.
    @Published var pendingNightId: String? = nil
    /// When set, the add-night flow prefills this date (yyyy-MM-dd) instead of today.
    @Published var prefillNightDate: String? = nil
    /// Set when a stored session turned out to have no profile (a sign-up that stopped
    /// partway). LoginView shows it on the sign-up form, once.
    @Published var signUpNotice: String? = nil
    /// "You were added to Friday at Trick Dog": an invite link's night was just claimed.
    @Published var claimedNightNotice: String? = nil
    /// True while `claimPendingNight` runs, so it runs once at a time.
    private var claimingNight = false

    /// The app started before the phone's first unlock after a restart (iOS can launch it in the
    /// background then), so the session couldn't be read. "Not signed in" is then a guess, and
    /// `recheckStoredSession` asks again.
    private var sessionUnreadAtLaunch = false
    private var rejectedSessionObserver: NSObjectProtocol?

    init() {
        isLoggedIn = SupabaseAPI.shared.isLoggedIn
        currentUsername = SupabaseAPI.shared.storedUsername ?? ""
        sessionUnreadAtLaunch = !isLoggedIn && !SupabaseAPI.shared.vault.isReadable
        // A refresh the server refused (not an offline one) ends the session cleanly.
        rejectedSessionObserver = NotificationCenter.default.addObserver(
            forName: .loreSessionRejected, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.signOutAfterRejectedSession() }
        }
    }

    deinit {
        if let o = rejectedSessionObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// The refresh token was refused: sign out as log out does, so LoreApp shows sign-in.
    @MainActor
    func signOutAfterRejectedSession() {
        guard isLoggedIn else { return }
        // logOut is async since #176 (it waits for the push-token delete).
        Task { await logOut() }
    }

    /// When the app comes forward or the phone is unlocked: opens the signed-in app if the session
    /// couldn't be read at launch and can be now. Otherwise does nothing.
    @MainActor
    func recheckStoredSession() {
        guard sessionUnreadAtLaunch, SupabaseAPI.shared.vault.isReadable else { return }
        sessionUnreadAtLaunch = false
        guard !isLoggedIn, SupabaseAPI.shared.isLoggedIn else { return }
        currentUsername = SupabaseAPI.shared.storedUsername ?? ""
        isLoggedIn = true
        PushManager.shared.sessionDidStart()
        LocationManager.shared.sessionDidStart()
    }

    /// A phone restored from a backup still has the last account's id and data, but not its
    /// tokens (they never leave a phone), so nobody is signed in and nobody logged out. When the
    /// next sign-in is someone else, that data goes, as it does at log out.
    @MainActor
    private func clearDataLeftBy(_ lastUserId: String?) {
        guard Self.isAccountSwitch(wasSignedIn: lastUserId != nil, previousUserId: lastUserId,
                                   newUserId: SupabaseAPI.shared.userId) else { return }
        clearThisPhonesAccountData()
    }

    /// Keeps what an invite or night link carries until it can be used. A night link can carry an
    /// invite code too.
    func holdLink(_ url: URL) {
        if let code = Invite.code(from: url) { pendingInviteCode = code }
        if let night = NightLink.nightId(from: url) { pendingNightId = night }
    }

    @MainActor
    func signUp(email: String, password: String, username: String, phone: String?,
                inviteCode: String) async -> String? {
        sessionUnreadAtLaunch = false
        let lastUserId = SupabaseAPI.shared.userId
        do {
            try await SupabaseAPI.shared.signUp(email: email, password: password,
                                                username: username, phone: phone,
                                                inviteCode: inviteCode)
            clearDataLeftBy(lastUserId)
            // A sign-up that found an already complete account signs in to it, under its own name.
            currentUsername = SupabaseAPI.shared.storedUsername ?? username
            isLoggedIn = true
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            // Asks for location if the phone hasn't been asked, and starts visit detection when
            // it's allowed. Logging out or deleting the account stops it.
            LocationManager.shared.sessionDidStart()
            // A night someone added them to before they joined (the link's claim token).
            Task { await self.claimPendingNight() }
            return nil
        } catch { return authFailureMessage(error, fallback: "Couldn't create your account. Try again.") }
    }

    /// Claims the night an invite link brought (`PendingClaimStore`), once someone is signed in.
    /// A claimed night shows "You were added to …". If the server can't be asked yet (offline,
    /// or `claim_pending_night_tag` isn't deployed), the token is kept for the next launch or
    /// sign-in, and nothing is shown.
    @MainActor
    func claimPendingNight(store: PendingClaimStore = PendingClaimStore(),
                           claim: NightClaimRunner.Claim? = nil) async {
        guard isLoggedIn, !claimingNight else { return }
        claimingNight = true
        defer { claimingNight = false }
        let result: NightClaimRunner.Outcome
        if let claim {
            result = await NightClaimRunner.run(store: store, claim: claim)
        } else {
            result = await NightClaimRunner.run(store: store)
        }
        if case .claimed(let notice) = result { claimedNightNotice = notice }
    }

    @MainActor
    func signIn(email: String, password: String) async -> String? {
        sessionUnreadAtLaunch = false
        let lastUserId = SupabaseAPI.shared.userId
        do {
            try await SupabaseAPI.shared.signIn(email: email, password: password)
            clearDataLeftBy(lastUserId)
            currentUsername = SupabaseAPI.shared.storedUsername ?? ""
            isLoggedIn = true
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            // Asks for location if the phone hasn't been asked, and starts visit detection when
            // it's allowed. Logging out or deleting the account stops it.
            LocationManager.shared.sessionDidStart()
            Task { await self.claimPendingNight() }
            return nil
        } catch {
            // A sign-in that fails after its session was stored also takes the last id with it.
            clearDataLeftBy(lastUserId)
            return authFailureMessage(error, fallback: "Couldn't log in. Try again.")
        }
    }

    /// True while a password-reset link has opened the app and the new password isn't set yet.
    @Published var passwordRecoveryPending = false
    @Published var passwordRecoveryError: String?

    /// Returns a sentence to show if the email couldn't be sent.
    func sendPasswordResetEmail(email: String) async -> String? {
        do {
            try await SupabaseAPI.shared.sendPasswordResetEmail(email: email)
            return nil
        } catch { return authFailureMessage(error, fallback: "Couldn't send the reset email. Try again.") }
    }

    static let resetLinkExpired = "That reset link has expired or was already used. Ask for a new one."
    static let resetLinkFailed = "That reset link didn't work. Ask for a new one."
    static let resetLinkNotFromHere = "Reset links only work once, on the phone that asked for them. Ask for a new one."
    static let resetLinkOffline = "No connection. Try again when you're back online."
    static let resetLinkServerTrouble = "Couldn't check that reset link. Try again in a minute."

    /// The code of the reset link being checked, or behind the open new-password sheet. The same
    /// link arriving again (a double tap) is then not a new link.
    private var resetCodeInHand: String?
    /// The code of a link that got no answer (offline, server trouble), for the sheet's Try again.
    /// The email's link can't be opened a second time: Supabase uses it up on the first tap, when
    /// it makes this code.
    @Published private(set) var resetCodeToRetry: String?
    /// Counts Cancels, so a check still out when the sheet was cancelled doesn't bring it back.
    private var recoveryCancels = 0

    #if DEBUG
    /// ScreenshotHarness only: puts up the new-password sheet the way a reset link leaves it,
    /// with no network. `linkProblem` nil is a link that worked (the two password fields);
    /// otherwise the sheet shows that sentence, with Try again when there is a `retryCode`.
    @MainActor
    func showPasswordRecoveryForScreenshot(linkProblem: String?, retryCode: String? = nil) {
        if let linkProblem {
            showResetLinkProblem(linkProblem, retry: retryCode)
        } else {
            resetCodeToRetry = nil
            passwordRecoveryError = nil
            passwordRecoveryPending = true
        }
    }
    #endif

    /// Handles the Universal Link in a reset email, `https://…/reset-password.html?code=…`.
    /// A link that fails leaves the stored session, and so `isLoggedIn`, as they were.
    @MainActor
    func handlePasswordResetLink(_ url: URL) async {
        switch PasswordResetLink.parse(url) {
        case .ignore: return
        case .expired:
            // Tapping the email's link again after a check that got no answer ends up here. The
            // code from the first tap is the one that can still work.
            if resetCodeToRetry != nil { await retryPasswordResetLink() }
            else { showResetLinkProblem(Self.resetLinkExpired) }
        case .rejected: showResetLinkProblem(Self.resetLinkFailed)
        case .code(let code): await openPasswordRecovery(code: code)
        }
    }

    /// Try again on the new-password sheet, after a link that couldn't be checked.
    @MainActor
    func retryPasswordResetLink() async {
        guard let code = resetCodeToRetry else { return }
        await openPasswordRecovery(code: code)
    }

    @MainActor
    private func openPasswordRecovery(code: String) async {
        guard code != resetCodeInHand else { return }
        resetCodeInHand = code
        let cancels = recoveryCancels
        do {
            try await SupabaseAPI.shared.beginPasswordRecovery(code: code)
            guard cancels == recoveryCancels else {
                SupabaseAPI.shared.discardPasswordRecovery()
                return
            }
            resetCodeToRetry = nil
            passwordRecoveryError = nil
            passwordRecoveryPending = true
        } catch {
            guard cancels == recoveryCancels else { return }
            if resetCodeInHand == code { resetCodeInHand = nil }
            switch error as? SupabaseAPI.PasswordRecoveryError {
            case .notRequestedHere: showResetLinkProblem(Self.resetLinkNotFromHere)
            case .offline: showResetLinkProblem(Self.resetLinkOffline, retry: code)
            case .serverTrouble: showResetLinkProblem(Self.resetLinkServerTrouble, retry: code)
            case .refused, nil: showResetLinkProblem(Self.resetLinkExpired)
            }
        }
    }

    /// Says why a link didn't work, unless a working one already has the new-password sheet up:
    /// a stray link mustn't take that away. `retry` is the code to offer Try again for.
    @MainActor
    private func showResetLinkProblem(_ message: String, retry code: String? = nil) {
        if passwordRecoveryPending, passwordRecoveryError == nil { return }
        resetCodeToRetry = code
        passwordRecoveryError = message
        passwordRecoveryPending = true
    }

    /// Cancel on the new-password sheet. Drops the reset session only: someone who was signed in
    /// stays signed in, and someone who wasn't stays on the login screen.
    @MainActor
    func cancelPasswordRecovery() {
        SupabaseAPI.shared.discardPasswordRecovery()
        recoveryCancels += 1
        resetCodeInHand = nil
        resetCodeToRetry = nil
        passwordRecoveryError = nil
        passwordRecoveryPending = false
    }

    /// Bumped when the signed-in account changes without a log out in between (a reset link for
    /// another account). LoreApp keys RootView on it, so the new account gets a new AppModel
    /// instead of the last account's nights and queued saves.
    @Published private(set) var accountSwitches = 0

    /// True when signing in as `newUserId` replaces a different signed-in account.
    static func isAccountSwitch(wasSignedIn: Bool, previousUserId: String?, newUserId: String?) -> Bool {
        wasSignedIn && previousUserId?.lowercased() != newUserId?.lowercased()
    }

    /// Sets the new password and signs in. Returns a sentence to show if it failed.
    @MainActor
    func setNewPassword(_ password: String) async -> String? {
        let api = SupabaseAPI.shared
        let wasSignedIn = isLoggedIn
        let previousUserId = api.userId
        // For the failure path below, where the stored session is already gone.
        let previousToken = api.accessToken
        do {
            try await api.setNewPassword(password) { resetUserId in
                // A link for another account: end the signed-in one first, as log out does,
                // while its session is still stored. The same account keeps everything.
                guard Self.isAccountSwitch(wasSignedIn: wasSignedIn, previousUserId: previousUserId,
                                           newUserId: resetUserId) else { return }
                await PushManager.shared.sessionWillEnd()
                self.clearThisPhonesAccountData()
            }
            passwordRecoveryPending = false
            resetCodeInHand = nil
            sessionUnreadAtLaunch = false
            if !wasSignedIn { clearDataLeftBy(previousUserId) }
            currentUsername = api.storedUsername ?? ""
            isLoggedIn = true
            if Self.isAccountSwitch(wasSignedIn: wasSignedIn, previousUserId: previousUserId,
                                    newUserId: api.userId) {
                accountSwitches += 1
            }
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            LocationManager.shared.sessionDidStart()
            return nil
        } catch {
            if !wasSignedIn {
                // Nobody to sign out. As in `signIn`: a refused password changes nothing here, and
                // only a sign-in that failed after its session was stored takes the last id along.
                clearDataLeftBy(previousUserId)
            } else if !api.isLoggedIn {
                // If the password was set but the sign-in after it failed, the stored session is
                // gone. Clean up as log out does and go back to the login screen rather than stay
                // half signed in. Push gets the old token, since the stored one is gone.
                await PushManager.shared.sessionWillEnd(bearer: previousToken)
                clearThisPhonesAccountData()
                isLoggedIn = false
                currentUsername = ""
            }
            return authFailureMessage(error, fallback: "Couldn't set your new password. Try again.")
        }
    }

    /// At launch. A stored session whose account has no `users` row was left by a sign-up that
    /// stopped partway (before the fix that stores the session only once the profile exists).
    /// Opening the app with it shows a broken, profile-less account, so sign out instead and
    /// ask for the same email and password on the sign-up form, which finishes the account.
    /// Does nothing when the check can't tell (offline, server trouble).
    @MainActor
    func signOutIfSignUpUnfinished() async {
        guard isLoggedIn, let uid = SupabaseAPI.shared.userId,
              await SupabaseAPI.shared.storedSessionHasProfile() == false,
              // Still the same account (a refresh may have changed the token, not the user).
              isLoggedIn, SupabaseAPI.shared.userId == uid,
              let token = SupabaseAPI.shared.accessToken else { return }
        signUpNotice = unfinishedSignUpNotice
        // Finishing the sign-up should still get them the night their invite link brought.
        let claimToken = PendingClaimStore().current()
        // Log out may have refreshed the session to delete the push token: end the newest one.
        let cleared = await logOut()
        if let claimToken { PendingClaimStore().save(claimToken) }
        await SupabaseAPI.shared.revokeSession(cleared ?? token)
    }

    /// True while log out waits for the push-token delete, so a second tap doesn't start another.
    private var loggingOut = false

    /// Waits (a few seconds at most) for this phone's push token to be deleted on the server,
    /// then clears the session. The delete needs the session, and refreshes it if it has expired;
    /// clearing first, as before, left the row behind whenever the access token had lapsed,
    /// and the phone kept getting this account's pushes (BB-38).
    /// Returns the access token that was cleared (nil when a log out was already running).
    @MainActor
    @discardableResult
    func logOut() async -> String? {
        guard !loggingOut else { return nil }
        loggingOut = true
        defer { loggingOut = false }
        // Before the session goes: removing this device's push token needs it.
        await PushManager.shared.sessionWillEnd()
        let cleared = SupabaseAPI.shared.accessToken
        SupabaseAPI.shared.clearSession()
        SupabaseAPI.shared.resetVerifiers.clear()
        // Unlike delete account, log out doesn't wait for photo uploads: unsent photos are
        // dropped with the rest of this account's data, and a pass still running stops.
        clearThisPhonesAccountData()
        isLoggedIn = false
        currentUsername = ""
        return cleared
    }

    /// What this phone keeps for the signed-in account that the next person to sign in here must
    /// not get. Log out and delete account both run it, after the session is cleared, so the two
    /// can't drift apart again.
    @MainActor
    private func clearThisPhonesAccountData() {
        // Photos still waiting to upload, and their files on disk. An upload pass that is still
        // running checks the queue before each request, so it sends nothing more.
        StopPhotoUploads.shared.removeAll()
        // A half-logged night on New night out, and its photos.
        LogDraftStore.shared.clear()
        // Visit detection, and a detected visit waiting for the morning debrief (it names this
        // account's place).
        LocationManager.shared.stopMonitoring()
        LocationManager.shared.clearPending()
        // This account's rankings of nights friends tagged it in (Compare with friends).
        RankedCopies.removeAll()
        // The covers this account chose for its nights.
        NightCoverStore.shared.removeAll()
        // The friends' nights this account left.
        LeftNightsStore.shared.removeAll()
        // An "Out last night?" reminder waiting to fire: it is about this account's night.
        LastNightReminderScheduler.cancel()
        // Photos and avatars the image loader kept. The cache is large; don't leave this
        // account's photos for the next person.
        URLCache.shared.removeAllCachedResponses()
        // An invite link's unclaimed night: it was for whoever opened the link, not the next
        // person to sign in here.
        PendingClaimStore().clear()
    }

    /// Deletes the account for good, then clears this phone and returns to the login screen.
    /// Returns a sentence to show if the server step failed. In that case nothing on this phone
    /// has changed and the person is still logged in.
    @MainActor
    func deleteAccount() async -> String? {
        // A photo that lands in Storage after the account is gone would be left behind.
        guard StopPhotoUploads.shared.busyNights.isEmpty else {
            return "Some photos are still uploading. Give them a moment, then try again."
        }
        do {
            try await SupabaseAPI.shared.deleteAccount()
        } catch {
            return authFailureMessage(error, fallback: "Couldn't delete your account. Try again.")
        }

        // The account no longer exists. Nothing below can fail, so the phone is never left
        // half cleared.
        // Nights this account logged that never reached the server: there is no account to
        // send them to now. (Log out keeps them for when the account signs in again.)
        if let uid = SupabaseAPI.shared.userId { UnsentNightStore.shared.removeAll(ownerId: uid) }
        // Push first: it reads the stored device token and session before they go.
        await PushManager.shared.sessionWillEnd()
        SupabaseAPI.shared.clearSession()
        SupabaseAPI.shared.resetVerifiers.clear()
        // Unsent photos, the half-logged night, the pending visit, visit detection, the compare
        // cache, the last-night reminder, the image cache.
        clearThisPhonesAccountData()
        // Every preference Lore has saved on this phone (onboarding seen, prompts dismissed,
        // sort order, the last debrief date), including keys added after this was written.
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        pendingInviteCode = ""
        pendingNightId = nil
        prefillNightDate = nil
        // LoreApp swaps RootView for LoginView on this, which also drops the in-memory
        // nights, profile and lists that RootView owned.
        isLoggedIn = false
        currentUsername = ""
        return nil
    }
}

/// What a password-reset link carries. Supabase adds a one-time `code` to the Universal Link's
/// query, or an error to the query and fragment. The code is only good with the verifier of
/// whoever asked for the reset (PKCE). For a reset asked for here, that never leaves this phone
/// until the code is swapped.
///
/// `lore://reset-password?code=…` is read too: it is the "Open Lore" button on the web page that
/// shows when iOS didn't open the app itself (docs/password-reset.md). Another app could catch
/// that link, but can't use the code of a reset Lore asked for: it has no verifier. (A code from
/// a reset that other app asked for itself is the risk left; see "What's still possible" there.)
///
/// A link carrying tokens is never used, whatever its scheme: those are what another app could
/// steal, or what somebody could send to get this phone into their account.
enum PasswordResetLink: Equatable {
    case code(String)
    /// The server says the link is too old or was already opened.
    case expired
    /// Another error, or a link of the old kind with tokens in it.
    case rejected
    /// Nothing to act on (the page opened without a code). The app does nothing.
    case ignore

    static let webLink = "https://loreapplication.github.io/Lore/reset-password.html"

    static func isResetLink(_ url: URL) -> Bool {
        let host = url.host?.lowercased()
        switch url.scheme?.lowercased() {
        case "lore": return host == "reset-password"
        case "https": return host == "loreapplication.github.io" && url.path == "/Lore/reset-password.html"
        default: return false
        }
    }

    static func parse(_ url: URL) -> PasswordResetLink {
        guard isResetLink(url) else { return .ignore }
        let query = items(url.query), fragment = items(url.fragment)
        func has(_ name: String) -> Bool { query[name] != nil || fragment[name] != nil }
        if has("access_token") || has("refresh_token") { return .rejected }
        if has("error") || has("error_code") || has("error_description") {
            // Never the link's own sentence: anyone can write one.
            return (query["error_code"] ?? fragment["error_code"]) == "otp_expired" ? .expired : .rejected
        }
        guard let code = query["code"], !code.isEmpty else { return .ignore }
        return .code(code)
    }

    private static func items(_ part: String?) -> [String: String] {
        var out: [String: String] = [:]
        for pair in (part ?? "").split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            out[kv[0]] = kv.count == 2 ? (kv[1].removingPercentEncoding ?? kv[1]) : ""
        }
        return out
    }
}
