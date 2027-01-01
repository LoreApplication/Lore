# Who can see what

The rules as the migrations leave them, and as the app says them. `supabase/tests/who_can_see_what.sql` checks this table against the database; the words are in `WhoCanSee.swift` (LoreCore). Change one, change all three.

| | Who sees it |
|---|---|
| A night: its stops, photos, rank and score, reactions, comments | Its owner, their followers, and the people on it. On a private account, someone on it only if they follow its owner. |
| Who was there | The same people, by name, even someone whose own account is private. |
| Takes | The owner and the people on the night. Fine and Meh only show to whoever said it. |
| A night set to Only me | Its owner. Nobody else sees any of it, not even that they are on it. |
| A stop at someone's place | Everyone above sees "A private place". Its name and spot only show to people who were at that stop. |
| A night's link, and the App Clip | Anyone holding it, signed in or not: name, date, cover photo, stops with their map spots, and first names. Private accounts aren't named. Never an Only me night. A private account's own link works too. A link already sent keeps the text it carries. |
| Explore's popular spots | Counts only, never a name. Only shared nights on accounts anyone can follow, with Anonymous trends on. |
| Your profile | Anyone on Lore: name, username, photo, bio, taste tags, whether the account is private, and the badges of an account anyone can follow. |

Never across a block, either way.

- **Following.** A new account is one anyone on Lore can follow. Sign-up says so under the first night it offers ("People who follow you will see it. Change"); Change turns on Private account, and it says "Only people you approve will see it." once that's saved. With Private account on, people ask first; whoever already follows stays. That goes for someone who signs up with the owner's invite code too (`redeem_invite`).
- **Being added.** The server lets anyone add any account to a night of their own; the app offers people you follow, have been out with, or have in your contacts. Nobody can add themselves.
- **Being told.** The next time the app opens it shows the night, and Activity has a row, but only for a night you can open. A tag push comes when you can open the night, whether or not you follow whoever added you. The push leaves the night title off unless you follow the night's creator. If someone whose account is private adds you and you don't follow them, Activity says who added you and lets you leave, without the night's name, places or date.
- **Taking yourself off.** `leave_night`: from the night, or from that list. Their followers stop seeing you there at once, and the owner can't put you back.

In the app: a line under your own night, on Edit night and on the log ("Your followers and Ava can see this"); a line on a friend's night you're on; and Settings > Privacy > Who can see what, where every control is.
