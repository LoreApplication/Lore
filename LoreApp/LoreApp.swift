import SwiftUI
import CoreLocation
import LoreCore

@main
struct LoreApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var auth = AuthModel()
    @StateObject private var location = LocationManager.shared
    /// The remote "please update" switch (app_config.min_ios_version).
    @StateObject private var updateGate = UpdateGate()
    @Environment(\.scenePhase) private var scenePhase
    /// Settings → Display → Appearance.
    @AppStorage(FirstRunIntroStore.key) private var introWatched = false
    @AppStorage(AppearancePreference.storageKey)
    private var appearanceRaw = AppearancePreference.defaultValue.rawValue

    init() {
        // Ends when RootView (or, signed out, LoginView) first appears.
        PerfSignpost.beginLaunch()
        #if DEBUG
        // Unit tests and screenshots never reach the live project. First, so a stub or the fake
        // server, registered later, is asked before it.
        LiveServerBlock.installIfNeeded()
        // Simulator tests: `-LoreFakeServer <scenario>` swaps Supabase for an in-memory fake
        // before anything reads the session. Does nothing without that launch argument.
        FakeServer.activateFromLaunchArguments()
        // Screenshot hook for the signed night photo screens: made-up nights, no network.
        if PhotoShots.isOn { PhotoShots.prepare(); return }
        #endif
        // Crash and error reporting: MetricKit diagnostics and app errors, sent to Supabase.
        #if DEBUG
        // Screenshot runs stay off the network.
        if ScreenshotHarness.screen == nil { ErrorReporter.start() }
        // "-dark" screens are taken in Dark mode, every other screen in Light.
        if let screen = ScreenshotHarness.screen { ScreenshotHarness.setAppearance(for: screen) }
        RankShotScreen.prepareAppearance()
        ScreenshotHarness.prepareNightAppearance()
        ShotXLFollowup.prepareAppearance()
        WhatsNewShot.prepareAppearance()
        #else
        ErrorReporter.start()
        #endif
        // Someone who added their take in the App Clip and then installed Lore: already signed in
        // (docs/app-clip.md). Before AuthModel first reads the session.
        SupabaseAPI.shared.importClipHandoff()
        // Photos and avatars have their own cache, by photo and not by link (`PhotoLoader`). This one
        // is for what little else the server lets a phone keep.
        URLCache.shared = URLCache(memoryCapacity: 10 * 1024 * 1024,
                                   diskCapacity: 20 * 1024 * 1024)
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if PhotoShots.isOn {
                PhotoShotsScreen()
                    .tint(Theme.accent)
                    .foregroundColor(Theme.text)
            } else {
                app
            }
            #else
            app
            #endif
        }
    }

    private var app: some View {
        Group {
            #if DEBUG
            if let screen = ScreenshotHarness.screen {
                ScreenshotHarness(screen: screen, auth: auth)
            } else {
                signedInOrOut.modifier(NewYearsHost())
            }
            #else
            signedInOrOut.modifier(NewYearsHost())
            #endif
        }
        .overlay {
            if updateGate.mustUpdate { UpdateRequiredView() }
        }
        // Over sheets too: an open one covered the overlay, and Lore went on being used under it.
        .onChange(of: updateGate.mustUpdate) { _, must in UpdateRequiredWindow.shared.show(must) }
        .task { await updateGate.check() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await updateGate.check() } }
        }
        .tint(Theme.accent)
        .foregroundColor(Theme.text)
        // Every small wait is the feed's loading drawing (LoreLoader.swift). Sheets take it from here.
        .progressViewStyle(RouteProgressStyle())
        #if DEBUG
        // Simulator tests (fake server): a stop's Google Maps link would open Safari and leave
        // Lore, and coming back timed out (chaos seed 101 tapped the highlight star on leo's
        // night). Keep web links inside the app while the fake server is on.
        .environment(\.openURL, OpenURLAction { url in
            if FakeServer.isActive, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return .handled
            }
            return .systemAction
        })
        #endif
        // Light, Dark, or nil to follow the phone. Login, sheets and pushed screens all
        // sit under this.
        .preferredColorScheme(AppearancePreference(stored: appearanceRaw).colorScheme)
        .onChange(of: appearanceRaw, initial: true) { _, raw in
            AppearancePreference(stored: raw).applyToWindows()
        }
        .onOpenURL { url in openIncoming(url) }
        // Universal Links (the invite, plan and reset pages; IncomingLinks). SwiftUI can hand
        // one to onOpenURL instead, so both go to `openIncoming`, which drops a repeat.
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let url = activity.webpageURL { openIncoming(url) }
        }
        // The phone was unlocked, or the app came forward. Both matter only when the Keychain
        // couldn't be read or written earlier.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)
            .merge(with: NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification))) { _ in
            SupabaseAPI.shared.vault.retryFailedWrite()
            auth.recheckStoredSession()
            // A photo from sign-up that couldn't be sent then.
            Task { await OwnPhoto.shared.send() }
            // Photos for friends' nights that were still on their way when Lore was left.
            Task { await FriendNightPhotos.shared.resume() }
        }
        .sheet(isPresented: $auth.passwordRecoveryPending) {
            SetNewPasswordView(auth: auth)
        }
        // A new email's link opened Lore: one line, over a sheet too (Settings may be up).
        .onChange(of: auth.emailNotice) { _, line in
            guard let line else { return }
            NoticeAlert.show(line)
            auth.emailNotice = nil
        }
        .task {
            // Before anything else can ask for a night: the one a link brought last time.
            auth.restoreHeldNight()
            // Signed in at launch. Sign-in, sign-up and a new password call the same thing
            // themselves (AuthModel), so someone who signs in later is asked too.
            if auth.isLoggedIn {
                location.sessionDidStart()
                // A name typed at sign-up that couldn't be sent then.
                Task { await FirstRunName.send() }
                // An invite link's night that couldn't be claimed before (offline, or the
                // server didn't have the function yet).
                await auth.claimPendingNight()
            } else {
                // A log out cut short can have left this phone's push-token row on the server.
                HomeWidget.clearIfSignedOut()
                OfflineCopies.clearIfSignedOut()
                await PushManager.shared.finishPendingTokenDeleteAtLaunch()
            }
        }
        .task {
            // An invite that came through the App Store install (the invite page's "Copy invite
            // and get Lore"): fills in sign-up as the link itself would. A link that opened the
            // app already brought its own code, and wins.
            // A link that already brought a code means no pasteboard read (and no paste prompt).
            if let invite = await IncomingLinks.deferredInvite(
                   signedIn: auth.isLoggedIn,
                   wanted: { auth.pendingInviteCode.isEmpty && !auth.isLoggedIn }),
               auth.pendingInviteCode.isEmpty, !auth.isLoggedIn {
                handleLink(invite.webURL)
            }
        }
        .task {
            // A session left by a sign-up that stopped partway has no profile: sign out
            // and send the person back to the sign-up form to finish it.
            await auth.signOutIfSignUpUnfinished()
        }
    }

    @ViewBuilder
    private var signedInOrOut: some View {
        if auth.isLoggedIn {
            // A reset link for another account switches accounts without a log out:
            // a new identity gives the new account its own RootView and AppModel.
            RootView(auth: auth)
                .id(auth.accountSwitches)
        } else if FirstRunIntro.shows(hasHadAccount: AccountOnThisPhone().hasHadAccount,
                                      watched: introWatched), !MotionEnv.still {
            // First run's 7 seconds, once, before the sign-up form. Not under test or in
            // screenshots, which open on the form (`FirstRunIntroShot` shows the intro itself).
            FirstRunIntroView { introWatched = true }
                .onAppear { PerfSignpost.endLaunch() }
        } else {
            // A new install opens on Sign up; a phone that has had an account, on Log in.
            LoginView(auth: auth, startsOn: LoginView.firstMode(hasHadAccount: AccountOnThisPhone().hasHadAccount),
                      asksName: true)
                .onAppear { PerfSignpost.endLaunch() }
        }
    }

    /// Every link that opens the app: lore:// links, and Universal Links to the invite page, the
    /// plan page and the reset page.
    private func openIncoming(_ url: URL) {
        guard IncomingLinks.isNew(url) else { return }
        if PasswordResetLink.isResetLink(url) {
            Task { await auth.handlePasswordResetLink(url) }
        } else if PlanLink.isPlanLink(url) {
            // A plan a friend sent: joined once signed in (`PlanJoinHost`). A link cut short on the
            // way has no token, and is answered as a plan that isn't open.
            auth.pendingPlanToken = PlanLink.parse(url)?.token ?? ""
        } else if let plan = PlanPageLink.planId(from: url) {
            // A plan of yours, from the Home Screen widget.
            if auth.isLoggedIn { PlanPageRouter.shared.planId = plan }
        } else if let place = IncomingLinks.mapsPlace(url) {
            // A place shared from Maps (lore://save…): "Save to Want to try" once signed in.
            Task { @MainActor in MapsSaveRouter.shared.open(place) }
        } else if !IncomingLinks.isUnhandledWebLink(url) {
            handleLink(url)
        }
    }

    /// Invite and night links.
    private func handleLink(_ url: URL) {
        auth.holdLink(url)
        // A link tapped now replaces an invite kept from an App Store install: on a later
        // signed-out launch that kept one would otherwise come back and overwrite this link's
        // claim token. (Not when the call comes from the deferred invite itself.)
        // Signed out, the code is then kept on disk too, as a pasted invite is (`DeferredInvite`):
        // `holdLink` only keeps it in memory, so leaving to find a password and coming back to a
        // closed app emptied the code box. Sign-up and log-in clear it.
        if !auth.isLoggedIn, Invite.code(from: url) != nil || Invite.claimToken(from: url) != nil,
           DeferredInvite().current()?.webURL != url {
            DeferredInvite().clear()
            if let code = Invite.code(from: url) {
                DeferredInvite().save(InviteLink(code: code, claimToken: Invite.claimToken(from: url), nightId: nil,
                                                saidThere: InviteLink.saidThere(from: url)))
            }
        }
        // lore://invite/CODE?t=TOKEN: someone added this person to a night. Kept until it is
        // claimed after sign-up or log-in; claimed now if they're already signed in.
        if let token = Invite.claimToken(from: url) {
            PendingClaimStore().save(token)
            // "I was there", tapped on the web page: kept with the spot, so it isn't asked again.
            if InviteLink.saidThere(from: url) { SaidThereStore().save(token: token) }
            if auth.isLoggedIn { Task { await auth.claimPendingNight() } }
        }
    }
}

#if DEBUG
/// Debug builds only: screens for PR screenshots, opened with the launch arguments
/// `-LoreShotScreen <name>`. Never signs in and makes no network calls (no account, so the
/// friend list and error reporting don't run). Not in Release builds.
///
/// - `log-draft`: New night out with a night entered (which saves it as the draft).
/// - `log-discard`: the same, then the X is tapped, so "Finish this night later?" shows.
/// - `log-reopen`: New night out opened empty, so it puts back the draft the last run saved.
/// - `log-empty`: no draft on the phone, New night out opened empty.
/// - `lognight-step-where`, `lognight-step-who`, `lognight-step-name` (`-dark`): the three screens of adding a night.
/// - `place-who-sheet`, `-just-you`, `-all`, `place-who-add`, `place-who-night`, `place-who-linked`,
///   `place-who-linked-sheet` (`-dark`): who was at which place.
/// - `lognight-sky-one`, `lognight-sky-full`, `lognight-sky-name` (`-dark`): the night on the sky over them.
/// - `log-empty-dark`: the same empty name field, in Dark mode.
/// - `log-draft-dark`: New night out with a named night, in Dark mode.
/// - `log-empty-close`: the app's real tabs (`RootView`, on the feed, with made-up nights), New
///   night out opened empty from there, then the X tapped: it closes with no dialog, back to the
///   feed.
/// - `log-keep-editing`: `log-discard`, then Keep editing: still on the filled form.
/// - `log-discard-close`: the real tabs again, New night out opened on a saved draft, then the X
///   and Discard: back to the feed.
/// - `log-discard-reopen`: `log-discard`, then Discard, then New night out opened again, empty.
/// - `tap-targets`: the text buttons raised to a 44pt tap area, each outlined with its size.
/// - `tap-targets-plain`: the same buttons without the outlines, as the app draws them.
/// - `night`: the night a link opens, as its owner sees it (with Share link).
/// - `night-friend`: the same night, as someone tagged on it sees it.
/// - `night-public`: the same night, as someone signed in who isn't tagged and doesn't follow
///   its owner sees it: the public version, with a Follow button.
/// - `first-run-name` (`-photo`, and `-dark`): your name, username and photo at sign-up.
/// - `first-run-follow` (`-approved`, `-unsaved`, and `-dark`): "Who can follow you?" at sign-up.
/// - `night-gone`: a night link to a night that can't be shown.
/// - `night-held`: the login screen while it holds a night link.
/// - `side-photos-found`, `-ask`, `-none`, each `-dark` too: your photos, first in adding your side.
/// - `added-night`, `added-night-dark`, `added-night-noshots`: "Noah added you to a night".
/// - `invite-who` (`-dark`, `-light`), `invite-who-added`, `invite-who-new` (`-dark`),
///   `invite-who-new-picked`, `invite-who-story-hint`: "Who was there?" after ranking, as in the
///   invite mockup (the invite loop, WhoSuggestions.swift). Dark unless `-light`.
/// - `invite-activity-ask` (`-light`), `invite-night-ask` (`-light`), `invite-night-asked`:
///   "Jules asked to be added" with Add and Ignore, and the asker's side (NightAsks.swift).
/// - `prompts-activity`, `prompts-activity-more` (each `-dark`): Activity with the rows Lore works
///   out itself (ActivityPromptRows.swift).
/// - `route-were-you-there`, `route-added` (each `-dark`): your night's shared route with "I was there"
///   on a friend's stop, and that stop once it's yours (RouteWereYouThereViews.swift).
/// - `signup-first-launch`: a new install's first screen, Sign up. `signup-invited` (`-dark`):
///   sign-up opened from an invite link holding a spot on WV Holiday Bar Crawl. `signup-apple`,
///   `signup-apple-form` (each `-dark`): after Continue with Apple with no account found, the name
///   page and the form, asking "Already have a Lore account?".
///   Each `night…` screen also takes `-dark` (`night-public-dark`): dark appearance.
/// - `who`: "Who was there?" empty: the search field, the people you go out with most as faces,
///   and the contacts row when it's needed.
/// - `who-match`, `who-contacts-ask`, `who-contacts-limited`, `edit-night-people` (`-dark`): matching
///   an old night's name, the contacts row, and Edit night's faces (`WhoPeopleShots`).
/// - `night-only-me`, `edit-only-me` (`-dark`): an Only me night's page, and its switch (`OnlyMeShotScreen`).
/// - `who-search`: "je" typed: On Lore (Jess, Jérémy, DJ Marco by handle), Your contacts (Jenna,
///   Alex Jensen) and Recent (Jessie, not on Lore).
/// - `who-add`: "Theo" typed, matching nobody: "+ Add “Theo”".
/// - `who-selected`: four people on the night as faces at the top: Jess and Sam (on Lore),
///   Nia (invited) and Theo (a name on its own).
/// - `who-contacts`: after picking from Contacts: one on Lore you don't follow (tagged, with
///   Follow) and one not on Lore (on the night by name, with their number).
/// - `who-invite-batch`: after saving: "Send the night to Nia, Dev and Theo", Nia's sent
///   (paper plane), Dev's next (a text) and Theo's after (a link to share: no number).
/// - `autodraft-…`: "the night writes itself" on a made-up night: the draft in the morning
///   debrief, the in-context photo ask, the plain fallback, and New night out filled in from the
///   draft (`AutoDraftShots.screens`).
/// - `engage-…`: the engagement screens (`EngagementShots.screens`, EngagementScreenshots.swift).
/// - `overlap-…`: overlapping nights (behind `LaunchFlags.overlappingNights`, on; each shot also
///   passes it on itself), on fakes: see `OverlapShots.screens`.
/// - `cover-pager`: your own night's full-screen photo pager on its second photo, with
///   "Set as cover" (the first photo is the default cover).
/// - `cover-pager-set`: the same pager on the cover photo: "Cover ★".
/// - `year-awards`, `year-awards-few`, `year-awards-image` (and `-dark`): "you and your people" in Year
///   in review, for a full year, for someone with two nights, and the picture Share sends.
/// - `year-pack`, `year-pack-few`, `year-pack-open`, `year-pack-profile` (and `-dark`): Year in review in
///   January with the Jan 1 pack in it, the pack open over it, and the card on Profile (`YearPackShot`).
/// - `feed-cards`: the feed's cards (the short night card with reactions, comments and •••)
///   for the two made-up nights, with drawn photos and their routes, under the app header.
/// - `night-card`, `night-card-plain` (and `-dark`): the short night card on its own, with photos and
///   without, each with a route, one stop and no places (`NightBriefShot`).
/// - `night-page…`: the round 3 night page (`NightPageShots.screens`): Halloween at the top,
///   scrolled to the route and to the comments, a tagged night with no verdict, and a solo night.
///   `night-page-sky…` (`NightPageShots.skyScreens`): the sky over your night, the crawl under
///   the real sky over Smalls at 1:20 AM (V4, `-dark`, then `-v2` and `-v3`), and `-moonless`
///   (Dinner at Dante, the moon not up yet). All on a sheet, as the app opens the night.
/// - `story-card…` (`StoryCardShotScreen.screens`): the share card, full size.
/// - `home-widget`, `home-widget-plan`, `home-widget-quiet` (and `-dark`): the Home Screen widget's
///   picture, small and medium (`HomeWidgetShot`).
/// - `share-card-sky` (and `-dark`): the older share card C1, the crawl's photo then its name on the sky.
/// - `profile-…`: the profile redesign's screens (`ProfileShots.screens`), including
///   `profile-avatar-viewer` (your photo, full screen, with Change photo and Edit profile) and
///   `profile-avatar-viewer-friend` (a friend's photo, full screen, to look at only).
/// - `profile-v2-…`: Profile v2 (behind `LaunchFlags.profileV2`, drawn as if on):
///   `ProfileV2Shots.screens` (People, Nights, Gallery, a friend's profile).
///   With the flag on, the older `profile-…` screens draw v2 too, with the same people.
/// - `shelf-…`: Profile v2's Nights tab from your #1 down (`ProfileShelfShots.screens`).
/// - `hof-…`: Hall of Fame (the orb), reactions as faces and words, and the feed's top-10 rank
///   chip (`HallOfFameShots.screens`).
/// - `ambassador-…`: the ambassador seal on a profile, and its welcome (`AmbassadorShotScreen.screens`).
/// - `people-web-…` / `people-list…`: Profile v2's People tab (`PeopleListShots.screens`): your web
///   with 8 and with 40 people (your closest 15 and "More"), the card over the page (Ben's, a
///   private account's, Sam's with the photo from your latest night together), the list, a new
///   account's empty state, a friend's web with "+3 private", and the list an accessibility text
///   size opens on.
/// - `nav-…`: nav v2 as the launch build draws it (`NavV2Shots.screens`, ProfileV2Screenshots.swift):
///   Feed with the Activity bell, Activity opened from it (over Feed), and the Lists tab.
/// - `name-only-search`: "Theo" typed: Theo Lam from your contacts, then your own Theo "From
///   your nights" ("On 3 of your nights"), reused, so there's no "just a name" row.
/// - `name-only-first`: "Theo" typed with no Theo on your nights yet: Theo Lam, then the small
///   last row "Add “Theo” as just a name".
/// - `name-only-link`: Theo Lam added from contacts: "Link Theo on 3 other nights?" (Link · Someone else).
/// - `name-only-linked`: after Link: "Theo is Theo Lam on 3 more nights. Undo".
/// - `name-only-ask`: "Send the night to Kemi and Theo": Theo has only a name, so his row offers
///   "Ask Sam for Theo’s number".
/// - `name-only-ask-sheet`: the same, with the ask's share sheet open.
/// - `name-only-joined`: the feed's card after Theo Lam joined from Karaoke for Kemi: "Is this
///   the Theo from your other 2 nights?" (Link · Someone else).
/// - `activity-requests`: Activity with two follow requests answered right there (Accept /
///   Decline), the search-people button by the title, and the inbox under them.
/// - `activity-requests-many`: five requests waiting: the newest three, then "See all 5".
/// - `activity-search`: the people search opened from Activity's magnifying glass.
/// - `feed-own`: the real tabs on the feed, following two people: your own night (WV Holiday Bar
///   Crawl) between theirs. `feed-own-night`: the same, scrolled to your night.
/// - `feed-own-first-run`: the same account following nobody: the first-run screen, with your own
///   night under it. `feed-own-first-run-night`: scrolled to your night.
/// - `feed-quiet`: following two people who haven't posted, no nights of your own: one line
///   over Invite. `feed-quiet-own`: the same with your one night under it.
/// - `empty-…`: the other new-user empty states (`EmptyStateShots.screens`, EmptyStateScreenshots.swift).
/// - `loading-feed`, `loading-explore`, `loading-launch` (each `-dark`): the feed and Explore while
///   their first load is slow, and the feed as Lore opens, its period lit (`LoadingShots.screens`).
/// - `login-failed`: Log in with an email and a password typed and "That email and password
///   don't match." under them.
/// - `signup-after-failed-login`: the same, then "Don't have an account? Sign up" tapped: the
///   sign-up form keeps the email, and its password field is empty.
/// - Password reset (`PasswordResetShot`), on the real log in screen and the real sheets:
///   `forgot-password` ("Reset password" open with an email typed), `forgot-password-sent` (the
///   same after the link went out), `new-password` (a link that worked: the two password fields),
///   `new-password-link-retry` (a link checked with no connection: the reason and Try again) and
///   `new-password-link-expired` (a used link: the reason, no Try again).
/// - `settings`: Settings, signed out (no email, nothing loaded).
/// - `account-…` (each `-dark`): your username in Edit profile, and Settings, Account with your email
///   and password (`AccountShots.screens`, AccountChangeViews.swift).
/// - `settings-privacy`: the same, scrolled down to the Privacy section so its one row shows at every
///   text size (at the accessibility sizes it's below the first screen).
/// - `who-can-see`, `who-can-see-private`, `nights-youre-on`, `night-audience` (each `-dark`): Who can see
///   what, the nights you're on, and the line on your own night (WhoCanSeeViews.swift).
/// - `import-one-page`: "Was this a night out?" (Add past nights) on a made-up night of three stops,
///   with drawn placeholder photos on the map's pins. Lore isn't sure of Bar Pisellino, so it shows
///   its three likeliest places; the other two are sure, with only Change. `import-card-open`: the
///   same with "Change" open on the second stop (all its other places, Search, House party, its time,
///   its take and Remove). A `-dark` ending takes any of them in Dark mode.
/// - `import-card-photos`: the same night with "Tap a photo" done: the pager on Dante's first
///   photo, "Added to the night". `import-card-photos-off`: that photo unchecked ("Not added").
/// - `import-card-search`: "Search" on Bar Pisellino: "Where were you?", with "Via Carota" typed.
/// - `import-card-first`: the first of the nights sign-up found, with none logged: "11 nights to rank".
/// - `import-card-end`: the card scrolled to its end: the last stop, "Add a place", Only me and
///   the buttons (which scroll with the card at accessibility sizes). `import-card-open-end`: the same
///   with Employees Only open.
/// - `import-one-page-added`: its end, just after Bar Goto, which has no photo, was added.
/// - `import-one-page-gap`: the end of a night of Dante at 9:15 and Employees Only at 12:15, with
///   "Anywhere in between?" between them.
/// - `import-sources`: Add past nights' first screen, with the Photos row's new line.
///   `import-sources-end`: the same scrolled to its end.
/// - XL follow-up (#177), on made-up data: `feed-card` (a feed card with no rank line, then
///   Suggested for you), `place-callout` (the map's callout on a long place name),
///   `follow-requests` (request rows with long names and handles), `unfollow-confirm` (the
///   "Unfollow?" confirmation) and `share-editor` (the share editor with four photos picked;
///   `share-editor-link` is a saved night of yours, with "Text the link").
///   Add `-end` to start scrolled to the bottom, `-mid` for the middle, and `-dark` for dark
///   appearance (`feed-card-end-dark`).
/// - `whats-new`, `whats-new-dark`, `whats-new-end` (scrolled to Continue): the What's New sheet after a big update (`WhatsNewShot`), on
///   `WhatsNewCatalog.preview`: the newest registered release (1.1 now;
///   docs/whats-new.md).
/// - `rank-…`: Profile with "Top x% in NYC", the friend leaderboard, the reveal, the weekly recap
///   and Year in review on one made-up account (`RankShotScreen`), scrolled a page at a time.
/// - `report-…`: the Report sheet: the form, sending, a failed send, "Report sent", the "Block
///   @…?" question, and a failed block (`ReportShots.screens`, ReportBlock.swift).
///
/// - `stop-search-map` (`-dark`): New night out's stop search with "Dante" typed: three places
///   called Dante as numbered pins on the map and rows with their addresses and distances, pin 2
///   picked (its row highlighted, its callout with Add). Made-up places, no MapKit search.
///
/// Any screen also takes `@<page>` (`people-list@2`): the same screen scrolled down page - 1
/// screens (`ShotPage`), so what's below the fold at XL text is shot too. `@9` is the end.
///
/// simctl can't tap, so the X, Keep editing, Discard and the avatar taps are triggered by
/// DEBUG-only notifications that run the same code the buttons run.
struct ScreenshotHarness: View {
    /// The screen asked for, without its page (`people-list@2` is `people-list`). The `rank-…`
    /// screens read and scroll their own page, so they keep it.
    static let screen = UserDefaults.standard.string(forKey: "LoreShotScreen").map { ShotPage($0).screen }
    /// The page asked for (`ShotPage`): 1 unless the name ends in `@2`, `@3`…
    static let page = UserDefaults.standard.string(forKey: "LoreShotScreen").map { ShotPage($0).page } ?? 1
    /// New night out treats it as a tap on its X.
    static let tapCloseNotification = Notification.Name("LoreShotTapClose")
    /// New night out treats it as a tap on "Keep editing".
    static let tapKeepEditingNotification = Notification.Name("LoreShotTapKeepEditing")
    /// New night out treats it as a tap on "Discard" (only while the dialog is showing).
    static let tapDiscardNotification = Notification.Name("LoreShotTapDiscard")
    /// The same, for "Finish later".
    static let tapFinishLaterNotification = Notification.Name("LoreShotTapFinishLater")
    /// `RootView` treats it as a tap on "+".
    static let openNewNightNotification = Notification.Name("LoreShotOpenNewNight")
    /// A friend's profile scrolls to "You & …" (`profile-friend-scrolled`).
    static let scrollFriendProfileNotification = Notification.Name("LoreShotScrollFriendProfile")
    /// Your Profile scrolls its nights under the pinned tabs (`profile-v2-nights-pinned`).
    static let scrollUnderProfileTabsNotification = Notification.Name("LoreShotScrollUnderProfileTabs")
    /// Your Profile treats it as a tap on your avatar (`profile-avatar-viewer`).
    static let tapOwnAvatarNotification = Notification.Name("LoreShotTapOwnAvatar")
    /// A friend's profile treats it as a tap on their avatar (`profile-avatar-viewer-friend`).
    static let tapFriendAvatarNotification = Notification.Name("LoreShotTapFriendAvatar")
    /// `LoginView` treats it as a tap on "Don't have an account? Sign up" (or "… Log in").
    static let switchFormNotification = Notification.Name("LoreShotSwitchForm")

