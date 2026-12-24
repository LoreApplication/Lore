import AuthenticationServices
import CryptoKit
import Foundation
import Security

/// The parts of Sign in with Apple the app and the App Clip share: the request's nonce, and what
/// Apple's sheet answered. Compiled into both targets, so it uses nothing of either.
enum AppleSignIn {
    /// Asks for the name and email, with a nonce. Returns the raw nonce for Supabase, which checks it
    /// against the hash Apple puts in the identity token.
    static func prepare(_ request: ASAuthorizationAppleIDRequest) -> String {
        let raw = randomNonce()
        request.requestedScopes = [.fullName, .email]
        request.nonce = hashed(raw)
        return raw
    }

    static func hashed(_ raw: String) -> String {
        SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func randomNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    struct Answer: Equatable {
        let idToken: String
        /// Apple gives the name only the first time someone uses Lore, and only if they share it.
        let givenName: String?
        let familyName: String?
    }

    enum Outcome: Equatable {
        case answer(Answer)
        /// The sheet was closed: nothing to say.
        case cancelled
        case failed
    }

    static func read(_ result: Result<ASAuthorization, Error>) -> Outcome {
        switch result {
        case let .failure(error):
            return (error as? ASAuthorizationError)?.code == .canceled ? .cancelled : .failed
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let data = credential.identityToken, let token = String(data: data, encoding: .utf8) else {
                return .failed
            }
            return .answer(Answer(idToken: token, givenName: credential.fullName?.givenName,
                                  familyName: credential.fullName?.familyName))
        }
    }
}
