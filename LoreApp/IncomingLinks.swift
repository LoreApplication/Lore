import UIKit
import LoreCore

/// Links that open Lore, and the invite that survives an App Store install.
///
/// Universal Links: the site file at https://loreapplication.github.io/.well-known/apple-app-site-association
/// sends `/Lore/invite*` and `/Lore/reset-password.html` to the app (entitlement
/// `applinks:loreapplication.github.io`). SwiftUI may deliver one through `onContinueUserActivity`
/// or `onOpenURL`; `LoreApp` sends both here, and `RepeatedLinkFilter` drops the same link arriving
/// twice, because a password-reset code works only once.
///
/// Deferred invite: on the first launch after installing, signed out, `deferredInvite` looks for
/// the invite page's address that "Copy invite and get Lore" put on the pasteboard
/// (`DeferredInvite` in LoreCore). It reads the pasteboard only when iOS says it holds a web
/// address, and only once, so nothing else ever brings up the paste prompt.
enum IncomingLinks {
    private static var filter = RepeatedLinkFilter()

    /// False for a link SwiftUI already handed over a moment ago.
    static func isNew(_ url: URL) -> Bool { filter.isNew(url) }

    /// A web address that isn't the invite page. The site file sends only the invite page and the
    /// reset page here, but nothing else is trusted to be them. (The reset page is checked first.)
    static func isUnhandledWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        return InviteLink.parse(url) == nil
    }

    /// A place shared from Maps, for "Save to Want to try" (Maps import): `lore://save?url=<Maps
    /// link>` or `lore://save?name=…&ll=lat,lng`, or an Apple Maps or Google Maps link handed
    /// straight to the app. Nil for every other link (`MapsLink` in LoreCore).
    static func mapsPlace(_ url: URL) -> SharedMapsPlace? { MapsLink.incoming(url) }

    /// Simulator tests, UI tests and screenshot runs never look at the pasteboard: a paste prompt
    /// would sit over the screen.
    static var pasteboardCheckAllowed: Bool {
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-Lore") }) { return false }
        #endif
        return true
    }

    /// The invite to fill sign-up with at launch: one kept from an earlier launch, else (first
    /// launch only, signed out) one on the pasteboard, which is then kept. Nil when there is none.
    /// `wanted` is asked again just before the pasteboard is read and before anything is kept: a
    /// Universal Link that opened the app brings its own invite, and then the pasteboard is never
    /// read (no paste prompt) and a different invite on it is never kept.
    @MainActor
    static func deferredInvite(signedIn: Bool,
                               wanted: () -> Bool = { true },
                               store: DeferredInvite = DeferredInvite(),
                               pasteboard: UIPasteboard = .general) async -> InviteLink? {
        guard pasteboardCheckAllowed else { return nil }
        let due = store.pasteboardCheckDue(signedIn: signedIn)
        if signedIn { return nil }
        if let kept = store.current() { return kept }
        // hasStrings and detectPatterns don't show the paste prompt; reading `string` does.
        guard due, wanted(), pasteboard.hasStrings else { return nil }
        let patterns: Set<PartialKeyPath<UIPasteboard.DetectedValues>> = [\.probableWebURL]
        let looksLikeWebURL = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            pasteboard.detectPatterns(for: patterns) { (result: Result<Set<PartialKeyPath<UIPasteboard.DetectedValues>>, Error>) in
                let found = (try? result.get())?.contains(\.probableWebURL) ?? false
                done.resume(returning: found)
            }
        }
        guard wanted(),
              let invite = DeferredInvite.invite(looksLikeWebURL: looksLikeWebURL, read: { pasteboard.string })
        else { return nil }
        store.save(invite)
        return invite
    }
}