    /// The screens that show the real tabs: what New night out closes to, and the feed with your
    /// own night in it.
    private static func showsRealTabs(_ screen: String) -> Bool {
        screen == "log-empty-close" || screen == "log-discard-close" || ownFeedScreens.contains(screen)
            || LoadingShots.showsTabs(screen)
    }
    /// The feed with the made-up account's own night in it (#270), at the top and scrolled to that
    /// night: following two people, and following nobody (the first-run screen, then your night).
    static let ownFeedScreens: Set<String> = ["feed-own", "feed-own-night",
                                              "feed-own-first-run", "feed-own-first-run-night",
                                              "feed-quiet", "feed-quiet-own"]

    /// The feed's made-up data on the real-tabs screens: who the account follows, its own id, every
    /// night, and the night to scroll to. FeedView keeps the nights `FeedView.feedAuthors` picks, as
    /// it does on the server. Nil everywhere else (tests and normal runs).
    struct DemoFeed {
        let followed: [String]
        let me: String
        let nights: [FeedPost]
        var scrollTo: String? = nil
    }
    static var feed: DemoFeed? {
        guard let screen, showsRealTabs(screen) else { return nil }
        let friends = demoFeed.compactMap(\.ownerId)
        switch screen {
        case "feed-own", "feed-own-night":
            return DemoFeed(followed: friends, me: demoMeId, nights: demoFeedWithMine,
                            scrollTo: screen == "feed-own-night" ? demoMyNight.id : nil)
        case "feed-own-first-run", "feed-own-first-run-night":
            return DemoFeed(followed: [], me: demoMeId, nights: demoFeedWithMine,
                            scrollTo: screen == "feed-own-first-run-night" ? demoMyNight.id : nil)
        // Empty states (EmptyStateScreenshots.swift): following two people who haven't posted,
        // with no nights of your own, or with your one night.
        case "feed-quiet":
            return DemoFeed(followed: friends, me: demoMeId, nights: [])
        case "feed-quiet-own":
            return DemoFeed(followed: friends, me: demoMeId, nights: [demoMyNight])
        default:
            return DemoFeed(followed: friends, me: demoMeId, nights: demoFeed)
        }
    }

    let screen: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @StateObject private var profile = ProfileModel()
    @StateObject private var accountPrivacy = ScreenshotHarness.demoPrivacy()
    /// Explore on made-up posted nights: many friends, one friend with one night, and nobody.
    @StateObject private var exploreFriends = ExploreModel(friendRoutes: ScreenshotHarness.demoExploreNights,
                                                           modules: ScreenshotHarness.demoExploreModules)
    @StateObject private var exploreTall = ExploreModel(friendRoutes: ScreenshotHarness.demoTallNights)
    @StateObject private var exploreOne = ExploreModel(friendRoutes: ScreenshotHarness.demoOneNight)
    @StateObject private var exploreBig = ExploreModel(friendRoutes: ScreenshotHarness.demoBigNight)
    @StateObject private var exploreNobody = ExploreModel()
    /// Employees Only, just tapped on the feed's picks.
    @StateObject private var explorePlace = ScreenshotHarness.demoExplorePlace()
    /// New night out, while it's showing. It carries its own prefill, so the sheet can never open
    /// with a stale one.
    @State private var sheet: ShotSheet?
    /// The sheet is presented or still sliding away (cleared in onDismiss).
    @State private var sheetOnScreen = false
    /// Open New night out again once the current sheet has fully gone.
    @State private var reopenAfterDismiss = false
    @State private var didLog = false
    @State private var person = ""
    @State private var tagged: [SBFriend] = []

    private struct ShotSheet: Identifiable {
        let id = UUID()
        /// Opens on the made-up night (else empty).
        let prefilled: Bool
    }

    init(screen: String, auth: AuthModel) {
        self.screen = screen
        self.auth = auth
        if Self.showsRealTabs(screen), !auth.isLoggedIn { Self.usedBefore }
        if screen == "who-contacts" {
            let picked = applyingContactPicks(Self.demoContactPicks.map(\.outcome), person: "",
                                              tagged: [Self.demoSam])
            _person = State(initialValue: picked.person)
            _tagged = State(initialValue: picked.tagged)
        }
        if screen == "name-only-link" || screen == "name-only-linked" {
            var people = WhoPeople(person: "", tagged: [Self.nopSam, Self.nopNia])
            people.addPending("Theo Lam")
            _person = State(initialValue: people.person)
            _tagged = State(initialValue: people.tagged)
        }
        if screen == "who-selected" {
            // Jess and Sam (on Lore); Nia (invited) and Theo (a name on its own).
            var people = WhoPeople(person: "", tagged: [Self.demoJess, Self.demoSam])
            for p in Self.demoSelectedPending { people.addPending(p.name) }
            _person = State(initialValue: people.person)
            _tagged = State(initialValue: people.tagged)
        }
    }

