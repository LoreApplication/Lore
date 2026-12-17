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

    /// Profile v2 (profile-spec, Dec 16). Off in every build; off means main's behavior exactly.
    public static let profileV2 = false

    /// Lists v2: lists the person makes ("Next bar crawl") and saves places to, on the Lists tab.
    /// Off in every build. Needs the `lists` and `list_items` tables
    /// (supabase/migrations/20261217150000_lists.sql), which are not applied yet, and only shows
    /// when `profileV2` is on too.
    public static let listsV2 = false

    /// Overlapping nights (#205): "New group from here" on Who was there?, one "Add the 2 stops I was at"
    /// on a friend's night (in place of Rank it too), the shared night's verdict line and route with
    /// faces, the "both at" moment, morning "You too?" lines, one-tap Leave and the Settings > Privacy
    /// "Link my nights with friends automatically" switch. On in every build, Debug and Release:
    /// Ben turned it on for launch on Dec 16. Needs the overlapping-nights functions on the server
    /// (`add_stop_to_my_night`, `link_my_night`, `shared_night`, `leave_shared_night`,
    /// `users.auto_link_nights`), which are live (migrations overlapping_nights,
    /// overlap_shared_hardening, leave_delete_night and leave_delete_night_fixes).
    /// Off would mean every screen's old view (Rank it too, no shared section), as before.
    public static let overlappingNights = true
}
