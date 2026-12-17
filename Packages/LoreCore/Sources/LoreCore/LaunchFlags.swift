import Foundation

/// Compile-time switches for work that is merged but not launched yet, so main stays shippable.
/// A new flag is usually on in Debug builds (simulator runs, CI tests, PR screenshots) and off in
/// Release (TestFlight and the App Store) until it is turned on here.
/// Named `LaunchFlags` because #198 defines `FeatureFlags` (a struct).
public enum LaunchFlags {
    /// Explore v1 (mockups/people-search R7–R9): the 5-slot tab bar (Feed · Explore · + ·
    /// Activity · Profile), the Explore map with the people-first search, and the Activity inbox.
    /// Explore ships at launch, so this is on in every build, Debug and Release.
    /// Off would mean the 3-slot tab bar and Find friends, as before.
    public static let exploreTab = true

    /// Profile v2 (profile-spec, Dec 16): Feed · Explore · + · Lists · Profile with Activity as
    /// Feed's bell (nav v2, #296), and the People · Nights · Gallery profile with the circle web
    /// (#300). Ships at launch (Noah, Dec 16), so this is on in every build, Debug and Release.
    /// Off would mean the Activity tab and the old Profile layout, as before. Needs `circle` and
    /// `nights_together` on the server (#299); without them the People tab is empty, never broken.
    public static let profileV2 = true

    /// Overlapping nights (#205): "New group from here" on Who was there?, one "Add the 2 stops I was at"
    /// on a friend's night (in place of Rank it too), the shared night's verdict line and route with
    /// faces, the "both at" moment, morning "You too?" lines, one-tap Leave and the Settings > Privacy
    /// "Link my nights with friends automatically" switch. Off in every build until it is turned on
    /// here. Needs the overlapping-nights functions on the server (`add_stop_to_my_night`,
    /// `link_my_night`, `shared_night`, `leave_shared_night`, `users.auto_link_nights`).
    public static let overlappingNights = false
}
