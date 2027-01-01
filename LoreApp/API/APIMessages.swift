import Foundation
import LoreCore

// Plain words for errors, and small text helpers.

// MARK: - Helpers

func timeAgo(_ iso: String) -> String {
    guard let date = supabaseDate(iso) else { return "" }
    let s = Date().timeIntervalSince(date)
    if s < 3600 { return "\(max(1, Int(s / 60)))m" }
    if s < 86400 { return "\(Int(s / 3600))h" }
    if s < 172800 { return "Yesterday" }
    return "\(Int(s / 86400))d"
}

// MARK: - Plain error messages

/// A Storage upload (avatar, night photo, stop photo, share card) that the server refused.
/// Storage answers with a JSON body (`{"statusCode":"403","error":"Unauthorized",...}`); that
/// body is never shown. `status` is kept for logic and logs; the description is a plain sentence.
struct StorageUploadError: LocalizedError, Equatable {
    let status: Int
    var errorDescription: String? {
        status == 413 ? "That image is too big to upload." : "The upload didn't go through. Try again."
    }
}

/// The one plain sentence a screen shows for a failed request. Pure, so it can be tested.
/// - No connection or a timeout (`URLError`): "No connection. Try again."
/// - `SupabaseAPI.Err.notSignedIn`: its own sentence.
/// - `SupabaseAPI.Err.api` that is already a plain sentence: that sentence.
/// - Anything else (an `HTTP 500`, a raw Postgres or Storage reply, a decode error): `fallback`.
/// Auth screens keep their own messages (`SupabaseAPI.errorMessage`); this is for the rest.
func plainMessage(_ error: Error, fallback: String) -> String {
    if let e = error as? URLError {
        return e.code == .cancelled ? fallback : "No connection. Try again."
    }
    if case .notSignedIn? = error as? SupabaseAPI.Err { return SupabaseAPI.Err.notSignedInMessage }
    if case .api(let message)? = error as? SupabaseAPI.Err, isPlainSentence(message) {
        return message
    }
    return fallback
}

/// Whether a failed write is worth sending again on its own (`SendFailureKind`): a dropped
/// connection, a timeout or a busy server is; a write the server read and refused isn't. The
/// night outbox only gives up on refusals.
func sendFailureKind(_ error: Error) -> SendFailureKind {
    switch error {
    case is URLError, is CancellationError: return .connection
    case let e as NightSavedStopsFailedError: return e.kind
    case let e as EditedStopsFailedError: return e.kind
    case let e as StorageUploadError: return .http(status: e.status)
    default: break
    }
    if case .http(let status, let code, _)? = error as? SupabaseAPI.Err { return .http(status: status, code: code) }
    // Never sent: the same write works once the session can be read.
    if case .notSignedIn? = error as? SupabaseAPI.Err { return .passing }
    return .refused
}

/// The reason shown after a save banner's first sentence: a plain sentence as it is, anything
/// raw (an "HTTP 503", a Postgres or Storage reply) as "Try again."
func plainReason(_ reason: String) -> String {
    isPlainSentence(reason) ? reason : "Try again."
}

/// The banner line for a failed write in the night-save queue (`AppModel`). Pure, so it can be tested.
/// The app's own save sentences (rank columns missing, stops that didn't save) show as they are.
/// Anything else is `lead` followed by `plainMessage`: "No connection. Try again." offline, a plain
/// server sentence as is, otherwise "Try again."
func saveFailureMessage(_ error: Error, lead: String) -> String {
    switch error {
    case let e as RankingColumnsMissingError: return e.localizedDescription
    case let e as NightSavedStopsFailedError: return e.localizedDescription
    case let e as EditedStopsFailedError: return e.localizedDescription
    default: return "\(lead) \(plainMessage(error, fallback: "Try again."))"
    }
}

/// False for text that is plainly the server's raw reply rather than a sentence for a person:
/// JSON, "HTTP 500", or a Postgres / PostgREST / Storage error.
func isPlainSentence(_ text: String) -> Bool {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, !t.hasPrefix("HTTP ") else { return false }
    let lower = t.lowercased()
    let raw = ["{", "}", "violates", "row-level", "row level security", "pgrst", "statuscode",
               "schema cache", "duplicate key", "jwt", "upload failed ("]
    return !raw.contains { lower.contains($0) }
}
