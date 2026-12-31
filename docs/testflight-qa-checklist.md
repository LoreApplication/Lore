# TestFlight QA checklist

A manual pass on a real iPhone before each external TestFlight build and before App Store submission. Adapted from the Consultant's checklist (Lore Launch Package, file 07). Each "Expected" line was corrected to what the code on `main` does (Dec 9). Its invented features (night web links, top places on friend profiles, tag removal, expiring invite codes) were taken out.

- **Building and uploading:** [release-checklist.md](release-checklist.md). This file doesn't replace it.
- **App Review items:** [app-store.md](app-store.md) → Review-readiness checklist.
- **Deeper two-account tests** live in the feature docs: [report-block.md](report-block.md), [friend-profiles.md](friend-profiles.md), [delete-account.md](delete-account.md), [push-notifications.md](push-notifications.md).

**Recheck after the ranking rework:** items 04 and 05 describe today's ranking flow.

## Setup

- At least two test accounts, **A** and **B**, plus a throwaway for item 14. None needs an invite code: sign-up is open. The live server needs `20261220050000_open_signup.sql` applied first, or it refuses a profile with no invite.
- A has 10 or more ranked nights (so scores are unlocked). B has fewer than 10 (so scores are hidden).
- Two iPhone/iOS combinations if you can, including the oldest supported iOS (17).
- Record the build number (target → General → Build) and the result of every line.
- Never paste passwords or tokens into a bug report.

## Core flows

- [ ] **01 Sign up, on your own and from an invite link.**
  - Expected: there's no invite code box. With no link, the account is created once, "Start with a night you've had" opens, and it follows nobody from an invite. From a friend's invite link (`…/invite.html?code=…` → **Open in Lore**), Lore opens on **Sign up**, and the new account already follows that friend.
  - Also try:
    - an empty username ("Choose a username.")
    - a link with a wrong code, or a deleted account's code (sign-up still works; nobody is followed)
    - interrupting signup partway
    - a friend's link to a night: the night opens right after the 18+ question, and the other steps start when you close it. Again with a night that was deleted or set to Only me: one line, then the steps
    - "Who can follow you?" → **People you approve** in airplane mode: it says it isn't saved yet, on the page and then over the Feed, and saves by itself once you're back online (Settings → Who can see what shows Private account on)
- [ ] **02 Profile.**
  - Expected: display name, bio, taste tags and photo save and come back after relaunch. A new username is checked as you type; a friend's says it's taken, and after Save the new one shows on Profile and on nights Lore named after you. Before `20261229110000_change_username.sql` is applied the username only shows.
  - Also try:
    - a taken username at signup
    - long names and emoji
    - leading and trailing spaces
    - denying photo access
    - an optional phone number left empty
  - A breached password is refused only if Supabase's leaked-password switch is on (`docs/security-advisors.md`). Until the Swift fix lands, expect "Something went wrong."
- [ ] **03 Log a night with several stops.**
  - Expected: stops keep their order and times, the starred stop stays starred, the date is right, and photos (up to 6 per stop) attach to the right stop. "Who with?" is required.
  - Also try:
    - the same place twice
    - no signal while adding stops
    - a night that runs past midnight
    - a failed photo upload (banner: "… didn't upload", then **Retry** / **Discard**)
    - typing a place by hand when search fails
