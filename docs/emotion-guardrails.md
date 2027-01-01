# Emotion guardrails

Every Lore feature should make people feel the right thing and never the wrong one. This page says what each feature should feel like, what it must never feel like, and the rules that make sure of it. Every UI and copy change follows it (see AGENTS.md).

**The loop:** nostalgia for the nights that happened, plus anticipation of the next one. Anything that turns a night out into homework, a grade, a contest or a fear of missing out breaks the loop.

**Lore is honest about its data.** Lore may collect the data that makes it work and grow, and whatever it collects, the privacy policy and the App Store privacy labels say so accurately before it ships (see "Data and permissions"). Ben's call, Dec 14.

**How it's enforced**
1. **This doc**, pointed to from AGENTS.md, for every agent and every PR that changes UI or copy.
2. **Copy lint** (`Packages/LoreCore/Tests/LoreCoreTests/CopyLintTests.swift`, runs in CI). It fails on banned guilt and pressure phrases in any app string, push template or Localizable file, and on a follower count in a profile view. A justified exception goes in its allowlist with a reason.
3. **Screenshot audits** check every screen against the rules and the checklist below. The latest is [emotion-audit-dec13.md](emotion-audit-dec13.md).

## Per feature

### Logging
- **Evoke:** proud and quick. **Avoid:** homework.
- Only one stop, a name the person types, and the gut take are required. The date, times, star, photos and who was there stay optional. A blank name leaves Rank / Save off; there is no auto-title.
- A basic night (one stop, gut take, a couple of face-offs) takes under 60 s from + to the reveal.
- There are no red "incomplete" states, no required-field errors and no progress meters on the form. A disabled button is enough.
- Nothing is lost. The draft autosaves, and the X asks before discarding a night (already true).
- What Lore fills in belongs to its date (Dec 27 2026, `LogDateChange` in LoreCore): change the date and it leaves; what the person added or changed stays. Every stop has an x with a brief Undo.
- "Who was there?" is on the night's own page and stays optional; the page after ranking doesn't ask again. A night that opens straight on ranking (the morning's draft, a past night) never had that page: there it's a row after ranking, and with nobody on the night, or someone from your plan still to confirm, the first Done opens it, once; Done there ends the log.

### Ranking
- **Evoke:** playful, and the delight of a "New #1". **Avoid:** tedium and judgment.
- Tap caps (`LogRankCaps` in LoreCore): at most **6 taps per stop** (a gut take plus up to five face-offs against your history; usually two or three) and **16 for the whole log** (tonight's showdowns count toward it). The night's own placement is never capped. Every answer counts, Skip and Too tough included; Undo doesn't. Past a cap, place by estimate ("~#3") and say it sharpens as you log.
- **Too tough** and **Skip** are always on screen during a face-off.
- You only ever compare your own nights and spots. Nobody else's scores or ranks show while you rank.
- Scores stay hidden until you've ranked 10 nights (`minRankedBeforeScores`). Until then it's order plus Loved / Fine / Meh (already true).

### Reveal
- **Evoke:** pride and identity ("this is my kind of night"). **Avoid:** feeling graded.
- One page after ranking, and it waits for you (Noah, Dec 29 2026): the night over its photo or its sky, "#2 of all your nights", each place with its rank ("#1 Employees Only, in your bars"), then Share this night and Done. Between places, each one shows where it landed ("#3 of 24", between the places above and below it) for about 1.6 seconds, with nothing to tap (Noah and Ben, Dec 30 2026); a tap moves on at once, and VoiceOver waits. The last in its list shows its rank without the "of".
- The rank is against your own nights ("#2 of all your nights"). Friend and city ranks live on the leaderboard and profile, not here.
- Low nights get warm copy. Lead with the night, not the rank. "#14 of your 14 nights" or "your worst night" never shows. A Meh night is still a story.
- A #1 is in pink, and there is no confetti. Nothing on the reveal says how far you fell. A place alone in its list is "first in your bars", and a guess says so ("~#12").

### Feed
- **Evoke:** warm belonging. **Avoid:** envy and FOMO.
- Reactions are stars, never a count (Noah and Ben, Dec 29 2026, replacing the words from Dec 19): a shooting star, the North Star, a ringed planet, an eclipse or a supernova. Each person's joins the constellation in the night's sky, the names under the night say who reacted ("You, Jo and Mia reacted", then "and others"), and a tap on a star says whose it is. The stars have no visible names; VoiceOver says plain ones. They glow and blink slowly, and hold still with Reduce Motion or Low Power Mode. Naming who is always fine.
- The rank chip on a friend's night shows their place only inside their top 10 ("#4 · 8.9"; Noah, Dec 19 2026). Outside it, the card shows the score alone, so a friend's place only ever flatters the night. The same rule as a shared night (`FriendRank.showMax`).
- No "everyone's out but you", no "your friends went out without you", and no count of friends who went out paired with a question about you.
- **Comments are a conversation** (Noah, Jan 1 2027; `CommentThread` in LoreCore): faces and bubbles, yours on the right, the night at the top. Yours shows as you send it, and one that doesn't send stays until you send or delete it. Report and Block stay in plain sight beside someone else's comment. Nothing asks anyone to comment.
- Only posted nights show, never live activity. A night appears once its owner posts it.
- Trend and hot-place hints name places and neighborhoods, never people, and never an exact stranger count below the thresholds in "Map / Tonight / explore".
- **"Out last night?"** (Noah, Dec 24 2026; `LogNightCard` in LoreCore): one card at the top while last night isn't logged, 7 AM to 5 PM, with "Add a night" and an X. The X is an answer ("not a night out"): nothing asks about that night again. It never shows beside another card that asks, about a night a friend already built with you on it, or on New Year's Eve's morning, and no push comes from it. With no nights yet it's an invitation instead ("Been out lately?"), at any hour, unless the guide or the first night's outline already says so; closed, it rests 3 days.
- **"+" always opens the log** (same day), with nothing before it. No full screen asks whether you went out: the morning's cover only comes up with a night that's drafted, or one that's logged.
- **One extra at a time** (Noah and Ben, Dec 28 2026; `FeedExtras` in LoreCore, over Noah's Dec 23 "we need to have trending nights and friend recommendations mixed in the feed"). Following fewer than 3 people, the only extra is people you might know, and "On this day" is never a second extra in the first five nights (Dec 30). Friends' nights first: the one extra comes after the 2nd night, or below what you've already read, and at the end of a shorter feed. It never changes while the feed is open: the next one comes the next time you open Lore, pull to refresh, or come back to the top after half an hour. Put away with its X, its spot stays empty until then. The one shown longest ago is next; on a tie, in this order. One you never scrolled to keeps its turn.
  - **Setup tips**: the guide asking who you go out with or about a plan, or the feed's first-open tip. At the top, where the guide always is.
  - **"People you might know"**: who and why, Follow, and an X that puts it away for a week on this phone. Never someone you follow or blocked.
  - **"Popular with your friends"**: the friend's night of the last 7 days with the most reactions and comments (at least 3, and two of your friends reacted) comes up to the spot. Never your own, never a count.
  - **"Trending in the West Village"**: a crowd route under the Map rules below, places only. A stranger's night, name or photo is never in the feed.
  - **The day's row**: your night as a card early in the week, another saved place to start from later on.
  - **"Lore picks in your neighborhoods"**: never called trending.
  - Not extras, so never held back: the week's recap, the idea at the top from Thursday to Sunday, "Out last night?" and the guide's other questions about real nights, New Year's, offline and error lines, a night waiting to send, the first night's outline, On this day.
  - Someone new, following nobody, gets one too (people you might know, else a trending night or Lore's picks), under the ways to find friends.

### First steps (the guide and the unlit pieces)
- **Evoke:** company ("it talks back"). **Avoid:** homework, and an empty room.
- One card on the feed asks one thing at a time and moves on with the answer; a no always leads somewhere or ends warmly. It never asks about a night that's logged or was asked about, and nothing twice in a day. A plan, people or found nights turned down rest for 3 days. No push comes from it.
- The first night and person look unlit until they're filled (Explore's neighborhoods light up instead). One breathes at a time, the one the guide is asking about. No checklist, count or progress. Once lit, never dark again.
- The button under the stars on People logs the first night, then finds friends. A star always finds friends.
- It asks in the order a night happens: going out, who with, then a plan. While it (or any card at the top of the feed) asks, Invite and Find friends wait.
- It's gone for good after 3 nights and one person, or after a month (`FirstSteps` in LoreCore).
- Never more than one card above the feed's nights: the first-open tip, the week's recap or idea and Invite are among them (`FeedTopCard`; Noah, Dec 30 2026).

### Sign-up ends on one night (Noah, Dec 30 2026; `SimpleStart` in LoreCore)
- **Evoke:** "that was a good one." **Avoid:** a queue of questions, nights you didn't pick, and any doubt about who sees them.
- Name and account on one page, your photos, one night, how it was, its card, then the feed with that night on top. This replaces the six steps (behind `LaunchFlags.simpleSignUp`). The name font and color are on the profile, where they always were.
- Photos are asked for only after sign-up's "Start with a night you've had" page. Its one button is Continue, and it says no is fine: a no goes on without photos. One reason, strictly true: "Lore looks at when and where your photos were taken. They stay on your phone unless you add them."
- One night at a time, the best first: most places, then most photos, then most recent. Three at most, then it asks about last night. Only the photos on the card go up. A place can be changed with a tap, and a guess has its "?".
- "People who follow you will see it. Change" is the one line about privacy, on the page where it matters. "Only people you approve will see it." counts only once the server says so. Until then it says anyone may still be able to follow, and Lore keeps trying (`FollowRuleSaver`).
- One tap for the whole night ("Loved it", "Good", "Meh"), and nothing to compare it with.
- No photo night: "Did you go out last night?" Yes is one place and the same ending. No is an answer, so nothing asks about that night again, and it leads to finding friends.
- The nights not added wait on the profile ("2 nights are waiting", or "Past nights in your photos" when nothing was looked at). No badge and no push. Its x puts it away for good.
- **The friend's night first** (Noah and Ben, Dec 28 2026): someone a friend's night brought sees it as soon as their account exists, and nothing more is asked after it (`NightFirst`). A night that can't be shown gets one line and the usual start, never a spinner or an empty page.

### First-open tips
- **Evoke:** "I know what this is." **Avoid:** a tutorial, and any doubt about who sees what.
- The first time someone new opens Feed, Explore, Lists, their profile and the log, one small card says what it's for and the one thing to do, in two very short sentences at most (Noah, Dec 27 2026; `FirstTips` in LoreCore). One at a time, once per account on this phone, gone with a tap or on leaving. Never for someone who already had a night logged.
- No steps, counts, arrows or dimmed screens. It waits for anything that's open and for cards about a real night; the feed's guide, "Been out lately?" and Invite wait for it.
- Every line is true of what Lore does: who sees a night matches the privacy policy.
- Nothing made-up is shown as if it were someone's page. Sign-up ends on the feed, with your own night on top.

### Profile
- **Evoke:** self-expression. **Avoid:** a popularity contest.
- No follower or following counts on any profile, yours or a friend's (copy lint checks this).
- **A photo of you** (Noah, Dec 29 2026; `OwnFace` in LoreCore). Sign-up has your face beside your name, optional, with no Skip and no second ask. Without one, your own letter has a small plus where a tap on it does nothing else: your profile and a night's page. Only you see the plus. No push, no badge, no pop-up, and nothing until your profile has loaded.
- **Followers** (Noah, Dec 24 2026; `FollowersCopy`): beside Following on your own profile, as names, never a number. Remove is quiet, asks once and says what happens; the person isn't told.
- Like counts on profile night cards: Ben hasn't decided yet (Dec 14), so they stay as they are on main for now.
- Badges celebrate what you did ("Night owl"). They don't compare you with a named friend ("more than Sam").
- The **friend leaderboard** stays (Ben, Dec 14). It also shows a Beli-style "Top x% in NYC" rank. Keep both warm: lead with what you did, never say how far behind anyone is, and leave out people with nothing to show yet.
- Streaks show on the profile, the reveal, the weekly recap (its sheet and share image) and Year in Review (Ben, Dec 17 2026, replacing the Dec 14 profile-only rule). Never on the feed. See Streak below.
- **Someone else's profile** (Noah, Dec 24 2026; `FriendProfile` in LoreCore). A tap on a person you have nights with opens a small sheet with those nights first; pulled up, or with "View full profile", it's their whole profile, shaped like yours. No nights together, large text or VoiceOver: the whole profile straight away. Their people open on the web, as yours do; the small List button lists everyone the server lets you see (large text and VoiceOver open on the list). What isn't known isn't shown.
- You choose what's on top. Your #1 night leads by default, and you can change the cover and hide people.

### Map / Tonight / explore
- **Evoke:** anticipation. **Avoid:** pressure and creepiness.
- Never live locations, and never "out right now". A friend's night shows only once it's posted, and only if you can already read it.
- Explore is where your friends have been going, and somewhere to go yourself (Noah, Dec 23 2026: "now there's not enough to do"). Friends' nights come first, with whose they were and when. The row leads with the latest (`ExploreLatest`). Its title always agrees with the time control: the time you picked ("last night"), or "latest from friends" on all time, where each card has its own date. One small time control at the top (Noah, Dec 24) filters the map and the sheet together; it opens on all time. A time with nothing in it opens up to one that has something, and the sheet says so plainly (`ExploreTimeFilter`). There are no time tabs, and no title says "tonight" over nights that aren't. The closest people's nights lead (`ExploreLead`). What you opened stays on your phone.
- Then the places friends have been (`ExploreFriendPlace`): "Sam and Ava have been", never a number, never when, and never that anyone is there.
- Then what's popular around here, places to try and your own nights (`ExploreSection`). A section with nothing in it isn't shown, and nothing says there isn't enough. With no friend's night, one line says how to see them here, with one button, Find friends.
- Suggested nights ("A pick · suggested", `ExplorePicks`) and spots never say or imply anyone went, never have a face or a score, and never light the map.
- More people on a night make its line a little brighter, and more nights in a neighborhood its glow, in a few fixed steps with a cap (`ExploreLine`, `ExploreGlow`). Never written as a number, and never against the busiest.
- "Try this night" on an open night makes it a plan of yours: its places in order, never whose night it was, and never someone's place.
- Strangers only as an aggregate glow or unnamed routes. Each rule is a row in `algo_params`, so it can be raised:
  - Heat needs **≥ 3 different people** per place or cell, from public nights on public accounts, each night at least 3 h old.
  - Crowd routes need **≥ 3 people** and are shown **the next day** at the earliest (Weekend and Month only, never Now).
  - A route's **first and last stops are dropped unless ≥ 5 people** did them.
  - Counts are bucketed (3+, 10+, 20+), with no names and no faces.
- **"Loved this week in the West Village"** (1.1; `CityPulse` in LoreCore, `city_pulse`): up to 3 names, last under "Popular around here", for the neighborhood Explore is about. A place needs 5 other people who loved it, on 2 dates, a day old, and 20 people and 40 nights around there that week. Short of that there's no row and nothing says so. "Loved", never "most loved": the order is in buckets. No counts, no pictures.
- **A venue's page** (1.1; `VenuePage` in LoreCore, docs/venue-pilot.md): the place page of a bar that signed Lore's form. Its own logo, photos, hours and links, marked as from the venue, and up to 3 places it goes well with under the route rules above. No guest's photo, no count, no badge, and no mark on Explore's map. Nights there stay yours and your friends'.
- No homes or private places, ever.
- Copy invites. It's "an idea" or "Try this night", never "don't miss out", "last chance" or "everyone's going".

### The week's rhythm
- **Evoke:** anticipation midweek, nostalgia on Monday. **Avoid:** pressure, homework and FOMO.
- On the feed, what leads changes by local weekday, switching at 5 AM (Mon to Wed: last week's recap; Thu and Fri: your saved places; Sat and Sun: tonight). The layout never moves.
- No new push. The day's one push stays the morning prompt (see Activity / notifications), and nothing in the week's rhythm schedules one (`WeekRhythmTests` checks the sources).
- Friends appear only through nights they posted and you can already read. The crowd is places and neighbourhoods only, under the Map rules above, with at most one quiet bucket ("10+") on the trending neighbourhood and no numbers on ideas.
- **One recap a week** (Noah and Ben, Dec 28 2026): last Monday to Sunday, on the feed from Monday 7 AM to Wednesday, until its X. Your nights and your friends' with their photos; "See your recap" opens your own numbers and Share. There is no second one on the Nights tab, and no push.
- Monday's recap names a rank only when it flatters the night (#5 or better). With nothing logged, it offers one warm row ("Out last week? Add it"), never a count paired with a question about you.
- "Send the plan": only friends you send it to (and follow) can join, and a join only suggests them on "Who was there?" (pre-picked while you follow them). You confirm who came. Nobody can add themselves to your night, and leaving or being taken off a plan is silent. "Your plans" on Explore (open plans only) is where you take someone off, cancel a plan or leave one. It names who joined and never counts who hasn't.
- **Nights people can join** (Noah, Dec 28 2026, for 1.1: "you can create your own night for people to join, like in a couple days"; `PlanInvite` in LoreCore). **Evoke:** a night to look forward to. **Avoid:** a guest list, a head count, being chased.
  - One row on Explore, "Plan a night". No tab, no push, no reminder. A plan is never listed or found: the link is the only way in, and whoever has it can say yes.
  - The stops are stars, and each yes lights another. Who's in is names and faces, "and others" past three, never a number. Nobody is told who hasn't answered. "Can't make it" just closes the invite; leaving and being taken off are silent.
  - Saying yes is never being on the night. The morning after, the owner's log opens filled in from the plan, and nobody is on it until they save. Only people they follow are pre-picked on "Who was there?"; anyone else who said yes (a link can be passed on) is a face to tap.
  - On the night the route says "now" and "next" by the plan's own times. It never knows or says where anyone is.
  - A place can host one. The invite always says so, nobody sees the names but friends, and the place only ever gets a total, from 10 people on. No tickets, payment or drink deals.
- The feed never ends on a dead end: it finishes with "You're all caught up" and a way into Explore.
- **Nights you've seen come back** (Noah, Dec 23 2026, replacing "an older night you've seen leaves the feed": a new account with a friend or two ran out too fast, and it's nice to go through people's nights again). `SeenAgain` in LoreCore:
  - Everything new comes first, exactly as before. Then the label "nights you've seen", so a repeat is never passed off as new.
  - Each night shows at most once in the feed, 40 of these at most a day, then the usual end. Your own nights join only to bring a small feed up to 6.
  - The mix is new each day and stays put all day, on a refresh too. It favors a night with something new, one you were on, one from this week last year, friends you go out with and nights with photos, and rests nights you saw this week. It never reads a score, a rank or a like total, and never says why a night is lower.
  - A night with something new says so once, quietly and without a number ("new comment since you saw it"). No push, no badge, and nothing about how often you've looked.
  - What you've seen stays on your phone. Nobody is told you looked again.

### Who was there / shared night
- **Evoke:** togetherness. **Avoid:** exclusion and awkwardness.
- Every night of yours keeps one quiet row (Dec 23): "Who was there?" with nobody on it, "Anyone else?" once someone is. No badge, no count, no reminder.
- It opens with faces to tap: who you usually go out with, friends whose own logged night overlaps, then contacts on Lore. Lore asks for contacts with a single row, and only when access is missing and fewer than three people show. Never a pop-up. Blocked people never show.
- **Faces in the photos** (Ben, Dec 30 2026; `FacesAsk` in LoreCore): with nobody on the night and at least two faces in its photos, the same question says "Looks like you were out with people. Who were they?", wherever it was already asked: the night's page, the row and the one ask after ranking, and Edit night when photos are added later (its row, and the screen that opens). It never adds an ask, nothing waits for it, and once opened it's "Who was there?" again. Lore only counts faces, on the phone, and keeps nothing: it never says or guesses who, picks nobody, and doesn't look at an Only me night.
- Untagging is silent. Nobody sees "X removed you", and nothing tells someone they lost access to a night.
- Nobody is told they weren't tagged, or who else was.
- When someone removes another person's photo, line or stop, that person isn't told ("Sam isn't told").
- On a shared night, another person's rank shows only when it flatters the night (their top 10; it was their top 5 until Dec 19 2026). Otherwise it just says "Ranked" (#228). The feed's rank chip and "Our NYE, ranked" follow the same rule.
- The same for takes (`NightTakes`, Dec 23): people on the night see that someone Loved it; a Fine or a Meh only says they added their side, and the word stays with them.
- The morning after, when a friend already built last night with you on it, the day's one morning prompt opens theirs. Nothing asks you to build a second one. The same on January 1, where Lore otherwise opens on New Year's Eve; the feed's card stays for your own.
- **Your photos on a friend's night** (Noah, Dec 29 2026; `NightAddPhotos` in LoreCore). Tagged on it, you can add yours from its page: "Add yours" by the photos, or just under the takes after you give yours, never both and never a pop-up. When Lore can already read your library it shows the ones from that night's hours; it never asks for access here, and nothing leaves the phone until you tap Add. They're on the night in your name: never its cover, its owner's picks or their share card. You can delete yours, and the night's owner can take a friend's photo off their own night; the friend isn't told.
- **Adding your side begins with your photos** (Noah, Dec 29 2026; `SidePhotosPage`). Whichever button started it, the first page is "Your photos from this night": the ones on the phone are there already and all picked, a tap leaves one out, and the button says what it does ("Add 6 photos and rank"). Found and picked for you, never uploaded without that tap. With no access yet it says what it's for, once, beside choosing them yourself and Skip; a no is never asked again or sent to Settings. Two seconds of looking at most, then ranking is open. Yours are kept once, on the friend's night, and show on your copy as yours.
- A friend's night has one button, "I was there" (Noah, Dec 29 2026). Tagged on it: your photos, then ranking, or your stops onto the night you already have that date. Not tagged: its owner is asked, and the button is only there when they can be. Ranked already: "Compare your ranks". "Side" is the word for what you add, not "take"; never say "yours is missing".
- "Who was there?" is on the night's own page, before ranking, and nobody is on the night until it's ranked. An Only me night doesn't ask. After ranking, one quiet row offers to send the night to anyone on it who isn't on Lore; nothing asks a second time.
- The invite loop (Noah, Dec 19): people you tagged claim their spot at once. Anyone else who opened your share link can only "Ask Noah to add you", once per night. Nothing about them shows on the night, in anyone's takes or on the People web until you tap Add. You get one quiet Activity row (no push); Ignore is silent and the asker is never told; asks expire after 7 days. No counts of who's waiting ("everyone's waiting" is in copy lint).
- The invite inbox on Activity (Noah, Dec 20; `InviteInbox` in LoreCore): the people you tagged who aren't on Lore yet and have no invite out, as names with Invite for one person at a time (no invite for the whole list). It reads `own_people`, the People tab's own list, and sends the same text the People tab sends. No count and no "waiting", nothing is sent unless you tap, no push, and the section is gone when there's nobody to invite.
- **Activity's own rows** (Noah, Dec 23 2026; `ActivityPrompts` in LoreCore): a close friend added a night; "Were you there?" when it's plausible; a friend's take on your night; a year ago tonight; you're up to more nights with someone ("You're up to 5 nights with Sam"); friends went somewhere you saved; "Anyone else?" on a night of yours with nobody on it. They sit in the inbox's list, never as a push, and never light the bell's dot. At most 6 at once, and none in a quiet week. An answer is remembered and nobody is told a "Not me". "Anyone else?" asks once a night, a day at most. Private nights and someone's place are never used. "Went to" is only said of nights friends posted, never that a place is busy.
- "I was there" on a friend's night asks its owner, in the same quiet row as a share link's ask, and only when the owner follows you or has tagged you before (`20261223140000_ask_on_friends_night.sql`). People already tagged add their side at once.
- The App Clip (docs/app-clip.md) lists only the names the owner tagged who aren't on Lore yet, by first name, to someone holding the owner's own link (Noah's design, Dec 19). Anyone else asks, and nothing about them shows until the owner adds them. "Asked Noah." reads the same whatever the owner does, so an Ignore is never told. "Get the full app" shows once, after the take, never mid-task.

- **The night's favorite** (`NightFavorite`): one line over the night's map, "Everyone's favorite: Smalls", "The night's favorite: Smalls" or "Split between Dante and Smalls". Only people on the night see it. Nobody is asked for it: it's each person's one starred stop, else the favorite on their take, and only from what the person looking can already read. It needs two people. "Everyone's" is only said when everyone on the night picked it. Never who picked what, who didn't, or a score.
- **The night draws itself** (`NightReplay`): the first time a night's map is on screen, its route draws once, stop by stop, in 2 to 3 seconds. Any touch ends it. The small arrow plays it again. With Reduce Motion the route is simply there. Which nights have played stays on this phone.

### Hall of Fame
- **Evoke:** pride, and an honour ("this one made it"). **Avoid:** a sticker, a chore or a tally.
- The one special mark in Lore (Dec 19 2026; "core memory" in the mockups). You put your own night in after the rank reveal, or from the night's •••. It's asked once, on the reveal, as one quiet card: no pulse, nothing to dismiss, and nothing ever reminds you later.
- Rare: at most 5 nights a year by the night's own date (`HallOfFame.perYearLimit`, and `hall_of_fame_per_year` on the server). A full year says "Your 2026 Hall of Fame is full" and offers a swap. Never a count of how many are left.
- The orb is drawn, not stuck on: no outline, no tilt. Reduce Motion holds its glow still.
- It shows on the night page, and as a Hall of Fame shelf on the profile (no count, no empty state). The share card has no Hall of Fame mark, rank or count of your nights; "Send to Ben and Jake" sends that same card, and its message says "In my Hall of Fame". Friends see it only where they can already see the night, and see "Ben and Jake put this in their Hall of Fame" only for the people whose own side of the night (their own copy) is in theirs. Nobody can mark a night they weren't on.
- "Send to Ben and Jake" opens the iOS share sheet with the card. Lore sends nothing itself.
- **The everyday share card** (Noah asked on Dec 23 2026 for it to show the best parts of the night page; `StoryCardContent`): the night's sky, its name, day and neighborhood, who was there by first name, the stops and up to two more photos. The night's score is on it only when night scores are unlocked and the night is one you Loved, so nobody posts a low number by accident; any other night has no score and nothing says one is missing. The moon is only drawn where the night's date and a stop's real place say it was up. Someone's place is left out: its name, its neighborhood, its photos among the small prints, and any gap in the count. The big photo is always the one you pick.
- **The Jan 1 pack** (`JanFirstPack`): part of Year in Review (Ben, Dec 28 2026, replacing "its own moment, never the opener of Year in Review"), and matte paper, never foil. It holds only the nights you marked that year, with no count. All January it's at the top of its year there ("Your 2026 pack"), and nowhere else: the Hall of Fame shelf no longer has a row for it. Year in Review opens on that year while it's there, the profile's card says it's inside, and that card shows even for someone with too few nights for Year in Review. It still opens by itself once a year on Jan 1, only with at least one marked night (none, and nothing shows). It's only ever on your own Year in Review. The New Year's Eve group pack (`NewYearsPack`) is another thing, with its own card. Reduce Motion cross-fades it; nothing flies or tears.
- **"On this day"** (`OnThisDay`): shows in the feed only. Its lock-screen note ("A year ago tonight") is off: a push goes out only when there's something to do, plus "followed you". The app takes out any note already set. The memory page stays, and a note already delivered still opens it.

### Activity / notifications
- **Evoke:** being seen. **Avoid:** guilt and nagging.
- **At most 1 push a day.** Ben's pick is the one morning prompt, "Out last night?". It's set only when the app was open during a night out (or when Always location saw a night out) and fires at 11:00 (13:00 after a late one). It's cancelled once that night is logged and never repeats for the same night (already true). Everything else (likes, comments, tags, friends' nights, shared-night adds) goes to Activity or rolls into that one daily push.
- **Evening photo nudge** (Noah and Ben, Dec 2026: "the evening photo nudge is the day's one push"). On a night you're likely out (a calendar plan at a place, one of your usual nights, or with Always location you've settled in somewhere after 9 PM), one local notification between 7 PM and midnight points you to your phone's Camera; Lore pulls the photos in the morning after through the morning draft. How it fits the one-push rule (`OnePushADay` in LoreCore):
  - It counts as that day's one push: it isn't set on a calendar day another Lore notification went off or is set to (this morning's "Out last night?", or a friend's push still in Notification Center), and one already set steps aside when a push from the server arrives while Lore is open.
  - One a night, and the night's only push: after a nudged night, the next morning's "Out last night?" doesn't fire. Opening Lore the morning after still brings the night's draft. So no calendar day ever gets two pushes from Lore, and no night gets two either.
  - New Year's Eve gets both (Noah, Dec 30, 2026): the photo nudge that evening, and "Out last night?" on January 1, set ahead of time (`NewYearsReminder`).
  - It never names a place ("Out somewhere good?", never the venue), never mentions other people, streaks or missing out, and never comes after midnight.
  - One-tap mute: "Turn off photo nudges" on the notification itself, and Settings → Privacy and notifications → Photo nudges.
  - Known gap: a friend's or tag push the server sends after the nudge is set, while Lore is closed, can't move the nudge; the server-side daily cap (the `push_log` cap) closes it.
- Never "you haven't logged in X days", never a count of days away, and no "we miss you".
- One-tap mute on every kind of push, from the notification itself and from Settings.
- Nudges between friends are opt-in to send, sent once, private ("Nobody else sees who was nudged") and mutable.

### New Year's (Noah, Dec 23 2026)
- **Evoke:** a night worth keeping. **Avoid:** party clichés and pressure.
- **The look** (`NewYearsLook`): December 31 and January 1 only, from the date alone, with no switch to leave on. Gold and pastel star trails, a warmer wordmark and sun, and the date line names the day. At midnight the trails draw on once. Text over it reads at least as well as on any other day (`NewYearsLookTests`). Reduce Motion and Low Power Mode get it still. No emoji, confetti or "Happy New Year!!".
- **The card**: January 1 to 7, until that night is logged or the card is closed, which ends it for good. On January 1 it's the morning's one prompt; from January 2 the morning draft has its mornings back.
- **Opening on the night**: on January 1 from 7 AM Lore opens once on New Year's Eve, ready to build. Never over a friend's night, and the X always works. Sign-up doesn't end there: it asks "Did you go out last night?" itself, and a no closes the card too. No new push.

### Home Screen widget (Dec 28 2026; `WidgetContent` in LoreCore)
- **Evoke:** a smile at a night you had. **Avoid:** a nag, and anything private on show.
- One night you Loved over its own sky, the next one each day at 5 AM. The name, the date and the stops as a constellation: no score, rank, count, streak or "add a night".
- A plan you sent or joined takes its place the day before and the day of, and never says who's coming. Its stars are open rings: nobody has been yet.
- Anyone who sees the phone sees it. Never an Only me night, never someone's place or a night named after one, never another person's name.
- Signed out, or nothing to show: a quiet sky and "Your best nights will show here."

### Streak
- **Evoke:** gentle momentum. **Avoid:** shame.
- Weeks, not days: nobody goes out every night (already true).
- Where it shows (Ben, Dec 17 2026: "I want streaks on the weekly recap and yearly review"; this replaces the Dec 14 profile-only rule):
  - the **profile** (Weeks in a row, Longest weekly streak);
  - the **reveal** after you log a night;
  - the **weekly recap**: the sheet the feed's recap opens and its share image, as an "N-week streak" line from 2 weeks on (none below 2);
  - **Year in Review**: the Longest weekly streak tile.
- Only nights out count, on the reveal and the weekly recap alike. There is no "Stayed in" (Noah, Dec 19 2026: Lore is about nights out), so a week without a night out ends the streak, silently.
- The flame warms with the streak: grey, gold from 2 weeks, orange from 4, coral from 8, magenta from 12, white-hot from 26 (Ben, Dec 22 2026; `StreakHeatTier`). It's color and a soft glow only. No copy names a tier or says what the next one takes, and a shorter streak simply shows its own color.
- A miss resets silently. There's no "streak lost", no "your streak is safe", no countdown and no "keep it alive".
- No streak pushes, and no streak on the feed. The weekly recap's share image is the only share card with a streak.

### Year in review
- **Evoke:** nostalgia, and thanks for your people. **Avoid:** a ranking of friends.
- **"You and your people"** (`FriendAwards`): up to three true lines, "Most loyal bar: Smalls, 6 nights with Sam", "Latest stop: 3:40 AM, Employees Only with Ava", "Best night: WV Holiday Bar Crawl, with Sam and Ava". Only your own nights, and only friends you follow who are tagged on them. A line with too little behind it isn't there, and nothing says so. Friends are never compared, and nothing says who you saw less.
- It says "Latest stop", never when a night ended: a stop's time is when you got there. Someone's place is never named.
- The shared picture leaves out Only me nights, and any line that is only true because of one.
- In January the year that ended has your Jan 1 pack at its top (see Hall of Fame).

### Data and permissions
- **Evoke:** trust ("it's clear what Lore knows"). **Avoid:** surprises about what is collected.
- Lore may collect as much as it needs to make the product better (Ben, Dec 14). Keep the checkpoints between install and the feed few: every screen and every permission before the feed counts.
- **Disclosure must match collection.** Before any PR that collects a new kind of data ships, the privacy policy (`docs/privacy-policy.md` and the live page) and the App Store privacy labels (`docs/app-store.md`) are updated to say so. The PR description flags it as **New data type: <what>** so the policy can be updated. Nothing is collected that those documents don't describe.
- Contacts, location and notifications aren't asked for at sign-up (Noah, Dec 30 2026, replacing the Dec 2026 order). Each is asked once, when it's first useful: **contacts** when finding friends, location **While Using** the first time someone searches for a place, **notifications** the first time Lore is opened on a night out (`NightOutAsk`, a page of its own). **Always** and motion wait for the first night logged from the plus (Noah, Dec 27 2026). Lore says why and what doesn't happen ("Nobody gets a message") in one or two short sentences, with no bullet list, or iOS's own prompt does. No warning and no "are you sure". A line that isn't strictly true is never used to reassure.
  - No is always fine and costs nothing. Finding friends at sign-up matches contacts as hashed numbers only; later checks send the numbers, which aren't kept.
  - Outside onboarding, ask only when a missing permission is what's holding the screen back (Noah, Dec 23 2026). One rule decides (`PermissionNudgeRule` in LoreCore) and one small row asks (`PermissionNudgeRow`): photos or location on a night with no stops to offer, motion when the morning draft isn't sure a stop was a stop, notifications right after adding someone. Contacts have their own place in Find Friends and Who was there.
  - One row at a time, never a pop-up and never on a timer. Closing it quiets every row for a day and that permission for 30 days; the second time is for good. Keeping location at While Using is an answer.
  - One page asks for **Always** location and motion together (`AlwaysLocationPage`), once ever per account, after a saved night's last page: only on While Using when iOS hasn't offered Always yet. It says why, then iOS asks for one after the other. No row asks for Always before the page has. It never follows another ask or moment that day; then it waits for the next night. No button before an iOS prompt says Allow, Enable or Turn on: it says Continue. Its one button goes to iOS's prompts: a page before an iOS prompt never has a way past the prompt (App Review 5.1.1(iv)), so the page says that no is fine instead.
  - Photos: when adding photos. The picker needs no permission.
- Don't ask for what Lore can get another way. Age comes from Apple's Declared Age Range: a one-tap system sheet, with no birthday typed, stored only as an age band.
- No age-based recommendation weighting. Suggestions use behavior signals only: who you go out with, where you go, what you rank.
- Don't infer sensitive traits (health, religion, sexuality, politics, finances) from nights or places.

## Review checklist

Run these on any new screen, card, push or line of copy before it ships:

1. **Would this make someone who stayed in feel bad?** If so, cut it or reword it.
2. **Does it compare a person to anyone but their own past self?** Own-night ranks, the friend leaderboard and the "Top x% in NYC" rank are fine. No follower counts, and no "more than Sam".
3. **Does it show anything live or near-live** (where someone is, "right now", "out tonight") or a stranger below the thresholds?
4. **Does this ask for a permission outside its moment, or an empty field that looks like a failure?** And if it collects a new kind of data, are the privacy policy and App Store labels updated and the PR flagged "New data type"?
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
