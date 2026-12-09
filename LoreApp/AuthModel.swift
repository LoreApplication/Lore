import Foundation

final class AuthModel: ObservableObject {
    @Published var isLoggedIn: Bool = false
    @Published var currentUsername: String = ""
    /// Set when the app is opened via an invite link, so the signup form can prefill.
    @Published var pendingInviteCode: String = ""
    /// When set, the add-night flow prefills this date (yyyy-MM-dd) instead of today.
    @Published var prefillNightDate: String? = nil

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
            currentUsername = username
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

    /// Returns a sentence to show if the code couldn't be sent.
    func sendPasswordResetCode(email: String) async -> String? {
        do {
            try await SupabaseAPI.shared.sendPasswordResetCode(email: email)
            return nil
        } catch { return error.localizedDescription }
    }

    /// Sets the new password and signs in. Returns a sentence to show if it failed.
    @MainActor
    func resetPassword(email: String, code: String, newPassword: String) async -> String? {
        do {
            try await SupabaseAPI.shared.resetPassword(email: email, code: code, newPassword: newPassword)
            currentUsername = SupabaseAPI.shared.storedUsername ?? ""
            isLoggedIn = true
            ErrorReporter.shared.flush()
            PushManager.shared.sessionDidStart()
            LocationManager.shared.startMonitoring()
            return nil
        } catch { return error.localizedDescription }
    }

    @MainActor
    func logOut() {
        // Before the session goes: removing this device's push token needs it.
        PushManager.shared.sessionWillEnd()
        SupabaseAPI.shared.clearSession()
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
