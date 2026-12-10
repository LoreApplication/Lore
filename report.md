# Lore bug bash report

Generated 2026-12-10T15:15:47Z. Flows run: reveal, spots, friends, settings, delete.

Every request went to the in-memory fake backend (BugBashFakeBackend.swift); nothing reached Supabase.

## Findings (4)

### BB-01: The server gets the same score and place the reveal shows

- Flow: reveal
- Severity guess: high
- Real-bug confidence: high
- Screenshot: `reveal-05-reveal-scored.png`
- Steps:
  1. Log "Jazz and dumplings" with Robin, one stop (Smalls)
  2. Tap "Rank this night →"
  3. Gut take for Smalls: Loved it
  4. Which was better? Pick Smalls
  5. Which was better? Pick Smalls
  6. Gut take for Jazz and dumplings: Loved it
  7. Which was better? Pick Jazz and dumplings
  8. Which was better? Pick Jazz and dumplings
- Expected: score 10.0, rank_index 0
- Actual: score 10, rank_index false

### BB-02: Searching "a_" only finds usernames containing "a_"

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

### BB-03: A blocked account's profile says it's blocked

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

### BB-04: Unfollowing a private account hides its nights again

- Flow: friends
- Severity guess: medium
- Real-bug confidence: high
- Screenshot: `friends-19-unfollow-confirm.png`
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
  18. As riley: search "cas" and tap Follow
  19. Settings → Blocked people → Unblock @riley
  20. Tap "Unblock @riley"
  21. Open @jordan, tap Following (private account: asks first)
  22. Tap "Following"
  23. Tap "Unfollow"
- Expected: no follow; nights hidden
- Actual: Screen shows: "J", "Jordan", "@jordan", "Following", "Lock", "Private account", "NIGHTS", "jordan · with Lee, Dec 4 · 1m", "Save to Want to try", "Share night", "More options for @jordan", "Jordan's secret supper", "Not great", "Sparkle", "a rough one", "point.topleft.down.curvedto.point.bottomright.up", "Dhamaka", "Save a stop to Want to try", "Like night", "0", "Comments", "Done", "Unfollow @jordan?", "Their account is private, so you'd have to ask to follow them again.", "Unfollow"

## Harness notes (4)

- [spots] tapping a spot row (onTapGesture) through accessibility didn't open the sheet (activate returned false); drawing SpotDetailView directly
- [friends] couldn't tap "Unfollow" (activate returned false). Screen shows: "J", "Jordan", "@jordan", "Following", "Lock", "Private account", "NIGHTS", "jordan · with Lee, Dec 4 · 1m", "Save to Want to try", "Share night", "More options for @jordan", "Jordan's secret supper", "Not great", "Sparkle", "a rough one", "point.topleft.down.curvedto.point.bottomright.up", "Dhamaka", "Save a stop to Want to try", "Like night", "0"
- [settings] couldn't tap "Log out" (not found). Screen shows: "Edit profile", "Email, casey@example.com", "Appearance, Match system", "Private account", "0", "Blocked people", "Push notifications, Turn on", "Send feedback", "Privacy Policy", "Account", "Display", "Privacy", "Anyone on Lore can follow you and see your nights.", "Private accounts aren't switched on yet.", "Notifications", "Hear when someone you follow logs a night or tags you in one.", "Help & About", "Settings", "Done"
- [settings] the log-out confirmation didn't show or isn't reachable through accessibility. Screen shows: "Edit profile", "Email, casey@example.com", "Appearance, Match system", "Private account", "0", "Blocked people", "Push notifications, Turn on", "Send feedback", "Privacy Policy", "Account"

## Requests the fake didn't know



## Step log

| Flow | Step | Result | Screenshot |
|---|---|---|---|
| reveal | Check: Ten ranked nights unlock night scores | ok |  |
| reveal | Log "Jazz and dumplings" with Robin, one stop (Smalls) | done |  |
| reveal | Tap "Rank this night →" | done |  |
| reveal | Screenshot reveal-01-triage-Smalls.png, reveal-01-triage-Smalls-ax3.png | shot | reveal-01-triage-Smalls.png |
| reveal | Gut take for Smalls: Loved it | done |  |
| reveal | Screenshot reveal-02-compare-Smalls.png | shot | reveal-02-compare-Smalls.png |
| reveal | Which was better? Pick Smalls | done |  |
| reveal | Screenshot reveal-03-compare-Smalls.png | shot | reveal-03-compare-Smalls.png |
| reveal | Which was better? Pick Smalls | done |  |
| reveal | Screenshot reveal-04-triage-Jazz and dum.png | shot | reveal-04-triage-Jazz and dum.png |
| reveal | Gut take for Jazz and dumplings: Loved it | done |  |
| reveal | Which was better? Pick Jazz and dumplings | done |  |
| reveal | Which was better? Pick Jazz and dumplings | done |  |
| reveal | Screenshot reveal-05-reveal-scored.png, reveal-05-reveal-scored-ax3.png | shot | reveal-05-reveal-scored.png |
| reveal | Check: The reveal shows the rank and the score | ok | reveal-05-reveal-scored.png |
| reveal | Check: The server gets the same score and place the reveal shows | FINDING | reveal-05-reveal-scored.png |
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
| friends | Harness: couldn't tap "Unfollow" (activate returned false). Screen shows: "J", "Jordan", "@jordan", "Following", "Lock", "Private account", "NIGHTS", "jordan · with Lee, Dec 4 · 1m", "Save to Want to try", "Share night", "More options for @jordan", "Jordan's secret supper", "Not great", "Sparkle", "a rough one", "point.topleft.down.curvedto.point.bottomright.up", "Dhamaka", "Save a stop to Want to try", "Like night", "0" | harness |  |
| friends | Screenshot friends-20-unfollowed.png | shot | friends-20-unfollowed.png |
| friends | Check: Unfollowing a private account hides its nights again | FINDING | friends-19-unfollow-confirm.png |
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
| settings | Harness: couldn't tap "Log out" (not found). Screen shows: "Edit profile", "Email, casey@example.com", "Appearance, Match system", "Private account", "0", "Blocked people", "Push notifications, Turn on", "Send feedback", "Privacy Policy", "Account", "Display", "Privacy", "Anyone on Lore can follow you and see your nights.", "Private accounts aren't switched on yet.", "Notifications", "Hear when someone you follow logs a night or tags you in one.", "Help & About", "Settings", "Done" | harness |  |
| settings | Screenshot settings-08-log-out-confirm.png | shot | settings-08-log-out-confirm.png |
| settings | Harness: the log-out confirmation didn't show or isn't reachable through accessibility. Screen shows: "Edit profile", "Email, casey@example.com", "Appearance, Match system", "Private account", "0", "Blocked people", "Push notifications, Turn on", "Send feedback", "Privacy Policy", "Account" | harness |  |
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
