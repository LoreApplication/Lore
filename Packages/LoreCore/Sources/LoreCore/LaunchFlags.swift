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

    /// Lists v2: lists the person makes ("Next bar crawl") and saves places to, on the Lists tab.
    /// Ships at launch (Noah, Dec 17), so this is on in every build, Debug and Release. Needs the
    /// `lists` and `list_items` tables (supabase/migrations/20261217150000_lists.sql, live), and
    /// only shows when `profileV2` is on too.
    public static let listsV2 = true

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

    /// Explore v2 (item 12): sharing a night to a group chat ends "We should do this 🙌" instead of
    /// "This, tonight? 👀". Text only, through the iOS share sheet; no new server data. Ships at
    /// launch (Noah, Dec 17), on in every build. "Posting tonight's plans" is not built: it would
    /// store plans on the server (a new data type), so it needs Ben and Noah's call first.
    public static let exploreV2 = true

    /// Deepvision's crowd and friends hints: the app asks `deepvision_signals` what Lore's crowd
    /// and your friends logged around each stop of a night it's guessing, and the guess uses it
    /// (`DeepvisionCrowd`). On in every build, Debug and Release: Ben turned it on on Dec 19.
    /// It sends where an unsaved stop was (rounded to about 11 m, from a visit or a photo) to
    /// Lore's server, so two things have to be done before a build with it ships: apply
    /// supabase/migrations/20261219140000_deepvision_signals.sql (until then the call fails and
    /// the guess goes on without those hints), and update the published privacy policy and the
    /// App Store label (docs/privacy-policy.md and docs/app-store.md say it already). Off would
    /// mean nothing is sent and the guess goes on without those hints.
    public static let deepvisionCrowd = true

    /// Deepvision's motion hint on the morning draft: the phone's own record of when it was
    /// still, on foot or riding (Core Motion), so a visit the phone rode through isn't offered as
    /// a stop and a photo from the cab doesn't make one. On in every build, Debug and Release:
    /// Ben turned it on on Dec 19. iOS asks for Motion & Fitness the first time a draft is built,
    /// and there's no screen yet that explains it first. Read on the phone only; never sent or
    /// kept. Off would mean it's never read and never asked for.
    public static let deepvisionMotion = true

    /// Deepvision's correction feedback (v2): when someone settles what a stop was (taps the
    /// second or third choice, changes the place, or keeps the guess) and then keeps the night,
    /// the app tells Lore's crowd data which place it was, with where the stop's photos or visit
    /// were (rounded to about 11 m), how high up, how vague the fix was and the time to a quarter
    /// hour (`DeepvisionFeedback`, `deepvision_feedback`). Built and turned OFF in every build,
    /// Debug and Release, because it is a new data type on Lore's server: today a correction
    /// stays on the phone, and the privacy policy says so. Before turning it on: Ben and Noah's
    /// call, apply supabase/migrations/20261220120000_deepvision_feedback.sql, and update the
    /// privacy policy and the App Store label (docs/app-store.md lists the wording to change).
    /// Off means nothing is held and nothing is sent.
    public static let deepvisionFeedback = false
}