- [ ] **04 Rank the night.**
  - Expected:
    - each stop gets "Your gut take?" (Loved it / It was fine / Not great) and comparisons against stops in the same category and group
    - then the night gets "Overall, how did it feel?" and comparisons against earlier nights in the same group
    - **Undo**, **Skip** and **Too tough** work
    - the order saved is the order shown later
  - Also try:
    - the first night ever (no comparisons)
    - repeated fast taps
    - force-quitting during ranking (note what's kept: the rank step has no back or close)
    - losing the network mid-ranking
- [ ] **05 Reveal.**
  - Expected: "ranked #N of T" matches the night's place in Profile → Nights logged after a refresh, with no duplicate night. With scores hidden it shows "#N" and the band. With scores on, the score and the stop-average line show.
  - Also try: a new #1, a new last place, and a list of one or two.
- [ ] **06 Tag friends.**
  - Expected: only people you follow appear in **Tag friends on Lore**. The tag shows on the night. The tagged person gets "{username} tagged you in a night" if they can open the night and have notifications on, even if they do not follow you. The night title is on that push only if they follow the night's creator.
  - Also try:
    - tagging the same person on the night and a stop (one notification)
    - a blocked person (not in the list)
    - a private account you follow
  - Tags can't be removed in the app. That's expected today, not a bug.
- [ ] **07 Friend profile.**
  - Expected: tap a name in the Feed, Find Friends or a tag. It shows name, @username, photo, bio, taste tags and the nights you're allowed to see. There's no top-spots section on a friend's profile.
  - Also try:
    - a profile with no nights ("No nights logged yet.")
    - someone you just unfollowed
    - a private account you don't follow ("This account is private. Follow to ask to see their nights.")
- [ ] **08 Private account on and off.**
  - Expected: the switch on Profile and the one in Settings → Privacy stay in sync. B's Follow turns into **Requested**. A sees it under Follow requests, and **Accept** / **Decline** work. Turning private off accepts everyone waiting.
  - Also check that B sees none of A's nights in the Feed, on A's profile or on the map until accepted. A still appears in Find Friends search; that's by design.
- [ ] **09 Block.**
  - Expected: from ••• on a Feed night or in Find Friends → **Block @name**, each side loses the other's nights, tags, likes and comments. Following again fails ("Couldn't follow that account."). The blocked person can't be tagged. Night notifications stop.
  - **Unblock** in Settings → Blocked people brings things back but not the follow.
  - Check both accounts.
- [ ] **10 Report.**
  - Expected: ••• → **Report night** or **Report account** → reason → **Send report** → "Report sent." A second report of the same thing still says "Report sent." and adds no row. A failure says "Couldn't send your report. Try again."
  - Also try: offline, repeated taps, and reporting someone you've blocked.
  - Comments have no report button yet. That's expected, and a known gap.
- [ ] **11 Share a night (image card).**
  - Expected: **Share** from the nights list, **Share this night** on the recap, or the share icon on a Feed card opens the card editor. Layouts (Scatter / Stack / Column), Light / Dark and photo choice render. The iOS share sheet sends the image. **Save Image** asks for add-only photo access and saves.
  - A night has no web link to test.
- [ ] **12 Settings and appearance.**
  - Expected: Appearance (Light / Dark / Match system) applies at once and persists after relaunch. Every row in Settings opens what it says. Privacy Policy and Terms open the website. Send feedback opens Mail.
  - Also try: changing the system appearance with Match system, the largest Dynamic Type size, VoiceOver on icon-only buttons, and Reduce Motion.
- [ ] **13 Log out and back in.**
  - Expected: Log out asks "Log out of Lore?", clears the session and this phone's push registration, and lands on the login screen. Logging back in shows the same account's data.
  - Also try: logging in offline, switching between A and B, and **Forgot password?** end to end.
- [ ] **14 Delete account** (throwaway account only).
  - Expected: Settings → **Delete account** → **Delete my account** → **Delete forever** → the moving "Deleting your account" page → login screen. Logging in again fails. Other accounts lose its nights and follows.
  - Also try:
    - Cancel at each step
    - going offline before deleting ("No connection. Nothing was deleted. Try again.")
    - deleting while a photo is uploading
  - Run the leftover checks in [delete-account.md](delete-account.md).
- [ ] **15 Notifications** (only once the push triggers are live; see [push-notifications.md](push-notifications.md)).
  - Expected: after first run, a row under the finished night asks only when someone on Lore was added to it, and iOS's prompt comes only from the row's **Continue**. B gets nothing when A logs a night (it shows in the feed). When A tags B on it, B gets "{A} tagged you in a night", and tapping it opens the night.
- [ ] **16 Contacts and location.**
  - Expected: Find Friends → contacts → **Continue** asks for access, and shows matches or "None of your contacts are on Lore yet." Denied access shows the Settings path.
  - Sign-up doesn't ask for location, contacts (unless you tap **Find your friends**) or notifications. iOS asks for location While Using the first time you tap a place search, and for notifications after a page about the morning, the first time Lore is opened between 6 PM and 7 AM after sign-up. Neither asks for motion. On While Using without iOS having offered Always, finishing a night's last page shows "Let the next one fill itself in" once ever; its one button, **Continue**, closes the flow and shows iOS's Always prompt, then motion's. Saying no to either is fine, and location isn't asked about again for 30 days. It never appears when location is Always or off, on New Year's, or on a night that had another ask. Nothing asks at sign-in. With a visit detected, the next morning's screen ("Good morning, …") offers to log last night. Everything works with location denied.

## Cross-cutting checks

- [ ] Airplane mode during every write (log, rank, follow, report, photo, edit): no silent loss and no duplicates. Every failure says so in one line and can be retried.
- [ ] Long names and emoji everywhere a name shows: no clipping, crashes or broken layouts.
- [ ] Midnight: a night that runs past midnight stays one night, with the date you picked.
- [ ] Time zones and daylight saving: times shown match what was entered.
- [ ] Notifications denied: everything else works, and nothing nags.
- [ ] Background, foreground and force-quit at each step: nothing lost or doubled.
- [ ] Privacy regression: after any change to privacy, blocks or follows, check with A, B and a third account that follows neither.

## Bug report template

```
Title:
Build / iOS version / iPhone model:
Test account (username only, no password):
Network / time zone:
Preconditions:
Steps to reproduce:
Expected result:
Actual result:
Frequency (always / intermittent / once):
Severity (blocker / high / medium / low):
Screenshot or recording (hide other people's private info):
Workaround / notes:
```

## Release gate

Don't send a build to external testers, or submit it, while any blocker is open in:
- account access
- data loss
- someone seeing what they shouldn't (private accounts, blocks)
- reporting
- account deletion

Items marked "expected today" above aren't blockers. They're decisions tracked elsewhere:
- comment reporting: [app-store.md](app-store.md), "Decide: reporting gaps"
- night deletion and tag removal: [privacy-policy.md](privacy-policy.md) open items, and the notes in [support-faq.md](support-faq.md)
