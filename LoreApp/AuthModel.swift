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

/// True when a request ended because it was cancelled, which is how a sign-out stops one in flight.
/// On a signed-in screen that is not a failure to show: the screen it belonged to is gone (#298-16).
/// Signed-out screens (log in, sign up, reset email, new password) don't use it: no sign-out is
/// stopping their requests, so a cancelled one shows the screen's own "Couldn't …" sentence and
/// is never taken for success (#298 B2, B3).
func isStoppedBySignOut(_ error: Error) -> Bool {
    error is CancellationError || (error as? URLError)?.code == .cancelled
}

/// How `AuthModel.deleteAccount` ended. `stopped` (a request before the final delete was cancelled,
/// so nothing was deleted) is neither: nothing is shown, the screen doesn't close as if it worked,
/// and the account is not reported deleted. A cancel during the final delete is not `stopped`: that
/// delete may already have gone through, so it is `failed` with `DeleteAccountError.unconfirmed`'s
/// sentence.
enum DeleteAccountResult: Equatable {
    case deleted
    case failed(String)
    case stopped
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

    private var rejectedSessionObserver: NSObjectProtocol?

    init() {
        isLoggedIn = SupabaseAPI.shared.isLoggedIn
        currentUsername = SupabaseAPI.shared.storedUsername ?? ""
        // A refresh the server refused (not an offline one) ends the session cleanly.
        rejectedSessionObserver = NotificationCenter.default.addObserver(
            forName: .loreSessionRejected, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.signOutAfterRejectedSession() }
        }
        // A refused session's sign-out that a kill cut short: finish clearing this phone.
        if !isLoggedIn, UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey) {
            Task { @MainActor [weak self] in self?.finishInterruptedSignOut() }
        }
    }

    deinit {
        if let o = rejectedSessionObserver { NotificationCenter.default.removeObserver(o) }
    }

    /// The refresh token was refused. `SupabaseAPI` has already taken the session off the phone;
    /// this finishes signing out as log out does (this account's data, the push-token delete), so
    /// LoreApp shows sign-in.
    /// The refresh's background hold is let go only once this is done, so iOS can't suspend the
    /// app between the session leaving the phone and this account's data leaving it.
    /// Only a signed-in `AuthModel` takes the refused session; if none does, `SupabaseAPI` drops it
    /// and the hold after `refusalHoldLimit`.
    @MainActor
    func signOutAfterRejectedSession() {
        guard isLoggedIn else { return }
        let refused = SupabaseAPI.shared.takeRefusedSession()
        // logOut is async since #176 (it waits for the push-token delete).
        Task {
            await logOut(refused: refused)
            await SupabaseAPI.shared.releaseRefusalHold()
        }
    }

    /// A refused session came off the phone (`SupabaseAPI.endRefusedSession`) but this account's
    /// data didn't follow, because the app was killed before log out ran (#298 re-review, N1).
    /// Clears it now. The push-token row was noted for that account's next sign-in.
    @MainActor
    func finishInterruptedSignOut() {
        guard UserDefaults.standard.bool(forKey: SupabaseAPI.signOutUnfinishedKey),
              !SupabaseAPI.shared.isLoggedIn else { return }
        clearThisPhonesAccountData()
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
        UserDefaults.standard.synchronize()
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
        do {
            try await SupabaseAPI.shared.signUp(email: email, password: password,
                                                username: username, phone: phone,
                                                inviteCode: inviteCode)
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
        } catch {
            // A cancelled sign-up is not a success either: no sign-out stops a signed-out screen's
            // request, so it gets the sentence too (#298 B2).
            return authFailureMessage(error, fallback: "Couldn't create your account. Try again.")
        }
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
        do {
            try await SupabaseAPI.shared.signIn(email: email, password: password)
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
            // Cancelled: still a sentence, never nothing (#298 B2).
            return authFailureMessage(error, fallback: "Couldn't log in. Try again.")
        }
    }

    /// True while a password-reset link has opened the app and the new password isn't set yet.
    @Published var passwordRecoveryPending = false
    @Published var passwordRecoveryError: String?

    /// Returns a sentence to show if the email couldn't be sent. Nil only when the server took the
    /// request: the screen reads nil as "we sent it a link", so a cancelled request gets the
    /// sentence too (#298 B2).
    func sendPasswordResetEmail(email: String) async -> String? {
        do {
            try await SupabaseAPI.shared.sendPasswordResetEmail(email: email)
            return nil
        } catch {
            return authFailureMessage(error, fallback: "Couldn't send the reset email. Try again.")
        }
    }

    /// Handles `lore://reset-password#access_token=…&refresh_token=…&type=recovery`.
    @MainActor
    func handlePasswordResetLink(_ url: URL) async {
        let access: String, refresh: String
        switch PasswordResetLink.parse(url) {
        case .ignore:
            return
        case .error(let message):
            passwordRecoveryError = message
            passwordRecoveryPending = true
            return
        case .tokens(let a, let r):
            access = a; refresh = r
        }
        // A link that fails leaves the stored session, and so `isLoggedIn`, as they were.
        do {
            try await SupabaseAPI.shared.beginPasswordRecovery(accessToken: access, refreshToken: refresh)
            passwordRecoveryError = nil
        } catch {
            passwordRecoveryError = "That reset link didn't work. Ask for a new one."
        }
        passwordRecoveryPending = true
    }

    /// Cancel on the new-password sheet. Drops the reset session only: someone who was signed in
    /// stays signed in, and someone who wasn't stays on the login screen.
    @MainActor
    func cancelPasswordRecovery() {
        SupabaseAPI.shared.discardPasswordRecovery()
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

    /// Sets the new password and signs in. Returns a sentence to show if it failed, including when
    /// the request was cancelled: the sheet stays up, so nil there was a silent dead end (#298 B3).
    @MainActor
    func setNewPassword(_ password: String) async -> String? {
        let api = SupabaseAPI.shared
        let wasSignedIn = isLoggedIn
        let previousUserId = api.userId
        // For the failure path below, where the stored session is already gone.
        let previousToken = api.accessToken
        // Set once the reset link turned out to be for a different account. That account's data
        // is already cleared by then, so nothing unsent is left to protect.
        var switchedAccount = false
        do {
            try await api.setNewPassword(password) { resetUserId in
                // A link for another account: end the signed-in one first, as log out does,
                // while its session is still stored. The same account keeps everything.
                guard Self.isAccountSwitch(wasSignedIn: wasSignedIn, previousUserId: previousUserId,
                                           newUserId: resetUserId) else { return }
                switchedAccount = true
                await PushManager.shared.sessionWillEnd()
                self.clearThisPhonesAccountData()
            }
            passwordRecoveryPending = false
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
            // If the password was set but the sign-in after it failed, the stored session is
            // gone. Clean up as log out does and go back to the login screen rather than stay
            // half signed in. Push gets the old token, since the stored one is gone.
            if !api.isLoggedIn {
                await PushManager.shared.sessionWillEnd(bearer: previousToken)
                // The password change worked; only the username lookup after it failed. When the
                // link was for the account that was signed in, its half-logged night is still its
                // own: the draft is stored with its account id and only reopens for that account,
                // so keep it. The upload queue is not tied to an account (it sends with whatever
                // session is stored next), so it and everything else still goes.
                clearThisPhonesAccountData(keepingDraft: wasSignedIn && !switchedAccount)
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
        // Log out also ends the session on the server, with its newest access token (renewed in
        // memory if the push-token delete or the server log out needed it; finding 8). It
        // returns nil only if it couldn't take the session: end this one here instead.
        let cleared = await logOut()
        if let claimToken { PendingClaimStore().save(claimToken) }
        if cleared == nil { await SupabaseAPI.shared.revokeSession(token) }
    }

    /// True while log out clears this phone, so a second call doesn't start another.
    private var loggingOut = false

    /// How long log out waits for the server log out (best effort). Tests shorten it.
    static var serverLogOutTimeout: TimeInterval = 3

    /// Clears the stored session and this account's data on the phone first, before anything goes
    /// over the network, so a force-quit at any point leaves the phone signed out, and shows the
    /// signed-out screen at once. Then, with the session held in memory: deletes this phone's
    /// push token on the server (a few seconds at most; the session is refreshed if it has
    /// expired, so the row isn't left behind and the phone doesn't keep getting this account's
    /// pushes, BB-38), and ends the session on the server (best effort, a few seconds at most).
    /// `refused` is the session a refused refresh already took off the phone
    /// (`signOutAfterRejectedSession`): its access token is used once more, for the push-token
    /// delete only, and never refreshed or sent to the server log out (Auth already ended it).
    /// Returns the newest access token of the session it took (nil when a log out was already
    /// running, or there was no session).
    @MainActor
    @discardableResult
    func logOut(refused: SupabaseAPI.EndingSession? = nil) async -> String? {
        guard !loggingOut else { return nil }
        loggingOut = true
        // First, and written through: waiting for the push delete with the session still stored
        // meant a force-quit in those seconds opened the app signed in again.
        let taken = SupabaseAPI.shared.takeSessionForLogOut()
        let ending = taken ?? refused
        // New nights not on the server yet stay in the night outbox for this account (they go
        // when it signs in again), and so do their stop photos, copied out of the upload queue
        // that is emptied below. (The session is already off the phone: the account comes from
        // the session log out took, or the refused one.)
        if let uid = ending?.userId { keepStopPhotos(in: NightOutbox.shared, ownerId: uid) }
        // Unlike delete account, log out doesn't wait for photo uploads: unsent photos are
        // dropped with the rest of this account's data, and a pass still running stops.
        clearThisPhonesAccountData()
        // A refused session's sign-out is no longer unfinished (`finishInterruptedSignOut`).
        UserDefaults.standard.removeObject(forKey: SupabaseAPI.signOutUnfinishedKey)
        // Written through too (finding 11): a force-quit next must not bring this data back.
        UserDefaults.standard.synchronize()
        // Signed out on screen now, before the network steps below (finding 9): no signed-in
        // screen stays usable, and writing, while they run. LoreApp shows sign-in on this.
        isLoggedIn = false
        currentUsername = ""
        loggingOut = false
        await PushManager.shared.sessionWillEnd(ending: ending)
        guard let taken else { return nil }
        let revoke = Task { await SupabaseAPI.shared.endServerSession(taken) }
        _ = await awaitTask(revoke, within: Self.serverLogOutTimeout)
        return taken.accessToken
    }

    /// What this phone keeps for the signed-in account that the next person to sign in here must
    /// not get. Log out and delete account both run it, after the session is cleared, so the two
    /// can't drift apart again.
    @MainActor
    private func clearThisPhonesAccountData(keepingDraft: Bool = false) {
        // Photos still waiting to upload, and their files on disk. An upload pass that is still
        // running checks the queue before each request, so it sends nothing more.
        StopPhotoUploads.shared.removeAll()
        // A half-logged night on New night out, and its photos.
        if !keepingDraft { LogDraftStore.shared.clear() }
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
        // The "Top x% in NYC" kept for an offline Profile.
        CityRankMemory.removeAll()
    }

    /// Deletes the account for good, then clears this phone and returns to the login screen.
    /// `failed` carries a sentence to show: nothing on this phone has changed and the person is
    /// still logged in. `stopped` means a request before the final delete was cancelled (a log
    /// out), so nothing was deleted: it shows nothing and never counts as deleted. A cancel during
    /// the final delete can't tell whether it went through, so it is `failed` with the "can't tell
    /// yet" sentence (`DeleteAccountError.unconfirmed`), never `stopped` or `deleted`.
    @MainActor
    func deleteAccount() async -> DeleteAccountResult {
        // A photo that lands in Storage after the account is gone would be left behind.
        guard StopPhotoUploads.shared.busyNights.isEmpty else {
            return .failed("Some photos are still uploading. Give them a moment, then try again.")
        }
        do {
            try await SupabaseAPI.shared.deleteAccount()
        } catch {
            if isStoppedBySignOut(error) || (error as? DeleteAccountError) == .stopped { return .stopped }
            return .failed(authFailureMessage(error, fallback: "Couldn't delete your account. Try again."))
        }

        // The account no longer exists. Nothing below can fail, so the phone is never left
        // half cleared.
        // Nights this account logged that never reached the server: there is no account to
        // send them to now. (Log out keeps them for when the account signs in again.)
        // The same for friends' stops added to its nights (overlapping nights).
        if let uid = SupabaseAPI.shared.userId {
            NightOutbox.shared.removeAll(ownerId: uid)
            OverlapAddOutbox.shared.store?.removeAll(ownerId: uid)
        }
        // Push first: it reads the stored device token and session before they go.
        await PushManager.shared.sessionWillEnd()
        SupabaseAPI.shared.clearSession()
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
        return .deleted
    }
}

/// What a `lore://reset-password` link carries. Supabase puts the recovery session in the
/// fragment (`#access_token=…&refresh_token=…&type=recovery`), or an error in the query or fragment.
enum PasswordResetLink: Equatable {
    case tokens(access: String, refresh: String)
    case error(String)
    /// Not a usable reset link (no tokens, no error). The app does nothing.
    case ignore

    static func isResetLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "lore" && url.host?.lowercased() == "reset-password"
    }

    static func parse(_ url: URL) -> PasswordResetLink {
        var items: [String: String] = [:]
        for part in [url.fragment, url.query].compactMap({ $0 }) {
            for pair in part.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 { items[kv[0]] = kv[1].removingPercentEncoding ?? kv[1] }
            }
        }
        if let message = items["error_description"] {
            return .error(message.replacingOccurrences(of: "+", with: " "))
        }
        guard let access = items["access_token"], let refresh = items["refresh_token"] else { return .ignore }
        return .tokens(access: access, refresh: refresh)
    }
}