    // Name-only people (`name-only-*`), from mockups/EXAMPLES.md's cast. Theo has no account and
    // no card at first; Theo Lam is the card that turns up later.
    private static let nopSam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                                         displayName: "Sam Okafor", avatarUrl: nil)
    private static let nopNia = SBFriend(id: "0de00000-0000-4000-8000-0000000000d5", username: "niabrooks",
                                         displayName: "Nia Brooks", avatarUrl: nil)
    private static let nopTheoLam = SBFriend(id: "0de00000-0000-4000-8000-0000000000c3", username: "theol",
                                             displayName: "Theo Lam", avatarUrl: nil)
    private static let nopTheoCard = WhoContact(id: "nop-theo", name: "Theo Lam", phone: "(555) 201-0144")
    private static var nopPast: [WhoPastPerson] {
        [WhoPastPerson(name: "Sam Okafor", friend: nopSam, nights: 5, lastDate: "2026-12-05"),
         WhoPastPerson(name: "Nia Brooks", friend: nopNia, nights: 4, lastDate: "2026-12-05"),
         WhoPastPerson(name: "Theo", friend: nil, nights: 3, lastDate: "2026-11-21")]
    }
    /// Theo on three of your nights.
    private static var nopPlan: NameOnlyLinkPlan {
        NameOnlyLinkPlan(name: "Theo", nights: [
            NameOnlyEntry(nightId: "nop-n3", name: "Theo", nightTitle: "Karaoke for Kemi", date: "2026-11-21"),
            NameOnlyEntry(nightId: "nop-n2", name: "Theo", nightTitle: "Rooftop till sunrise", date: "2026-10-04"),
            NameOnlyEntry(nightId: "nop-n1", name: "Theo", nightTitle: "Jazz at midnight, pizza at 3", date: "2026-09-12"),
        ])
    }
    private static var nopInvitees: [PendingPerson] {
        [PendingPerson(name: "Kemi Adeyemi", phone: "(555) 201-0019"), PendingPerson(name: "Theo")]
    }
    private static var nopJoined: JoinedLinkOffer {
        let plan = nopPlan
        return JoinedLinkOffer(claim: ClaimedNightInvite(id: "nop-claim", nightId: "nop-n3", displayName: "Theo",
                                                         claimedBy: nopTheoLam.id),
                               friend: nopTheoLam, nightTitle: "Karaoke for Kemi",
                               plan: NameOnlyLinkPlan(name: "Theo", nights: Array(plan.nights.dropFirst())))
    }

    private static let demoNightTitle = "Friday at Trick Dog"
    private static let demoJess = SBFriend(id: "0de00000-0000-4000-8000-0000000000b3", username: "jessr",
                                           displayName: "Jess Rivera", avatarUrl: nil)
    private static let demoJeremy = SBFriend(id: "0de00000-0000-4000-8000-0000000000b4", username: "jeremyo",
                                             displayName: "Jérémy Okafor", avatarUrl: nil)
    private static let demoMarco = SBFriend(id: "0de00000-0000-4000-8000-0000000000b5", username: "jeffdj",
                                            displayName: "DJ Marco", avatarUrl: nil)
    /// Who you follow on the made-up account (`who`, `who-search`, `who-add`).
    private static var demoFriends: [SBFriend] { [demoJess, demoSam, demoMarco, demoJordan] }
    /// The made-up account's past nights: Jérémy was tagged before but isn't followed; Nia,
    /// Dev and Jessie aren't on Lore.
    private static let demoPast: [WhoPastPerson] = [
        WhoPastPerson(name: "Jess Rivera", friend: demoJess, nights: 6, lastDate: "2026-12-05"),
        WhoPastPerson(name: "Sam", friend: demoSam, nights: 4, lastDate: "2026-11-28"),
        WhoPastPerson(name: "Nia Brooks", friend: nil, nights: 3, lastDate: "2026-11-21"),
        WhoPastPerson(name: "Jérémy Okafor", friend: demoJeremy, nights: 2, lastDate: "2026-11-14"),
        WhoPastPerson(name: "Dev", friend: nil, nights: 2, lastDate: "2026-10-31"),
        WhoPastPerson(name: "Jessie", friend: nil, nights: 1, lastDate: "2026-10-10"),
    ]
    /// Made-up cards, as if Contacts were already on.
    private static let demoContacts: [WhoContact] = [
        WhoContact(id: "demo-c1", name: "Jenna Park", phone: "(555) 201-0011"),
        WhoContact(id: "demo-c2", name: "Alex Jensen", phone: "(555) 201-0012"),
        WhoContact(id: "demo-c3", name: "Jess Rivera", phone: "(555) 201-0013"),
        WhoContact(id: "demo-c4", name: "Bob Ortiz", phone: "(555) 201-0014"),
    ]
    /// `who-selected`: Nia was sent her invite; Theo is a name on its own.
    private static let demoSelectedPending: [PendingPerson] = [
        PendingPerson(name: "Nia Brooks", phone: "(555) 201-0001", invited: true),
        PendingPerson(name: "Theo"),
    ]
    private static let demoJordan = SBFriend(id: "0de00000-0000-4000-8000-0000000000d2", username: "jordanlee",
                                             displayName: "Jordan", avatarUrl: nil)
    /// `who-invite-batch`: three people who aren't on Lore: two with made-up numbers, and Theo
    /// with none (he gets a link to share).
    private static let demoPending: [PendingPerson] = [
        PendingPerson(name: "Nia Brooks", phone: "(555) 201-0001", invited: true),
        PendingPerson(name: "Dev", phone: "(555) 201-0002"),
        PendingPerson(name: "Theo"),
    ]

    /// `who-invite-batch`: part-way through, with Nia (invited) done.
    private static var demoBatchQueue: BatchInviteQueue {
        var queue = BatchInviteQueue(names: demoPending.map(\.name))
        for person in demoPending where person.invited { queue.finish(.sent) }
        return queue
    }

    /// `who-contacts`: made-up people. Sam is followed and already on; Jordan is on Lore but not
    /// followed; Maya isn't on Lore.
    private static let demoSam = SBFriend(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor",
                                          displayName: "Sam", avatarUrl: nil)
    private static let demoContactPicks: [ContactPickResult] = [
        ContactPickResult(contact: PickedContact(id: "demo-jordan", givenName: "Jordan",
                                                 fullName: "Jordan Lee", phones: ["(555) 201-0101"]),
                          outcome: .tag(SBFriend(id: "0de00000-0000-4000-8000-0000000000d2",
                                                 username: "jordanlee", displayName: "Jordan",
                                                 avatarUrl: nil), following: false)),
        ContactPickResult(contact: PickedContact(id: "demo-maya", givenName: "Maya",
                                                 fullName: "Maya Fields", phones: ["(555) 201-0102"]),
                          outcome: .invite(name: "Maya")),
    ]

    /// Someone who has used Lore before: no first-run intro. A `static let`
    /// so it runs once, not on every redraw: writing a default can itself cause a redraw.
    private static let usedBefore: Void = {
        Onboarding.markDone()
    }()

    private var startsEmpty: Bool { screen == "log-reopen" || screen.hasPrefix("log-empty") }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            switch screen {
            case "tap-targets", "tap-targets-plain": ShotTapTargets()
            // "Noah added you to a night" and sign-up first (AddedNightSheet.swift).
            case let name where AddedNightShots.screens.contains(name):
                AddedNightShotScreen(name: name, auth: auth)
            // Adding your side's first page (SidePhotosViews.swift).
            case let name where SidePhotosShotScreen.screens.contains(name): SidePhotosShotScreen(name: name)
            case let name where NightTakeShotScreen.screens.contains(name): NightTakeShotScreen(name: name)
            // Year in review's lines about you and your friends (YearInReviewView.swift).
            case let name where YearAwardsShot.screens.contains(name): YearAwardsShot(name: name)
            // Year in review in January, with the Jan 1 pack in it (YearInReviewView.swift).
            case let name where YearPackShot.screens.contains(name): YearPackShot(name: name, auth: auth)
            // The invite loop: "Who was there?" with its one-tap suggestions, and asks (Dec 19).
            case let name where InviteWhoShots.screens.contains(name): InviteWhoShotScreen(name: name)
            // Matching a name, the contacts row, and Edit night's people (EditNightPeople.swift).
            case let name where WhoPeopleShots.screens.contains(name): WhoPeopleShotScreen(name: name)
            // Only me: a private night's page, and its switch on Edit night (OnlyMe.swift).
            case let name where OnlyMeShotScreen.screens.contains(name): OnlyMeShotScreen(name: name)
            // The motion pass: first run's backdrop with its strings hung, and the rank mid count.
            case let name where MotionShots.screens.contains(name): MotionShotScreen(name: name)
            // New Year's: the look, the card and first run's photos step (NewYearsLookViews.swift).
            case let name where NewYearsShot.screens.contains(name): NewYearsShot(name: name)
            case let name where NightAskShots.screens.contains(name): NightAskShotScreen(name: name)
            // Who follows you, and "Remove Sam?" (FollowersList.swift).
            case let name where FollowersShot.screens.contains(name): FollowersShot(name: name)
            // Activity's own rows: "Were you there?", a friend's new nights, a year ago tonight.
            case let name where ActivityPromptShots.screens.contains(name): ActivityPromptShotScreen(name: name)
            // A shared night's route: "I was there" on a friend's stop, and just after it.
            case let name where RouteWereYouThereShots.screens.contains(name): RouteWereYouThereShot(name: name)
            case "feed-picks", "feed-picks-dark": PicksShelfShot()
            // The week's rhythm (WeekRhythmShots.swift): the mockup's Monday, Thursday and Saturday.
            case let name where name.hasPrefix("week-"): WeekShotScreen(name: name)
            // Nights people can join (PlanInviteView.swift).
            case let name where PlanShot.screens.contains(name): PlanShot(name: name)
            // What's mixed in among the feed's nights (FeedMixViews.swift).
            case let name where FeedMixShot.screens.contains(name): FeedMixShot()
            case let name where NightsTogetherShot.screens.contains(name): NightsTogetherShot()
            case let name where name.hasPrefix("engage-"): EngagementShotScreen(name: name)
            // Log a night v2, every step of the approved mockup (LogNightRitual.swift).
            case let name where LogNightShotScreen.screens.contains(name): LogNightShotScreen(name: name)
            case let name where LogStepShotScreen.screens.contains(name): LogStepShotScreen(name: name)
            case let name where PlacePeopleShotScreen.screens.contains(name): PlacePeopleShotScreen(name: name)
            case let name where name.hasPrefix("nav-"): NavV2ShotScreen(name: name, auth: auth)
            case "who", "who-search", "who-add":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: Self.demoNightTitle, past: Self.demoPast,
                                friends: Self.demoFriends, contacts: Self.demoContacts,
                                query: screen == "who-search" ? "je" : (screen == "who-add" ? "Theo" : ""))
                    .padding(18)
            case "cover-pager", "cover-pager-set":
                CoverPagerShot(startIndex: screen == "cover-pager" ? 1 : 0)
            case "who-selected":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: Self.demoNightTitle, past: Self.demoPast,
                                pendingPeople: Self.demoSelectedPending,
                                friends: Self.demoFriends, contacts: Self.demoContacts)
                    .padding(18)
            case "who-contacts":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: Self.demoNightTitle, past: Self.demoPast,
                                contactResults: Self.demoContactPicks,
                                pendingPeople: [PendingPerson(name: "Maya", phone: "(555) 201-0102")],
                                friends: Self.demoFriends)
                    .padding(18)
            case "who-faster", "who-faster-dark":
                FasterTaggingShot()
            case "who-invite-batch":
                // Nia's invite already went out (she shows the paper plane, as on `who-selected`);
                // Dev's text is next, then Theo's link.
                BatchInviteView(invitees: Self.demoPending, nightTitle: Self.demoNightTitle, onDone: {},
                                initialQueue: Self.demoBatchQueue)
                    .padding(18)
            case let name where name.hasPrefix("overlap-"):
                OverlapShotScreen(name: name)
            case let name where Self.nightScreen(name) != nil:
                nightShot(Self.nightScreen(name) ?? "")
            case let name where name.hasPrefix("autodraft-"):
                AutoDraftShotScreen(name: name)
            case "feed-cards", "feed-cards-dark":
                FeedCardsShot(posts: Self.demoFeedWithCovers)
            case "stop-search-map", "stop-search-map-dark":
                StopSearchMapShot()
            case let name where name.hasPrefix("rank-"):
                RankShotScreen(name: name, auth: auth)
            case "name-only-search", "name-only-first":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: "Last call at Smalls",
                                past: screen == "name-only-search" ? Self.nopPast : Array(Self.nopPast.prefix(2)),
                                friends: [Self.nopSam, Self.nopNia], contacts: [Self.nopTheoCard], query: "Theo")
                    .padding(18)
            case "name-only-link", "name-only-linked":
                WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                                nightTitle: "Last call at Smalls", past: Array(Self.nopPast.prefix(2)),
                                pendingPeople: [PendingPerson(name: "Theo Lam", phone: "(555) 201-0144")],
                                friends: [Self.nopSam, Self.nopNia],
                                linkOffer: screen == "name-only-link"
                                    ? WhoLinkOffer(plan: Self.nopPlan, target: .contact(name: "Theo Lam")) : nil,
                                linked: screen == "name-only-linked"
                                    ? WhoLinked(line: nameOnlyLinkedLine(Self.nopPlan, target: .contact(name: "Theo Lam")))
                                    : nil)
                    .padding(18)
            case "name-only-ask", "name-only-ask-sheet":
                BatchInviteView(invitees: Self.nopInvitees, nightTitle: "Karaoke for Kemi", onDone: {},
                                askFriends: [whoKey("Theo"): Self.nopSam],
                                initialAsk: screen == "name-only-ask-sheet"
                                    ? ShareDraft(text: askForNumberMessage(friend: Self.nopSam, name: "Theo")) : nil)
                    .padding(18)
            case "name-only-joined":
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    Text("Lore").font(Theme.display).foregroundColor(Theme.text)
                    JoinedLinkCards(offers: [Self.nopJoined], onAnswer: { _, _ in })
                    Spacer()
                }
                .padding(18)
            case let name where name.hasPrefix("comments-"):
                CommentsShotScreen(name: name)
            case "activity-requests", "activity-requests-many", "activity-search", "activity-requests-dark":
                ActivityShotScreen(screen: screen)
            case "log-empty-close", "log-discard-close", "feed-own", "feed-own-night",
                 "feed-own-first-run", "feed-own-first-run-night", "feed-quiet", "feed-quiet-own":
                // Signed out only: signed in, it would load that account's nights.
                if !auth.isLoggedIn { RootView(auth: auth) }
            case let name where name.hasPrefix("import-card") || name.hasPrefix("import-one-page"):
                ShotImportCard(screen: name)
            case "import-sources", "import-sources-end":
                ImportSourcesView(calendar: .allowed, photos: .notAsked, onCalendar: {}, onPhotos: {},
                                  onFind: {}, onClose: {})
                    // `-end`: scrolled down to the Photos row at accessibility sizes.
                    .modifier(ShotEndAtXL(atEnd: screen.hasSuffix("-end")))
                    // As ImportNightsView frames it.
                    .padding(AddFlowView.edgePadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Theme.background.ignoresSafeArea())
            case "login-failed", "signup-after-failed-login":
                LoginView(auth: auth, failedLogInEmail: "maya@example.com", password: "mistyped-pw",
                          error: "That email and password don't match.")
            case let name where PasswordResetShot(rawValue: name) != nil:
                PasswordResetShotScreen(shot: PasswordResetShot(rawValue: name) ?? .forgot, auth: auth)
            case let name where WhoCanSeeShotScreen.screens.contains(name): WhoCanSeeShotScreen(name: name)
            case "settings", "settings-dark", "settings-privacy":
                SettingsView(model: model, auth: auth, profile: profile, privacy: accountPrivacy,
                             isPresented: .constant(true),
                             scrollsToPrivacy: screen == "settings-privacy")
                    // Signed out there's no email, so Account shows this made-up username.
                    .onAppear { if !auth.isLoggedIn { auth.currentUsername = "mayaf" } }
            case let name where AccountShots.screens.contains(name):
                AccountShotScreen(name: name, model: model, auth: auth, privacy: accountPrivacy)
            case let name where Self.exploreScreens.contains(name):
                // Over the tab bar, as RootView draws it: the sheet ends there, not at the screen's edge.
                let base = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
                VStack(spacing: 0) {
                    ExploreView(model: model,
                                explore: exploreShot(base),
                                loads: false,
                                selected: base == "explore-try" ? Self.demoExploreNights.first?.id
                                    : base == "explore-taller-night" ? Self.demoTallNights.last?.id : nil,
                                area: base == "explore-neighbourhood-focus" ? "hood:West Village" : nil,
                                detent: base.hasSuffix("-friends-up") ? .full : .low,
                                stoppedAt: base == "explore-sheet-mid" ? 0.5 : nil,
                                saved: base == "explore-friends-up" ? [Self.demoSavedBar] : [])
                        .onAppear {
                            // One night with a photo; the rest have their skies.
                            ExplorePhotoIndex.shared.record([Self.demoExplorePhotoPost])
                            // Two nights of yours: the West Village and the East Village glow bright.
                            if base.hasPrefix("explore-friends") { model.db = Self.demoExploreLibrary }
                        }
                    TabBarView(tab: .explore, onTab: { _ in }, onAdd: {})
                }
                .modifier(TabSkyHost(following: 5))
            case "explore-try-plan", "explore-try-plan-dark":
                // The plan Try this night makes of Ava's night.
                if let plan = Self.demoExploreNights.first.flatMap({ NightPlan.copy(of: $0) }) {
                    WeekDraftNightView(draft: .tonight(plan, photos: [:], now: Date()), onBack: {})
                }
            // 18+ at sign up (#246): the filled form, Lore's two cards after Apple's sheet, and
            // the under-18 line. Apple's sheet itself is system UI and can't be shown here.
            case "age-gate-signup":
                LoginView(auth: auth, ageGateDialog: nil)
            case "age-gate-ask-again":
                LoginView(auth: auth, ageGateDialog: .askAgain)
            case "age-gate-confirm":
                LoginView(auth: auth, ageGateDialog: .confirm)
            case "age-gate-under-18":
                LoginView(auth: auth, ageGateDialog: nil, error: AgeGate.under18Message)
            case let name where name.hasPrefix("share-card-reveal"):
                RevealShareShotScreen(name: name)
            case let name where StoryCardShotScreen.screens.contains(name):
                // The share card itself (StoryCardView.swift).
                StoryCardShotScreen(name: name)
            case let name where HomeWidgetShot.screens.contains(name): HomeWidgetShot(name: name)
            case let name where WebTierShots.screens.contains(name):
                // Your web grows with you: the page after logging and the import (WebMomentViews.swift).
                WebTierShotScreen(name: name)
            case let name where ShareEndShotScreen.screens.contains(name):
                ShareEndShotScreen(name: name)
            case let name where WhatsNewShot.screens.contains(name):
                WhatsNewShot(atEnd: name.hasSuffix("-end"))
            case let name where NightBriefShot.screens.contains(name):
                // The night page, abbreviated: the feed's and the profile's card (NightBriefCard.swift).
                NightBriefShot(name: name)
            case let name where FirstRunIntroShot.screens.contains(name):
                FirstRunIntroShot(name: name)
            case let name where FirstRunNameShot.screens.contains(name): FirstRunNameShot(name: name)
            case let name where FirstRunFollowShot.screens.contains(name): FirstRunFollowShot(name: name)
            case let name where SimpleStartShot.screens.contains(name): SimpleStartShot(name: name)
            case let name where FirstStepsShot.screens.contains(name):
                // The guide and the unlit pieces (FirstStepsViews.swift).
                FirstStepsShot(name: name)
            case let name where FirstTipsShot.screens.contains(name): FirstTipsShot(name: name)
            // The permission row in its places (PermissionNudgeRow.swift).
            case let name where PermissionNudgeShotScreen.screens.contains(name): PermissionNudgeShotScreen(name: name)
            case let name where PermissionStepsShot.screens.contains(name):
                // First run's steps 4 to 6 (PermissionStepsView.swift).
                PermissionStepsShot(name: name)
            case let name where ReportShots.screens.contains(name):
                ReportShotScreen(name: name)
            case let name where AmbassadorShotScreen.screens.contains(name): AmbassadorShotScreen(name: name, auth: auth)
            case let name where HallOfFameShots.screens.contains(name):
                // Hall of Fame, reactions and the feed's rank chip (HallOfFameScreenshots.swift).
                HallOfFameShotScreen(name: name, auth: auth)
            case let name where ProfileShelfShots.screens.contains(name):
                // Profile v2's Nights tab: your #1, Lately and on (ProfileShelfScreenshots.swift).
                ProfileShelfShotScreen(name: name, auth: auth)
            case let name where PeopleListShots.screens.contains(name):
                // Profile v2's People tab (PeopleListScreenshots.swift).
                PeopleListShotScreen(name: name, auth: auth)
            case let name where FriendExtrasShots.screens.contains(name):
                // Mutuals and Top % on a friend's profile (FriendProfileExtrasShots.swift).
                FriendExtrasShotScreen(name: name)
            case let name where ShotXLFollowup.base(name) != nil:
                ShotXLFollowup(screen: ShotXLFollowup.base(name) ?? name)
                    .defaultScrollAnchor(name.contains("-end") ? .bottom : name.contains("-mid") ? .center : .top)
            default:
                // The profile redesign's screens (`ProfileShots.screens`, ProfileScreenshots.swift).
                if EmptyStateShots.screens.contains(screen) {
                    // New-user empty states (EmptyStateScreenshots.swift).
                    EmptyStateShotScreen(name: screen, auth: auth)
                } else if LoadingShots.screens.contains(screen) {
                    // Loading (`LoadingShots.screens`, LoreLoader.swift).
                    LoadingShotScreen(name: screen, auth: auth)
                } else if screen.hasPrefix("profile-v2-") {
                    // Profile v2, drawn as if `LaunchFlags.profileV2` were on (ProfileV2Screenshots.swift).
                    ProfileV2ShotScreen(name: screen, auth: auth)
                } else if screen.hasPrefix("profile-") {
                    ProfileShotScreen(name: screen, auth: auth)
                } else if screen.hasPrefix("night-page") {
                    // The round 3 night page (`NightPageShots.screens`, NightRecapView.swift).
                    NightPageShot(name: screen)
                } else if ProfileShots.tryScreens.contains(screen) {
                    TryShotScreen(name: screen, auth: auth)
                } else if ListsShots.screens.contains(screen) {
                    // The Lists tab (`ListsShots.screens`, ListsHomeView.swift).
                    ListsShotScreen(name: screen)
                } else if PlaceShots.screens.contains(screen) {
                    // The place page (`PlaceShots.screens`, PlaceShots.swift).
                    PlaceShotScreen(name: screen)
                } else {
                    EmptyView()
                }
            }
        }
        .sheet(item: $sheet, onDismiss: {
            sheetOnScreen = false
            // log-discard-reopen asked to open again while the discarded sheet was still sliding away.
            if reopenAfterDismiss {
                reopenAfterDismiss = false
                open(prefilled: false)
            }
        }) { shown in
            // Guard against a stale dismiss-completion write from SwiftUI clearing a newer sheet:
            // only nil out `sheet` if it still points to this exact presentation (same id).
            AddFlowView(model: model, auth: auth,
                        isPresented: Binding(
                            get: { sheet?.id == shown.id },
                            set: { if !$0, sheet?.id == shown.id { sheet = nil } }
                        ),
                        didLogNight: $didLog,
                        prefill: shown.prefilled ? Self.demoNight : nil)
        }
        .onAppear {
            if Self.page > 1 {
                // After the screen (and any sheet or scripted tap) has settled.
                DispatchQueue.main.asyncAfter(deadline: .now() + (screen.hasPrefix("log-") ? 5.5 : 2.5)) {
                    ShotPage.scroll(toPage: Self.page)
                }
            }
            if screen == "signup-after-failed-login" { post(Self.switchFormNotification, after: 1.0) }
            guard screen.hasPrefix("log-") else { return }
            // The real tabs don't show while signed in (see `body`), so nothing would open to
            // discard the made-up night: it would replace that account's own draft for good.
            if Self.showsRealTabs(screen), auth.isLoggedIn { return }
            // Empty-form and discard screens start with no draft on the phone.
            if screen != "log-reopen" { LogDraftStore.shared.clear() }
            if Self.showsRealTabs(screen) {
                // The filled one is the draft on the phone, which New night out puts back.
                if !startsEmpty { LogDraftStore.shared.save(Self.demoNight) }
                post(Self.openNewNightNotification, after: 0.5)
            } else {
                open(prefilled: !startsEmpty)
            }
            switch screen {
            case "log-discard":
                post(Self.tapCloseNotification, after: 1.5)
            case "log-empty-close":
                post(Self.tapCloseNotification, after: 2.5)
            case "log-keep-editing":
                post(Self.tapCloseNotification, after: 1.5)
                post(Self.tapKeepEditingNotification, after: 3.0)
            case "log-discard-close":
                post(Self.tapCloseNotification, after: 2.5)
                post(Self.tapDiscardNotification, after: 4.5)
            case "log-discard-reopen":
                post(Self.tapCloseNotification, after: 1.5)
                post(Self.tapDiscardNotification, after: 3.0)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
                    // Open again only once the discarded sheet has fully gone: presenting while it
                    // is still sliding away can be dropped, which left a blank white screen.
                    if sheetOnScreen || sheet != nil {
                        reopenAfterDismiss = true
                    } else {
                        open(prefilled: false)
                    }
                }
            default: break
            }
        }
    }

    private func open(prefilled: Bool) {
        sheetOnScreen = true
        sheet = ShotSheet(prefilled: prefilled)
    }

    private func post(_ name: Notification.Name, after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            NotificationCenter.default.post(name: name, object: nil)
        }
    }

    /// The made-up nights with drawn photos, a date and their stops on the map (`feed-cards`).
    static var demoFeedWithCovers: [FeedPost] {
        let looks: [([String], String)] = [(["neon"], "2026-12-12"), (["karaoke", "roof", "lucien"], "2026-12-11")]
        let spots: [(Double, Double)] = [(40.7180, -73.9930), (40.7205, -73.9885), (40.7222, -73.9861)]
        return zip(demoFeed, looks).map { post, look in
            var post = post
            post.photoURLs = look.0.compactMap { ProfileShots.photos[$0] }
            post.nightDate = look.1
            for i in post.stops.indices {
                let spot = spots[i % spots.count]
                post.stops[i].latitude = spot.0
                post.stops[i].longitude = spot.1
                post.stops[i].area = "Lower East Side"
            }
            // Maya's is her #1 ("#1 · 9.2" on the cover); Nia's shows its score only.
            post.ownerRank = post.who == "maya" ? 1 : nil
            return post
        }
    }

    /// Two made-up friends' nights, newest first, as they look on the morning of Sunday Dec 13: last
    /// night's, and Friday's. Made-up names and places, no photos.
    private static let demoFeed: [FeedPost] = [
        FeedPost(id: "0de00000-0000-4000-8000-000000000002", who: "niabrooks", initials: "N",
                 when: "9h", dateLabel: "Dec 12", title: "Museum late, pizza later", person: "",
                 score: 7.6,
                 stops: [
                    FeedStop(name: "City Museum", category: .activity, subtype: nil, highlight: true,
                             repeatCount: 1, timeMinutes: 18 * 60),
                    FeedStop(name: "Slice Shop", category: .dinner, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 20 * 60 + 30),
                 ],
                 rankContext: "a great night", comments: 0,
                 ownerId: "0de00000-0000-4000-8000-0000000000d5",
                 nightId: "0de00000-0000-4000-8000-000000000002", likes: 3),
        FeedPost(id: "0de00000-0000-4000-8000-000000000001", who: "maya", initials: "M",
                 when: "Yesterday", dateLabel: "Dec 11", title: "Dumplings, then dancing", person: "Leo",
                 score: 9.2,
                 stops: [
                    FeedStop(name: "Dumpling House", category: .dinner, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 19 * 60),
                    FeedStop(name: "Corner Bar", category: .drinks, subtype: nil, highlight: false,
                             repeatCount: 1, timeMinutes: 21 * 60),
                    FeedStop(name: "Disco Basement", category: .activity, subtype: nil, highlight: true,
                             repeatCount: 1, timeMinutes: 23 * 60),
                 ],
                 rankContext: "a standout night", comments: 2,
                 ownerId: "0de00000-0000-4000-8000-0000000000d3",
                 nightId: "0de00000-0000-4000-8000-000000000001", likes: 5, likedByMe: true),
    ]

    /// Private account as a signed-in person has it: off, and the switch works. No network.
    @MainActor
    private static func demoPrivacy() -> AccountPrivacyModel {
        let privacy = AccountPrivacyModel()
        privacy.fetch = { false }
        privacy.save = { $0 }
        privacy.fetchIncomingCount = { 0 }
        return privacy
    }

    /// Explore, on made-up people and places. `explore-friends` (as it opens on many friends' nights: the
    /// first card has a photo), `explore-friends-up` (pulled up: every section), `explore-one-night` (one
    /// friend, one night, then suggested ones), `explore-big-night` (the same night with nine people on it:
    /// the brightest line, over a neighborhood with more nights), `explore-no-friends` (nobody's nights yet: suggested ones),
    /// `explore-no-friends-up` (the same, pulled up), `explore-sheet-mid` (the sheet halfway, as under a
    /// finger), `explore-neighbourhood-focus` (West Village open: its nights' pager, the route and the
    /// type badges), `explore-place` (Employees Only open, as from the feed's picks) and `explore-try`
    /// (Ava's night open, with Try this night). Each also with `-dark`.
    static let exploreScreens: Set<String> = {
        let base = ["explore-friends", "explore-friends-up", "explore-one-night", "explore-big-night", "explore-no-friends",
                    "explore-no-friends-up",
                    "explore-sheet-mid", "explore-neighbourhood-focus", "explore-place", "explore-try",
                    "explore-taller-night"]
        return Set(base + base.map { $0 + "-dark" })
    }()

    private func exploreShot(_ base: String) -> ExploreModel {
        switch base {
        case "explore-no-friends", "explore-no-friends-up": return exploreNobody
        case "explore-one-night": return exploreOne
        case "explore-taller-night": return exploreTall
        case "explore-big-night": return exploreBig
        case "explore-place": return explorePlace
        default: return exploreFriends
        }
    }

    /// Ava's night has a photo; Explore has the ones the feed loaded.
    private static var demoExplorePhotoPost: FeedPost {
        FeedPost(id: "0de00000-0000-4000-8000-0000000000f6", who: "avachen", initials: "A", when: "10h",
                 title: "Last call at Smalls", person: "", score: 9.6, stops: [],
                 photoURLs: [WeekShots.photoFiles["jazz"]].compactMap { $0 }, rankContext: "", comments: 0)
    }

    /// One friend, one night, last night.
    static var demoOneNight: [ExploreRoute] { Array(demoExploreNights.dropFirst(2).prefix(1)) }

    /// A short night, then the one open: a long name and five stops, so its card is much taller than the
    /// row's first.
    static var demoTallNights: [ExploreRoute] {
        let nights = demoExploreNights
        guard let short = nights.first, let crawl = nights.dropFirst().first else { return nights }
        let more = [("Smalls", 40.7346, -74.0027), ("Joe's Pizza", 40.7305, -74.0021)].map {
            ExploreStop(name: $0.0, coordinate: ExploreCoordinate(latitude: $0.1, longitude: $0.2), category: ExplorePlaceType.club.rawValue)
        }
        return [short, ExploreRoute(id: crawl.id, kind: .friend, nightId: crawl.nightId, ownerId: crawl.ownerId,
                                    ownerUsername: crawl.ownerUsername, ownerDisplayName: crawl.ownerDisplayName,
                                    title: "WV Holiday Bar Crawl, then pizza", score: crawl.score,
                                    nightDate: crawl.nightDate, stops: crawl.stops + more, withLine: "Maya, Ava and Jess")]
    }

    /// Everyone out for one night in the West Village, and a few earlier ones there.
    static var demoBigNight: [ExploreRoute] {
        let nights = demoExploreNights
        guard let crawl = nights.first(where: { $0.title == "WV Holiday Bar Crawl" }) else { return nights }
        let big = ExploreRoute(id: crawl.id, kind: .friend, nightId: crawl.nightId, ownerId: crawl.ownerId,
                               ownerUsername: crawl.ownerUsername, ownerDisplayName: crawl.ownerDisplayName,
                               title: crawl.title, score: crawl.score, nightDate: crawl.nightDate, stops: crawl.stops,
                               withLine: "Maya, Ava, Jess and others", ownerRank: 1, peopleCount: 9)
        return [big] + nights.filter { $0.id != big.id && $0.title != "Last call at Smalls" }
    }

    /// A saved bar that Nia and Jess both went on from, so a night can be built from it.
    private static var demoSavedBar: SBWantToTry {
        SBWantToTry(id: "0de00000-0000-4000-8000-0000000000c1", userId: "me", placeName: "Death & Co", placeId: nil,
                    lat: 40.7259, lng: -73.9846, note: nil, sourceNightId: nil, createdAt: "2026-12-19T12:00:00Z", doneAt: nil)
    }

    /// Made-up posted nights: last night in the West Village, the East Village and Williamsburg, and two
    /// from earlier. Ava's is one of her best, so it leads.
    static var demoExploreNights: [ExploreRoute] {
        func date(_ nightsBack: Int) -> String {
            let tonight = ExploreTimeWindow.currentNight(now: Date())
            return storedDayString(Calendar.current.date(byAdding: .day, value: -nightsBack, to: tonight) ?? tonight)
        }
        func stop(_ name: String, _ lat: Double, _ lng: Double, _ type: ExplorePlaceType) -> ExploreStop {
            ExploreStop(name: name, coordinate: ExploreCoordinate(latitude: lat, longitude: lng), category: type.rawValue)
        }
        func night(_ id: String, _ owner: (id: String, user: String, name: String), _ title: String, _ score: Double,
                   with: String? = nil, rank: Int? = nil, back: Int = 1, _ stops: [ExploreStop]) -> ExploreRoute {
            ExploreRoute(id: "friend:" + id, kind: .friend, nightId: id, ownerId: owner.id, ownerUsername: owner.user,
                         ownerDisplayName: owner.name, title: title, score: score, nightDate: date(back), stops: stops,
                         withLine: with, ownerRank: rank)
        }
        let ava = (id: "0de00000-0000-4000-8000-0000000000b6", user: "avachen", name: "Ava Chen")
        let sam = (id: "0de00000-0000-4000-8000-0000000000b1", user: "samokafor", name: "Sam Okafor")
        let nia = (id: "0de00000-0000-4000-8000-0000000000d5", user: "niabrooks", name: "Nia Brooks")
        let jess = (id: "0de00000-0000-4000-8000-0000000000b3", user: "jessr", name: "Jess Rivera")
        return [
            night("0de00000-0000-4000-8000-0000000000f6", ava, "Last call at Smalls", 9.6, with: "Sam", rank: 2, [
                stop("Dante", 40.7296, -74.0006, .cocktailBar), stop("Smalls", 40.7346, -74.0027, .club)]),
            night("0de00000-0000-4000-8000-0000000000f1", sam, "WV Holiday Bar Crawl", 9.4, with: "Maya", [
                stop("Dante", 40.7296, -74.0006, .cocktailBar), stop("Bar Pisellino", 40.7330, -74.0034, .wineBar),
                stop("Employees Only", 40.7334, -74.0061, .cocktailBar)]),
            night("0de00000-0000-4000-8000-0000000000f2", jess, "Jazz, then a late slice", 8.9, [
                stop("Smalls", 40.7346, -74.0027, .club), stop("Joe's Pizza", 40.7305, -74.0021, .lateNight)]),
            night("0de00000-0000-4000-8000-0000000000f3", nia, "Karaoke for Kemi", 9.2, with: "Kemi", [
                stop("Noodle Bar", 40.7290, -73.9846, .restaurant), stop("Song Room", 40.7262, -73.9897, .club)]),
            night("0de00000-0000-4000-8000-0000000000f4", sam, "Rooftop till sunrise", 8.8, [
                stop("Westlight", 40.7221, -73.9573, .rooftop), stop("Union Pool", 40.7151, -73.9516, .club)]),
            night("0de00000-0000-4000-8000-0000000000f5", nia, "Wrong bar, best night", 8.4, [
                stop("Death & Co", 40.7259, -73.9846, .cocktailBar), stop("Veselka", 40.7290, -73.9871, .lateNight)]),
            night("0de00000-0000-4000-8000-0000000000f7", jess, "First snow on St. Marks", 8.7, with: "Theo", back: 4, [
                stop("Death & Co", 40.7259, -73.9846, .cocktailBar), stop("Veselka", 40.7290, -73.9871, .lateNight)]),
            night("0de00000-0000-4000-8000-0000000000f8", sam, "Dinner at Lucien, then Attaboy", 9.0, back: 6, [
                stop("Lucien", 40.7236, -73.9877, .restaurant), stop("Attaboy", 40.7189, -73.9913, .cocktailBar)]),
        ]
    }

    private static var demoExploreLibrary: AppDatabase {
        var db = AppDatabase()
        for (id, title, date, name, lat, lng) in [
            ("e1", "Late set at Smalls", "2026-11-21", "Smalls", 40.7346, -74.0027),
            ("e2", "Dinner at Lucien", "2026-10-30", "Lucien", 40.7236, -73.9877),
        ] {
            db.evenings[id] = Evening(id: id, title: title, person: "", date: date, stopIds: ["v" + id])
            db.items["v" + id] = Venue(id: "v" + id, name: name, category: .drinks, eveningId: id, latitude: lat, longitude: lng)
        }
        return db
    }

    private static func demoExplorePlace() -> ExploreModel {
        let explore = ExploreModel(friendRoutes: demoExploreNights, modules: demoExploreModules)
        explore.open(WeekPlace(name: "Employees Only", area: "West Village"))
        return explore
    }

    private static var demoExploreModules: ExploreServerModules {
        let c = ExploreRegion.newYork.center
        func at(_ dLat: Double, _ dLng: Double) -> ExploreCoordinate {
            ExploreCoordinate(latitude: c.latitude + dLat, longitude: c.longitude + dLng)
        }
        let bar = at(0.004, -0.006), dumplings = at(-0.006, 0.002)
        return ExploreServerModules(
            hotPlaces: [.init(name: "Corner Bar", coordinate: bar, area: "East Village"),
                        .init(name: "Dumpling House", coordinate: dumplings, area: "Lower East Side")],
            heat: [.init(coordinate: bar, strength: 3), .init(coordinate: dumplings, strength: 2),
                   .init(coordinate: at(0.011, 0.004), strength: 1), .init(coordinate: at(-0.002, -0.012), strength: 1)],
            crowdRoutes: [.init(stops: [ExploreStop(name: "Dumpling House", coordinate: dumplings),
                                        ExploreStop(name: "Corner Bar", coordinate: bar)],
                                bucket: "10+", title: "Dinner, then a bar")],
            loved: CityPulse(area: "West Village", places: [
                .init(name: "Dante", coordinate: ExploreCoordinate(latitude: 40.7289, longitude: -74.0016)),
                .init(name: "Bar Pisellino", coordinate: ExploreCoordinate(latitude: 40.7323, longitude: -74.0036)),
                .init(name: "Employees Only", coordinate: ExploreCoordinate(latitude: 40.7337, longitude: -74.0060)),
            ]))
    }

    /// The made-up account (`feed-own*`): its id, and its own night from last night.
    private static let demoMeId = "0de00000-0000-4000-8000-0000000000a9"
    private static let demoMyNight = FeedPost(
        id: "0de00000-0000-4000-8000-000000000009", who: "jamie", initials: "J",
        when: "10h", dateLabel: "Dec 12", title: "WV Holiday Bar Crawl", person: "Sam and Maya",
        score: 8.4,
        stops: [
            FeedStop(name: "Dante", category: .drinks, subtype: nil, highlight: true,
                     repeatCount: 1, timeMinutes: 21 * 60 + 15),
            FeedStop(name: "Bar Pisellino", category: .drinks, subtype: nil, highlight: false,
                     repeatCount: 1, timeMinutes: 22 * 60 + 45),
            FeedStop(name: "Employees Only", category: .drinks, subtype: nil, highlight: false,
                     repeatCount: 1, timeMinutes: 24 * 60 + 15),
        ],
        rankContext: "a great night", comments: 1,
        ownerId: demoMeId,
        nightId: "0de00000-0000-4000-8000-000000000009", likes: 4)
    /// The friends' nights with yours between them, newest first, the way the server orders them.
    private static var demoFeedWithMine: [FeedPost] {
        var nights = demoFeed
        nights.insert(demoMyNight, at: 1)
        return nights
    }

    // MARK: Night link screens

    /// `night`, `night-friend`, `night-public`, `night-gone` and `night-held`, each also with
    /// `-dark` (dark appearance, whatever the simulator is set to).
    static let nightScreens: Set<String> = ["night", "night-friend", "night-public", "night-gone", "night-held"]

    /// The night screen a harness name asks for, without `-dark`. Nil for other screens.
    static func nightScreen(_ name: String) -> String? {
        let base = name.hasSuffix("-dark") ? String(name.dropLast("-dark".count)) : name
        return nightScreens.contains(base) ? base : nil
    }

    /// Dark for `night…-dark`, light for the other night screens. In the registration domain,
    /// so nothing is saved on the phone.
    static func prepareNightAppearance() {
        guard let name = screen, nightScreen(name) != nil else { return }
        let appearance: AppearancePreference = name.hasSuffix("-dark") ? .dark : .light
        UserDefaults.standard.register(defaults: [AppearancePreference.storageKey: appearance.rawValue])
    }

    @ViewBuilder private func nightShot(_ name: String) -> some View {
        let night = Self.demoLinkedNight
        switch name {
        case "night":
            NightView(model: NightViewModel(nightId: night.id, state: .loaded(night)), viewerId: night.ownerId)
        case "night-friend":
            NightView(model: NightViewModel(nightId: night.id, state: .loaded(night)), viewerId: Self.demoSam.id)
        case "night-public":
            // Signed in, not tagged, not following: Sam's account is private, so he is counted.
            NightView(model: NightViewModel(nightId: night.id, state: .loaded(Self.demoPublicNight)),
                      viewerId: "0de00000-0000-4000-8000-0000000000c9")
        case "night-gone":
            NightView(model: NightViewModel(nightId: night.id, state: .notAvailable), viewerId: nil)
        default:
            LoginView(auth: auth).onAppear { auth.pendingNightId = night.id }
        }
    }

    /// The people on the demo night: Maya (it's her night), Sam (a private account), Leo, and dee_k
    /// (no display name, so shown by username).
    private static let demoNightOwner = "0de00000-0000-4000-8000-0000000000a1"
    private static let demoNightLeo = "0de00000-0000-4000-8000-0000000000a3"
    private static let demoNightDee = "0de00000-0000-4000-8000-0000000000a4"

    /// The night the `night` screens show: made-up people and places.
    private static let demoLinkedNight: LinkedNight = {
        func stop(_ i: Int, _ name: String, _ category: Category, _ area: String, _ minutes: Int,
                  highlight: Bool = false, at spot: (Double, Double)? = nil) -> SBStopRow {
            SBStopRow(id: nil, name: name, category: category.rawValue, subtype: nil, area: area,
                      highlight: highlight, sortOrder: i, timeMinutes: minutes, latitude: spot?.0, longitude: spot?.1)
        }
        func profile(_ id: String, _ username: String, _ name: String?) -> SBProfile {
            SBProfile(id: id, username: username, phone: nil, displayName: name, bio: nil, avatarUrl: nil,
                      tasteTags: nil, inviteCode: nil)
        }
        let owner = demoNightOwner, leo = demoNightLeo, dee = demoNightDee
        let night = SBNight(id: "0de00000-0000-4000-8000-000000000001", userId: owner,
                            title: "Dumplings, then dancing", person: "", date: "2026-12-11", score: nil,
                            createdAt: "", stops: [
                                stop(0, "Dumpling House", .dinner, "Lower East Side", 19 * 60),
                                stop(1, "Corner Bar", .drinks, "East Village", 21 * 60 + 30),
                                stop(2, "Disco Basement", .club, "Bushwick", 30, highlight: true,
                                     at: (40.7033, -73.9240)),
                            ], users: nil, nightPhotos: nil, nightTags: nil, visibility: "public")
        return LinkedNight(night: night, taggedIds: [demoSam.id, leo, dee],
                           profiles: [owner: profile(owner, "mayaf", "Maya Fields"),
                                      demoSam.id: profile(demoSam.id, "samokafor", "Sam"),
                                      leo: profile(leo, "leo.r", "Leo"), dee: profile(dee, "dee_k", nil)],
                           publicIds: [owner, leo, dee])
    }()

    /// The same night as `public_night` would send it to someone not tagged and not following.
    private static let demoPublicNight: LinkedNight = {
        func stop(_ i: Int, _ name: String, _ category: Category, _ minutes: Int) -> SBPublicNight.Stop {
            SBPublicNight.Stop(name: name, category: category.rawValue, sortOrder: i, timeMinutes: minutes,
                               placeKind: "venue")
        }
        let night = SBPublicNight(
            id: "0de00000-0000-4000-8000-000000000001", userId: demoNightOwner,
            title: "Dumplings, then dancing", date: "2026-12-11",
            stops: [stop(0, "Dumpling House", .dinner, 19 * 60), stop(1, "Corner Bar", .drinks, 21 * 60 + 30),
                    stop(2, "Disco Basement", .club, 30)],
            people: [
                .init(id: demoNightOwner, username: "mayaf", displayName: "Maya Fields", isPrivate: false),
                .init(id: demoSam.id, username: "samokafor", displayName: "Sam", isPrivate: true),
                .init(id: demoNightLeo, username: "leo.r", displayName: "Leo", isPrivate: false),
                .init(id: demoNightDee, username: "dee_k", displayName: nil, isPrivate: false),
            ])
        return LinkedNight(publicNight: night, blockedIds: [])
    }()

    /// A made-up night: no real people, and drawn placeholder photos.
    static let demoNight: FlowState = {
        var flow = FlowState()
        flow.title = "Oysters, then a secret disco"
        flow.date = "2026-12-06"
        var oysters = StopDraft(tmpId: IDGen.next(), name: "Oyster Bar", category: .dinner, area: "Chelsea",
                                price: 2, timeMinutes: 19 * 60 + 30)
        oysters.photos = [placeholderPhoto(.systemOrange, "fork.knife"), placeholderPhoto(.systemPink, "sparkles")]
        let bar = StopDraft(tmpId: IDGen.next(), name: "Wine Bar", category: .drinks, area: "West Village",
                            price: 2, timeMinutes: 21 * 60 + 30)
        let disco = StopDraft(tmpId: IDGen.next(), name: "Secret Disco", category: .club, highlight: true,
                              area: "Lower East Side", timeMinutes: 23 * 60 + 30)
        flow.stops = [oysters, bar, disco]
        return flow
    }()

    /// Dark mode for a `-dark` screen; otherwise back to following the phone, so one dark run
    /// doesn't carry over to the next screen.
    static func setAppearance(for screen: String) {
        // Every other screen in Light, as the simulator was before the default became Dark, so
        // each screen still has a light shot beside its `-dark` one.
        let appearance: AppearancePreference = screen.hasSuffix("-dark") ? .dark : .light
        UserDefaults.standard.set(appearance.rawValue, forKey: AppearancePreference.storageKey)
    }

    static func placeholderPhoto(_ color: UIColor, _ symbol: String) -> UIImage {
        let size = CGSize(width: 600, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let config = UIImage.SymbolConfiguration(pointSize: 220, weight: .semibold)
            if let glyph = UIImage(systemName: symbol, withConfiguration: config)?
                .withTintColor(.white, renderingMode: .alwaysOriginal) {
                glyph.draw(at: CGPoint(x: (size.width - glyph.size.width) / 2,
                                       y: (size.height - glyph.size.height) / 2))
            }
        }
    }
}

