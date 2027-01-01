import Foundation
import LoreCore

// Sign-in replies, and the words the sign-in and account screens show.

// MARK: - Response models

struct SBAuthResponse: Codable {
    let accessToken: String
    let refreshToken: String
    let user: SBUser
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case user
    }
}

struct SBUser: Codable { let id: String }

/// Why `SupabaseAPI.deleteAccount` stopped. `errorDescription` is the sentence the confirm screen
/// shows, so each one says whether anything is gone yet.
enum DeleteAccountError: LocalizedError, Equatable {
    /// No session, or the server no longer accepts it.
    case sessionExpired
    /// The server has no `delete_my_account` yet (the delete-account migration isn't applied).
    case notAvailable
    /// Storage still holds some of the account's files, so the server would refuse the delete.
    case filesRemain
    /// A request never reached the server.
    case offline(filesRemoved: Bool)
    /// Anything else the server said no to.
    case failed(filesRemoved: Bool)
    /// The reply to the final call was lost and the server couldn't be asked whether it went through.
    case unconfirmed
    /// A request before the final delete was cancelled (log out stopped it), so nothing was deleted.
    /// Never read as success, and not an error to show. A cancel during the final delete is
    /// `unconfirmed` instead: that delete may already have gone through.
    case stopped

    var errorDescription: String? {
        switch self {
        case .stopped:
            return "The delete was stopped. If you're still signed in, try again."
        case .unconfirmed:
            return "Lost the connection at the last step, so Lore can't tell yet whether your account was deleted. Try again when you're back online."
        case .sessionExpired:
            return "Your session has expired. Log out, log back in, then try again."
        case .notAvailable:
            return "Deleting accounts isn't switched on yet. Nothing was deleted."
        case .filesRemain:
            return "Couldn't delete all your photos, so your account is still here. Try again."
        case .offline(let filesRemoved):
            return filesRemoved
                ? "Lost the connection partway. Some photos are gone, but your account is still here. Try again to finish."
                : "No connection. Nothing was deleted. Try again."
        case .failed(let filesRemoved):
            return filesRemoved
                ? "Couldn't finish deleting your account. Some photos are gone, but your account is still here. Try again."
                : "Couldn't delete your account, so nothing was deleted. Try again."
        }
    }
}

/// How to read the JSON body of `username_is_available`.
/// Only a JSON boolean is an answer. A missing function or any other body must not
/// be reported as "already taken", or every name looks taken and sign-up never proceeds.
enum UsernameAvailability: Equatable {
    case available
    case taken
    case unreadable
}

func usernameAvailability(fromRPCBody data: Data) -> UsernameAvailability {
    guard let available = try? JSONDecoder().decode(Bool.self, from: data) else {
        return .unreadable
    }
    return available ? .available : .taken
}

/// Shown when the username RPC itself is missing. Sign-up stops; no account is created.
let usernameCheckUnavailableMessage =
    "Sign-up can't check usernames right now. Nothing was created. Try again in a few minutes."

/// Sign-up created the login but a later step (invite, profile) failed. Nothing is stored on
/// the phone, and tapping Sign up again with the same details finishes the account.
let signUpUnfinishedMessage =
    "Couldn't finish creating your account. Nothing was saved on this phone. Check your connection and tap Sign up again."

/// Sign-up found a login for this email, and the password didn't sign in to it.
let accountAlreadyExistsMessage =
    "That email already has an account. Log in instead, or reset your password."

/// A stored session (or a sign-in) whose account has no profile row: an earlier sign-up
/// stopped partway. Signing up again with the same email and password finishes it.
let unfinishedSignUpNotice =
    "Your sign-up didn't finish. Enter the same email and password and tap Sign up to finish it."

/// Log in (or a new password) was accepted, but reading the account's profile afterwards failed
/// on the server. The stored session is cleared, so the person is on the login screen again.
let signInUnfinishedMessage = "Couldn't finish logging in. Try again."

/// Apple's sheet, or Supabase's check of its token, didn't work.
let appleSignInFailedMessage = "Couldn't sign in with Apple. Try again."

/// Signed in with Apple, but the profile didn't save. The next try starts at Apple's button.
let appleSignUpUnfinishedMessage =
    "Couldn't finish creating your account. Nothing was saved on this phone. Tap Continue with Apple to try again."

/// A reset link's new password went through, and then the sign-in with it didn't.
let passwordChangedMessage = "Your password was changed. Log in with it."

/// Wording from docs/copy-review-empty-states-errors.md.
let usernameTakenMessage = "That username's taken. Try another."

/// `nil` only when the name is free. Otherwise the sentence to show, and sign-up stops.
func usernameAvailabilityMessage(_ availability: UsernameAvailability, username: String) -> String? {
    switch availability {
    case .available:
        return nil
    case .taken:
        return usernameTakenMessage
    case .unreadable:
        return "We couldn't check that username. Nothing was created. Try again."
    }
}
