import Foundation

/// Whether coming back to the foreground should retry loading the signed-in user's library.
///
/// The launch load can fail (e.g. offline), and until it succeeds the library reads empty, so
/// anything gated on it (like Profile's Get started card) stays hidden. Retry only when signed
/// in, the library hasn't loaded yet, and no load is already running.
///
/// Never after a local change (`hasLocalEdits`): a successful load replaces the whole local
/// database, so a night logged since launch would vanish from the phone. After an offline
/// launch that night's save failed too, so it exists nowhere else.
public func shouldRetryLibraryLoad(signedIn: Bool, libraryLoaded: Bool, loadInFlight: Bool,
                                   hasLocalEdits: Bool) -> Bool {
    signedIn && !libraryLoaded && !loadInFlight && !hasLocalEdits
}
