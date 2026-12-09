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

/// What to do with a library load that just came back from the server.
public enum LibraryLoadOutcome: Equatable {
    /// Replace the local database with the server's.
    case apply
    /// Keep the local database: it changed while the load ran (a new night, an edit).
    case keepLocal
    /// Hold the result until the ranking screen closes, then decide again.
    case waitForRanking
}

/// Decides what a finished library load does to the local database.
///
/// A ranking screen (the add flow's rank step, re-rank) works on a copy of the database taken
/// when it opened, and saving writes that copy back. A load applied under it would be
/// overwritten on Save, so the library would vanish from the screen until relaunch. So while
/// one is open the result waits, and is decided again when it closes: applied if nothing was
/// saved, kept out if a night or a re-rank was.
public func libraryLoadOutcome(editedSinceLoadStarted: Bool, rankingInProgress: Bool) -> LibraryLoadOutcome {
    if rankingInProgress { return .waitForRanking }
    return editedSinceLoadStarted ? .keepLocal : .apply
}
