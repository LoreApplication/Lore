import Foundation

/// Whether to try loading the signed-in user's history now: at launch, coming back to the
/// foreground, on reconnect, or when a night is held because the history isn't in yet.
///
/// The launch load can fail (e.g. offline), and until it succeeds the library reads empty, so
/// anything gated on it (like Profile's Get started card, or ranking a new night) waits. Retry
/// only when signed in and the history hasn't loaded yet. A load already running is not doubled:
/// `RetryLoop` never runs two tries at once, it runs one more when asked during a try.
///
/// A local change no longer blocks the retry (it used to, because a load replaced the whole
/// local database and dropped a night logged offline). A load now merges: nights the phone still
/// has to send are kept at their ranks (`mergeLibrary`), so retrying can't lose them.
public func shouldRetryLibraryLoad(signedIn: Bool, libraryLoaded: Bool) -> Bool {
    signedIn && !libraryLoaded
}

/// What to do with a library load that just came back from the server.
public enum LibraryLoadOutcome: Equatable {
    /// Merge the server's history into the local database: the server's nights, with the nights
    /// still waiting to be sent put back at their ranks (`mergeLibrary`).
    case merge
    /// Something changed on the phone while the load ran (an edit, a re-rank, a new night), so
    /// the result may be older than that change. Drop it and load again once the change's
    /// server writes have gone out.
    case loadAgain
    /// Hold the result until the ranking screen closes, then decide again.
    case waitForRanking
}

/// Decides what a finished library load does to the local database.
///
/// A ranking screen (the add flow's rank step, re-rank) works on a copy of the database taken
/// when it opened, and saving writes that copy back. A load applied under it would be
/// overwritten on Save, so the library would vanish from the screen until relaunch. So while
/// one is open the result waits, and is decided again when it closes: merged if nothing was
/// saved, loaded again if a night or a re-rank was.
public func libraryLoadOutcome(editedSinceLoadStarted: Bool, rankingInProgress: Bool) -> LibraryLoadOutcome {
    if rankingInProgress { return .waitForRanking }
    return editedSinceLoadStarted ? .loadAgain : .merge
}
