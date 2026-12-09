# Copy review: empty states, errors and microcopy

**For review. Nothing here is in the app.** This compares the Consultant's proposed in-app copy (Lore Launch Package, file 03) with the strings in the Swift code on `main` (Dec 9). It recommends what to keep, adopt, adapt or drop. No Swift strings were changed. Rules come from [style-guide.md](style-guide.md), section 6:
- Say "night", "stop", "spot".
- Sentence case. Periods on sentences, none on buttons.
- An error is one plain inline sentence: what happened, then what to do ("Couldn't *verb* *thing*." plus a next step), not an alert.
- No exclamation points.
- "Log in", not "Sign in".

The Consultant writes each state as headline / supporting line / button. Lore's empty states are one centered sentence, and its errors are one inline sentence. So where a Consultant line is adopted, it's usually the supporting line alone, or the headline and supporting line merged into one sentence.

**Verdicts:** **Keep** today's string · **Adopt** the Consultant line as written · **Adapt** it (wording given) · **Drop** it (no matching feature, or wrong).

## Empty states

| State | Consultant | Today (file) | Verdict |
|---|---|---|---|
| No nights | Every story starts somewhere. / Log your first night out and start building your lore. / Log a night | Profile: "No nights logged yet. Tap + to log your first." (`ProfileView.swift`). The Nights list (Profile → Nights logged) has **no** empty state, just "0 NIGHTS" (`NightsView.swift`). | **Keep** Profile's line. **Add** the same line to the Nights list (gap). The headline "Every story starts somewhere." could sit above it if a headline is wanted. "Start building your lore" uses "lore" in lowercase as a common noun, which the style guide rules out ("Lore", never "lore"); see the tagline question in [competitive-teardown.md](competitive-teardown.md). |
| No friends | Better with friends. / Bring your favorite people into the story. / Find friends | Feed, following nobody: "Follow friends to see their nights" next to the Find Friends button (`FeedView.swift`). | **Keep**, and add the missing period: "Follow friends to see their nights." "Better with friends." is a fine headline if one is wanted. |
| Empty search (people) | Nothing turned up. / Try a different name, spelling, or neighborhood. / Search again | Find Friends: `No users found for "maya"` (`FindFriendsView.swift`). It also shows for a one-character query, because search starts at two. | **Adapt**: `No one on Lore matches "maya". Check the spelling.` Find Friends searches usernames only, so "neighborhood" doesn't apply. "Users" isn't Lore's word. No button needed: the field is right there. |
| Empty search (your nights) | (same) | `No matches for "tacos".` before which the hint reads "Try a name, a person, or a neighborhood." (`SearchView.swift`) | **Keep**. The Consultant's "Try a different name, spelling, or neighborhood." fits here and could follow the no-matches line. |
| Empty search (places) | (same) | None. Place search shows results, or "Couldn't reach search. Type the name and hit +." if it fails (`AddFlow.swift`). | **Keep**. A stop can always be typed by hand, so an empty result isn't a dead end. |
| Private profile | Keeping it private. / Connect with this person to see their nights and favorite spots. / Add friend | "This account is private. Follow to ask to see their nights." and, after asking, "Request sent. Their nights show up here once they accept." (`FriendProfileView.swift`) | **Keep**. Lore has Follow / Requested / Following, not "Add friend" or "connect", and a friend's profile shows nights, not favorite spots. "Keeping it private." works as a headline if one is wanted. |
| No nearby spots | A little further afield. / Try searching another neighborhood or expanding your search area. / Explore nearby | No such screen. There's no nearby, explore or discovery feature on `main`. | **Drop**. Invented feature. |
| (Real one the Consultant missed) Map with no places | — | "No places to show yet. Stops saved before locations were recorded have no coordinates, so they do not appear here." (`PlacesMapView.swift`) | **Adapt** (style: contractions, shorter): "No places to show yet. Older stops without a location don't appear here." |

## Errors