/// `<screen>@<page>`: which harness screen, and how far down it is scrolled.
struct ShotPage: Equatable {
    let screen: String
    let page: Int

    /// `people-list@2` is page 2 of `people-list`. A name with no page (or one that isn't a number)
    /// is page 1. `rank-…` names keep their page: `RankShotScreen.Shot` reads it.
    init(_ name: String) {
        guard !name.hasPrefix("rank-"), let at = name.lastIndex(of: "@"),
              let page = Int(name[name.index(after: at)...]) else {
            screen = name
            self.page = 1
            return
        }
        screen = String(name[..<at])
        self.page = max(1, page)
    }

    /// Scrolls the main (largest) scroll view of the screen on top, sheets included, down
    /// `page - 1` steps. Each step is a screen less 80pt, so pages overlap; past the end it stays
    /// at the end.
    @MainActor
    static func scroll(toPage page: Int) {
        guard let s = mainScrollView() else { return }
        let visible = s.bounds.height - s.adjustedContentInset.top - s.adjustedContentInset.bottom
        scroll(s, down: CGFloat(page - 1) * max(100, visible - 80))
    }

    /// The same scroll view, `points` down from its top: for a shot of something just below the fold.
    @MainActor
    static func scroll(down points: CGFloat) {
        guard let s = mainScrollView() else { return }
        scroll(s, down: points)
    }

