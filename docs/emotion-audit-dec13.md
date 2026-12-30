# Emotion audit, Dec 13 2026

> **Update, Dec 14 (Ben):** the friend leaderboard and profile streaks are allowed, and like counts are undecided. Findings that call for cutting them (M2, M5, P1's profile part, P5 and the like-count rows) are superseded by [emotion-guardrails.md](emotion-guardrails.md). The data-farm finding (sign-up checkpoints) stays only as a checkpoint-count note.
>
> **Update, Dec 30 (1.1):** a friend logging a night and the nightly digest no longer send pushes; they show in the app. Older findings about those pushes stay here as a record.

This audit checks current `main` (fb68402), the open Noah-side UI PRs and the `claude/handoff` mockups against [emotion-guardrails.md](emotion-guardrails.md). PR line numbers are at each PR's head as of today. Stacked PRs repeat their base's lines (#216 contains #185, #191 and #212), so each finding is listed once, under the PR that adds it.

**Severity**
- **BIG**: breaks a core rule (a streak outside the reveal, a like or follower count, near-live location, a guilt line, more than one push a day). Fix before it ships.
- **MED**: a real risk, with a simple fix.
- **LOW**: polish.

## Top findings

1. **BIG, main:** feed cards show exact like counts (`NightSocial.swift:22`). #191 adds them to profile night cards too.
2. **BIG, main + #191 + #198:** streaks show outside the reveal: profile tiles, the weekly recap, Year in Review, the #191 profile stat cell, and #198's "Your streak's safe ✨".
3. **BIG, main:** push volume can exceed 1 a day. Every followed friend's night sends a push, on top of tags, nudges, the digest and the morning prompt.
4. **BIG, mockup people-search:** the Tonight map's "3 friends out tonight" chip and friends' face pins under **Now** read as live locations.
5. **BIG, #198 and #228:** guilt and FOMO copy. "A few friends went out last night 👀 … Were you out?" in #198, and "Others added their side. Yours is missing." in #228.
6. **BIG, main:** the Friend leaderboard ranks you against friends. It was signed off to cut on Dec 12.
7. **BIG, main (data farm):** location is asked at sign-up, with no context. After onboarding, the Always sheet and iOS's Always prompt follow. That's up to 5 checkpoints before the feed (see "Sign-up checkpoints").

## Current main

| # | Sev | Where | Problem | Suggested fix |
|---|---|---|---|---|
| M1 | BIG | `LoreApp/Views/NightSocial.swift:22` (and `:31`) | The feed card's like pill shows the exact like count. That invites envy and comparison. | Show who instead: "Sam liked it", "Sam and 2 others", with the list on tap. No number on the card. |
| M2 | BIG | `LoreApp/Views/ProfileView.swift:232-233`, `:253` | The profile tiles "Weeks in a row" and "Longest weekly streak", and "…streaks fill in as you log." | Remove the streak tiles from the profile. The streak lives on the reveal only (#213). |
| M3 | BIG | `LoreApp/Views/WeeklyRecapView.swift:161-162` | The weekly recap and its share image show "N-week streak". | Remove the streak from the recap (the recap was cut on Dec 12 anyway). |
| M4 | BIG | `LoreApp/Views/YearInReviewView.swift:111` | Year in Review has a "Longest weekly streak" tile. | Replace it with a celebration of what you did ("Most nights in a month"), or drop it. |
| M5 | BIG | `LoreApp/Views/FriendLeaderboardView.swift` (whole file; `:74` "see how your nights stack up"), entry at `ProfileView.swift:317-321` | A leaderboard of you against your friends, by nights and by average score. It's a popularity contest. | Cut it (signed off Dec 12, waiting on Ben). Keep the "together" views instead. |
| M6 | BIG | `supabase/functions/push-notify/lib.ts:226` (`nightAlert`), `:230`, `:246-252`, `:256`; `LoreApp/PushNotifications.swift:354` | One push per followed friend's night, plus tags, verdict nudges, the daily digest and the morning prompt. Several a day is possible. | A budget of 1 a day per person, enforced server-side (a per-user daily send log in `push_targets_*`). Friends' nights go to the feed and Activity, or roll into the one daily push. Keep the morning prompt as the default pick. |
| M7 | MED | `LoreApp/Views/SettingsView.swift:158-180` | The only mute is the system switch for all of Lore. There's no one-tap mute per kind. | Add a notification action ("Mute these") and per-kind toggles in Settings. #228 already does this for nudges; extend it to every kind. |
| M8 | MED | `Packages/LoreCore/Sources/LoreCore/RankingConfig.swift:24` (`maxComparisonsPerInsert = 0`) | Ranking is uncapped (about log2 n per stop, plus the night). A big library or a 4-stop night goes well past 12 taps. | Land #213's `LogRankCaps` (4 per stop, 4 for the night, 12 per log, then estimate). |
| M9 | MED | `Packages/LoreCore/Sources/LoreCore/RankSessionHelpers.swift:118` | `revealHeadline` says "#14 of your 14 nights" for your lowest night, which reads like a grade. | In the bottom third, drop "of your N": lead with the night ("One for the story", "Another night in the books") and keep "#N" small. |
| M10 | LOW | `Packages/LoreCore/Sources/LoreCore/CompareNight.swift:65`, `:71` | "Hasn't ranked yet" / "Sam hasn't ranked yet." calls a friend out on the compare card. | "Sam's take isn't in yet", or leave unranked friends out of the verdict lines. |
| M11 | LOW | `supabase/functions/push-notify/lib.ts:250` | "Halloween's verdict is waiting on you" is mildly guilt-framed. | Lead with the friends: "Sam and Ben ranked Halloween" / "Where does it land for you?". |
| M12 | LOW | `LoreApp/Views/ProfileView.swift:269` | The Get started card's "2 of 4" checklist reads as homework. | Cut it (signed off Dec 12). |

**Fixed in this PR** (the copy lint caught them):
- `LoreApp/Views/ReportBlock.swift:291`: "You haven't blocked anyone." → "Nobody's blocked."
- `Packages/LoreCore/Sources/LoreCore/CompareNight.swift:70`: "You haven't ranked yet." → "Rank it to see how you compare."

**Already right on main:**
- Logging needs only one stop and the gut take. The draft autosaves, and there are no red states.
- Scores stay hidden until 10 ranked nights.
- Ranking only ever compares your own nights.
- Untagging sends nothing.
- No follower counts anywhere.
- The morning prompt fires only after a night out and cancels once the night is logged.
- Streaks are counted in weeks.

## Sign-up checkpoints on main (before the feed)

Each screen or permission someone meets between "Sign up" and the feed, on a phone that grants location:

| # | Checkpoint | Where | In context? | Suggested cut |
|---|---|---|---|---|
| 1 | The sign-up form: email, invite code, username, phone (optional) and password | `LoreApp/Views/LoginView.swift:46-77` | Yes, except phone | Drop the phone field here. Ask for it in Find Friends or when inviting, where it helps matching. Prefill the invite code from the invite link. |
| 2 | **iOS location prompt (While Using)**, fired the moment the session starts | `LoreApp/LocationManager.swift:96-108` (`sessionDidStart` → `requestPermission`), called from `AuthModel.swift:44,59,145` and `LoreApp.swift:65` | **No.** It comes before the person has seen anything location does. | Don't ask at sign-up. Ask after the first logged night, with one line: "Want Lore to draft your next night out for you?" |
| 3 | Onboarding cover ("Your nights out, ranked" · Log last night / Find friends first) | `LoreApp/Views/OnboardingView.swift`, shown from `RootView.swift:808-813` | Yes | Keep it as one screen, or make it the feed's empty state, so a new person lands on the feed with 0 extra screens. |
| 4 | "Let Lore notice your nights out" sheet (Always) | `LoreApp/LocationManager.swift:286-288`, scheduled on onboarding dismiss (`RootView.swift:775-781`, `:909-935`) | Partly. It explains why, but it's the first calm moment after sign-up, not a moment it helps. | Only after the morning debrief has helped once, for example right after someone logs a debrief-drafted night. |
| 5 | iOS location prompt (Always), from that sheet's Continue | `LocationManager.swift:144-148` | Follows #4 | As #4. |

**Total today: 5 checkpoints, 3 of them permission asks.** With location denied, it's 3 (no Always sheet). **Target: 2 or fewer** (the form, and at most one welcome screen), with no permission before the feed.

**Already in context:**
- Notifications are asked from the feed card (`PushNotifications.swift:79`, only from its button).
- Contacts are asked in Find Friends or Who was there (`ContactSync.swift:31`).
- Photos use the system picker, which needs no permission.
- No birthday or age is collected today. When age is needed, use Declared Age Range (see the guardrails).

## Open PRs

| # | Sev | PR | Where | Problem | Suggested fix |
|---|---|---|---|---|---|
| P1 | BIG | #198 | `Packages/LoreCore/Sources/LoreCore/Engagement.swift:437-438`; `LoreApp/Views/EngagementViews.swift:580-638` | Stayed in: "Your streak's safe ✨ … Still a 3-week streak", plus a week-streak strip with "no nights" weeks. It's loss framing, outside the reveal. | Keep "Recharged. Nights in count too." and drop the streak line and the strip. |
| P2 | BIG | #198 | `Engagement.swift:234`, `:244`, `:246`; `EngagementViews.swift:680` | "A few friends went out last night 👀" paired with "Were you out?" and "Out too? Log your night →". That's FOMO: they went out, did you? | Split them. Friends' nights become a warm card with no question ("Sam and Kemi posted last night"), and "Were you out?" stays the morning prompt, with no friend count. |
| P3 | MED | #198 | `Engagement.swift:313` | "6 people loved it lately" is an exact stranger count. | Bucket it (3+, 10+) or say "Loved lately". Enforce the ≥ 3 floor. |
| P4 | LOW | #198 | `Engagement.swift:442` | "Only you can see this." will fail the copy lint ("only you"). It's a privacy reassurance. | Add a `CopyLintTests.allowlist` entry with that reason. |
| P5 | BIG | #191 (also #216) | `Packages/LoreCore/Sources/LoreCore/ProfileLayout.swift:118-119` | A "Week streak" stat cell on the profile. | Drop the cell. The streak shows on the reveal only. |
| P6 | BIG | #191 (also #216) | `LoreApp/Views/ProfileParts.swift:582-589` | Profile night cards show like and comment counts. | Remove the numbers, as in M1. |
| P7 | MED | #191 (also #216) | `ProfileParts.swift:714-724` | "Taste match 72%" between you and a friend reads as a compatibility grade. | Use words ("You both loved Lilia", already in `Together.swift:165`) and drop the percent. |
| P8 | BIG | #214 | `LoreApp/Views/NightSocial.swift:34` | The round 3 feed card keeps the like count. | As M1. |
| P9 | BIG | #228 | `Packages/LoreCore/Sources/LoreCore/NightContributions.swift:265`, `:267` | "Others added their side. Yours is missing." / "Sam started it. Your side is missing." is guilt. It will fail the copy lint. | "You were there. Add yours" (already at `NightRecapView.swift:1508`). |
| P10 | MED | #228 | `NightContributions.swift:413` | "You're no longer tagged on this night, so you can't add to it." tells someone they were untagged. | "Couldn't add to this night." |
| P11 | MED | #228 | `LoreApp/Views/NightRecapView.swift:2166`; `GroupVerdict.swift:159` | "Waiting on Sam and Maya" names who hasn't ranked, to the whole group. | "2 more takes to come", with names only inside the private Nudge sheet. |
| P12 | LOW | #228 | the verdict nudge push and the daily digest | More push kinds. Good: they're once per night, private and mutable. | They count against the 1-a-day budget (M6). |
| P13 | MED | #205 | `LoreApp/Views/OverlapViews.swift:467`; `OverlappingNights.swift:435` | The "Everyone's rank" list marks people "Not ranked yet". | List only the people who ranked, and keep #228's top-5-only rule. |
| P14 | LOW | #205 | `OverlapViews.swift:356`; `WhoWasTherePeople.swift:600` | "Only you see its name" / "Only you see their number" will fail the copy lint. They're privacy reassurances. | Add allowlist entries with that reason. |

**No violations found:**
- **#185, #212, #216 (share card):** nothing beyond what they inherit from #191.
- **#218 (night page):** "Top 3 for all of you" is a good pattern.
- **#200 (who was there):** "They get the night when they join" is warm, and removal is the logger's own undo.
- **#226 (auto-draft):** "Were you here?", "Not a night out", and nothing is shared until you post.
- **#213 (rank night only / rank-fun):** it meets the ranking rules. `LogRankCaps` is 4 per stop, 4 for the night and 12 per log, with "~#3" estimates past a cap. The streak is on the reveal only, from 2 weeks.

## Mockups (`claude/handoff`)

| # | Sev | Mockup | Problem | Suggested fix |
|---|---|---|---|---|
| K1 | BIG | people-search `n01`, `n05`, `sheet-fire-map.png` (Tonight map) | The "3 friends out tonight" chip and friends' face pins on the map under **Now** look like live locations, even though they're built from posted nights. | "3 friends' nights this week", with no faces under Now (show faces on Weekend/Month, at a route's first stop). Never say "out tonight". |
| K2 | MED | people-search `n05` | "Hot right now" and "Williamsburg is on fire tonight" add urgency and imply near-live data (heat counts nights ≥ 3 h old). | "Glowing lately" / "Williamsburg's been glowing". Keep "tonight" for ideas ("an idea for tonight"). |
| K3 | MED | people-search `n05` | "Your people out" with nights from Wed and Thu implies they're out now. | "Your people's nights". |
| K4 | LOW | people-search README, thresholds | It meets the rules (heat ≥ 3 people, routes ≥ 3 the next day, endpoints < 5 dropped, bucketed counts). | Keep it, and keep Picks labelled as suggestions. |
| K5 | LOW | people-search `u04` (Activity) | It meets the rules: "[name] and 3 others liked", no counts, "Follow back". "Rank yours?" is fine once per night. | Never send "Rank yours?" as its own push. |
| K6 | LOW | people-search `d04` (profile) | "31 nights · 5 badges" and no follower count: it meets the rules. | None. |
| K7 | LOW | rank-fun `f09`, `s01` | It meets the rules: the streak is on the reveal only, from 2 weeks, and the cap estimate is shown. | None. |