| Error | Consultant | Today (file) | Verdict |
|---|---|---|---|
| No internet | You're offline. / Check your connection and try again. / Try again | No global offline state. Each action says it inline: "No connection. Try again." (follow), "No connection. Nothing was deleted. Try again." (delete account), "No connection. The photos are kept on this phone for a retry." (`FriendProfileView.swift`, `SupabaseAPI.swift`) | **Keep** the per-action lines. They say what did or didn't happen, which a generic "You're offline" can't. |
| Server | Something went wrong. / We couldn't complete that request. Give it another try. / Try again | Fallback "Something went wrong." (`SupabaseAPI.swift`, `SBErrorBody.display`). But if the server's reply isn't JSON, the person sees `HTTP 500` (or whatever the code is) (`SupabaseAPI.swift`, in `call`). | **Adapt** to the style guide's fallback: "Something went wrong. Try again." **Engineering follow-up:** replace the bare `HTTP <status>` message with that sentence. |
| Breached password | Choose a safer password. / This password appeared in a known data breach. Please choose a different one. / Change password | Nothing. Supabase's leaked-password protection is off. It's a dashboard switch that may need the Pro plan. When it's on, the app would show "Something went wrong." because it doesn't read the `msg` field (`docs/security-advisors.md`, section d). | **Adapt**, for when the switch is on and the Swift fix is in: "That password has shown up in a data breach. Choose a different one." No "Please", no button: the password field is right there. |
| Password too short | — | Reset: "Use at least 6 characters." Signup has no check of its own and shows the server's wording. | **Keep**. Engineering may want the same check at signup. |
| Username taken | That one's taken. / Someone already has this username. Try another. / Edit username | `Username 'maya' is already taken.` (`SupabaseAPI.swift`) | **Adapt**: "That username's taken. Try another." It only happens at signup: a username can't be changed later ("Username can't be changed."), so there's no "Edit username" step. |
| Invalid invite | That invite isn't valid. / Check the code or ask your friend for a new one. / Enter code | "That invite code isn't valid. Ask a friend for theirs." (`SupabaseAPI.swift`) | **Keep**. Each person has one invite code (`users.invite_code`) and there's no way to issue "a new one", so the Consultant's wording promises something that doesn't exist. |
| Photo upload | Photo didn't upload. / Check your connection and try uploading it again. / Retry upload | Banner: "2 photos didn't upload", then the reason, then **Retry** / **Discard** (`NightPhotosSection.swift`). | **Keep**. It already counts the photos, gives the reason and offers both choices. |
| Session expired | Time to sign back in. / Your session expired. Sign in again to continue. / Sign in | No general screen; the app refreshes the login silently. Two specific lines: "Your session has expired. Log out, log back in, then try again." (delete account) and "Sign in again to upload these photos." (photos). | **Drop** the general screen (nothing would show it). If one is ever needed: "Your session expired. Log in again to keep going." **Style follow-up:** "Sign in again to upload these photos." should say "Log in again …". |

## Flow microcopy

Ranking lines depend on the ranking rework (a stop and its rank saving together). **Recheck every ranking row after the rework.**

| Moment | Consultant | Today (file) | Verdict |
|---|---|---|---|
| Starting a night | How did the night go? | Header "New night out" / "Tag who you were with — naming it is optional." (`AddFlow.swift`) | **Keep**. "How did it go" is asked later, at ranking ("Overall, how did it feel?"). |
| Adding a stop | Where to next? | Header "The itinerary" / "Each stop is a place. Star the one that made the night." Field "Search a place…" | **Keep**. "Where to next?" could be the search placeholder after the first stop is added; optional. |
| Tagging friends | Who was there? | "Who with?" (the night), "Who was at {stop}?" (a stop), "Tag friends on Lore" (`AddFlow.swift`, `TimelineSection.swift`, `FriendTagging.swift`) | **Keep**. Same question, and "with" is Lore's word. |
| Photos | A little photographic evidence. | Label "Photos", counter "n/6" (`NightPhotosSection.swift`) | **Adopt** as an optional caption under "Photos". Dry, short, in voice. |
| Ranking | How does it stack up? | "How did it stack up?" (`RevealStep.swift`) | **Keep**. The night is over, so past tense. |
| Comparison | Which night would you relive? | "Which was better?" (`RevealStep.swift`) | **Keep**. The same screen compares stops too, so "night" would be wrong half the time, and the listing is built on "which was better?". *Recheck after the rework.* |
| First ranking | The one that started it all. | No special reveal. The first night goes straight in with no comparisons. | **Human decides / recheck after rework.** Fine in tone if a first-night reveal is added. |
| New #1 | A new number one. | No special reveal. The reveal says "{band} · ranked #1 of 12". | **Adapt** if added: "A new #1." (style guide: ranks are "#1"). *Recheck after rework.* |
| Top ten | Straight into the top ten. | Lore has no top ten. | **Drop** unless the product adds a top ten. |
| Outside top ten | Another chapter in the story. | (same) | **Drop**. |
| Sharing | This one's worth sharing. | Share sheet title "Share card"; buttons "Share this night" (recap) and "Share" (`ShareCardEditor.swift`, `NightRecapView.swift`) | **Adopt** as an optional prompt on the reveal for a high-ranked night, if wanted. |
| Deleting a night | Remove this night? | The app can't delete a night: no button and no API call. | **Drop** until night deletion exists. It's also an open item in [privacy-policy.md](privacy-policy.md) (L10). |
| Save | One for the lore. | No save button: finishing the ranking saves the night, and the reveal's button is "See it in your rankings". | **Human decides**. Same lowercase "lore" question as the tagline. If yes, it fits as the reveal's small caption, not a button. |

## Follow-ups for engineering (not done here)

1. Nights list (Profile → Nights logged): add the empty state "No nights logged yet. Tap + to log your first."
2. Replace the bare `HTTP <status>` error with "Something went wrong. Try again."
3. Find Friends: `No users found for "…"` → `No one on Lore matches "…". Check the spelling.`, and don't show it for a one-character query.
4. Feed: add the period to "Follow friends to see their nights".
5. Map empty state: shorten, and use "don't".
6. "Sign in again to upload these photos." → "Log in again to upload these photos."
7. Username taken: "That username's taken. Try another."
8. Breached password: read `msg` / `weak_password` from Supabase Auth and show the line above, once the dashboard switch is on.
