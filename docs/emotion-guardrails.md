# Emotion guardrails

Every Lore feature should make people feel the right thing and never the wrong one. This page says what each feature should feel like, what it must never feel like, and the rules that make sure of it. Every UI and copy change follows it (see AGENTS.md).

**The loop:** nostalgia for the nights that happened, plus anticipation of the next one. Anything that turns a night out into homework, a grade, a contest or a fear of missing out breaks the loop.

**And Lore must never feel like a data farm.** Lore asks for the minimum, at the moment it helps, and never takes what it didn't say it takes (see "Data and permissions").

**How it's enforced**
1. **This doc**, pointed to from AGENTS.md, for every agent and every PR that changes UI or copy.
2. **Copy lint** (`Packages/LoreCore/Tests/LoreCoreTests/CopyLintTests.swift`, runs in CI). It fails on banned guilt and pressure phrases in any app string, push template or Localizable file, and on a follower count in a profile view. A justified exception goes in its allowlist with a reason.
3. **Screenshot audits** check every screen against the rules and the checklist below. The latest is [emotion-audit-dec13.md](emotion-audit-dec13.md).

## Per feature

### Logging
- **Evoke:** proud and quick. **Avoid:** homework.
- Only one stop and the gut take are required. The name is optional (an auto-title fills in), and so are the date, times, star, photos and who was there.
- A basic night (one stop, gut take, a couple of face-offs) takes under 60 s from + to the reveal.
- There are no red "incomplete" states, no required-field errors and no progress meters on the form. A disabled button is enough.
- Nothing is lost. The draft autosaves, and the X asks before discarding a night (already true).
- "Who was there?" comes after the reveal and stays optional.

### Ranking
- **Evoke:** playful, and the delight of a "New #1". **Avoid:** tedium and judgment.
- Tap caps: at most **4 taps per stop** (gut take plus 3 face-offs), 4 for the night and **12 for the whole log**. Every answer counts, Skip and Too tough included; Undo doesn't. Past a cap, place by estimate ("~#3") and say it sharpens as you log.
- **Too tough** and **Skip** are always on screen during a face-off.
- You only ever compare your own nights and spots. Nobody else's scores or ranks show while you rank.
- Scores stay hidden until you've ranked 10 nights (`minRankedBeforeScores`). Until then it's order plus Loved / Fine / Meh (already true).

### Reveal
- **Evoke:** pride and identity ("this is my kind of night"). **Avoid:** feeling graded.
- The rank is only against your own nights ("#2 of your nights"), never against friends or the city.
- Low nights get warm copy. Lead with the night, not the rank. "#14 of your 14 nights" or "your worst night" never shows. A Meh night is still a story.
- The climb card and "New #1" celebrate. Nothing on the reveal says how far you fell.

### Feed
- **Evoke:** warm belonging. **Avoid:** envy and FOMO.
- No like counts. Show who: "Sam liked it", "Sam and 2 others".
- No "everyone's out but you", no "your friends went out without you", and no count of friends who went out paired with a question about you.
- Only posted nights show, never live activity. A night appears once its owner posts it.
- Trend and hot-place hints name places and neighborhoods, never people, and never an exact stranger count below the thresholds in "Map / Tonight / explore".

### Profile
- **Evoke:** self-expression. **Avoid:** a popularity contest.
- No follower or following counts on any profile, yours or a friend's (copy lint checks this).
- No like counts on profile night cards.
- Badges celebrate what you did ("Night owl"). They never rank you against others ("top 10%", "more than Sam").
- You choose what's on top. Your #1 night leads by default, and you can change the cover and hide people.
- Friend leaderboards don't belong on Lore (cut Dec 12).

### Map / Tonight / explore
- **Evoke:** anticipation. **Avoid:** pressure and creepiness.
- Never live locations, and never "out right now". A friend's night shows only once it's posted, and only if you can already read it.
- Strangers only as an aggregate glow or unnamed routes. Each rule is a row in `algo_params`, so it can be raised:
  - Heat needs **≥ 3 different people** per place or cell, from public nights on public accounts, each night at least 3 h old.
  - Crowd routes need **≥ 3 people** and are shown **the next day** at the earliest (Weekend and Month only, never Now).
  - A route's **first and last stops are dropped unless ≥ 5 people** did them.
  - Counts are bucketed (3+, 10+, 20+), with no names and no faces.
