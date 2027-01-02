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

    /// The week's rhythm (Dec 19 mockup, "week = yes"): the Feed and Explore lead with last
    /// week early in the week, your saved places on Thursday and Friday and tonight at the
    /// weekend; the feed keeps going to "You're all caught up"; saved places are dots on the map;
    /// "Send the plan". On in every build, Debug and Release. No new push. "Send the plan" stores
    /// plans and joins (a new data type), so before a build with it ships: apply
    /// supabase/migrations/20261220120100_plan_joins.sql (until then the plan goes out as text
    /// with no link) and 20261222120000_plan_expiry_cleanup.sql (deletes plans after 3 days and
    /// lists the plans you joined), put up the plan link's page (/Lore/plan.html) and add `/Lore/plan*` to the
    /// site file so the link opens Lore, and update the published privacy policy. Off would mean
    /// the Feed and Explore as before, the same every day.
    public static let weekRhythm = true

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
    /// hour (`DeepvisionFeedback`, `deepvision_feedback`). On in every build, Debug and Release:
    /// Ben turned it on on Dec 20. It is a new data type on Lore's server, so two things have to
    /// be done before a build with it ships: apply
    /// supabase/migrations/20261220120000_deepvision_feedback.sql (until then the call fails and
    /// the answer is lost, nothing else), and update the published privacy policy and the App
    /// Store label (docs/privacy-policy.md and docs/app-store.md say it already). Off would mean
    /// nothing is held and nothing is sent.
    public static let deepvisionFeedback = true

    /// Deepvision's closer look: for a stop the guess can't call (the top two places about as
    /// likely as each other, or one whose hours the phone can't guess), and only then, the app
    /// asks Lore's server for the listed opening hours of its top three places, and the server
    /// asks Google Places for the ones it hasn't cached in the last day (`SupabasePlaceEnrichmentProvider`,
    /// supabase/functions/deepvision-place-enrich). On in every build, Debug and Release, since
    /// Dec 20 (Ben asked for it wired in). It sends the names and pins of up to three public
    /// places near an unsaved stop to Lore's server, and from there to Google with nothing about
    /// who asked. Before a build with it ships: apply
    /// supabase/migrations/20261220150000_deepvision_place_cache.sql, deploy the
    /// function and set GOOGLE_PLACES_API_KEY (until then the call fails or answers "fallback",
    /// and after two failures the app stops asking until it's opened again), and update the
    /// published privacy policy (docs/privacy-policy.md names Google as a service provider now).
    /// Off would mean nothing is asked, and every place keeps the phone's own guess at its hours.
    public static let deepvisionPlaces = true

    /// Your take for theirs: on a friend's night you were on, the others' takes and the night's favorite
    /// wait until you've added yours. What the server sends doesn't change. Off would mean they show at
    /// once, as before.
    public static let takesWaitForYours = true

    /// A friend's invite is the night (Noah, Dec 30 2026): one text, one link, one button, "I was there".
    /// In the app a link to a night you're on opens it with that button, which asks "How was the night?"
    /// once, then at most one face-off, then your card; each place is ranked later, from the night's page.
    /// In the App Clip the night comes first, then your name and Apple, then the same one tap. The web
    /// page's "I was there" comes along through an install. Who may claim or ask doesn't change, and
    /// nothing on the server does. Off would mean the takes on the invite, your photos first, and every
    /// place ranked before the night, as in 1.0.
    public static let inviteIsTheNight = true

    /// Sign-up ends on one night (Noah, Dec 30 2026; `SimpleStart`): name and account on one page, the
    /// best night in your photos, one tap for how it was, its card, then the feed. Contacts, location and
    /// notifications leave sign-up and are asked for when they're first useful. No new data. Off would
    /// mean the six steps, as before.
    public static let simpleSignUp = true

    /// Adding a night is three short screens (Noah, Dec 31 2026): where you went, who was there, its name.
    /// What's saved, the draft and ranking don't change. Off would mean the one page that asks all of it.
    public static let nightInSteps = true

    /// On those three screens, one night sky across the top fills in as you answer (`NightSkyBuild`): a star
    /// for each place, the faces, then the name. Nothing new is saved. Off would mean the ribbon of times
    /// over the places, as `nightInSteps` had it.
    public static let nightSkyBuilds = true

    /// A night card's photo, in the feed and in a profile's nights, fills the card's width (Noah, Dec 31 2026: "they're
    /// a bit small"). The map has its own strip under it (`feedCardMap`) and is on
    /// the night's page, and leads the card of a night with no photo. Off would mean them side by side.
    public static let bigFeedPhotos = true

    /// A swipe down closes a night or a photo that fills the screen, back to where you were (Noah, Jan 1 2027;
    /// `SwipeDownClose`). Off would mean Close, or iPhone's own way where it has one.
    public static let swipeDownCloses = true

    /// Under that photo, in both, the route on its map, across the card (Noah, Jan 1 2027: "i want to show the map too and
    /// not cover or shrink the photo"). Off would mean the photo alone. Nothing without `bigFeedPhotos`.
    public static let feedCardMap = true

    /// A swipe across that photo goes through all of the night's (Noah, Jan 1 2027: "you should be able to scroll
    /// through pictures if you want"). Off would mean they only take turns. Nothing without `bigFeedPhotos`.
    public static let feedPhotoSwipe = true

    /// A night's comments as a conversation (Noah, Jan 1 2027): faces and bubbles, yours on the right, in a
    /// sheet that opens halfway with the night at its top. A comment shows as you send it, and one that
    /// doesn't send stays. Off would mean the plain list, as in 1.0.
    public static let commentBubbles = true

    /// Who was at which place (Noah, Jan 1 2027): a tap on the faces at a place of your own night changes them.
    /// Everyone is at every place until you say otherwise. Nothing on the server changes. Off would mean
    /// "New group from here" in the people search, and no way to change it once the night is saved.
    public static let peopleAtPlaces = true
}