    /// The same scroll view, `points` up from its end: for a shot of something just above the last
    /// thing on a long page.
    @MainActor
    static func scroll(upFromEnd points: CGFloat) {
        guard let s = mainScrollView() else { return }
        let end = s.contentSize.height + s.adjustedContentInset.top + s.adjustedContentInset.bottom - s.bounds.height
        scroll(s, down: max(0, end - points))
    }

    /// Scrolls to something a lazy page may not have built yet. `jump` asks the page for it (a
    /// `scrollTo`), which does nothing until it's built and never says so: when the page hasn't moved,
    /// this goes down part of a screen, so more of it is built, and asks again. Once it has moved, it is
    /// nudged away and asked once more, and it's there when it comes back to the same place.
    @MainActor
    static func scroll(toLazy jump: () -> Void) async {
        func pause() async { try? await Task.sleep(nanoseconds: 250_000_000) }
        var landed: CGFloat?
        for _ in 0..<24 {
            guard !Task.isCancelled else { return }
            guard let s = mainScrollView() else { await pause(); continue }
            func offset() -> CGFloat { s.contentOffset.y + s.adjustedContentInset.top }
            let from = offset()
            jump()
            await pause()
            let now = offset()
            if abs(now - from) > 20 {
                if let landed, abs(now - landed) <= 2 { return }
                landed = now
                scroll(s, down: max(0, now - 60))
            } else {
                landed = nil
                let visible = s.bounds.height - s.adjustedContentInset.top - s.adjustedContentInset.bottom
                scroll(s, down: from + max(100, visible * 0.6))
            }
            await pause()
        }
        jump()
    }

    @MainActor
    private static func scroll(_ s: UIScrollView, down points: CGFloat) {
        let first = -s.adjustedContentInset.top
        let last = max(first, s.contentSize.height + s.adjustedContentInset.bottom - s.bounds.height)
        s.setContentOffset(CGPoint(x: s.contentOffset.x, y: min(first + points, last)), animated: false)
    }

    @MainActor
    private static func mainScrollView() -> UIScrollView? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return nil }
        var top = window.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        var best: UIScrollView?
        var queue: [UIView] = [top?.view ?? window]
        while !queue.isEmpty {
            let v = queue.removeFirst()
            // Only one with more to show below: not a sideways pager, not a page that fits.
            if let s = v as? UIScrollView, s.isScrollEnabled, !(s is UITextView), s.bounds.height > 200,
               s.contentSize.height > s.bounds.height - s.adjustedContentInset.top - s.adjustedContentInset.bottom,
               (best.map { s.bounds.width * s.bounds.height > $0.bounds.width * $0.bounds.height } ?? true) {
                best = s
            }
            queue.append(contentsOf: v.subviews)
        }
        return best
    }
}

/// `stop-search-map`: stop search with three made-up places called Dante, pin 2 picked, and you a
/// few blocks away. The results come from a fixed list, never MapKit's search.
struct StopSearchMapShot: View {
    @State private var stops: [StopDraft] = []

    static let you = CLLocationCoordinate2D(latitude: 40.7336, longitude: -74.0027)
    static let dantes: [PlaceResult] = [
        dante(street: "79 MacDougal St", neighborhood: "Greenwich Village", lat: 40.7302, lng: -74.0005),
        dante(street: "551 Hudson St", neighborhood: "West Village", lat: 40.7367, lng: -74.0061),
        dante(street: "212 E 10th St", neighborhood: "East Village", lat: 40.7290, lng: -73.9868),
    ]

    private static func dante(street: String, neighborhood: String, lat: Double, lng: Double) -> PlaceResult {
        PlaceResult(name: "Dante", category: .drinks, tag: "Bar", area: "New York, NY", price: nil,
                    completion: nil, latitude: lat, longitude: lng, lat: lat, lng: lng, resolved: true,
                    street: street, neighborhood: neighborhood)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                FieldLabel(label: "Stops")
                StopSearchField(stops: $stops, query: "Dante",
                                searcher: VenueSearcher(completer: FakePlaceCompleter(),
                                                        spotFinder: FixedSpotFinder(places: Self.dantes),
                                                        spotDebounce: 0),
                                user: Self.you, pickedPin: 1)
            }
            .padding(AddFlowView.edgePadding)
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// Screenshots and tests: the map search's answer, fixed.
@MainActor
struct FixedSpotFinder: PlaceSpotFinding {
    let places: [PlaceResult]
    func spots(for query: String, in scope: PlaceSearchScope, limit: Int) async -> [PlaceResult] {
        Array(places.prefix(limit))
    }
}

/// Starts a shot scrolled to its end at accessibility sizes only. At standard sizes the content
/// fits, and a bottom anchor would push the whole page down the screen.
private struct ShotEndAtXL: ViewModifier {
    let atEnd: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        content.defaultScrollAnchor(atEnd && typeSize.isAccessibilitySize ? .bottom : .top)
    }
}

/// `import-one-page`, `import-card-…`: a made-up night in the West Village. Dante, Bar Pisellino (with three other
/// places it could have been) and Employees Only, with drawn photos.
private struct ShotImportCard: View {
    let screen: String
    @State private var title = ""

    /// `-photos-off`: Dante's first photo unchecked, so the card counts one fewer.
    private var shownCard: ImportCard {
        var card = Self.card
        // The last place's end, from its last photo. `-no-end`: not known.
        if !screen.contains("-no-end") { card.setLeft("3", 90) }
        // How long the first two lasted, so nothing asks about a gap between them.
        card.stops[0].endsAt = Self.at(12, 22, 0)
        card.stops[1].endsAt = Self.at(12, 23, 30)
        if screen.contains("-gap") { card.removeStop("2") }
        if screen.contains("-photos-off") { card.togglePhoto("d1") }
        if screen.contains("-added") { card.add(Self.added) }
        return card
    }

    private struct Photos: ImportPhotoImages {
        func thumbnail(_ id: String) async -> UIImage? { picture(id) }
        func image(_ id: String) async -> UIImage? { picture(id) }
        private func picture(_ id: String) -> UIImage {
            switch id.first {
            case "d": return ScreenshotHarness.placeholderPhoto(.systemOrange, "wineglass")
            case "p": return ScreenshotHarness.placeholderPhoto(.systemTeal, "fork.knife")
            default: return ScreenshotHarness.placeholderPhoto(.systemPurple, "music.note")
            }
        }
    }

    private static let newYork = TimeZone(identifier: "America/New_York")!
    private static func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        storedDayCalendar(timeZone: newYork)
            .date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }
    private static func place(_ name: String, _ category: LoreCore.Category, _ lat: Double, _ lon: Double) -> ImportPlace {
        ImportPlace(name: name, category: category, area: "New York, NY", latitude: lat, longitude: lon)
    }

    static let card = ImportCard(date: "2026-12-12", stops: [
        MatchedStop(id: "1", place: place("Dante", .drinks, 40.7288, -74.0018), alternatives: [],
                    arrivedAt: at(12, 21, 15), photoCount: 3, eventTitle: "WV Holiday Bar Crawl",
                    timeZone: newYork, photoIds: ["d1", "d2", "d3"]),
        MatchedStop(id: "2", place: place("Bar Pisellino", .drinks, 40.7331, -74.0040),
                    alternatives: [place("Via Carota", .dinner, 40.7332, -74.0043),
                                   place("Buvette", .dinner, 40.7327, -74.0049),
                                   place("Little Branch", .drinks, 40.7302, -74.0047)],
                    arrivedAt: at(12, 22, 45), photoCount: 4, eventTitle: nil,
                    timeZone: newYork, photoIds: ["p1", "p2", "p3", "p4"],
                    verdict: DeepvisionVerdict(confidence: 0.4, decision: .likely, fired: [.gps]),
                    topOptions: [DeepvisionOption(place: place("Bar Pisellino", .drinks, 40.7331, -74.0040), distance: 9),
                                 DeepvisionOption(place: place("Via Carota", .dinner, 40.7332, -74.0043), distance: 27),
                                 DeepvisionOption(place: place("Buvette", .dinner, 40.7327, -74.0049), distance: 64)]),
        MatchedStop(id: "3", place: place("Employees Only", .drinks, 40.7335, -74.0062), alternatives: [],
                    arrivedAt: at(13, 0, 15), photoCount: 2, eventTitle: nil,
                    timeZone: newYork, photoIds: ["e1", "e2"]),
    ])

    /// "Add a place" picked it: after midnight, last on the night.
    private static let added = StopDraft(tmpId: "goto", name: "Bar Goto", category: .drinks, area: "New York, NY",
                                         timeMinutes: 90, latitude: 40.7232, longitude: -73.9886)

    /// "Via Carota" typed, with the made-up search's answer under it: no Apple Maps request.
    @MainActor
    private static func searchField(_ stops: Binding<[StopDraft]>) -> StopSearchField {
        let found = PlaceResult(name: "Via Carota", category: .dinner, tag: "Restaurant", area: "New York, NY",
                                price: nil, completion: nil, latitude: 40.7332, longitude: -74.0043,
                                lat: 40.7332, lng: -74.0043, resolved: true,
                                street: "51 Grove St", neighborhood: "West Village")
        return StopSearchField(stops: stops, query: "Via Carota",
                               searcher: VenueSearcher(completer: FakePlaceCompleter(),
                                                       spotFinder: FixedSpotFinder(places: [found]),
                                                       spotDebounce: 0),
                               user: StopSearchMapShot.you, pickedPin: nil)
    }

    private var openStop: String? {
        if screen.contains("-added") { return ImportCard.addedId(Self.added) }
        if screen.contains("-open-end") || screen.contains("-no-end") { return "3" }
        return screen.contains("-open") ? "2" : nil
    }

    var body: some View {
        ImportCardView(card: shownCard, title: $title,
                       onChangeStop: { _, _ in }, onRemoveStop: { _ in }, onTake: { _, _ in }, onKeep: {},
                       onSkip: {}, onClose: {}, photos: Photos(), toRank: screen.contains("-first") ? 11 : nil,
                       expandedStop: openStop,
                       photosOpenAt: screen.contains("-photos") ? "1" : nil,
                       searchingStop: screen.contains("-search") ? "2" : nil,
                       searchField: { Self.searchField($0) })
            // `-end`: scrolled to the bottom, where the buttons are at accessibility sizes.
            .defaultScrollAnchor(screen.contains("-end") || screen.contains("-added") || screen.contains("-gap") ? .bottom : .top)
            .padding(AddFlowView.edgePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Theme.background.ignoresSafeArea())
    }
}

/// `activity-*`: Activity with made-up follow requests and inbox rows, never loaded.
private struct CommentsShotScreen: View {
    let name: String
    @State private var post = CommentsShotScreen.night

    private static let me = "0de00000-0000-4000-8000-0000000000e0"
    private static let sam = "0de00000-0000-4000-8000-0000000000b1"
    private static let ava = "0de00000-0000-4000-8000-0000000000b6"
    private static let long = "0de00000-0000-4000-8000-0000000000d1"

    private static var night: FeedPost {
        FeedPost(id: "0de00000-0000-4000-8000-0000000000e2", who: "Sam", initials: "S", when: "2h", dateLabel: "Dec 19",
                 title: "WV Holiday Bar Crawl", person: "", score: 9.2,
                 stops: [], rankContext: "", comments: 0, ownerId: sam, nightDate: "2026-12-19")
    }

    private static func comment(_ n: Int, _ user: String, _ name: String, _ body: String, minutes: Double) -> SBNightComment {
        SBNightComment(id: String(format: "0de00000-0000-4000-8000-00000000c%03d", n), nightId: night.id, userId: user, body: body,
                       createdAt: ISO8601DateFormatter().string(from: Date().addingTimeInterval(-minutes * 60)), username: name)
    }

    private static let thread = [
        comment(1, ava, "ava", "Smalls at midnight was the best part", minutes: 190),
        comment(2, sam, "sam", "Told you", minutes: 150),
        comment(3, sam, "sam", "Dante first next time, then Employees Only if the line isn't around the block", minutes: 149),
        comment(4, me, "jo", "I still think about that piano", minutes: 62),
        comment(5, long, "alexandra_montgomery_whitfield", "Wait, which one was Bar Pisellino?", minutes: 20),
    ]

    private var model: CommentsModel {
        let screen = name.replacingOccurrences(of: "-dark", with: "")
        let mine = UnsentComment(id: "mine", text: "The one with the spritzes")
        switch screen {
        case "comments-empty": return CommentsModel(fixed: [], me: Self.me)
        case "comments-sending": return CommentsModel(fixed: Self.thread, me: Self.me, unsent: [mine], sending: "mine")
        case "comments-failed": return CommentsModel(fixed: Self.thread, me: Self.me, unsent: [mine])
        default: return CommentsModel(fixed: Self.thread, me: Self.me)
        }
    }

    var body: some View {
        Theme.background.ignoresSafeArea()
            .sheet(isPresented: .constant(true)) {
                CommentsSheet(post: $post, isPresented: .constant(true), model: model,
                              detent: name.hasPrefix("comments-half") ? .medium : .large)
            }
    }
}

private struct ActivityShotScreen: View {
    let screen: String
    @StateObject private var model = AppModel()
    @StateObject private var activity = ActivityModel(events: ActivityShotScreen.events)

    private static func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }
    private static func iso(_ minutes: Double) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: ago(minutes))
    }
    private static func request(_ n: Int, _ username: String, _ name: String, minutes: Double) -> FollowRequest {
        FollowRequest(profile: SBProfile(id: String(format: "0de00000-0000-4000-8000-0000000000d%d", n),
                                         username: username, phone: nil, displayName: name, bio: nil,
                                         avatarUrl: nil, tasteTags: nil, inviteCode: nil),
                      createdAt: iso(minutes))
    }

    /// Newest first, as the server sends them. A long name, so the row has to wrap.
    private static let requests: [FollowRequest] = [
        request(1, "alexmw", "Alexandra Montgomery-Whitfield", minutes: 12),
        request(2, "jordanlee", "Jordan Lee", minutes: 130),
        request(3, "mayaf", "Maya Fields", minutes: 60 * 26),
        request(4, "devo", "Dev Okoro", minutes: 60 * 72),
        request(5, "niabrooks", "Nia Brooks", minutes: 60 * 120),
    ]

    private static let night = "0de00000-0000-4000-8000-0000000000e1"
    private static let nightTitle = "WV Holiday Bar Crawl"
    private static let me = "0de00000-0000-4000-8000-0000000000e0"

    /// The inbox: likes and a comment on your night, a new follower, a tag. The follow request
    /// row is there too, as the server sends it; Activity answers it at the top instead.
    private static var events: [ActivityEvent] {
        [
            ActivityEvent(id: "shot-a1", kind: .like, createdAt: ago(40), actorId: "0de00000-0000-4000-8000-0000000000b1",
                          actorUsername: "samokafor", actorDisplayName: "Sam Okafor", nightId: night, nightOwnerId: me,
                          nightTitle: nightTitle, detail: "1"),
            ActivityEvent(id: "shot-a2", kind: .like, createdAt: ago(95), actorId: "0de00000-0000-4000-8000-0000000000b3",
                          actorUsername: "jessr", actorDisplayName: "Jess Rivera", nightId: night, nightOwnerId: me,
                          nightTitle: nightTitle, detail: "1"),
            ActivityEvent(id: "shot-a3", kind: .comment, createdAt: ago(150), actorId: "0de00000-0000-4000-8000-0000000000b3",
                          actorUsername: "jessr", actorDisplayName: "Jess Rivera", nightId: night, nightOwnerId: me,
                          nightTitle: nightTitle, detail: "The last stop was the right call"),
            ActivityEvent(id: "shot-a4", kind: .followRequest, createdAt: ago(12), actorId: "0de00000-0000-4000-8000-0000000000d1",
                          actorUsername: "alexmw", actorDisplayName: "Alexandra Montgomery-Whitfield"),
            ActivityEvent(id: "shot-a5", kind: .follower, createdAt: ago(60 * 28), actorId: "0de00000-0000-4000-8000-0000000000b5",
                          actorUsername: "jeffdj", actorDisplayName: "DJ Marco"),
            // 20261229140000_activity_invites.sql: a take on your night (never which), and someone who
            // joined from your invite.
            ActivityEvent(id: "shot-a7", kind: .take, createdAt: ago(60 * 5), actorId: "0de00000-0000-4000-8000-0000000000b6",
                          actorUsername: "avalin", actorDisplayName: "Ava Lin", nightId: night, nightOwnerId: me,
                          nightTitle: nightTitle),
            ActivityEvent(id: "shot-a8", kind: .joined, createdAt: ago(60 * 50), actorId: "0de00000-0000-4000-8000-0000000000b7",
                          actorUsername: "jo", actorDisplayName: "Jo Park"),
            // Nia's id is the one in `requests`, so her circle is one colour on both.
            ActivityEvent(id: "shot-a6", kind: .tag, createdAt: ago(60 * 24 * 9), actorId: "0de00000-0000-4000-8000-0000000000d5",
                          actorUsername: "niabrooks", actorDisplayName: "Nia Brooks",
                          nightId: "0de00000-0000-4000-8000-0000000000e2",
                          nightOwnerId: "0de00000-0000-4000-8000-0000000000d5", nightTitle: "Karaoke for Kemi"),
        ]
    }

    private static let search = PeopleSearchFixture(
        recent: [],
        suggestions: [
            SearchPerson(id: "0de00000-0000-4000-8000-0000000000b4", username: "jeremyo", displayName: "Jérémy Okafor",
                         reason: "Out with Sam and Jess 2×"),
            // Jordan's and Maya's ids are the ones in `requests`, so each has one colour everywhere.
            SearchPerson(id: "0de00000-0000-4000-8000-0000000000d2", username: "jordanlee", displayName: "Jordan Lee",
                         reason: "3 mutual friends"),
            SearchPerson(id: "0de00000-0000-4000-8000-0000000000d3", username: "mayaf", displayName: "Maya Fields",
                         reason: "On WV Holiday Bar Crawl"),
        ])

    var body: some View {
        ActivityView(model: model, activity: activity, loads: false,
                     previewRequests: screen == "activity-requests-many" ? Self.requests : Array(Self.requests.prefix(2)),
                     searchFixture: screen == "activity-search" ? Self.search : nil)
    }
}

