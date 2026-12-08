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
            PushManager.shared.sessionDidStart()
            return nil
        } catch { return error.localizedDescription }
    }

    @MainActor
    func signIn(email: String, password: String) async -> String? {
        do {
            try await SupabaseAPI.shared.signIn(email: email, password: password)
            currentUsername = SupabaseAPI.shared.storedUsername ?? ""
            isLoggedIn = true
            PushManager.shared.sessionDidStart()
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
}
