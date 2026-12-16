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

    /// Overlapping nights (#205): "New group from here" on Who was there?, one "Add the 2 stops I was at"
    /// on a friend's night (in place of Rank it too), the shared night's verdict line and route with
    /// faces, the "both at" moment, morning "You too?" lines, one-tap Leave and the Settings > Privacy
    /// "Link my nights with friends automatically" switch. Off in every build until it is turned on
    /// here. Needs the overlapping-nights functions on the server (`add_stop_to_my_night`,
    /// `link_my_night`, `shared_night`, `leave_shared_night`, `users.auto_link_nights`).
    public static let overlappingNights = false

    /// Profile v2 (Noah's mockups, Dec 16; docs in the PR): yours and other people's profiles get
    /// People · Nights · Gallery tabs, the circle web (tap a face to walk to their circle, with
    /// breadcrumbs; tap a line for the nights those two shared), a month calendar over the
    /// timeline, a photo grid, and "You and Ben · 3 weekends in a row" on a friend's profile.
    /// Off in every build until it is turned on here: off, Profile is exactly as on main. Needs
    /// the `circle` and `nights_together` functions on the server; without them the People tab
    /// is just empty.
    public static let profileV2 = false
}