/// Overlapping nights' screens for PR screenshots, on `FakeOverlapService` and `OverlapDemo`'s
/// made-up nights: no network, no account. Drawn with the feature on, whatever the flag says.
enum OverlapShots {
    static let screens = [
        "overlap-log", "overlap-log-split", "overlap-friend-night", "overlap-friend-night-added",
        "overlap-join-more-stops", "overlap-join-more-stops-added",
        "overlap-join-more-stops-dark", "overlap-join-more-stops-added-dark",
        "overlap-private-place", "overlap-shared-simple", "overlap-shared-diverging", "overlap-ranks",
        "overlap-two-groups", "overlap-two-groups-theirs", "overlap-moment",
        "overlap-morning", "overlap-morning-added",
        // Ben's picks, Dec 13: one-tap Leave with Undo, and the Settings > Privacy switch.
        "overlap-leave", "overlap-left", "overlap-leave-failed",
        "overlap-settings", "overlap-settings-failed",
    ]

    static let sam = SBFriend(id: OverlapDemo.sam, username: "samokafor", displayName: "Sam", avatarUrl: nil)
    static let ben = SBFriend(id: OverlapDemo.ben, username: "ben", displayName: "Ben", avatarUrl: nil)
    static let maya = SBFriend(id: OverlapDemo.maya, username: "mayaf", displayName: "Maya", avatarUrl: nil)
    static let mom = SBFriend(id: OverlapDemo.mom, username: "mom", displayName: "Mom", avatarUrl: nil)
    static let dad = SBFriend(id: OverlapDemo.dad, username: "dad", displayName: "Dad", avatarUrl: nil)

    /// Bar Pisellino, Le Bain, Pacha.
    static let stops = [StopPeopleDraft(id: 0, name: "Bar Pisellino", timeMinutes: 22 * 60 + 40),
                        StopPeopleDraft(id: 1, name: "Le Bain", timeMinutes: 23 * 60 + 30),
                        StopPeopleDraft(id: 2, name: "Pacha", timeMinutes: 75)]

    /// Dad's 60th: Lucien, then Pacha and Joe's Pizza.
    static let twoGroupStops = [StopPeopleDraft(id: 0, name: "Lucien", timeMinutes: 19 * 60),
                                StopPeopleDraft(id: 1, name: "Pacha", timeMinutes: 23 * 60),
                                StopPeopleDraft(id: 2, name: "Joe's Pizza", timeMinutes: 2 * 60)]

    /// Mom and Dad at dinner; "New group from here" before Pacha with Sam and Ben.
    static var twoGroups: NightGroups {
        var groups = NightGroups()
        groups.split(at: 1, everyone: [mom, dad].map { WhoIcon(lore: $0).id })
        for f in [sam, ben] { groups.add(WhoIcon(lore: f).id, to: .second) }
        return groups
    }

    static func service() -> FakeOverlapService {
        FakeOverlapService(nights: [OverlapDemo.samsNight, OverlapDemo.kemisNight, OverlapDemo.twoGroups,
                                    OverlapDemo.diverging, OverlapDemo.together, OverlapDemo.graceNight])
    }

    /// The confetti, mid-burst, so a still shows it.
    static let burst = 0.45
}

/// One overlapping-nights screen by name (`OverlapShots.screens`).
struct OverlapShotScreen: View {
    let name: String
    @State private var person = ""
    @State private var tagged = [OverlapShots.sam, OverlapShots.ben, OverlapShots.maya]
    @State private var taggedTwoGroups = [OverlapShots.mom, OverlapShots.dad, OverlapShots.sam, OverlapShots.ben]
    @StateObject private var morning = MorningSuggestionsModel(service: OverlapShots.service(),
                                                               preloaded: [OverlapDemo.suggestion],
                                                               seen: OverlapSeen(defaults: UserDefaults(suiteName: "overlap-shots") ?? .standard))

    private var me: String { OverlapDemo.me }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            content
        }
    }

    private func friendNight(_ night: OverlapNight, owner: String, viewer: String = OverlapDemo.me,
                             added: Bool = false) -> some View {
        let model = AddToMyNightModel(sourceNightId: night.nightId, ownerName: owner,
                                      service: OverlapShots.service(), meId: { viewer },
                                      preloaded: night.display(for: viewer))
        model.undoWindow = 60_000_000_000
        return AddToMyNightView(model: model, frozenBurst: OverlapShots.burst)
            .task { if added { await model.addAll() } }
    }

    @ViewBuilder private var content: some View {
        switch name.replacingOccurrences(of: "-dark", with: "") {
        case "overlap-log":
            WhoWasThereView(person: $person, tagged: $tagged, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "Pisellino, then Pacha", friends: tagged,
                            stops: OverlapShots.stops, overlapOn: true)
                .padding(18)
        case "overlap-log-split":
            WhoWasThereView(person: $person, tagged: $taggedTwoGroups, onSave: { _, _, _ in }, onSkip: {},
                            nightTitle: "Dad's 60th, then Pacha", friends: taggedTwoGroups,
                            stops: OverlapShots.twoGroupStops, overlapOn: true, groups: OverlapShots.twoGroups)
                .padding(18)
        case "overlap-friend-night":
            friendNight(OverlapDemo.samsNight, owner: "Sam")
        case "overlap-friend-night-added":
            friendNight(OverlapDemo.samsNight, owner: "Sam", added: true)
        case "overlap-join-more-stops":
            friendNight(OverlapDemo.graceNight, owner: "Grace")
        case "overlap-join-more-stops-added":
            friendNight(OverlapDemo.graceNight, owner: "Grace", added: true)
        case "overlap-private-place":
            friendNight(OverlapDemo.kemisNight, owner: "Kemi")
        case "overlap-shared-simple":
            page(OverlapDemo.together.display(for: me))
        case "overlap-shared-diverging":
            page(OverlapDemo.diverging.display(for: me))
        case "overlap-ranks":
            SharedRanksSheet(display: OverlapDemo.diverging.display(for: me))
        case "overlap-two-groups":
            page(OverlapDemo.twoGroups.display(for: me),
                 note: "Mom and Dad see dinner. Sam and Ben see Pacha and Joe's Pizza. Neither group sees the other's people or places.")
        case "overlap-two-groups-theirs":
            friendNight(OverlapDemo.twoGroups, owner: "Riley", viewer: OverlapDemo.sam)
        case "overlap-moment":
            VStack {
                Spacer()
                if let moment = OverlapDemo.diverging.display(for: me).moment {
                    OverlapMomentToast(moment: moment, frozenBurst: OverlapShots.burst, onDone: {})
                        .padding(.horizontal, 18)
                        .padding(.bottom, 84)
                }
            }
        case "overlap-morning", "overlap-morning-added":
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceLG) {
                    Text("Good morning, Riley").font(Theme.display).foregroundColor(Theme.text)
                    Text("Here's last night.").font(Theme.body).foregroundColor(Theme.textSecondary)
                    MorningSuggestionList(model: morning, meName: "riley", frozenBurst: OverlapShots.burst)
                }
                .padding(24)
            }
            .task {
                guard name.contains("added") else { return }
                morning.undoWindow = 60_000_000_000
                await morning.accept(OverlapDemo.suggestion)
            }
        case "overlap-leave", "overlap-left", "overlap-leave-failed":
            OverlapLeaveShot(name: name.replacingOccurrences(of: "-dark", with: ""))
        case "overlap-settings", "overlap-settings-failed":
            OverlapSettingsShot(failed: name.contains("failed"))
        default:
            EmptyView()
        }
    }

    /// Your night page's new part: the verdict, the faces, then the route.
    private func page(_ display: SharedNightDisplay, note: String? = nil) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(formatDateLabel(display.date).uppercased())
                        .font(.system(size: 11.5, weight: .bold)).tracking(1.4).foregroundColor(Theme.accent)
                    Text(display.title).font(.system(size: 26, weight: .bold, design: .serif))
                        .foregroundColor(Theme.text).fixedSize(horizontal: false, vertical: true)
                }
                SharedNightSection(display: display)
                SharedRouteList(display: display)
                if let note {
                    Label(note, systemImage: "lock")
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Theme.spaceLG)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radiusLG).stroke(Theme.border, lineWidth: 1))
                }
            }
            .padding(18)
        }
    }
}

/// `overlap-leave`, `overlap-left`, `overlap-leave-failed`: your night page for WV Holiday Bar Crawl
/// (linked with Sam's and Maya's), with Leave; just after Leave, with Undo; and after a Leave that
/// didn't reach the server (the shared night is back, with the quiet line). The real night page,
/// on `FakeOverlapService`.
private struct OverlapLeaveShot: View {
    let name: String
    @StateObject private var model = AppModel()
    @StateObject private var shared: SharedNightModel
    @State private var presented = true

    init(name: String) {
        self.name = name
        let service = OverlapShots.service()
        service.failLeaves = name == "overlap-leave-failed"
        let preview = SharedNightModel(service: service,
                                       preloaded: OverlapDemo.barCrawl.display(for: OverlapDemo.me))
        _shared = StateObject(wrappedValue: preview)
    }

    var body: some View {
        NightRecapView(eveningId: OverlapDemo.barCrawl.nightId, model: model, isPresented: $presented,
                       sharedPreview: shared)
            .onAppear { model.db = Self.library }
            .task {
                switch name {
                case "overlap-left":
                    shared.undoWindow = 600_000_000_000
                    await shared.leave(nightId: OverlapDemo.barCrawl.nightId)
                case "overlap-leave-failed":
                    shared.undoWindow = 0
                    shared.retryDelays = []
                    await shared.leave(nightId: OverlapDemo.barCrawl.nightId)
                default:
                    break
                }
            }
    }

    /// Your copy of the night: the three bars you logged.
    static var library: AppDatabase {
        let night = OverlapDemo.barCrawl
        var d = emptyDatabase()
        var ids: [String] = []
        for stop in night.stops where stop.peopleIds.contains(OverlapDemo.me) {
            let id = "wv-" + stop.id
            ids.append(id)
            d.items[id] = Venue(id: id, name: stop.name, category: stop.category, eveningId: night.nightId,
                                bucket: .loved, area: "Morgantown", timeMinutes: stop.timeMinutes)
        }
        d.evenings[night.nightId] = Evening(id: night.nightId, title: night.title, person: "Sam and Maya",
                                            date: night.date, stopIds: ids)
        d.eveningRank = [night.nightId]
        d.eveningBucket[night.nightId] = .loved
        return d
    }
}

/// `overlap-settings`, `overlap-settings-failed`: Settings > Privacy with "Link my nights with
/// friends automatically" (on, the default), and after turning it off failed to save (back on, with
/// the quiet line). The real section, on a made-up server.
private struct OverlapSettingsShot: View {
    let failed: Bool
    @StateObject private var autoLink: AutoLinkNightsModel
    @Environment(\.dynamicTypeSize) private var typeSize

    init(failed: Bool) {
        self.failed = failed
        let defaults = UserDefaults(suiteName: "overlap-shots-settings") ?? .standard
        let shotUser = OverlapDemo.me
        defaults.removeObject(forKey: autoLinkNightsStorageKey)
        defaults.removeObject(forKey: autoLinkNightsKey(for: shotUser))
        _autoLink = StateObject(wrappedValue: AutoLinkNightsModel(
            defaults: defaults, userId: { shotUser }, fetch: { _ in true },
            write: { _, _ in throw OverlapServiceError.failed("offline") }))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                list
                    .task {
                        await autoLink.load()
                        guard failed else { return }
                        await autoLink.set(false)
                        // At the accessibility sizes the switch, and the line under it, start
                        // below the first screen.
                        guard typeSize.isAccessibilitySize else { return }
                        try? await Task.sleep(for: .milliseconds(400))
                        proxy.scrollTo(AutoLinkNightsSection.rowID, anchor: .top)
                    }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {}.foregroundColor(Theme.accent)
                }
            }
        }
    }

    private var list: some View {
        List {
            Section {
                privateAccount
            } header: {
                Text("Privacy").foregroundColor(Theme.textSecondary)
            } footer: {
                Text("Anyone on Lore can follow you and see your nights.")
                    .font(.footnote).foregroundColor(Theme.textSecondary)
            }
            .listRowBackground(Theme.surface)
            AutoLinkNightsSection(model: autoLink)
            Section {
                SettingsNavLabel(title: "Blocked people", icon: "hand.raised")
            }
            .listRowBackground(Theme.surface)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
    }

    /// As on Settings: the switch goes under its title at the accessibility sizes.
    @ViewBuilder
    private var privateAccount: some View {
        if SettingsView.toggleStacks(at: typeSize) {
            VStack(alignment: .leading, spacing: Theme.spaceSM) {
                SettingsRowLabel(title: "Private account", icon: "lock")
                Toggle("Private account", isOn: .constant(false))
                    .labelsHidden()
                    .tint(Theme.accent)
            }
        } else {
            Toggle(isOn: .constant(false)) { SettingsRowLabel(title: "Private account", icon: "lock") }
                .tint(Theme.accent)
        }
    }
}

/// #177's XL follow-up screens, on made-up data (WV Holiday Bar Crawl), never loaded.
private struct ShotXLFollowup: View {
    let screen: String
    @State private var following: Set<String> = []
    @State private var post = ShotXLFollowup.feedPost
    @State private var unfollow: UnfollowPrompt? =
        UnfollowPrompt(userId: "0de00000-0000-4000-8000-0000000000d1", username: "alexandra.montgomery",
                       isPrivate: true)

    static let screens = ["feed-card", "place-callout", "follow-requests", "unfollow-confirm", "share-editor",
                          "share-editor-link", "share-card-sky"]

    /// The screen for `<screen>[-end|-mid][-dark]`; nil for any other name. `-end` starts scrolled
    /// to the bottom (at XL text, Suggested for you and the share editor's photo slots are below the
    /// fold); `-mid` starts scrolled to the middle (the share editor's "On the card" slots, two
    /// across at XL, fall between the top and end shots).
    static func base(_ name: String) -> String? {
        var base = name
        for suffix in ["-dark", "-end", "-mid"] where base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
        return screens.contains(base) ? base : nil
    }

    /// Dark for the whole run when the name ends in `-dark`. In the registration domain, so
    /// nothing is saved on the phone.
    static func prepareAppearance() {
        guard let name = ScreenshotHarness.screen, base(name) != nil, name.hasSuffix("-dark") else { return }
        UserDefaults.standard.register(defaults: [AppearancePreference.storageKey: AppearancePreference.dark.rawValue])
    }

    private static func profile(_ n: Int, _ username: String, _ name: String) -> SBProfile {
        SBProfile(id: String(format: "0de00000-0000-4000-8000-0000000000d%d", n), username: username, phone: nil,
                  displayName: name, bio: nil, avatarUrl: nil, tasteTags: nil, inviteCode: nil)
    }

    private static let people = [
        profile(1, "alexandra.montgomery", "Alexandra Montgomery-Whitfield"),
        profile(2, "jordanlee", "Jordan Lee"),
        profile(3, "mayaf", "Maya Fields"),
    ]

    /// `feed-card`'s people to follow: not Jordan, who posted the night above them.
    private static let suggested = [people[0], people[2], profile(5, "niabrooks", "Nia Brooks")]

    /// Jordan's night, on the server, so the card has its likes and comments row. No rank line: the
    /// empty "✦" line that ran into the stop line at XL is hidden. The facelift's feed is
    /// photo-led, so the card has its photos (the cover first) and is Jordan's #1, for the
    /// cover's "#1 · 9.6" chip.
    private static let feedPost: FeedPost = {
        var post = FeedPost(
            id: "0de00000-0000-4000-8000-0000000000e1", who: "Jordan Lee", initials: "JL", when: "2h", dateLabel: "Dec 12",
            title: "WV Holiday Bar Crawl", person: "Sam and Maya", score: 9.6,
            stops: [FeedStop(name: "Dante", category: .drinks, subtype: "Cocktail bar", highlight: true, repeatCount: 0),
                    FeedStop(name: "Bar Pisellino", category: .drinks, subtype: "Wine bar", highlight: false, repeatCount: 0),
                    FeedStop(name: "Employees Only", category: .drinks, subtype: nil, highlight: false, repeatCount: 0)],
            photoURLs: ShotXLFollowup.photoURLs, rankContext: "", comments: 3, ownerId: people[1].id,
            nightId: "0de00000-0000-4000-8000-0000000000e1", likes: 4)
        post.ownerRank = 1
        return post
    }()

    private static var pin: PlacePin {
        let night = SBNight(id: "0de00000-0000-4000-8000-0000000000e1", userId: "0de00000-0000-4000-8000-0000000000d2",
                            title: "WV Holiday Bar Crawl", person: "Sam and Maya", date: "2026-12-12", score: 8.4,
                            createdAt: "2026-12-13T02:00:00Z", stops: nil,
                            users: SBProfileSlim(username: "jordanlee", avatarUrl: nil))
        return PlacePin(id: "pisellino", name: "Bar Pisellino and the Little Branch Back Room", category: .drinks,
                        coordinate: CLLocationCoordinate2D(latitude: 40.7331, longitude: -74.0040), visits: 3,
                        bestScore: 8.4, bestNight: night)
    }

    /// The crawl on the sky card (C1): three stops with their places, the last at 1:20 AM.
    static var skyCardData: ShareCardData {
        var data = ShareCardData(title: "WV Holiday Bar Crawl", person: "Sam and Ava", score: 9.1,
                                 dateLabel: "Dec 19, 2026",
                                 venues: [("Bar Pisellino", .drinks, 21 * 60 + 10), ("Employees Only", .drinks, 23 * 60 + 5),
                                          ("Smalls", .club, 80)],
                                 photoURLs: ["pisellino", "neon", "karaoke"].compactMap { ProfileShots.photos[$0] })
        data.nightDate = "2026-12-19"
        data.venuePlaces = [NightSkyPlace(latitude: 40.7330, longitude: -74.0033),
                            NightSkyPlace(latitude: 40.7335, longitude: -74.0061),
                            NightSkyPlace(latitude: 40.7344, longitude: -74.0027)]
        data.area = "West Village"
        return data
    }

