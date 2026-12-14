import Foundation

/// Compile-time switches for work that is merged but not launched yet, so main stays shippable.
/// #205's overlapping nights stay off. #200's QR code and ask-a-friend flags went with the add
/// sheet they lived in (the Who was there search replaced it). Named `LaunchFlags` in this test
/// build because #198 already defines `FeatureFlags` (a struct).
public enum LaunchFlags {
    public static let overlappingNights = false

    /// Explore v1 (#239, mockups/people-search R7–R9): the 5-slot tab bar (Feed · Explore · + ·
    /// Activity · Profile), the Explore map with the people-first search, and the Activity inbox.
    /// On in Debug builds, off in Release. Off: the 3-slot tab bar and Find friends, as before.
    #if DEBUG
    public static let exploreTab = true
    #else
    public static let exploreTab = false
    #endif
}
