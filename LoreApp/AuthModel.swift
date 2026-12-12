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
    /// When set, the add-night flow prefills this date (yyyy-MM-dd) instead of today.
    @Published var prefillNightDate: String? = nil
    /// Set when a stored session turned out to have no profile (a sign-up that stopped
    /// partway). LoginView shows it on the sign-up form, once.
    @Published var signUpNotice: String? = nil

    init() {
        isLoggedIn = SupabaseAPI.shared.isLoggedIn
        currentUsername = SupabaseAPI.shared.storedUsername ?? ""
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
            return nil
        } catch { return authFailureMessage(error, fallback: "Couldn't create your account. Try again.") }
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
            return nil
        } catch { return authFailureMessage(error, fallback: "Couldn't log in. Try again.") }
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
                PushManager.shared.sessionWillEnd()
                self.clearThisPhonesAccountData(of: previousUserId, keepingUnsentNights: true)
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
                PushManager.shared.sessionWillEnd(bearer: previousToken)
                clearThisPhonesAccountData(of: previousUserId, keepingUnsentNights: true)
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
        logOut()
        await SupabaseAPI.shared.revokeSession(token)
    }

    /// Nights this account has only on this phone: waiting for the server, or held to be ranked.
    /// Log out keeps them here for this account, and its dialog says so (`logOutNightsWarning`).
    var nightsOnlyOnThisPhone: Int {
        guard let userId = SupabaseAPI.shared.userId else { return 0 }
        let store = PendingWriteStore(directory: PendingWriteStore.defaultDirectory(), ownerId: userId)
        return store.nights.count + store.held.count
    }

    @MainActor
    func logOut() {
        // Before the session goes: removing this device's push token needs it.
        PushManager.shared.sessionWillEnd()
        let userId = SupabaseAPI.shared.userId
        SupabaseAPI.shared.clearSession()
        // Unlike delete account, log out doesn't wait for photo uploads or for nights still being
        // sent. A pass still running stops; unsent nights and their photos stay on the phone until
        // this account logs back in.
        clearThisPhonesAccountData(of: userId, keepingUnsentNights: true)
        isLoggedIn = false
        currentUsername = ""
    }

    /// What this phone keeps for the signed-in account that the next person to sign in here must
    /// not get. Log out and delete account both run it, after the session is cleared, so the two
    /// can't drift apart again. `userId` is that account, read before its session was cleared.
    ///
    /// The one difference: log out leaves the account's unsent nights on disk
    /// (`keepingUnsentNights`), in files named by account that only the same account's next
    /// session reads. Delete account deletes those too. Everything else goes either way.
    @MainActor
    private func clearThisPhonesAccountData(of userId: String?, keepingUnsentNights: Bool) {
        // Ranked nights still waiting to reach the server, and nights held until the history
        // loads, with their photos. Either way a send still running finds its night gone and stops.
        // First, because keeping them reads the photos waiting in `StopPhotoUploads`.
        if let userId {
            if keepingUnsentNights {
                keepUnsentNights(of: userId)
            } else {
                PendingWriteStore.removeAll(directory: PendingWriteStore.defaultDirectory(), ownerId: userId)
            }
        }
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
        // An "Out last night?" reminder waiting to fire: it is about this account's night.
        LastNightReminderScheduler.cancel()
        // Photos and avatars the image loader kept. The cache is large; don't leave this
        // account's photos for the next person.
        URLCache.shared.removeAllCachedResponses()
    }

    /// Puts the photos waiting for `userId`'s unsent nights with those nights, in that account's own
    /// folder (the upload queue is shared by whoever is signed in), then closes the account's
    /// store: nothing open on it reads, sends or writes any more until the account logs back in.
    @MainActor
    private func keepUnsentNights(of userId: String) {
        let directory = PendingWriteStore.defaultDirectory()
        let store = PendingWriteStore(directory: directory, ownerId: userId)
        store.onWriteError = { error in
            ErrorReporter.shared.report(error, source: "PendingWriteStore log out")
        }
        store.addPhotos(StopPhotoUploads.shared.photosToKeep(forNights: Set(store.nights.map(\.id))))
        PendingWriteStore.close(directory: directory, ownerId: userId)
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
        // Push first: it reads the stored device token and session before they go.
        PushManager.shared.sessionWillEnd()
        let userId = SupabaseAPI.shared.userId
        SupabaseAPI.shared.clearSession()
        // Unsent photos, the half-logged night, pending and held nights, the pending visit, visit
        // detection, the compare cache, the last-night reminder, the image cache.
        clearThisPhonesAccountData(of: userId, keepingUnsentNights: false)
        // Every preference Lore has saved on this phone (onboarding seen, prompts dismissed,
        // sort order, the last debrief date), including keys added after this was written.
        if let domain = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: domain)
        }
        pendingInviteCode = ""
        prefillNightDate = nil
        // LoreApp swaps RootView for LoginView on this, which also drops the in-memory
        // nights, profile and lists that RootView owned.
        isLoggedIn = false
        currentUsername = ""
        return nil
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