    /// Four drawn photos written to the temporary folder; the editor loads them like any URL.
    private static let photoURLs: [String] = {
        let looks: [(UIColor, String)] = [(.systemOrange, "wineglass"), (.systemTeal, "fork.knife"),
                                          (.systemPurple, "music.note"), (.systemPink, "sparkles")]
        return looks.enumerated().compactMap { i, look in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("shot-177-\(i).png")
            guard let data = ScreenshotHarness.placeholderPhoto(look.0, look.1).pngData(),
                  (try? data.write(to: url)) != nil else { return nil }
            return url.absoluteString
        }
    }()

    var body: some View {
        switch screen {
        case "feed-card":
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spaceMD) {
                    FeedPostCard(post: $post)
                        .spruceCardBleed(containerEdge: 18)
                    SuggestedRow(suggested: Self.suggested, following: $following)
                }
                .padding(18)
            }
            .shotStatusBarCover()
            .background(Theme.background.ignoresSafeArea())
        case "place-callout":
            PlaceCalloutShot(pin: Self.pin)
        case "follow-requests":
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.people.map { FollowRequest(profile: $0, createdAt: "2026-12-15T20:00:00Z") }) { request in
                        FollowRequestRow(request: request, actions: HStack(spacing: Theme.spaceSM) {
                            RequestPill(title: "Accept", filled: true) {}
                            RequestPill(title: "Decline") {}
                        })
                    }
                }
                .padding(.horizontal, 18)
            }
            .background(Theme.background.ignoresSafeArea())
        case "unfollow-confirm":
            VStack(alignment: .leading) {
                Text("Alexandra Montgomery-Whitfield").font(Theme.title).foregroundColor(Theme.text)
                Spacer()
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.background.ignoresSafeArea())
            .unfollowConfirmation($unfollow) { _ in }
        case "share-card-sky":
            // Share card C1: the crawl's photo, then its name on the real sky over Smalls at 1:20 AM.
            ShareCardEditor(data: Self.skyCardData, isPresented: .constant(true), style: .sky)
        default:
            ShareCardEditor(data: ShareCardData(title: "WV Holiday Bar Crawl", person: "Sam and Maya", score: 8.4,
                                                dateLabel: "Dec 12, 2026",
                                                venues: [("Dante", .drinks, 21 * 60 + 15),
                                                         ("Bar Pisellino", .drinks, 22 * 60 + 45),
                                                         ("Employees Only", .drinks, 15)],
                                                photoURLs: Self.photoURLs,
                                                // Every photo at a stop, the last two at the last
                                                // one, so each tile and polaroid has its caption.
                                                photoStops: Dictionary(uniqueKeysWithValues:
                                                    Self.photoURLs.enumerated().map { ($1, min($0, 2)) }),
                                                nightDate: "2026-12-12"),
                            isPresented: .constant(true),
                            textLinkNightId: screen == "share-editor-link" ? Self.feedPost.nightId : nil)
        }
    }
}

/// The four text buttons from the Dec 10 review (L5), as the screens use them, each outlined
/// just outside its tap area and labelled with its size.
private struct ShotTapTargets: View {
    /// The space between a tap area and its outline, so the line never runs through a letter (the
    /// text reaches both edges of its tap area).
    static let outlineGap: CGFloat = 4

    /// The line under the heading. `tap-targets-plain` draws no outlines, so it doesn't mention one.
    static func note(outlined: Bool) -> String {
        let sizes = "Every tap area is at least 44 pt tall. Labels are at standard size; buttons are at the phone's text size."
        return outlined ? "Dashed outline: drawn \(Int(outlineGap)) pt outside the tap area. " + sizes : sizes
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spaceMD) {
                // The headings and labels stay at the standard text size so that, at accessibility
                // sizes, every button (drawn at the device's text size) fits on one screen.
                Group {
                    Text("Tap targets").font(Theme.title).foregroundColor(Theme.text)
                    Text(Self.note(outlined: ScreenshotHarness.screen != "tap-targets-plain"))
                        .font(Theme.caption).foregroundColor(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .dynamicTypeSize(.large)
                ShotTapRow(label: "Profile · Get started card") { GetStartedHideButton {} }
                ShotTapRow(label: "Who was there?") { TextLinkButton(title: "Find a friend") {} }
                ShotTapRow(label: "Who was there? (many friends)") {
                    TextLinkButton(title: "Search everyone you follow") {}
                }
                ShotTapRow(label: "Feed · tagged night") {
                    TextLinkButton(title: "I was there →") {}
                }
                ShotTapRow(label: "Feed · tagged night, ranked") { TextLinkButton(title: "Compare your ranks →") {} }
                ShotTapRow(label: "Night recap") { TextLinkButton(title: "Compare with friends") {} }
            }
            .padding(18)
        }
    }
}

/// One control, outlined, under a label giving its measured tap area (not the outline's size).
private struct ShotTapRow<Control: View>: View {
    let label: String
    @ViewBuilder let control: () -> Control
    @State private var size: CGSize = .zero

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spaceSM) {
            Text("\(label) · \(Int(size.width.rounded())) x \(Int(size.height.rounded())) pt")
                .font(Theme.caption).foregroundColor(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .dynamicTypeSize(.large)
            control()
                .overlay {
                    if ScreenshotHarness.screen != "tap-targets-plain" {
                        Rectangle().stroke(Theme.accent, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .padding(-ShotTapTargets.outlineGap)
                    }
                }
                .background(GeometryReader { geo in
                    Color.clear
                        .onAppear { size = geo.size }
                        .onChange(of: geo.size) { _, new in size = new }
                })
        }
    }
}

/// What Profile shows on the `rank-profile-…` screens in place of the account's own profile,
/// follow count and `my_city_rank()`. Nil on every other run.
@MainActor
struct ProfileShotData {
    let displayName: String
    let bio: String
    let tasteTags: [String]
    let cityRank: CityRankBucket?
    let following: Int

    static let current: ProfileShotData? = {
        guard let shot = ScreenshotHarness.screen.flatMap(RankShotScreen.Shot.init), shot.view == "profile" else {
            return nil
        }
        return ProfileShotData(displayName: "Morgan Vale", bio: "Dumplings, live jazz, and always one more stop.",
                               tasteTags: ["Jazz", "Dumplings", "Rooftops"], cityRank: shot.cityRank, following: 5)
    }()
}

/// The `rank-…` screens: the screens behind "Top x% in NYC" and the streak surfaces (profile,
/// reveal, weekly recap and Year in Review, per Ben on Dec 17 2026), on one
/// made-up account (no real people), signed out so nothing loads from the network. Shows nothing
/// while signed in, since it would stand in for that account's own data.
///
/// Name: `rank-<screen>[-<rank>][-dark][@<page>]`.
/// - screen: `profile` (Profile as the tabs show it), `board` (the friend leaderboard sheet),
///   `reveal` (the reveal for the newest night, inside the add flow's padding), `recap` (the sheet
///   the feed's recap opens), `recapimage` (the picture its
///   Share sends), `year` (Year in review), or ranking a new night: `gut` (a stop's take),
///   `showdown` (two of tonight's stops), `compare` (a stop against your history) and `night` (the
///   night against another night).
/// - rank: `top<n>` for any of the ten tiers (`top1`, `top2`, `top5`, `top10`, `top15`, `top20`,
///   `top25`, `top30`, `top40`, `top50`), or `norank` (no bucket: the row is hidden). Profile and
///   the leaderboard only.
/// - `-dark`: dark appearance (else light), whatever the simulator is set to.
/// - `@<page>`: scrolled down page - 1 screens (each step a screen less 80pt, so pages overlap).
///   Past the end it stays at the bottom.
struct RankShotScreen: View {
    let name: String
    @ObservedObject var auth: AuthModel
    @StateObject private var model = AppModel()
    @StateObject private var history = ProfileStatsModel()
    @State private var ready = false
    /// The ranking under way on `rank-gut`, `rank-showdown`, `rank-compare` and `rank-night`.
    @State private var session: RankSession?

    struct Shot {
        let view: String
        let rank: String?
        let dark: Bool
        let page: Int

        init?(_ screen: String) {
            guard screen.hasPrefix("rank-") else { return nil }
            var name = String(screen.dropFirst("rank-".count))
            var page = 1
            if let at = name.firstIndex(of: "@") {
                page = Int(name[name.index(after: at)...]) ?? 1
                name = String(name[..<at])
            }
            var parts = name.split(separator: "-").map(String.init)
            dark = parts.last == "dark"
            if dark { parts.removeLast() }
            guard let first = parts.first else { return nil }
            view = first
            rank = parts.count > 1 ? parts[1] : nil
            self.page = max(1, page)
        }

        var cityRank: CityRankBucket? {
            guard let rank, rank.hasPrefix("top"), let percent = Int(rank.dropFirst(3)) else { return nil }
            return CityRankBucket(rawValue: percent)
        }
    }

    /// Light or dark for the whole run, from the screen's name. In the registration domain, so
    /// nothing is saved on the phone.
    static func prepareAppearance() {
        guard let shot = ScreenshotHarness.screen.flatMap(Shot.init) else { return }
        let appearance: AppearancePreference = shot.dark ? .dark : .light
        UserDefaults.standard.register(defaults: [AppearancePreference.storageKey: appearance.rawValue])
    }

    var body: some View {
        // A ZStack, not a Group: a Group with nothing in it yet has nothing to run `.task` on.
        ZStack {
            Theme.background.ignoresSafeArea()
            if ready, let shot = Shot(name) {
                content(shot)
            }
        }
        .task {
            guard !ready, !auth.isLoggedIn else { return }
            model.db = Self.demoDatabase()
            auth.currentUsername = "morganv"
            // Signed out this returns at once with no server nights, so nothing waits on it.
            await history.load()
            session = Self.demoRanking(view: Shot(name)?.view ?? "", db: model.db)
            ready = true
            guard let shot = Shot(name), shot.page > 1 else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            ShotPage.scroll(toPage: shot.page)
        }
    }

    @ViewBuilder
    private func content(_ shot: Shot) -> some View {
        switch shot.view {
        case "profile":
            // As RootView draws the Profile tab.
            VStack(spacing: 0) {
                HeaderView(tab: .profile)
                // Profile is its own scroll view (its Nights | Spots | Map | Stats bar pins).
                NavigationStack {
                    ProfileView(model: model, auth: auth, profileTab: .constant(.stats),
                                scrollRequest: .constant(nil), headerSheet: .constant(nil))
                }
                TabBarView(tab: .profile, onTab: { _ in }, onAdd: {})
            }
        case "board":
            FriendLeaderboardView(isPresented: .constant(true), scoresVisible: model.nightScoresVisible,
                                  nightsToUnlock: model.nightsToUnlockScores, cityRank: shot.cityRank,
                                  board: Self.demoBoard())
        case "reveal":
            if let result = Self.demoReveal(model: model) {
                // As the add flow shows it: edge to edge (the reveal sets its own edges).
                RevealStepView(result: result, onDone: {})
            }
        case "recap":
            if let recap = model.lastWeekRecap() {
                // The streak counts nights out only, as everywhere.
                WeeklyRecapView(recap: recap, streak: model.recapStreak(for: recap), isPresented: .constant(true))
            }
        case "recapimage":
            if let recap = model.lastWeekRecap(),
               let image = WeeklyRecapView.shareImage(recap: recap, streak: model.recapStreak(for: recap),
                                                      colorScheme: shot.dark ? .dark : .light, scale: 2) {
                // The picture Share sends, fitted to the screen. It doesn't follow the text size.
                Image(uiImage: image).resizable().scaledToFit()
            }
        case "year":
            YearInReviewView(model: model, history: history, auth: auth, isPresented: .constant(true))
        case "gut", "showdown", "compare", "night":
            if let session {
                RankFunFlowView(session: session, onClose: {}, loadsPhotos: false)
                    .padding(AddFlowView.edgePadding)
            }
        default:
            EmptyView()
        }
    }

    /// Ranking a new night on the made-up account, answered up to the step `view` names: the first
    /// stop's take, tonight's two bars against each other, a stop against your history, or the
    /// night against another night. Any other name: nil.
    static func demoRanking(view: String, db: AppDatabase) -> RankSession? {
        guard ["gut", "showdown", "compare", "night"].contains(view) else { return nil }
        var flow = FlowState()
        flow.title = "WV Holiday Bar Crawl"
        flow.date = shifted("2026-12-12")
        flow.stops = [StopDraft(tmpId: "shot-r1", name: "Dante", category: .drinks, timeMinutes: 21 * 60 + 15),
                      StopDraft(tmpId: "shot-r2", name: "Bar Pisellino", category: .drinks, timeMinutes: 22 * 60 + 45)]
        let session = RankSession(flow: flow, db: db)
        // Every answer moves on a step, so this ends well before 40.
        for _ in 0..<40 {
            guard let step = session.ranker?.step else { return session }
            switch step {
            case .gut:
                if view == "gut" { return session }
                session.logGut(.loved)
            case .showdown:
                if view == "showdown" { return session }
                session.answerCompare(newIsBetter: true)
            case .compare:
                if view == "compare" { return session }
                session.answerCompare(newIsBetter: true)
            case .night:
                return session
            case .nightGut, .done:
                return session
            }
        }
        return session
    }

    // MARK: Made-up data

    private struct DemoStop { let name: String; let cat: Category; let area: String; let star: Bool }
    private struct DemoNight { let date: String; let title: String; let person: String; let stops: [DemoStop] }

    private static func s(_ name: String, _ cat: Category, _ area: String, _ star: Bool = false) -> DemoStop {
        DemoStop(name: name, cat: cat, area: area, star: star)
    }
    private static func ferro(_ star: Bool = false) -> DemoStop { s("Little Ferro", .dinner, "West Village", star) }
    private static func juniper(_ star: Bool = false) -> DemoStop { s("Juniper Room", .drinks, "Lower East Side", star) }
    private static func blueHour(_ star: Bool = false) -> DemoStop { s("Blue Hour Jazz", .activity, "Harlem", star) }
    private static func noodle(_ star: Bool = false) -> DemoStop { s("Harbor Noodle", .dinner, "Chinatown", star) }
    private static func arcade(_ star: Bool = false) -> DemoStop { s("Night Owl Arcade", .activity, "Williamsburg", star) }
    private static func mezcal(_ star: Bool = false) -> DemoStop { s("Mezcal Cellar", .drinks, "East Village", star) }
    private static func kettle(_ star: Bool = false) -> DemoStop { s("Kettle & Crumb", .coffee, "Park Slope", star) }
    private static func lanes(_ star: Bool = false) -> DemoStop { s("Pier 9 Lanes", .activity, "Chelsea", star) }
    private static func saffron(_ star: Bool = false) -> DemoStop { s("Saffron Table", .dinner, "Jackson Heights", star) }
    private static func lantern(_ star: Bool = false) -> DemoStop { s("The Lantern", .drinks, "Greenpoint", star) }

    /// 19 nights dated as if today were in the week of Mon Dec 14 2026 (`shifted` moves them to
    /// the current week): a 9-week run in June and July, two lone September nights, and a 7-week
    /// run up to last week (two nights in the week of Dec 7).
    private static let nights: [DemoNight] = [
        DemoNight(date: "2026-06-06", title: "First warm night", person: "Sam", stops: [ferro(), juniper(true)]),
        DemoNight(date: "2026-06-13", title: "Arcade night", person: "Jordan", stops: [noodle(), arcade(true)]),
        DemoNight(date: "2026-06-20", title: "Rooftop with Sam", person: "Sam", stops: [saffron(), lantern(true)]),
        DemoNight(date: "2026-06-27", title: "Late set in Harlem", person: "Maya", stops: [ferro(), blueHour(true)]),
        DemoNight(date: "2026-07-04", title: "Fourth on the pier", person: "Leo", stops: [noodle(), lanes(), juniper(true)]),
        DemoNight(date: "2026-07-11", title: "Mezcal and big plans", person: "Dana", stops: [saffron(), mezcal(true)]),
        DemoNight(date: "2026-07-18", title: "Bowling rematch", person: "Jordan", stops: [lanes(true), lantern()]),
        DemoNight(date: "2026-07-25", title: "Birthday dinner for Maya", person: "Maya", stops: [ferro(true), juniper()]),
        DemoNight(date: "2026-08-01", title: "Saturday in Greenpoint", person: "", stops: [kettle(), lantern(true)]),
        DemoNight(date: "2026-09-12", title: "Leo's going-away", person: "Leo", stops: [noodle(), mezcal(true)]),
        DemoNight(date: "2026-09-26", title: "Quiet one", person: "", stops: [kettle(), saffron()]),
        DemoNight(date: "2026-10-31", title: "Halloween in the East Village", person: "Dana", stops: [mezcal(true), arcade()]),
        DemoNight(date: "2026-11-07", title: "Jazz and dumplings", person: "Maya", stops: [noodle(), blueHour(true)]),
        DemoNight(date: "2026-11-14", title: "Noodles, then bowling", person: "Jordan", stops: [noodle(), lanes(true)]),
        DemoNight(date: "2026-11-21", title: "Friendsgiving warm-up", person: "Sam", stops: [saffron(true), juniper()]),
        DemoNight(date: "2026-11-28", title: "Leftovers and a show", person: "", stops: [blueHour(true), lantern()]),
        DemoNight(date: "2026-12-05", title: "First snow", person: "Leo", stops: [kettle(), ferro(true)]),
        DemoNight(date: "2026-12-10", title: "Thursday night jazz", person: "Maya", stops: [blueHour(true), mezcal()]),
        DemoNight(date: "2026-12-12", title: "Holiday lights crawl", person: "Sam", stops: [juniper(), arcade(true), noodle()]),
    ]
    /// Best first (indexes into `nights`). 8 loved, 8 fine, 3 meh.
    private static let order = [12, 7, 3, 18, 1, 5, 16, 13, 0, 9, 2, 4, 17, 11, 6, 14, 8, 15, 10]
    /// The newest night, which the reveal shows.
    private static let newestNight = "demo-n18"

