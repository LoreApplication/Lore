# Night links

A night link shares one night with anyone, on Lore or not. The public page shows what the link carries. The app opens the night itself.

| | |
|---|---|
| Web link (what gets shared) | `https://loreapplication.github.io/Lore/invite.html?night=<night id>#…` |
| App link (the page's "Open in Lore") | `lore://night/<night id>` |
| Built and read by | `NightLink` in `Packages/LoreCore/Sources/LoreCore/NightLink.swift` |
| App screen | `OpenedNightPage` in `LoreApp/Views/NightView.swift`: your own night's page, the full night for its followers and the people tagged, `NightView`'s public version for anyone else |

The public page and the app must agree on this format. Change both together.

## Format

```
https://loreapplication.github.io/Lore/invite.html?night=<night id>#title=<title>&when=<YYYY-MM-DD>&with=<name>&with=<name>&others=<count>&stop=<stop>&stop=<stop>
```

- `with` is one person with a public account: their first name, or their username if they have no display name (see "Who was there" below).
- `others` is how many more were there: people with private accounts, and anyone past the 8 names. The page shows the two together as one line: "With Ben, Noah and 1 other". With no names it says "With 2 people".

Each stop is `<name>~<HH:MM>~<lat>,<lng>`:

| Piece | |
|---|---|
| name | Required. |
| `HH:MM` | Optional. 24-hour local time. |
| `lat,lng` | Optional. Rounded to 4 decimals (about 11 m). |

- Pieces missing at the end are left off: `Corner%20Bar~21:30`, or just `Corner%20Bar`. Coordinates with no time keep the empty piece: `Pier~~40.5000,-74.0000`.
- Every value is percent-encoded on its own: all but letters, digits, `-`, `.` and `_`. A `~` inside a name is `%7E`, so **split a stop on `~` before decoding it**. The `:` and `,` inside a piece are sent as they are.
- `title`, `when`, `with`, `others` and `stop` are each left out when there is nothing to put in them.
- At most 12 stops and 8 names (names past 8 are added to `others`). Each text is at most 60 characters (Unicode code points).
- The older format, `title` and plain `stop=<name>` values, still works. A stop with no `~` is just its name.
- `&code=<invite code>` may follow the id, before the `#`. The app reads it too.

Example:

```
…/invite.html?night=0de00000-0000-4000-8000-000000000001#title=Dumplings%2C%20then%20dancing&when=2026-12-11&with=Maya&with=Leo&with=dee_k&others=1&stop=Dumpling%20House~19:00~40.7182,-73.9906&stop=Corner%20Bar~21:30
```

## Who was there

Ben's answers on #245 (Dec 15). The same rules hold for the link, the public page and the app's public version (below).

1. **Everyone who was there is listed, the owner included, as just one of the people.** Nobody is labeled as the owner or host: a night is a group thing.
2. **A person with a private account is never named.** They are counted: "With Ben, Noah and 1 other". If the app can't tell whether an account is private, it counts it as private.
3. **A person with a public account is shown by first name**, taken from their display name. Never a last name, email or phone number.
4. **Someone with no display name is shown by their username** instead of being left out. So is someone whose display name isn't safe to show as a first name (a handle with digits, `_` or `@`, `maya.fields`, an email, a phone number, "Last, First").
5. **Blocked people are neither named nor counted, in either direction.** The server hides a tag from you when either of you blocked the other, and the app also drops anyone you've blocked.

People who are tagged on the night, or follow its owner, see the whole night in the app. There everyone is listed by first name or username (the person looking is "You"), private accounts included: those people can already see them.

`NightLink.publicPeople` applies these rules, and `NightLink.withLine` writes the line.

## Privacy rules

1. **Only the id reaches a server.** Browsers don't send what comes after the `#`.
2. **Private nights never get a link.** If the app can't tell whether a night is private, it treats it as private.
3. **Only the owner can share a night from the night screen.**
4. **Who was there follows the rules above.** A private account's name never goes in a link. The app asks `friend_profile` whether each account is private when the owner opens their night, and counts anyone it can't check.
5. **The owner's username comes out of the title.** Lore's own titles start with it: "maya_b's Friday night" is shared as "Friday night".
6. **Private places stay private.** A stop marked as a private place is shared as "A private place", with no name, area or coordinates.
7. **The typed "Who with?" text is not shared.** It can hold anything, including last names.

The app reads the night again when you tap Share link, so a night made private a minute ago, or someone who has just blocked you, is not shared.

A link is a copy. One already sent keeps what it carries if the night later changes, goes private or is deleted.

## Opening a link in the app

- The app uses only the id and loads the night from the server. Text in a link can't put words on the screen.
- **The whole night:** the owner, the owner's followers and people tagged on the night (row level security on `nights`). Stops with areas and the highlight, who was there, and Share link for the owner.
- **The public version (Ben's option B, Dec 15):** anyone else signed in to Lore. The same content as the public page: the title (without the owner's username), the date, the stops in order with their times ("A private place" for a private place), and who was there by the rules above. **No ratings, takes or photos**, no areas, no highlight and no Share link. It has a Follow button for the owner ("Follow Maya", or just "Follow" for a private account). Once the follow goes through, the whole night loads.
- **How it looks (Dec 24):** both versions are laid out like the feed's full night: the date, name and who was there on the night's sky, then the stops on their timeline. The real sky is drawn only on the whole night, over its last stop with a known place (never someone's place). The public version, which isn't told where the night was, and any night with no known date or place, get the same calm stars every time, with no moon. Stops open in Maps only on the whole night.
- A night that is private, blocked (either way), deleted or never existed gets one message, the same every time: "This night isn't available. Ask your friend to tell you about it." Never add a reason to it.
- Signed out, the app keeps the id for a day (`HeldNight`), closed or not, and opens the night as soon as they have signed up or logged in. A new account sees it before first run's steps (name font, photos, contacts, location, notifications), which start when they close it (`NightFirst`). If the night can't be shown (deleted, Only me, a private account's) one line says so and the steps start. With no connection the steps start and it opens after them. An invite that carries a claim token goes the same way, on "Noah added you to a night".
- Over another sheet (a half-logged night, Settings), the night opens once that sheet is closed.
- The https link opens the web page, not the app: there is no Universal Link set up. The page's "Open in Lore" button uses `lore://`.

## The server function behind the public version

Row level security on `nights` only lets in the owner, followers and people tagged, so the public version comes from one server function, `public_night`. It is defined in `supabase/migrations/20261223130000_bug_bash_dec23.sql` (Ben's call, Dec 23: anyone with the link can open the night) and tested in `supabase/tests/bug_bash_dec23.sql`. Until that migration is applied, the app gets "no such function" and shows "not available". What the app expects (`SupabaseAPI.fetchLinkedNight`, `SBPublicNight`), and what the function does:

- `public.public_night(p_night uuid) returns jsonb`, for signed-in users only (no `anon`).
- It returns `null` unless the night exists, its visibility is `public`, there is no block either way between the caller and the owner, and the owner's account is public. A private account's nights stay hidden from people who don't follow it, as everywhere else in the app.
- Otherwise one object: `id`, `user_id`, `title`, `date`, and
  - `stops`: `name`, `category`, `sort_order`, `time_minutes`, `place_kind`, for every stop. Nothing else: no area, coordinates, highlight, ratings, takes or photos. The app shows a `private` place as "A private place", whatever its name; the server sends it with an empty name.
  - `people`: everyone who was there, the owner first, each with `id`, `username`, `display_name` and `is_private`, minus anyone with a block either way with the caller or the owner. The app counts anyone without `is_private` as private. A private person is only there to be counted: the server sends no names, and a random `id` in place of theirs, because a real one leads to their name.

## Screenshots

Debug builds take `-LoreShotScreen <name>`, and `<name>-dark` for dark mode:

| Screen | Name |
|---|---|
| The whole night, as its owner (Share link) | `night` |
| The whole night, as someone tagged | `night-friend` |
| The public version, as someone signed in, not tagged, not following | `night-public` |
| Not available | `night-gone` |
| Signed out, holding the link | `night-held` |

## Using the builder

```swift
let url = NightLink.url(for: night, blockedIds: SupabaseAPI.shared.blockedIds)   // nil: don't offer sharing
```

Build `night` from a fresh read of the night and its tags, as `LinkedNight.shareURL` does. `people` is everyone who was there, the owner included. `isPrivate`, on the night and on each person, has no default on purpose: when you can't tell, pass true.

## Invite links (someone added to a night who isn't on Lore)

"Send the night to Jess" texts each person their own invite link. It holds their invite code and the claim token for their spot on the night, and, after the `#`, a short preview the invite page shows:

```
https://loreapplication.github.io/Lore/invite.html?code=<invite code>&t=<claim token>#from=<first name>&title=<title>&when=<YYYY-MM-DD>&stop=<name>&stop=<name>
```

- Built by `Invite.link(code:claimToken:preview:senderName:)` and `InviteNightPreview` in `Packages/LoreCore/Sources/LoreCore/InviteNightPreview.swift`. The text is `nightInviteMessage(senderName:preview:link:holdsSpot:)`, one line and the link: "I put WV Holiday Bar Crawl on Lore. You were there, so it's yours too." A title Lore made up reads "Friday night"; an Only me night, or one it can't check, "a night". Without a spot it stops at "You were there."
- `t` is 32 hex characters. The page passes it on: "Open in Lore" is `lore://invite/<code>?t=<token>`, and the app keeps it until sign-up or log-in, then claims the night.
- With no `t` there is no `#` part: the page only shows a night when the link holds the person's spot on it.
- Values are encoded as on a night link. Stops are names only (no `~` pieces), at most 6.

Privacy rules, on top of the night link's:

1. **Only a night known to be public shows anything.** The app reads the night's privacy from the server just before the text goes out. Private, or not known: the text says "a night" and the link carries `from` alone.
2. **Only places on the map are named.** A stop shows only when it has a map spot. A name typed by hand that never matched a place, and someone's place (a house party), never show. No times, coordinates or areas.
3. **The sender is the only person named**, by first name (the same rules as `with`). Nobody else on the night is named, in the text or the link, so nobody learns who else was there.
4. **Nothing new is collected.** The preview is built on the phone from the night as saved, and stays after the `#`, which browsers never send to a server.

### "I was there" (1.1, `LaunchFlags.inviteIsTheNight`)

- The invite page for 1.1 is `docs/web/invite-1.1.html` (not published; its first lines say what differs and when to publish it). Its one button on a personal link is "I was there". It adds `&was=1` to the invite it copies and to "Open in Lore", so Lore goes on to "How was the night?" and never asks twice (`InviteLink.saidThere`, `SaidThereStore`).
- `was=1` only skips a question. It counts only next to a claim token, and the server still decides who is on the night. 1.0.1 and 1.0.2 ignore it.
- In the app, a link to a night you're on opens `InvitedNightView`: everyone, every photo you may see, one button. Then one tap for the whole night, at most one face-off, and your card. Its places are saved without a rank; "Rank each place" on the night's page ranks them later (`RankPlacesRow`).
- With a night of your own that date, your stops stay and theirs are added, as before (`AddToMyNightView`).
- Someone who isn't on the night has no "I was there": the button is "Ask Sam to add you".
