import Foundation

/// What the add flow's rank step shows.
public enum RankStepGate: Equatable {
    /// The library has loaded: rank the new night against it.
    case rank
    /// The library is loading (or about to): wait.
    case loading
    /// The last load failed, or finished without applying the library (a local change kept it
    /// out), and none is running: offer Try again.
    case failed
}

/// Decides whether the add flow may start ranking a new night.
///
/// A new night is ranked against every night (and each stop against every stop in its
/// category) already in the library. Until the signed-in user's nights have loaded, the local
/// library is empty, so ranking then put the night at "#1 of 1" and saved it at rank 0 on top of
/// the real #1. So ranking waits until the library has loaded: while a load runs (or before the
/// first one starts) it shows loading, and after a failed load it offers a retry.
public func rankStepGate(libraryLoaded: Bool, loadInFlight: Bool, lastLoadFailed: Bool) -> RankStepGate {
    if libraryLoaded { return .rank }
    if lastLoadFailed && !loadInFlight { return .failed }
    return .loading
}
