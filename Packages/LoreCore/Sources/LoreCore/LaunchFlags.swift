import Foundation

/// Compile-time switches for work that is merged but not launched yet, so main stays shippable.
/// Each is on in Debug builds (simulator runs, CI tests, PR screenshots) and off in Release
/// (TestFlight and the App Store) until it is turned on here.
public enum LaunchFlags {
    /// Explore v1 (mockups/people-search R7–R9): the 5-slot tab bar (Feed · Explore · + ·
    /// Activity · Profile), the Explore map with the people-first search, and the Activity inbox.
    /// Off: the 3-slot tab bar and Find friends, as before.
    #if DEBUG
    public static let exploreTab = true
    #else
    public static let exploreTab = false
    #endif
}
