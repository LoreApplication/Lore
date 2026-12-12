import Foundation
import LoreCore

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
            // Deleting an account stops visit detection. Does nothing without location permission.
            LocationManager.shared.startMonitoring()
            return nil
        } catch { return error.localizedDescription }
    }

    @MainActor
    func signIn(email: String, password: String) async -> String? {
        do {
            try await SupabaseAPI.shared.signIn(email: email, password: password)
            currentUsername = SupabaseAPI.shared.storedUsername ?? ""
            isLoggedIn = true
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            // Deleting an account stops visit detection. Does nothing without location permission.
            LocationManager.shared.startMonitoring()
            return nil
        } catch { return error.localizedDescription }
    }

    /// True while a password-reset link has opened the app and the new password isn't set yet.
    @Published var passwordRecoveryPending = false
    @Published var passwordRecoveryError: String?

    /// Returns a sentence to show if the email couldn't be sent.
    func sendPasswordResetEmail(email: String) async -> String? {
        do {
            try await SupabaseAPI.shared.sendPasswordResetEmail(email: email)
            return nil
        } catch { return error.localizedDescription }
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

    /// Sets the new password and signs in. Returns a sentence to show if it failed.
    @MainActor
    func setNewPassword(_ password: String) async -> String? {
        do {
            try await SupabaseAPI.shared.setNewPassword(password)
            passwordRecoveryPending = false
            currentUsername = SupabaseAPI.shared.storedUsername ?? ""
            isLoggedIn = true
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            LocationManager.shared.startMonitoring()
            return nil
        } catch {
            // If the password was set but the sign-in after it failed, the stored session is
            // gone. Go back to the login screen rather than stay half signed in.
            if !SupabaseAPI.shared.isLoggedIn {
                isLoggedIn = false
                currentUsername = ""
            }
            return error.localizedDescription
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

    @MainActor
    func logOut() {
        // Before the session goes: removing this device's push token needs it.
        PushManager.shared.sessionWillEnd()
        SupabaseAPI.shared.clearSession()
        // The photo cache is large now; don't leave this account's photos for the next person.
        URLCache.shared.removeAllCachedResponses()
        isLoggedIn = false
        currentUsername = ""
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
            return error.localizedDescription
        }

        // The account no longer exists. Nothing below can fail, so the phone is never left
        // half cleared.
        // Push first: it reads the stored device token and session before they go.
        PushManager.shared.sessionWillEnd()
        // Nights still waiting to reach the server, and held nights with their photos.
        if let uid = SupabaseAPI.shared.userId {
            PendingWriteStore.removeAll(directory: PendingWriteStore.defaultDirectory(), ownerId: uid)
        }
        SupabaseAPI.shared.clearSession()
        // Photos still waiting to upload, and their files on disk.
        StopPhotoUploads.shared.removeAll()
        // A detected visit waiting for the morning debrief.
        LocationManager.shared.stopMonitoring()
        LocationManager.shared.clearPending()
        // Photos and avatars the image loader kept.
        URLCache.shared.removeAllCachedResponses()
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
