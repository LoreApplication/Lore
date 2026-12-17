# Night links

A night link shares one night with anyone, on Lore or not. The public page shows what the link carries. The app opens the night itself.

| | |
|---|---|
| Web link (what gets shared) | `https://loreapplication.github.io/Lore/invite.html?night=<night id>#…` |
| App link (the page's "Open in Lore") | `lore://night/<night id>` |
| Built and read by | `NightLink` in `Packages/LoreCore/Sources/LoreCore/NightLink.swift` |
| App screen | `LoreApp/Views/NightView.swift` |

The public page and the app must agree on this format. Change both together.

## Format

```
https://loreapplication.github.io/Lore/invite.html?night=<night id>#title=<title>&when=<YYYY-MM-DD>&with=<first name>&with=<first name>&stop=<stop>&stop=<stop>
```

Each stop is `<name>~<HH:MM>~<lat>,<lng>`:

| Piece | |
|---|---|
| name | Required. |
| `HH:MM` | Optional. 24-hour local time. |
| `lat,lng` | Optional. Rounded to 4 decimals (about 11 m). |

- Pieces missing at the end are left off: `Corner%20Bar~21:30`, or just `Corner%20Bar`. Coordinates with no time keep the empty piece: `Pier~~40.5000,-74.0000`.
- Every value is percent-encoded on its own: all but letters, digits, `-`, `.` and `_`. A `~` inside a name is `%7E`, so **split a stop on `~` before decoding it**. The `:` and `,` inside a piece are sent as they are.
- `title`, `when`, `with` and `stop` are each left out when there is nothing to put in them.
- At most 12 stops and 8 names. Each text is at most 60 characters (Unicode code points).
- The older format, `title` and plain `stop=<name>` values, still works. A stop with no `~` is just its name.
- `&code=<invite code>` may follow the id, before the `#`. The app reads it too.

Example:

```
…/invite.html?night=0de00000-0000-4000-8000-000000000001#title=Dumplings%2C%20then%20dancing&when=2026-12-11&with=Sam&stop=Dumpling%20House~19:00~40.7182,-73.9906&stop=Corner%20Bar~21:30
```

## Privacy rules

1. **Only the id reaches a server.** Browsers don't send what comes after the `#`.
2. **Private nights never get a link.** If the app can't tell whether a night is private, it treats it as private.
3. **Only the owner can share a night from the night screen.**
4. **First names only.** Never a last name, username, email or phone number. The name comes from the person's display name. Someone with no display name is left out, not shown by username. So is a name that looks like a handle (digits, `_` or `@`, or `maya.fields`), one that is exactly their username, and "Last, First".
5. **Blocked people are never listed, in either direction.** The server hides a tag from you when either of you blocked the other, and the builder also drops anyone you've blocked.
6. **The owner's username comes out of the title.** Lore's own titles start with it: "maya_b's Friday night" is shared as "Friday night".
7. **Private places stay private.** A stop marked as a private place is shared as "A private place", with no name, area or coordinates.
8. **The typed "Who with?" text is not shared.** It can hold anything, including last names.

The app reads the night again when you tap Share link, so a night made private a minute ago, or someone who has just blocked you, is not shared.

A link is a copy. One already sent keeps what it carries if the night later changes, goes private or is deleted.

## Opening a link in the app

- The app uses only the id and loads the night from the server. Text in a link can't put words on the screen.
- Row level security decides who sees it: the owner, the owner's followers and people tagged on the night, minus private nights and blocks. **Someone else with the link can read the public page but not open the night in the app.**
- A night that is private, blocked, deleted, not followed or never existed gets one message, the same every time: "This night isn't available. Ask your friend to tell you about it." Never add a reason to it.
- Signed out, the app keeps the id and opens the night after login or sign-up, the way it keeps an invite code. It is kept in memory, so closing the app loses it.
- Over another sheet (a half-logged night, Settings), the night opens once that sheet is closed.
- The https link opens the web page, not the app: there is no Universal Link set up. The page's "Open in Lore" button uses `lore://`.

## Using the builder

```swift
let url = NightLink.url(for: night, blockedIds: SupabaseAPI.shared.blockedIds)   // nil: don't offer sharing
```

Build `night` from a fresh read of the night and its tags, as `LinkedNight.shareURL` does. `isPrivate` has no default on purpose.

## Invite links (someone added to a night who isn't on Lore)

"Send the night to Jess" texts each person their own invite link. It holds their invite code and the claim token for their spot on the night, and, after the `#`, a short preview the invite page shows:

```
https://loreapplication.github.io/Lore/invite.html?code=<invite code>&t=<claim token>#from=<first name>&title=<title>&when=<YYYY-MM-DD>&stop=<name>&stop=<name>
```

- Built by `Invite.link(code:claimToken:preview:senderName:)` and `InviteNightPreview` in `Packages/LoreCore/Sources/LoreCore/InviteNightPreview.swift`. The text is `nightInviteMessage(senderName:preview:link:holdsSpot:)`.
- `t` is 32 hex characters. The page passes it on: "Open in Lore" is `lore://invite/<code>?t=<token>`, and the app keeps it until sign-up or log-in, then claims the night.
- With no `t` there is no `#` part: the page only shows a night when the link holds the person's spot on it.
- Values are encoded as on a night link. Stops are names only (no `~` pieces), at most 6.

Privacy rules, on top of the night link's:

1. **Only a night known to be public shows anything.** The app reads the night's privacy from the server just before the text goes out. Private, or not known: the text says "a night you were at" and the link carries `from` alone.
2. **Only places on the map are named.** A stop shows only when it has a map spot. A name typed by hand that never matched a place, and someone's place (a house party), never show. No times, coordinates or areas.
3. **The sender is the only person named**, by first name (the same rules as `with`). Nobody else on the night is named, in the text or the link, so nobody learns who else was there.
4. **Nothing new is collected.** The preview is built on the phone from the night as saved, and stays after the `#`, which browsers never send to a server.