- No homes or private places, ever.
- Copy invites. It's "an idea" or "Try this night", never "don't miss out", "last chance" or "everyone's going".

### Who was there / shared night
- **Evoke:** togetherness. **Avoid:** exclusion and awkwardness.
- Untagging is silent. Nobody sees "X removed you", and nothing tells someone they lost access to a night.
- Nobody is told they weren't tagged, or who else was.
- When someone removes another person's photo, line or stop, that person isn't told ("Sam isn't told").
- On a shared night, another person's rank shows only when it flatters the night (their top 5). Otherwise it just says "Ranked" (#228).
- Ask people to add their side ("You were there. Add yours"); never say "yours is missing".

### Activity / notifications
- **Evoke:** being seen. **Avoid:** guilt and nagging.
- **At most 1 push a day.** Ben's pick is the one morning prompt, "Out last night?". It's set only when the app was open during a night out and fires at 11:00 (13:00 after a late one). It's cancelled once that night is logged and never repeats for the same night (already true). Everything else (likes, comments, tags, friends' nights, shared-night adds) goes to Activity or rolls into that one daily push.
- Never "you haven't logged in X days", never a count of days away, and no "we miss you".
- One-tap mute on every kind of push, from the notification itself and from Settings.
- Nudges between friends are opt-in to send, sent once, private ("Nobody else sees who was nudged") and mutable.

### Streak
- **Evoke:** gentle momentum. **Avoid:** shame.
- Weeks, not days: nobody goes out every night (already true).
- Shown only on the reveal, and only from 2 weeks in a row ("3-week streak · A night logged every week").
- A miss resets silently. There's no "streak lost", no "your streak is safe", no countdown and no "keep it alive".
- No streak pushes, and no streak on the profile, the feed or a share card.

### Data and permissions
- **Evoke:** trust ("it only asks for what helps me"). **Avoid:** feeling mined.
- Ask for the minimum, with as few checkpoints as possible between install and the feed. Every screen and every permission before the feed counts.
- Ask for every permission (contacts, photos, location, notifications) in context, at the moment it helps, with one line saying why. Never ask for several at once, and never at sign-up.
  - Contacts: in Find Friends or Who was there.
  - Photos: when adding photos. The picker needs no permission.
  - Location: once a night is logged, to offer next time's morning draft.
  - Notifications: from the feed card (already true).
- Don't ask for what Lore can get another way. Age comes from Apple's Declared Age Range: a one-tap system sheet, with no birthday typed, stored only as an age band.
- No age-based recommendation weighting. Suggestions use behavior signals only: who you go out with, where you go, what you rank.
- No hidden data collection, and no inferring sensitive traits (health, religion, sexuality, politics, finances) from nights or places.

## Review checklist

Run these on any new screen, card, push or line of copy before it ships:

1. **Would this make someone who stayed in feel bad?** If so, cut it or reword it.
2. **Does it compare a person to anyone but their own past self?** Only own-night ranks, no follower or like counts, and no "more than Sam".
3. **Does it show anything live or near-live** (where someone is, "right now", "out tonight") or a stranger below the thresholds?
4. **Does this ask for anything we don't strictly need right now?** That includes a permission outside its moment, a field that could be optional, or an empty field that looks like a failure.
5. **Does it tell someone what they missed, lost, weren't part of, or were removed from?**
6. **Is there pressure** (urgency, scarcity, countdowns, guilt) where an invitation would do?
7. **Is it the push of the day?** If not, it belongs in Activity.

## Signals to watch after launch

- **Churn right after a streak reset:** users who stop logging within 2 weeks of a streak ending, compared with users who never had one.
- **Untag and mute rates:** untags per tag, and mutes per push kind. A rising rate means a feature feels intrusive.
- **Drop-off after a low reveal:** whether the next log comes later (or never) after a night ranked in someone's bottom third.
- **Push opt-outs** in the first week, and opens per push kind.
- **Log abandonment:** opened + but no reveal, and median time to reveal (target under 60 s).
- **Skip and Too tough rates** per face-off. A high rate means ranking feels like work.
- **Sign-up funnel:** drop-off at each checkpoint before the feed, and the grant rate per permission ask, by where it was asked.
