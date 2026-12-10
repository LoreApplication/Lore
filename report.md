# Lore bug bash report

Generated 2026-12-10T20:04:26Z. Flows run: harness, signup, lognight, editnight, reveal, spots, friends, settings, delete.

Every request went to the in-memory fake backend (BugBashFakeBackend.swift); nothing reached Supabase.

## Findings (10)

### BB-01: A too-short password gets a message that says why

- Flow: signup
- Severity guess: medium
- Real-bug confidence: medium-high
- Screenshot: `signup-06-short-password.png`
- Steps:
  1. Open Lore logged out
  2. Tap "Don't have an account? Sign up"
  3. Leave every field empty
  4. Tap "Sign up"
  5. Type "casey@example.com" into Email
  6. Type "NOPE2345" into Invite code
  7. Type "casey" into Username
  8. Type "hunter22" into Password
  9. Tap "Sign up"
  10. Type "casey@example.com" into Email
  11. Type "MAYA2345" into Invite code
  12. Type "maya" into Username
  13. Type "hunter22" into Password
  14. Tap "Sign up"
  15. Type "casey@example.com" into Email
  16. Type "MAYA2345" into Invite code
  17. Type "casey" into Username
  18. Type "abc" into Password
  19. Tap "Sign up"
- Expected: A line such as "Password should be at least 6 characters." (Supabase Auth's own message), or a check before sending
- Actual: "Something went wrong." The app reads only `message`/`error`/`error_description` from the error body; Supabase Auth sends its text in `msg` (no X-Supabase-Api-Version header is sent).
- Note: GoTrue's pre-2024 error shape is {code, error_code, msg} (supabase/auth commit e4beea1). SBErrorBody has no `msg` key. Same root cause as the email and wrong-password findings.

### BB-02: An email with a trailing space (QuickType adds one) still signs up, or says the email is the problem

- Flow: signup
- Severity guess: medium
- Real-bug confidence: medium
- Screenshot: `signup-07-email-trailing-space.png`
- Steps:
  1. Open Lore logged out
  2. Tap "Don't have an account? Sign up"
  3. Leave every field empty
  4. Tap "Sign up"
  5. Type "casey@example.com" into Email
  6. Type "NOPE2345" into Invite code
  7. Type "casey" into Username
  8. Type "hunter22" into Password
  9. Tap "Sign up"
  10. Type "casey@example.com" into Email
  11. Type "MAYA2345" into Invite code
  12. Type "maya" into Username
  13. Type "hunter22" into Password
  14. Tap "Sign up"
  15. Type "casey@example.com" into Email
  16. Type "MAYA2345" into Invite code
  17. Type "casey" into Username
  18. Type "abc" into Password
  19. Tap "Sign up"
  20. Type "casey@example.com " into Email
  21. Type "MAYA2345" into Invite code
  22. Type "casey" into Username
  23. Type "hunter22" into Password
  24. Tap "Sign up"
- Expected: The email is trimmed and the account is created, or a message about the email
- Actual: "Something went wrong." The email isn't trimmed before /auth/v1/signup, and Auth rejects "casey@example.com " as an invalid format.
- Note: Signing in trims nothing either. The fake rejects whitespace like GoTrue's checkmail format check.

### BB-03: A sign-up that fails partway doesn't leave a half-made session on the phone

- Flow: signup
- Severity guess: high
- Real-bug confidence: high
- Screenshot: `signup-10-signup-connection-dropped.png`
- Steps:
  1. Open Lore logged out
  2. Tap "Don't have an account? Sign up"
  3. Leave every field empty
  4. Tap "Sign up"
  5. Type "casey@example.com" into Email
  6. Type "NOPE2345" into Invite code
  7. Type "casey" into Username
  8. Type "hunter22" into Password
  9. Tap "Sign up"
  10. Type "casey@example.com" into Email
  11. Type "MAYA2345" into Invite code
  12. Type "maya" into Username
  13. Type "hunter22" into Password
  14. Tap "Sign up"
  15. Type "casey@example.com" into Email
  16. Type "MAYA2345" into Invite code
  17. Type "casey" into Username
  18. Type "abc" into Password
  19. Tap "Sign up"
  20. Type "casey@example.com " into Email
  21. Type "MAYA2345" into Invite code
  22. Type "casey" into Username
  23. Type "hunter22" into Password
  24. Tap "Sign up"
  25. Type "casey@example.com" into Email
  26. Type "maya2345" into Invite code
  27. Type "casey" into Username
  28. Type "hunter22" into Password
  29. Tap "Sign up"
  30. App switches to the signed-in app (first run)
  31. Log out. On a new sign-up form, the connection drops right after the login is created (redeem_invite never answers)
  32. Type "dana@example.com" into Email
  33. Type "MAYA2345" into Invite code
  34. Type "dana" into Username
  35. Type "hunter22" into Password
  36. Tap "Sign up"
- Expected: No stored session; the error is shown; trying again finishes the account
- Actual: The new login's session stays stored (SupabaseAPI.isLoggedIn = true) while the form shows the error. A fresh AuthModel (next launch) reports isLoggedIn = true, with no profile row.
- Note: SupabaseAPI.signUp saves the session right after /auth/v1/signup and never clears it if redeem_invite or the users insert fails.

### BB-04: Trying again after a dropped sign-up finishes the account

- Flow: signup
- Severity guess: high
- Real-bug confidence: high
- Screenshot: `signup-11-signup-retry.png`
- Steps:
  1. Open Lore logged out
  2. Tap "Don't have an account? Sign up"
  3. Leave every field empty
  4. Tap "Sign up"
  5. Type "casey@example.com" into Email
  6. Type "NOPE2345" into Invite code
  7. Type "casey" into Username
  8. Type "hunter22" into Password
  9. Tap "Sign up"
  10. Type "casey@example.com" into Email
  11. Type "MAYA2345" into Invite code
  12. Type "maya" into Username
  13. Type "hunter22" into Password
  14. Tap "Sign up"
  15. Type "casey@example.com" into Email
  16. Type "MAYA2345" into Invite code
  17. Type "casey" into Username
  18. Type "abc" into Password
  19. Tap "Sign up"
  20. Type "casey@example.com " into Email
  21. Type "MAYA2345" into Invite code
  22. Type "casey" into Username
  23. Type "hunter22" into Password
  24. Tap "Sign up"
  25. Type "casey@example.com" into Email
  26. Type "maya2345" into Invite code
  27. Type "casey" into Username
  28. Type "hunter22" into Password
  29. Tap "Sign up"
  30. App switches to the signed-in app (first run)
  31. Log out. On a new sign-up form, the connection drops right after the login is created (redeem_invite never answers)
  32. Type "dana@example.com" into Email
  33. Type "MAYA2345" into Invite code
  34. Type "dana" into Username
  35. Type "hunter22" into Password
  36. Tap "Sign up"
  37. Tap Sign up again with the same details
  38. Tap "Sign up"
- Expected: Signed in as dana with a profile row
- Actual: "Something went wrong.". The login already exists (Auth: "User already registered"), so sign-up can't finish and there's no way to add the profile.

### BB-05: After a failed sign-up a relaunch doesn't open the app as a profile-less account

- Flow: signup
- Severity guess: high
- Real-bug confidence: high
- Screenshot: `signup-12-relaunch-after-failed-signup.png`
- Steps:
  1. Open Lore logged out
  2. Tap "Don't have an account? Sign up"
  3. Leave every field empty
  4. Tap "Sign up"
  5. Type "casey@example.com" into Email
  6. Type "NOPE2345" into Invite code
  7. Type "casey" into Username
  8. Type "hunter22" into Password
  9. Tap "Sign up"
  10. Type "casey@example.com" into Email
  11. Type "MAYA2345" into Invite code
  12. Type "maya" into Username
  13. Type "hunter22" into Password
  14. Tap "Sign up"
  15. Type "casey@example.com" into Email
  16. Type "MAYA2345" into Invite code
  17. Type "casey" into Username
  18. Type "abc" into Password
  19. Tap "Sign up"
  20. Type "casey@example.com " into Email
  21. Type "MAYA2345" into Invite code
  22. Type "casey" into Username
  23. Type "hunter22" into Password
  24. Tap "Sign up"
  25. Type "casey@example.com" into Email
  26. Type "maya2345" into Invite code
  27. Type "casey" into Username
  28. Type "hunter22" into Password
  29. Tap "Sign up"
  30. App switches to the signed-in app (first run)
  31. Log out. On a new sign-up form, the connection drops right after the login is created (redeem_invite never answers)
  32. Type "dana@example.com" into Email
  33. Type "MAYA2345" into Invite code
  34. Type "dana" into Username
  35. Type "hunter22" into Password
  36. Tap "Sign up"
  37. Tap Sign up again with the same details
  38. Tap "Sign up"
  39. Relaunch the app (new AuthModel)
- Expected: Login screen
- Actual: The app opens signed in as "dana" with no users row. Screen shows: "Lore", "What your friends are up to", "Invite friends to Lore", "Follow friends to see their nights", "Find Friends", "Notifications", "Hear when a friend logs a night or tags you in one.", "Turn on notifications", "Not now", "Only about people you follow. Nothing else.", "Feed", "Log a night", "Profile", "Skip", "Your nights out, ranked"

### BB-06: A wrong password says so

- Flow: signup
- Severity guess: medium
- Real-bug confidence: medium-high
- Screenshot: `signup-13-login-wrong-password.png`
- Steps:
  1. Open Lore logged out
  2. Tap "Don't have an account? Sign up"
  3. Leave every field empty
  4. Tap "Sign up"
  5. Type "casey@example.com" into Email
  6. Type "NOPE2345" into Invite code
  7. Type "casey" into Username
  8. Type "hunter22" into Password
  9. Tap "Sign up"
  10. Type "casey@example.com" into Email
  11. Type "MAYA2345" into Invite code
  12. Type "maya" into Username
  13. Type "hunter22" into Password
  14. Tap "Sign up"
  15. Type "casey@example.com" into Email
  16. Type "MAYA2345" into Invite code
  17. Type "casey" into Username
  18. Type "abc" into Password
  19. Tap "Sign up"
  20. Type "casey@example.com " into Email
  21. Type "MAYA2345" into Invite code
  22. Type "casey" into Username
  23. Type "hunter22" into Password
  24. Tap "Sign up"
  25. Type "casey@example.com" into Email
  26. Type "maya2345" into Invite code
  27. Type "casey" into Username
  28. Type "hunter22" into Password
  29. Tap "Sign up"
  30. App switches to the signed-in app (first run)
  31. Log out. On a new sign-up form, the connection drops right after the login is created (redeem_invite never answers)
  32. Type "dana@example.com" into Email
  33. Type "MAYA2345" into Invite code
  34. Type "dana" into Username
  35. Type "hunter22" into Password
  36. Tap "Sign up"
  37. Tap Sign up again with the same details
  38. Tap "Sign up"
  39. Relaunch the app (new AuthModel)
  40. Log in as casey with the wrong password
  41. Type "casey@example.com" into Email
  42. Type "wrongpass1" into Password
  43. Tap "Log in"
- Expected: "Invalid login credentials" (or similar)
- Actual: "Something went wrong." Auth's text is in `msg`, which SBErrorBody doesn't read.
- Note: Current Supabase Auth answers a bad password with 400 {code, error_code: invalid_credentials, msg}. Older servers used {error, error_description}, which the app does read.

### BB-07: After a relaunch, the Nights list still shows who was tagged

- Flow: lognight
- Severity guess: medium
- Real-bug confidence: medium-high
- Screenshot: `lognight-16-nights-list-after-relaunch.png`
- Steps:
  1. Tap + (Log a night)
  2. Add three stops (as picked from search: Lilia 7pm, Bar Goto 9pm starred, Le Bain 11:30pm); leave the name empty
  3. Tap "Rank this night →"
  4. Gut take for Lilia: Loved it
  5. Gut take for Bar Goto: Loved it
  6. Gut take for Le Bain: It was fine
  7. Gut take for casey's Thursday night: Loved it
  8. Tap "Done"
  9. Type "Sam" into Or type a name
  10. Tap "Save"
  11. Log a second night named "Birthday dinner"
  12. Type "Birthday dinner" into Name the night
  13. Tap "Rank this night →"
  14. Gut take for Via Carota: Loved it
  15. Which was better? Pick Via Carota
  16. Gut take for Dante: It was fine
  17. Gut take for Birthday dinner: Loved it
  18. Which was better? Pick Birthday dinner
  19. Tap "Done"
  20. Who was there: tap the Maya chip, type Jordan, Save
  21. Tap "Maya"
  22. Type "Jordan" into Or type a name
  23. Tap "Save"
  24. Relaunch: load the library from the server
- Expected: "Birthday dinner" shows @maya as tagged
- Actual: No tagged friend on the card. fetchNightTags embeds `tagged:users!night_tags_tagged_user_id_fkey(...)`, and `users` row level security (users_select_own) only returns your own row, so every other person's embed is null and the tag is dropped.
- Note: Tags made in this session still show (they're local). Reading names from public_profiles instead, as fetchTaggableFriends does, would fix it.

### BB-08: Edit Night shows the friend tagged on this night

- Flow: editnight
- Severity guess: medium
- Real-bug confidence: medium-high
- Screenshot: `editnight-01-open.png`
- Steps:
  1. Open Edit Night on "Tacos and a long walk"
- Expected: "Tagged on Lore" with @maya (night_tags row exists)
- Actual: No tagged row. fetchNightTags' users embed comes back null for anyone but you under users_select_own, so the tag is dropped.

### BB-09: Searching "a_" only finds usernames containing "a_"

- Flow: friends
- Severity guess: low
- Real-bug confidence: high
- Screenshot: `friends-05-search-underscore.png`
- Steps:
  1. Profile → Find friends
  2. Type "sam" into the search box
  3. Tap "Follow"
  4. Type "jor" into the search box
  5. Tap "Follow"
  6. Type "a_" into the search box
- Expected: No users found for "a_"
- Actual: Results include names without "a_": the query goes into `ilike.*a_*` unescaped, so _ matches any character. Screen shows: "Search by username…", "a_", "Notifications", "Hear when a friend logs a night or tags you in one.", "Turn on notifications", "Only about people you follow. Nothing else.", "M, Maya, @maya", "Following", "More options for @maya", "J, Jordan, @jordan", "Requested", "More options for @jordan"
- Note: Same for %. Escape LIKE wildcards in searchUsers.

### BB-10: A blocked account's profile says it's blocked

- Flow: friends
- Severity guess: low
- Real-bug confidence: medium
- Screenshot: `friends-15-blocked-profile.png`
- Steps:
  1. Profile → Find friends
  2. Type "sam" into the search box
  3. Tap "Follow"
  4. Type "jor" into the search box
  5. Tap "Follow"
  6. Type "a_" into the search box
  7. Open @jordan's profile
  8. As jordan: Profile → Follow requests
  9. Tap "Accept"
  10. As casey: open @jordan's profile again
  11. Feed
  12. Report @riley (Spam), then Block from the report sheet
  13. Tap "Spam"
  14. Tap "Send report"
  15. Tap "Block @riley"
  16. Type "ril" into the search box
  17. Open @riley's profile (blocked)
- Expected: Something like "You blocked @riley" with a way to unblock
- Actual: "Couldn't load this profile." with Try again (friend_profile returns no row across a block, which reads as a load failure). Screen shows: "R", "Riley", "@riley", "person.slash", "Couldn't load this profile.", "Try again", "Done"
- Note: Reachable from a feed card or tag opened before the block, or from Follow requests.

## Harness notes (8)

- [harness] accessibility runtime on: true; elements seen: 3
- [harness] tap via accessibilityActivate: ok, action ran: true
- [harness] typing: field took text true, binding updated: true
- [harness] the app's Supabase base is https://lore-test.invalid; a request to it was answered by the fake: true (status 200)
- [harness] a request to the live project was failed on the simulator: true, recorded: ["GET uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/nights"]
- [lognight] stops are put on the flow as search results would; MapKit search isn't run in tests (network)
- [editnight] Edit Night's "Add a stop" isn't driven: both ways in (typed name + Add stop, or a search row) call MapKit, which needs the network
- [spots] tapping a spot row (onTapGesture) through accessibility didn't open the sheet (activate returned false); drawing SpotDetailView directly

## Requests the fake didn't know



## Step log

| Flow | Step | Result | Screenshot |
|---|---|---|---|
| harness | Harness: accessibility runtime on: true; elements seen: 3 | harness |  |
| harness | Harness: tap via accessibilityActivate: ok, action ran: true | harness |  |
| harness | Harness: typing: field took text true, binding updated: true | harness |  |
| harness | Screenshot harness-01-probe.png | shot | harness-01-probe.png |
| harness | Harness: the app's Supabase base is https://lore-test.invalid; a request to it was answered by the fake: true (status 200) | harness |  |
| harness | Harness: a request to the live project was failed on the simulator: true, recorded: ["GET uuvmkntzriiwnrqbjdtg.supabase.co/rest/v1/nights"] | harness |  |
| signup | Open Lore logged out | done |  |
| signup | Screenshot signup-01-login.png | shot | signup-01-login.png |
| signup | Check: Login screen shows when logged out | ok | signup-01-login.png |
| signup | Tap "Don't have an account? Sign up" | done |  |
| signup | Screenshot signup-02-signup-form.png, signup-02-signup-form-ax3.png | shot | signup-02-signup-form.png |
| signup | Check: Sign-up form opens | ok | signup-02-signup-form.png |
| signup | Leave every field empty | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-03-empty-submit.png | shot | signup-03-empty-submit.png |
| signup | Check: Empty sign-up says what's missing | ok | signup-03-empty-submit.png |
| signup | Type "casey@example.com" into Email | done |  |
| signup | Type "NOPE2345" into Invite code | done |  |
| signup | Type "casey" into Username | done |  |
| signup | Type "hunter22" into Password | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-04-bad-invite-code.png | shot | signup-04-bad-invite-code.png |
| signup | Check: A wrong invite code is refused in plain words | ok | signup-04-bad-invite-code.png |
| signup | Type "casey@example.com" into Email | done |  |
| signup | Type "MAYA2345" into Invite code | done |  |
| signup | Type "maya" into Username | done |  |
| signup | Type "hunter22" into Password | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-05-username-taken.png | shot | signup-05-username-taken.png |
| signup | Check: A taken username is refused before an account is made | ok | signup-05-username-taken.png |
| signup | Check: No login is created for a taken username | ok | signup-05-username-taken.png |
| signup | Type "casey@example.com" into Email | done |  |
| signup | Type "MAYA2345" into Invite code | done |  |
| signup | Type "casey" into Username | done |  |
| signup | Type "abc" into Password | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-06-short-password.png | shot | signup-06-short-password.png |
| signup | Check: A too-short password gets a message that says why | FINDING | signup-06-short-password.png |
| signup | Type "casey@example.com " into Email | done |  |
| signup | Type "MAYA2345" into Invite code | done |  |
| signup | Type "casey" into Username | done |  |
| signup | Type "hunter22" into Password | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-07-email-trailing-space.png | shot | signup-07-email-trailing-space.png |
| signup | Check: An email with a trailing space (QuickType adds one) still signs up, or says the email is the problem | FINDING | signup-07-email-trailing-space.png |
| signup | Type "casey@example.com" into Email | done |  |
| signup | Type "maya2345" into Invite code | done |  |
| signup | Type "casey" into Username | done |  |
| signup | Type "hunter22" into Password | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-08-signed-up.png | shot | signup-08-signed-up.png |
| signup | Check: A good sign-up logs in | ok | signup-08-signed-up.png |
| signup | Check: The profile row is created | ok | signup-08-signed-up.png |
| signup | Check: The new account follows the friend whose code it used | ok | signup-08-signed-up.png |
| signup | Check: The phone keeps the server's invite code | ok | signup-08-signed-up.png |
| signup | App switches to the signed-in app (first run) | done |  |
| signup | Screenshot signup-09-first-run.png, signup-09-first-run-ax3.png | shot | signup-09-first-run.png |
| signup | Log out. On a new sign-up form, the connection drops right after the login is created (redeem_invite never answers) | done |  |
| signup | Type "dana@example.com" into Email | done |  |
| signup | Type "MAYA2345" into Invite code | done |  |
| signup | Type "dana" into Username | done |  |
| signup | Type "hunter22" into Password | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-10-signup-connection-dropped.png | shot | signup-10-signup-connection-dropped.png |
| signup | Check: A sign-up that fails partway doesn't leave a half-made session on the phone | FINDING | signup-10-signup-connection-dropped.png |
| signup | Tap Sign up again with the same details | done |  |
| signup | Tap "Sign up" | done |  |
| signup | Screenshot signup-11-signup-retry.png | shot | signup-11-signup-retry.png |
| signup | Check: Trying again after a dropped sign-up finishes the account | FINDING | signup-11-signup-retry.png |
| signup | Relaunch the app (new AuthModel) | done |  |
| signup | Screenshot signup-12-relaunch-after-failed-signup.png | shot | signup-12-relaunch-after-failed-signup.png |
| signup | Check: After a failed sign-up a relaunch doesn't open the app as a profile-less account | FINDING | signup-12-relaunch-after-failed-signup.png |
| signup | Log in as casey with the wrong password | done |  |
| signup | Type "casey@example.com" into Email | done |  |
| signup | Type "wrongpass1" into Password | done |  |
| signup | Tap "Log in" | done |  |
| signup | Screenshot signup-13-login-wrong-password.png | shot | signup-13-login-wrong-password.png |
| signup | Check: A wrong password says so | FINDING | signup-13-login-wrong-password.png |
| signup | Type "hunter22" into Password | done |  |
| signup | Tap "Log in" | done |  |
| signup | Screenshot signup-14-login-ok.png | shot | signup-14-login-ok.png |
| signup | Check: Logging in with the right password works | ok | signup-14-login-ok.png |
| lognight | Tap + (Log a night) | done |  |
| lognight | Screenshot lognight-01-log-empty.png, lognight-01-log-empty-ax3.png | shot | lognight-01-log-empty.png |
| lognight | Check: Rank is off with no stops | ok | lognight-01-log-empty.png |
| lognight | Add three stops (as picked from search: Lilia 7pm, Bar Goto 9pm starred, Le Bain 11:30pm); leave the name empty | done |  |
| lognight | Harness: stops are put on the flow as search results would; MapKit search isn't run in tests (network) | harness |  |
| lognight | Screenshot lognight-02-log-stops.png, lognight-02-log-stops-ax3.png | shot | lognight-02-log-stops.png |
| lognight | Tap "Rank this night →" | done |  |
| lognight | Check: An empty night name gets an automatic one | ok | lognight-02-log-stops.png |
| lognight | Screenshot lognight-03-triage-Lilia.png, lognight-03-triage-Lilia-ax3.png | shot | lognight-03-triage-Lilia.png |
| lognight | Gut take for Lilia: Loved it | done |  |
| lognight | Screenshot lognight-04-triage-Bar-Goto.png | shot | lognight-04-triage-Bar-Goto.png |
| lognight | Gut take for Bar Goto: Loved it | done |  |
| lognight | Gut take for Le Bain: It was fine | done |  |
| lognight | Screenshot lognight-05-triage-casey-s-Thur.png | shot | lognight-05-triage-casey-s-Thur.png |
| lognight | Gut take for casey's Thursday night: Loved it | done |  |
| lognight | Screenshot lognight-06-reveal-first.png, lognight-06-reveal-first-ax3.png | shot | lognight-06-reveal-first.png |
| lognight | Check: The first night's reveal | ok | lognight-06-reveal-first.png |
| lognight | Check: The night saves with its rank | ok | lognight-06-reveal-first.png |
| lognight | Check: Every stop saves with its rank | ok | lognight-06-reveal-first.png |
| lognight | Check: The starred stop saves as the highlight | ok | lognight-06-reveal-first.png |
| lognight | Check: Stops save in timeline order | ok | lognight-06-reveal-first.png |
| lognight | Check: No sync error after saving | ok | lognight-06-reveal-first.png |
| lognight | Tap "Done" | done |  |
| lognight | Screenshot lognight-07-who-was-there.png, lognight-07-who-was-there-ax3.png | shot | lognight-07-who-was-there.png |
| lognight | Check: Done on the reveal asks who was there, with friends to tag | ok | lognight-07-who-was-there.png |
| lognight | Type "Sam" into Or type a name | done |  |
| lognight | Tap "Save" | done |  |
| lognight | Check: Who was there saves the person | ok | lognight-07-who-was-there.png |
| lognight | Log a second night named "Birthday dinner" | done |  |
| lognight | Type "Birthday dinner" into Name the night | done |  |
| lognight | Screenshot lognight-08-log-second.png | shot | lognight-08-log-second.png |
| lognight | Tap "Rank this night →" | done |  |
| lognight | Check: The typed name is kept | ok | lognight-08-log-second.png |
| lognight | Screenshot lognight-09-triage-Via-Carota.png, lognight-09-triage-Via-Carota-ax3.png | shot | lognight-09-triage-Via-Carota.png |
| lognight | Gut take for Via Carota: Loved it | done |  |
| lognight | Screenshot lognight-10-compare-Via-Carota.png | shot | lognight-10-compare-Via-Carota.png |
| lognight | Which was better? Pick Via Carota | done |  |
| lognight | Screenshot lognight-11-triage-Dante.png | shot | lognight-11-triage-Dante.png |
| lognight | Gut take for Dante: It was fine | done |  |
| lognight | Screenshot lognight-12-triage-Birthday-din.png | shot | lognight-12-triage-Birthday-din.png |
| lognight | Gut take for Birthday dinner: Loved it | done |  |
| lognight | Screenshot lognight-13-compare-Birthday-din.png | shot | lognight-13-compare-Birthday-din.png |
| lognight | Which was better? Pick Birthday dinner | done |  |
| lognight | Screenshot lognight-14-reveal-climb.png, lognight-14-reveal-climb-ax3.png | shot | lognight-14-reveal-climb.png |
| lognight | Check: Beating the old #1 shows the climb | ok | lognight-14-reveal-climb.png |
| lognight | Check: The server order follows the new ranking | ok | lognight-14-reveal-climb.png |
| lognight | Check: Dinner order on the server: Via Carota above Lilia | ok | lognight-14-reveal-climb.png |
| lognight | Tap "Done" | done |  |
| lognight | Who was there: tap the Maya chip, type Jordan, Save | done |  |
| lognight | Tap "Maya" | done |  |
| lognight | Type "Jordan" into Or type a name | done |  |
| lognight | Screenshot lognight-15-who-tagged.png | shot | lognight-15-who-tagged.png |
| lognight | Tap "Save" | done |  |
| lognight | Check: The @maya tag saves with the night | ok | lognight-15-who-tagged.png |
| lognight | Check: The typed person saves | ok | lognight-15-who-tagged.png |
| lognight | Check: No sync error after the second night | ok | lognight-15-who-tagged.png |
| lognight | Relaunch: load the library from the server | done |  |
| lognight | Check: The ranking survives a relaunch | ok | lognight-15-who-tagged.png |
| lognight | Screenshot lognight-16-nights-list-after-relaunch.png, lognight-16-nights-list-after-relaunch-ax3.png | shot | lognight-16-nights-list-after-relaunch.png |
| lognight | Check: After a relaunch, the Nights list still shows who was tagged | FINDING | lognight-16-nights-list-after-relaunch.png |
| editnight | Check: The library loads in rank order | ok |  |
| editnight | Open Edit Night on "Tacos and a long walk" | done |  |
| editnight | Screenshot editnight-01-open.png, editnight-01-open-ax3.png | shot | editnight-01-open.png |
| editnight | Check: Fields open filled in | ok | editnight-01-open.png |
| editnight | Check: The ranking line | ok | editnight-01-open.png |
| editnight | Check: Edit Night shows the friend tagged on this night | FINDING | editnight-01-open.png |
| editnight | Type "Tacos, then a long walk" into What was the night? | done |  |
| editnight | Type "Sam and Alex" into Who with? | done |  |
| editnight | Tap "Highlight Bar Goto" | done |  |
| editnight | Tap "Remove Le Bain" | done |  |
| editnight | Screenshot editnight-02-edited.png | shot | editnight-02-edited.png |
| editnight | Check: A removed stop leaves the list | ok | editnight-02-edited.png |
| editnight | Tap "Save changes" | done |  |
| editnight | Check: Save closes Edit Night | ok | editnight-02-edited.png |
| editnight | Check: The new name and person save | ok | editnight-02-edited.png |
| editnight | Check: The removed stop is deleted on the server | ok | editnight-02-edited.png |
| editnight | Check: The new highlight saves | ok | editnight-02-edited.png |
| editnight | Check: No sync error after Save | ok | editnight-02-edited.png |
| editnight | Check: Edits survive a relaunch | ok | editnight-02-edited.png |
| editnight | Open Edit Night on "Quiet Tuesday", change the name, then Cancel | done |  |
| editnight | Type "Should not save" into What was the night? | done |  |
| editnight | Tap "Cancel" | done |  |
| editnight | Check: Cancel keeps the night as it was | ok | editnight-02-edited.png |
| editnight | Open Edit Night on "Quiet Tuesday" and tap Re-rank night | done |  |
| editnight | Tap "Re-rank night" | done |  |
| editnight | Screenshot editnight-03-rerank-open.png, editnight-03-rerank-open-ax3.png | shot | editnight-03-rerank-open.png |
| editnight | Gut take: Loved it, then pick Quiet Tuesday over the other night | done |  |
| editnight | Screenshot editnight-04-rerank-compare.png | shot | editnight-04-rerank-compare.png |
| editnight | Screenshot editnight-05-rerank-done.png | shot | editnight-05-rerank-done.png |
| editnight | Check: Re-ranking a night moves it on the phone and the server | ok | editnight-05-rerank-done.png |
| editnight | Harness: Edit Night's "Add a stop" isn't driven: both ways in (typed name + Add stop, or a search row) call MapKit, which needs the network | harness |  |
| reveal | Check: Ten ranked nights unlock night scores | ok |  |
| reveal | Log "Jazz and dumplings", one stop (Smalls) | done |  |
| reveal | Tap "Rank this night →" | done |  |
| reveal | Screenshot reveal-01-triage-Smalls.png, reveal-01-triage-Smalls-ax3.png | shot | reveal-01-triage-Smalls.png |
| reveal | Gut take for Smalls: Loved it | done |  |
| reveal | Screenshot reveal-02-compare-Smalls.png | shot | reveal-02-compare-Smalls.png |
| reveal | Which was better? Pick Smalls | done |  |
| reveal | Screenshot reveal-03-compare-Smalls.png | shot | reveal-03-compare-Smalls.png |
| reveal | Which was better? Pick Smalls | done |  |
| reveal | Screenshot reveal-04-triage-Jazz-and-dum.png | shot | reveal-04-triage-Jazz-and-dum.png |
| reveal | Gut take for Jazz and dumplings: Loved it | done |  |
| reveal | Which was better? Pick Jazz and dumplings | done |  |
| reveal | Which was better? Pick Jazz and dumplings | done |  |
| reveal | Screenshot reveal-05-reveal-scored.png, reveal-05-reveal-scored-ax3.png | shot | reveal-05-reveal-scored.png |
| reveal | Check: The reveal shows the rank and the score | ok | reveal-05-reveal-scored.png |
| reveal | Check: The server gets the same score and place the reveal shows | ok | reveal-05-reveal-scored.png |
| reveal | Check: The Nights list score matches the reveal | ok | reveal-05-reveal-scored.png |
| reveal | Tap "Share the card" | done |  |
| reveal | Screenshot reveal-06-share-card.png | shot | reveal-06-share-card.png |
| reveal | Check: Share the card opens the card editor | ok | reveal-06-share-card.png |
| spots | Profile → Spots | done |  |
| spots | Screenshot spots-01-spots.png, spots-01-spots-ax3.png | shot | spots-01-spots.png |
| spots | Check: Spots lists each category's places | ok | spots-01-spots.png |
| spots | Check: Dinner is in ranked order | ok | spots-01-spots.png |
| spots | Check: Spots says how many more to rank before scores show | ok | spots-01-spots.png |
| spots | Tap "Save to Want to try" | done |  |
| spots | Screenshot spots-02-saved-to-list.png | shot | spots-02-saved-to-list.png |
| spots | Check: The bookmark saves the place to Want to try | ok | spots-02-saved-to-list.png |
| spots | Tap a spot (Via Carota) | done |  |
| spots | Harness: tapping a spot row (onTapGesture) through accessibility didn't open the sheet (activate returned false); drawing SpotDetailView directly | harness |  |
| spots | Screenshot spots-03-spot-detail.png, spots-03-spot-detail-ax3.png | shot | spots-03-spot-detail.png |
| spots | Check: The spot's page shows the night it was on | ok | spots-03-spot-detail.png |
| friends | Profile → Find friends | done |  |
| friends | Screenshot friends-01-find-friends.png, friends-01-find-friends-ax3.png | shot | friends-01-find-friends.png |
| friends | Type "sam" into the search box | done |  |
| friends | Screenshot friends-02-search-sam.png | shot | friends-02-search-sam.png |
| friends | Check: Searching a username finds them | ok | friends-02-search-sam.png |
| friends | Tap "Follow" | done |  |
| friends | Screenshot friends-03-followed-sam.png | shot | friends-03-followed-sam.png |
| friends | Check: Follow on a public account follows straight away | ok | friends-03-followed-sam.png |
| friends | Type "jor" into the search box | done |  |
| friends | Tap "Follow" | done |  |
| friends | Screenshot friends-04-requested-jordan.png | shot | friends-04-requested-jordan.png |
| friends | Check: Follow on a private account sends a request | ok | friends-04-requested-jordan.png |
| friends | Type "a_" into the search box | done |  |
| friends | Screenshot friends-05-search-underscore.png | shot | friends-05-search-underscore.png |
| friends | Check: Searching "a_" only finds usernames containing "a_" | FINDING | friends-05-search-underscore.png |
| friends | Open @jordan's profile | done |  |
| friends | Screenshot friends-06-jordan-private-profile.png, friends-06-jordan-private-profile-ax3.png | shot | friends-06-jordan-private-profile.png |
| friends | Check: A private account you've asked to follow hides its nights | ok | friends-06-jordan-private-profile.png |
| friends | As jordan: Profile → Follow requests | done |  |
| friends | Screenshot friends-07-jordan-requests.png, friends-07-jordan-requests-ax3.png | shot | friends-07-jordan-requests.png |
| friends | Check: Jordan sees casey's request | ok | friends-07-jordan-requests.png |
| friends | Tap "Accept" | done |  |
| friends | Screenshot friends-08-jordan-accepted.png | shot | friends-08-jordan-accepted.png |
| friends | Check: Accept turns the request into a follow and clears the row | ok | friends-08-jordan-accepted.png |
| friends | As casey: open @jordan's profile again | done |  |
| friends | Screenshot friends-09-jordan-after-accept.png | shot | friends-09-jordan-after-accept.png |
| friends | Check: After the accept, casey sees jordan's nights | ok | friends-09-jordan-after-accept.png |
| friends | Feed | done |  |
| friends | Screenshot friends-10-feed.png, friends-10-feed-ax3.png | shot | friends-10-feed.png |
| friends | Check: The feed shows nights from everyone casey follows | ok | friends-10-feed.png |
| friends | Report @riley (Spam), then Block from the report sheet | done |  |
| friends | Screenshot friends-11-report.png, friends-11-report-ax3.png | shot | friends-11-report.png |
| friends | Tap "Spam" | done |  |
| friends | Tap "Send report" | done |  |
| friends | Screenshot friends-12-report-sent.png | shot | friends-12-report-sent.png |
| friends | Check: The report is sent | ok | friends-12-report-sent.png |
| friends | Tap "Block @riley" | done |  |
| friends | Check: Blocking removes the follows both ways | ok | friends-12-report-sent.png |
| friends | Screenshot friends-13-feed-after-block.png | shot | friends-13-feed-after-block.png |
| friends | Check: A blocked account's nights leave the feed | ok | friends-13-feed-after-block.png |
| friends | Type "ril" into the search box | done |  |
| friends | Screenshot friends-14-search-blocked.png | shot | friends-14-search-blocked.png |
| friends | Check: A blocked account doesn't show in search | ok | friends-14-search-blocked.png |
| friends | Open @riley's profile (blocked) | done |  |
| friends | Screenshot friends-15-blocked-profile.png | shot | friends-15-blocked-profile.png |
| friends | Check: A blocked account's profile says it's blocked | FINDING | friends-15-blocked-profile.png |
| friends | As riley: search "cas" and tap Follow | done |  |
| friends | Screenshot friends-16-blocked-side-follow.png | shot | friends-16-blocked-side-follow.png |
| friends | Check: The blocked person can't follow back | ok | friends-16-blocked-side-follow.png |
| friends | Settings → Blocked people → Unblock @riley | done |  |
| friends | Screenshot friends-17-blocked-list.png, friends-17-blocked-list-ax3.png | shot | friends-17-blocked-list.png |
| friends | Tap "Unblock @riley" | done |  |
| friends | Screenshot friends-18-unblocked.png | shot | friends-18-unblocked.png |
| friends | Check: Unblock removes the block and the row | ok | friends-18-unblocked.png |
| friends | Check: The phone forgets the block too | ok | friends-18-unblocked.png |
| friends | Open @jordan, tap Following (private account: asks first) | done |  |
| friends | Tap "Following" | done |  |
| friends | Screenshot friends-19-unfollow-confirm.png | shot | friends-19-unfollow-confirm.png |
| friends | Tap "Unfollow" | done |  |
| friends | Screenshot friends-20-unfollowed.png | shot | friends-20-unfollowed.png |
| friends | Check: Unfollowing a private account hides its nights again | ok | friends-19-unfollow-confirm.png |
| settings | Profile → gear (Settings) | done |  |
| settings | Screenshot settings-01-settings.png, settings-01-settings-ax3.png | shot | settings-01-settings.png |
| settings | Check: Settings shows the signed-in email | ok | settings-01-settings.png |
| settings | Check: The Private account switch is usable | ok | settings-01-settings.png |
| settings | Tap "Private account" | done |  |
| settings | Screenshot settings-02-private-on.png | shot | settings-02-private-on.png |
| settings | Check: Private account turns on | ok | settings-02-private-on.png |
| settings | As sam: follow casey while casey is private | done |  |
| settings | Check: Following a private account asks | ok | settings-02-private-on.png |
| settings | Screenshot settings-03-private-with-request.png | shot | settings-03-private-with-request.png |
| settings | As casey: turn Private account off | done |  |
| settings | Tap "Private account" | done |  |
| settings | Screenshot settings-04-private-off.png | shot | settings-04-private-off.png |
| settings | Check: Going public lets waiting requests in | ok | settings-04-private-off.png |
| settings | Server without the private-account rules applied (LORE2): turn Private account on | done |  |
| settings | Tap "Private account" | done |  |
| settings | Screenshot settings-05-private-unavailable.png | shot | settings-05-private-unavailable.png |
| settings | Check: When the server can't do private accounts, the switch says so and stays off | ok | settings-05-private-unavailable.png |
| settings | Tap "Blocked people" | done |  |
| settings | Screenshot settings-06-blocked-people-empty.png | shot | settings-06-blocked-people-empty.png |
| settings | Check: Blocked people with nobody blocked | ok | settings-06-blocked-people-empty.png |
| settings | Tap "Edit profile" | done |  |
| settings | Screenshot settings-07-edit-profile.png, settings-07-edit-profile-ax3.png | shot | settings-07-edit-profile.png |
| settings | Type "Casey R." into Your name | done |  |
| settings | Tap "Save profile" | done |  |
| settings | Check: Edit profile saves the name | ok | settings-07-edit-profile.png |
| settings | Tap "Log out" | done |  |
| settings | Screenshot settings-08-log-out-confirm.png | shot | settings-08-log-out-confirm.png |
| settings | Tap "Log out" | done |  |
| settings | Check: Log out signs out | ok | settings-08-log-out-confirm.png |
| delete | Settings → Delete account | done |  |
| delete | Screenshot delete-01-warning.png, delete-01-warning-ax3.png | shot | delete-01-warning.png |
| delete | Tap "Continue →" | done |  |
| delete | Screenshot delete-02-confirm.png, delete-02-confirm-ax3.png | shot | delete-02-confirm.png |
| delete | Check: Delete stays off until the username is typed | ok | delete-02-confirm.png |
| delete | The file listing fails once (server error) | done |  |
| delete | Type "@Casey " into the confirm field | done |  |
| delete | Tap "Delete my account" | done |  |
| delete | Screenshot delete-03-delete-failed.png | shot | delete-03-delete-failed.png |
| delete | Check: A failed delete keeps everything and says so | ok | delete-03-delete-failed.png |
| delete | Tap Delete my account again | done |  |
| delete | Tap "Delete my account" | done |  |
| delete | Screenshot delete-04-deleted.png | shot | delete-04-deleted.png |
| delete | Check: Deleting signs out and returns to login | ok | delete-04-deleted.png |
| delete | Check: Everything of the account is gone on the server | ok | delete-04-deleted.png |
| delete | Check: The phone forgets the account | ok | delete-04-deleted.png |
| delete | Sign up again with the same email | done |  |
| delete | Check: The email and username are free again | ok | delete-04-deleted.png |
