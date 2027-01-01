import Foundation
import LoreCore

/// This phone's push token.
protocol PushAPI: AnyObject {
    func registerDeviceToken(_ token: String, environment: String) async throws
    @discardableResult
    func deleteDeviceToken(_ token: String, bearer: String?) async -> Bool
    @discardableResult
    func releaseDeviceToken(_ token: String) async -> TokenReleaseOutcome
    @discardableResult
    func deleteDeviceToken(_ token: String, endingSession session: SupabaseAPI.EndingSession) async -> Bool
}

/// The shorter calls: a protocol can't declare the defaults `SupabaseAPI`'s functions have.
extension PushAPI {
    @discardableResult
    func deleteDeviceToken(_ token: String) async -> Bool {
        await deleteDeviceToken(token, bearer: nil)
    }
}

extension SupabaseAPI: PushAPI {}

extension SupabaseAPI {
    // MARK: Push notifications

    /// Stores this device's APNs token for the signed-in user. Goes through a
    /// database function so a token last used by another account on this
    /// device moves to this one. Throws until the device_tokens migration is applied.
    func registerDeviceToken(_ token: String, environment: String) async throws {
        _ = try await call("/rest/v1/rpc/register_device_token", method: "POST",
                           body: ["p_token": token, "p_environment": environment])
    }

    /// Removes this device's token when a session ends without log out's held session (account
    /// deletion, which clears the session after this, and a log out cut short, finished at the
    /// next sign-in). It goes through `call` with the stored session: an expired access token is refreshed and the delete retried once, as for any
    /// other request. `bearer` is only for when the stored session is already gone (a sign-in
    /// after a password reset that failed); that token is sent as it is, with no refresh. Log out
    /// uses `deleteDeviceToken(_:endingSession:)` instead (BB-38). True when the server took it.
    @discardableResult
    func deleteDeviceToken(_ token: String, bearer: String? = nil) async -> Bool {
        // Best effort: the person is logging out either way. `send` reports a failure to
        // ErrorReporter, since a token left behind means this phone may still get pushes for
        // the old account.
        (try? await call("/rest/v1/device_tokens", method: "DELETE", params: ["token": "eq.\(token)"],
                         prefer: "return=minimal", bearer: bearer)) != nil
    }

    /// Deletes a push-token row by the token alone, with no session: for a log out that was cut short
    /// and left the row behind, found at the next launch with nobody signed in (#298-10). The server
    /// function (`release_device_token`) only deletes, and only for someone who holds the token.
    /// `.released` when the server took it. Before the migration is applied the server answers
    /// PGRST202 (`.refused`) and the record stays.
    ///
    /// `.unknown` when no reply settles it (no answer, timed out, cancelled while out, a 5xx): the
    /// server may still run it later, and it deletes by token alone, so the caller must make sure
    /// a register sent meanwhile is sent again once it can no longer land (#298 B1). It waits
    /// `tokenReleaseTimeout` at most, not URLSession's 60 s, so that window stays short.
    @discardableResult
    func releaseDeviceToken(_ token: String) async -> TokenReleaseOutcome {
        guard !Task.isCancelled else { return .notSent }
        do {
            _ = try await call("/rest/v1/rpc/release_device_token", method: "POST",
                               body: ["p_token": token], authd: false, timeout: Self.tokenReleaseTimeout)
            return .released
        } catch Err.http(let status, _, _) {
            return TokenReleaseOutcome(replyStatus: status)
        } catch Err.missingTable(_) {
            // Only thrown for an error reply naming a missing table: the server ran nothing.
            return .refused
        } catch {
            // No reply: offline, timed out, or cancelled while it was out.
            return .unknown
        }
    }

    /// How long the launch release waits for its reply. Short, because until it is settled a
    /// sign-in's register has to be sent again later (#298 B1).
    static let tokenReleaseTimeout: TimeInterval = 10

    /// Log out's delete, sent with the session log out already took off this phone. If its access
    /// token has lapsed, the held refresh token is swapped once and the delete retried with the new
    /// access token (BB-38); a refused session has no refresh token, so its access token is sent
    /// once and that's all. Nothing is stored: the phone stays signed out whatever happens here,
    /// and a cancelled delete (log out stopped waiting) isn't retried. True when the server took it.
    @discardableResult
    func deleteDeviceToken(_ token: String, endingSession session: EndingSession) async -> Bool {
        func delete(_ bearer: String) async throws {
            _ = try await call("/rest/v1/device_tokens", method: "DELETE", params: ["token": "eq.\(token)"],
                               prefer: "return=minimal", bearer: bearer)
        }
        do {
            try await delete(session.accessToken)
            return true
        } catch {
            guard Self.isExpiredSessionError(error), !Task.isCancelled,
                  let fresh = await renewEndingSession(session), !Task.isCancelled else { return false }
            return (try? await delete(fresh)) != nil
        }
    }

    /// True for an error reply that says the access token expired or wasn't accepted.
    static func isExpiredSessionError(_ error: Error) -> Bool {
        guard case let Err.http(status, code, message) = error else { return false }
        return status == 401 || code == "PGRST301" || code == "PGRST303"
            || message.lowercased().contains("jwt expired")
    }
}