    /// `date` moved by whole weeks so that "today" falls in the week of Mon Dec 14 2026.
    private static func shifted(_ date: String) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "yyyy-MM-dd"
        guard let ref = f.date(from: "2026-12-14"),
              let today = f.date(from: currentNightDate(now: Date(), calendar: .current)),
              let day = f.date(from: date) else { return date }
        let days = Int((today.timeIntervalSince(ref) / 86_400).rounded(.down))
        let weeks = Int((Double(days) / 7).rounded(.down))
        return f.string(from: day.addingTimeInterval(Double(weeks * 7) * 86_400))
    }

    static func demoDatabase() -> AppDatabase {
        var db = emptyDatabase()
        var stopBucket: [String: Bucket] = [:]
        func bucket(forNight i: Int) -> Bucket {
            let rankIdx = order.firstIndex(of: i) ?? order.count
            return rankIdx < 8 ? .loved : (rankIdx < 16 ? .fine : .meh)
        }
        for (i, n) in nights.enumerated() {
            let id = "demo-n\(i)"
            let nightBucket = bucket(forNight: i)
            var stopIds: [String] = []
            for (j, st) in n.stops.enumerated() {
                let sid = "demo-n\(i)-s\(j)"
                let b: Bucket = st.star ? .loved : (nightBucket == .meh ? .meh : .fine)
                db.items[sid] = Venue(id: sid, name: st.name, category: st.cat, eveningId: id, bucket: b,
                                      area: st.area, price: 2, timeMinutes: 19 * 60 + j * 90)
                stopBucket[sid] = b
                if st.star { db.highlights.insert(sid) }
                stopIds.append(sid)
            }
            db.evenings[id] = Evening(id: id, title: n.title, person: n.person, date: shifted(n.date), stopIds: stopIds)
        }
        for i in order {
            let id = "demo-n\(i)"
            db.eveningRank.append(id)
            db.eveningBucket[id] = bucket(forNight: i)
        }
        for c in Category.allCases {
            db.catRanks[c] = db.items.values.filter { $0.category == c }
                .sorted { (stopBucket[$0.id]?.rank ?? 3, $0.id) < (stopBucket[$1.id]?.rank ?? 3, $1.id) }
                .map(\.id)
        }
        return db
    }

    /// The newest night's reveal, with the same position and score the recap and Year in review
    /// show for it: it moved past the night now just below it.
    static func demoReveal(model: AppModel) -> RevealResult? {
        let db = model.db
        let id = newestNight
        guard let night = db.evenings[id], let index = db.eveningRank.firstIndex(of: id) else { return nil }
        let score = model.eveningScores[id] ?? 0
        let stops = night.stopIds.compactMap { sid -> RevealStopInfo? in
            guard let v = db.items[sid] else { return nil }
            return RevealStopInfo(name: v.name, category: v.category, subtype: v.subtype,
                                  score: model.venueScores[sid], highlight: db.highlights.contains(sid),
                                  bucket: v.bucket)
        }
        let below = index + 1 < db.eveningRank.count ? db.evenings[db.eveningRank[index + 1]] : nil
        return RevealResult(nightScore: score, position: index + 1, total: db.eveningRank.count, aggregate: score,
                            stops: stops, person: night.person, title: night.title, bucket: db.eveningBucket[id],
                            showNightScore: true, showStopScores: true,
                            climb: below.map { RevealClimb(title: $0.title, wasPosition: index + 1, nowPosition: index + 2) },
                            date: night.date, nightId: id, rankedNights: db.eveningRank.count)
    }

    /// You (19 nights, as on Profile) and five people you follow.
    static func demoBoard() -> LeaderboardModel {
        let me = "0de00000-0000-4000-8000-00000000c0de"
        let board = LeaderboardModel()
        let people = [
            LeaderboardPerson(id: me, username: "morganv", displayName: "Morgan Vale", isMe: true),
            LeaderboardPerson(id: "0de00000-0000-4000-8000-0000000000d2", username: "jordanlee", displayName: "Jordan Lee"),
            LeaderboardPerson(id: "0de00000-0000-4000-8000-0000000000b1", username: "samokafor", displayName: "Sam Okafor"),
            LeaderboardPerson(id: "0de00000-0000-4000-8000-0000000000d3", username: "mayaf", displayName: "Maya Fields"),
            LeaderboardPerson(id: "0de00000-0000-4000-8000-0000000000f4", username: "leopark"),
            LeaderboardPerson(id: "0de00000-0000-4000-8000-0000000000f5", username: "danacruz", displayName: "Dana Cruz"),
        ]
        let tallies: [String: LeaderboardTally] = [
            me: LeaderboardTally(nights: 19, scoredNights: 19, scoreSum: 19 * 7.4),
            "0de00000-0000-4000-8000-0000000000d2": LeaderboardTally(nights: 27, scoredNights: 25, scoreSum: 25 * 7.1),
            "0de00000-0000-4000-8000-0000000000b1": LeaderboardTally(nights: 14, scoredNights: 14, scoreSum: 14 * 8.2),
            "0de00000-0000-4000-8000-0000000000d3": LeaderboardTally(nights: 22, scoredNights: 20, scoreSum: 20 * 6.8),
            "0de00000-0000-4000-8000-0000000000f4": LeaderboardTally(nights: 9, scoredNights: 6, scoreSum: 6 * 7.9),
            "0de00000-0000-4000-8000-0000000000f5": LeaderboardTally(nights: 3, scoredNights: 0, scoreSum: 0),
        ]
        board.fillForPreview(people: people, tallies: tallies)
        return board
    }
}

/// `share-card-reveal`: the share card as the reveal opens it (BB-40), for a night with photos
/// picked on its three stops, all still on the phone (no download).
/// Night mode variants (#185): `share-card-reveal-0`, `-1`, `-2` (that many photos) and
/// `share-card-reveal-locked` (four photos, night scores not unlocked yet: the band label).
struct RevealShareShotScreen: View {
    let name: String
    @State private var open = true

    var body: some View {
        ShareCardEditor(data: RevealStepView.shareData(for: Self.result(name)), isPresented: $open,
                        // The older polaroid design's photo counts and locked score.
                        style: name == "share-card-reveal" ? .standard : .polaroids)
    }

    private static func image(_ name: String) -> UIImage {
        ProfileShots.photos[name].flatMap(URL.init(string:)).flatMap { UIImage(contentsOfFile: $0.path) }
            ?? UIImage()
    }

    static func result(_ name: String) -> RevealResult {
        let stops = [
            RevealStopInfo(name: "Dante", category: .drinks, subtype: nil, score: 8.9,
                           highlight: false, bucket: .loved, timeMinutes: 21 * 60 + 15),
            RevealStopInfo(name: "Bar Pisellino", category: .drinks, subtype: nil, score: 9.4,
                           highlight: true, bucket: .loved, timeMinutes: 22 * 60 + 45),
            RevealStopInfo(name: "Employees Only", category: .drinks, subtype: nil, score: 7.6,
                           highlight: false, bucket: .fine, timeMinutes: 15),
        ]
        let locked = name.hasSuffix("-locked")
        var result = RevealResult(nightScore: 9.1, position: 2, total: 12, aggregate: 9.1, stops: stops,
                                  person: "Sam and Maya", title: "WV Holiday Bar Crawl", bucket: .loved,
                                  showNightScore: !locked, showStopScores: !locked, date: "2026-12-12")
        let all = [RevealPhoto(image: image("dante"), stop: 0),
                   RevealPhoto(image: image("pisellino"), stop: 1),
                   RevealPhoto(image: image("lucia"), stop: 1),
                   RevealPhoto(image: image("neon"), stop: 2)]
        let count = Int(name.split(separator: "-").last ?? "") ?? all.count
        result.photos = Array(all.prefix(count))
        return result
    }
}

/// The password reset screens for PR screenshots, by `-LoreShotScreen` name. Each one is the real
/// log in screen with the real "Reset password" or new-password sheet over it. No network: the
/// new-password states are set the way a reset link leaves them
/// (`AuthModel.showPasswordRecoveryForScreenshot`), and nothing is tapped.
enum PasswordResetShot: String, CaseIterable {
    /// "Reset password" open, with an email typed on the log in form.
    case forgot = "forgot-password"
    /// "Reset password" after the link went out ("If … has a Lore account, we sent a reset link to that address.").
    case forgotSent = "forgot-password-sent"
    /// A link that worked: "Choose a new password" with its two fields.
    case newPassword = "new-password"
    /// A link checked with no connection: the reason, and Try again.
    case linkRetry = "new-password-link-retry"
    /// A link already used: the reason, and nothing to try again.
    case linkExpired = "new-password-link-expired"

    /// A made-up address on example.com.
    static let email = "maya@example.com"

    /// What the new-password sheet shows, or nil on the "Reset password" screens (no new-password
    /// sheet). `problem` nil means the link worked.
    var recovery: (problem: String?, retryCode: String?)? {
        switch self {
        case .forgot, .forgotSent: return nil
        case .newPassword: return (nil, nil)
        case .linkRetry: return (AuthModel.resetLinkOffline, "screenshot-code")
        case .linkExpired: return (AuthModel.resetLinkExpired, nil)
        }
    }

    /// Puts up the new-password sheet in this shot's state (LoreApp's sheet on
    /// `passwordRecoveryPending`). Does nothing on the "Reset password" screens.
    @MainActor
    func apply(to auth: AuthModel) {
        guard let recovery else { return }
        auth.showPasswordRecoveryForScreenshot(linkProblem: recovery.problem, retryCode: recovery.retryCode)
    }
}

/// One `PasswordResetShot`.
struct PasswordResetShotScreen: View {
    let shot: PasswordResetShot
    @ObservedObject var auth: AuthModel

    var body: some View {
        switch shot {
        case .forgot:
            LoginView(auth: auth, resetEmail: PasswordResetShot.email)
        case .forgotSent:
            LoginView(auth: auth)
                .sheet(isPresented: .constant(true)) {
                    ForgotPasswordView(auth: auth, sentTo: PasswordResetShot.email, isPresented: .constant(true))
                }
        case .newPassword, .linkRetry, .linkExpired:
            // After the log in screen is up, as when a link opens the app on it.
            LoginView(auth: auth)
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { shot.apply(to: auth) }
                }
        }
    }
}
#endif

#if DEBUG
// MARK: - Signed photo screenshots (DEBUG builds only)

/// Screenshot hook for the screens that show night photos through signed links (security audit
/// H1). Launch with `-LorePhotoShots nights` (Profile → Nights with photo strips) or
/// `-LorePhotoShots sharecard` (the share card editor for the top night).
///
/// It shows the real screens over three made-up nights, and answers every request on the phone
/// (`PhotoShotsURLProtocol`), so nothing reaches Supabase. The night-photos bucket is played as
/// private: a public link gets "not found", and only a signed link returns a picture. Signed
/// links point at a `.invalid` host, so even a request that slipped past the stand-in couldn't
/// reach a real server. Photo rows mix new-style paths and old-style full public URLs.
///
/// Named apart from `DemoMode` on ben/app-store-assets so both can land without clashing.
enum PhotoShots {
    static var screen: String? {
        if let screen = UserDefaults.standard.string(forKey: "LorePhotoShots") { return screen }
        // CI's screenshot script launches every screen with `-LoreShotScreen <name>`, so these
        // screens also answer to `signed-photos-nights` and `signed-photos-sharecard` there.
        guard let shot = UserDefaults.standard.string(forKey: "LoreShotScreen"),
              shot.hasPrefix(shotScreenPrefix) else { return nil }
        return String(shot.dropFirst(shotScreenPrefix.count))
    }
    static let shotScreenPrefix = "signed-photos-"
    static var isOn: Bool { screen != nil }

    static func prepare() {
        URLProtocol.registerClass(PhotoShotsURLProtocol.self)
        // No disk cache, so a run never shows a picture left over from an earlier one.
        URLCache.shared = URLCache(memoryCapacity: 20 * 1024 * 1024, diskCapacity: 0)
    }

    static let uid = "5e1f0000-0000-4000-8000-000000000001"
    static let projectBase = "https://uuvmkntzriiwnrqbjdtg.supabase.co"
    static let photoHost = "photos.lore-shots.invalid"

    struct Stop { let id: String; let server: String; let name: String; let category: Category; let area: String; let time: Int; let photos: Int }
    struct Night { let id: String; let title: String; let person: String; let date: String; let bucket: Bucket; let stops: [Stop]; let loose: Int; let oldStyle: Int }

    static let nights: [Night] = [
        Night(id: "5e1f0000-0000-4000-8000-0000000000a1", title: "Dinner, then wine downtown", person: "Maya",
              date: "2026-11-14", bucket: .loved, stops: [
                Stop(id: "shot-a1-0", server: "5e1f0000-0000-4000-8000-0000000000b1", name: "Taco Spot",
                     category: .dinner, area: "East Village", time: 19 * 60 + 30, photos: 2),
                Stop(id: "shot-a1-1", server: "5e1f0000-0000-4000-8000-0000000000b2", name: "Wine Bar",
                     category: .drinks, area: "West Village", time: 21 * 60 + 30, photos: 2),
              ], loose: 0, oldStyle: 1),
        Night(id: "5e1f0000-0000-4000-8000-0000000000a2", title: "Birthday that ran until 3am", person: "Sam",
              date: "2026-10-23", bucket: .loved, stops: [
                Stop(id: "shot-a2-0", server: "5e1f0000-0000-4000-8000-0000000000b3", name: "Dive Bar",
                     category: .drinks, area: "Williamsburg", time: 22 * 60, photos: 1),
                Stop(id: "shot-a2-1", server: "5e1f0000-0000-4000-8000-0000000000b4", name: "Dance Club",
                     category: .club, area: "Bushwick", time: 60, photos: 1),
              ], loose: 1, oldStyle: 0),
        Night(id: "5e1f0000-0000-4000-8000-0000000000a3", title: "Rooftop before the rain", person: "Jess",
              date: "2026-09-12", bucket: .fine, stops: [
                Stop(id: "shot-a3-0", server: "5e1f0000-0000-4000-8000-0000000000b5", name: "Rooftop Bar",
                     category: .drinks, area: "Midtown", time: 19 * 60, photos: 0),
              ], loose: 0, oldStyle: 2),
    ]

    static func database() -> AppDatabase {
        var db = AppDatabase()
        for c in Category.allCases { db.catRanks[c] = [] }
        for n in nights {
            for s in n.stops {
                db.items[s.id] = Venue(id: s.id, name: s.name, category: s.category, eveningId: n.id,
                                       area: s.area, timeMinutes: s.time)
            }
            db.evenings[n.id] = Evening(id: n.id, title: n.title, person: n.person, date: n.date,
                                        stopIds: n.stops.map(\.id))
            db.eveningRank.append(n.id)
            db.eveningBucket[n.id] = n.bucket
        }
        return db
    }

    /// `night_photos` rows for these nights, as the server would send them.
    static func photoRows(nightIds: Set<String>, withStops: Bool) -> [[String: Any]] {
        var rows: [[String: Any]] = []
        for n in nights where nightIds.contains(n.id) {
            func row(_ url: String, _ stop: String?) {
                var r: [String: Any] = ["night_id": n.id, "url": url]
                if withStops { r["stop_id"] = stop ?? NSNull() }
                rows.append(r)
            }
            for s in n.stops {
                for i in 0..<s.photos { row("\(uid)/\(n.id)/\(s.server)/photo-\(i).jpg", s.server) }
            }
            for i in 0..<n.loose { row("\(uid)/\(n.id)/loose-\(i).jpg", nil) }
            // Rows written before this change hold the full public URL.
            for i in 0..<n.oldStyle {
                row("\(projectBase)/storage/v1/object/public/night-photos/\(uid)/\(n.id)/old-\(i).jpg", nil)
            }
        }
        return rows
    }

    static func stopRows(nightIds: Set<String>) -> [[String: Any]] {
        nights.filter { nightIds.contains($0.id) }.flatMap { n in
            n.stops.enumerated().map { i, s in
                ["id": s.server, "night_id": n.id, "name": s.name, "sort_order": i] as [String: Any]
            }
        }
    }

    /// A made-up "photo" for an object path: a soft two-color gradient with a few out-of-focus lights.
    static func photo(for path: String) -> Data? {
        let palettes: [(UIColor, UIColor)] = [
            (UIColor(red: 0.93, green: 0.55, blue: 0.33, alpha: 1), UIColor(red: 0.45, green: 0.14, blue: 0.30, alpha: 1)),
            (UIColor(red: 0.20, green: 0.35, blue: 0.62, alpha: 1), UIColor(red: 0.08, green: 0.09, blue: 0.22, alpha: 1)),
            (UIColor(red: 0.96, green: 0.80, blue: 0.45, alpha: 1), UIColor(red: 0.62, green: 0.30, blue: 0.20, alpha: 1)),
            (UIColor(red: 0.55, green: 0.25, blue: 0.62, alpha: 1), UIColor(red: 0.12, green: 0.05, blue: 0.20, alpha: 1)),
            (UIColor(red: 0.35, green: 0.62, blue: 0.55, alpha: 1), UIColor(red: 0.10, green: 0.22, blue: 0.25, alpha: 1)),
        ]
        var seed = path.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        func next() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) % 10_000) / 10_000
        }
        let (top, bottom) = palettes[Int(seed % UInt64(palettes.count))]
        let size = CGSize(width: 600, height: 800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width * 0.3, y: size.height), options: [])
            }
            for _ in 0..<9 {
                let r = 30 + next() * 90
                let rect = CGRect(x: next() * size.width - r / 2, y: next() * size.height * 0.7 - r / 2,
                                  width: r, height: r)
                UIColor(white: 1, alpha: 0.10 + next() * 0.22).setFill()
                cg.fillEllipse(in: rect)
            }
        }
        return image.jpegData(compressionQuality: 0.8)
    }
}

/// The Nights list or the share card editor over `PhotoShots` data.
struct PhotoShotsScreen: View {
    @StateObject private var model: AppModel = {
        let m = AppModel()
        m.db = PhotoShots.database()
        return m
    }()
    @State private var card: ShareCardData?
    @State private var showCard = true
    /// The Nights list's photo strips. Profile loads these for the real list; here the screen does.
    @State private var photosByNight: [String: [String]] = [:]

    var body: some View {
        if PhotoShots.screen == "sharecard" {
            Group {
                if let card {
                    ShareCardEditor(data: card, isPresented: $showCard)
                } else {
                    ProgressView()
                }
            }
            .task {
                // The same path as Share on a night in the Nights list.
                guard let ev = model.db.evenings[PhotoShots.nights[0].id] else { return }
                let index = await SupabaseAPI.shared.photoIndex(for: [ev], db: model.db, perStop: true)
                card = NightsView.shareCardData(for: ev, db: model.db, score: nil, index: index)
            }
        } else {
            NavigationStack {
                // The list as Profile's Nights tab draws it: every night, the #1 included.
                ScrollView {
                    NightsView(model: model, photosByNight: photosByNight, timeline: true)
                }
                    .navigationTitle("Nights")
                    .background(Theme.background.ignoresSafeArea())
                    // The same load as Profile's: every night's photos through signed links.
                    .signedPhotoReload(id: 0) {
                        let nights = model.db.eveningRank.compactMap { model.db.evenings[$0] }
                        let index = await SupabaseAPI.shared.photoIndex(for: nights, db: model.db,
                                                                        perStop: false, covers: true)
                        guard !Task.isCancelled, index.photosLoaded else { return }
                        photosByNight = index.byNight
                    }
            }
        }
    }
}

/// Answers every request for `PhotoShots`. Public night-photo links fail like a private bucket's.
final class PhotoShotsURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return fail() }
        let path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func param(_ name: String) -> String { query.first { $0.name == name }?.value ?? "" }
        /// The ids in a PostgREST `in.(a,b)` filter.
        func ids(_ name: String) -> Set<String> {
            let v = param(name)
            guard v.hasPrefix("in.("), v.hasSuffix(")") else { return [] }
            return Set(v.dropFirst(4).dropLast().split(separator: ",").map { $0.lowercased() })
        }

        if url.host == PhotoShots.photoHost,
           let p = StorageObjectRef.path(path, bucket: "night-photos"),
           let jpeg = PhotoShots.photo(for: p) {
            return reply(200, jpeg, type: "image/jpeg")
        }
        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/rest/v1/night_photos"):
            return replyJSON(PhotoShots.photoRows(nightIds: ids("night_id"),
                                                  withStops: param("select").contains("stop_id")))
        case ("GET", "/rest/v1/stops"):
            return replyJSON(PhotoShots.stopRows(nightIds: ids("night_id")))
        case ("POST", "/storage/v1/object/sign/night-photos"):
            let body = Self.body(request).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let paths = body?["paths"] as? [String] ?? []
            return replyJSON(paths.map { p in
                ["path": p, "error": NSNull(),
                 "signedURL": "https://\(PhotoShots.photoHost)/storage/v1/object/sign/night-photos/\(p)?token=shot"]
                    as [String: Any]
            })
        case ("GET", "/rest/v1/night_tags"):
            return replyJSON([[String: Any]]())
        default:
            if path.contains("/storage/v1/object/public/") {
                // What a private bucket says to a public link.
                return reply(400, Data(#"{"statusCode":"404","error":"not_found","message":"Object not found"}"#.utf8),
                             type: "application/json")
            }
            fail()
        }
    }

    override func stopLoading() {}

    private static func body(_ request: URLRequest) -> Data? {
        if let b = request.httpBody { return b }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let n = stream.read(&buffer, maxLength: buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
        }
        return data
    }

    private func replyJSON(_ value: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: value)) ?? Data("[]".utf8)
        reply(200, data, type: "application/json")
    }

    private func reply(_ status: Int, _ data: Data, type: String) {
        guard let url = request.url,
              let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                         headerFields: ["Content-Type": type]) else { return fail() }
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func fail() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
}
#endif
