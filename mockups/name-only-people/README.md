# Name-only people: one Theo, linked once

> Example people and nights follow [`mockups/EXAMPLES.md`](../EXAMPLES.md): never "Priya" or "Tacos and a long walk".

Noah's ask, on #200 "Who was there": adding "Theo" as just a name should be smart and the last resort. Lore should know when the Theo on several of your nights is the same person, so adding his contact or profile updates all of them. It should also help you get his number from a friend who has it. "We don't want Theo floating around nights with no profile."

iPhone 393×852 @3x, light and dark. The look matches #200: serif title, one left edge, a dashed circle for someone not on Lore, and the accent only on Save. Gelasio stands in for New York and Inter for SF.

## Sheets

| Sheet | Frames, left to right |
|---|---|
| `sheet-name-only-people.png` | Typing "Theo": your contact, then your own Theo (reused, so no "just a name" row) · the first time: the contact, then a small "Add 'Theo' as just a name" · "Link Theo on 3 other nights?" · linked, with Undo · "Ask Sam for Theo's number" · the share sheet · Theo joined: "Is this the Theo from your other 2 nights?" |
| `sheet-name-only-people-dark.png` | The same, dark |
| `sheet-name-only-people-rounds.png` | Search R1 · R2 · R3 · Link R1 · R2 · R3 · Joined R1 · R3 |

## The 5 rules

1. **No duplicates in your own world.** Typing "Theo" finds the Theo on your own past nights ("Theo · On 3 of your nights"), matching case, accents and spacing ("theo", "Théo"). Picking him reuses him. There's one Theo per name in your nights, and a new one is never made while yours matches exactly.
2. **Upgrade once, sync everywhere.** When you add Theo Lam from contacts, or tag his account, one card asks "Link Theo on 3 other nights?", naming the nights. **Link** makes every one of them Theo Lam: a tag for an account, or a waiting invite (the #197 `pending_night_tags` row, no text sent) for a contact. **Someone else** dismisses it. Undo is there afterwards.
3. **When Theo joins:** he opens his link from one night and signs up, and the claim tags him there (#197). Only on your phone, a card on the feed asks "Is this the Theo from your other 2 nights?". You choose Link or Someone else. Nothing links on its own, and Theo is never asked.
4. **Ask a friend, not a server.** When someone with only a name is on a night with friends you tagged, the "Send the night" step shows one quiet link: "Ask Sam for Theo's number". It opens the share sheet with a short message for Sam. Sam is the friend who has been out with Theo most on your nights. Nothing is looked up anywhere.
5. **Last resort, stated plainly.** Search order: people you follow → your contacts → your own name-only people ("From your nights") → "Add 'Theo' as just a name", a smaller last row. It shows when nothing matches, or (from 3 letters) when no result has exactly that name. It never shows while a Theo from your own nights matches exactly.

## Privacy

Every match runs only over **your own nights**, on your phone. Lore never scans anyone's address book for a person who isn't on Lore, and never matches a name across accounts. A server-side match would build a shadow profile of someone who never signed up, which is the "data farm" feel that `docs/emotion-guardrails.md` rules out.

## Rounds: simpler, fewer elements

**R1:** everything at once.
- Search led with a full-size "+ Add 'Theo'", rows had three facts each ("not on Lore · tap to add with number"), and a warning card said "You already have a Theo".
- Link was a "Possible match" checklist of nights with three buttons.
- Joined was a banner with an emoji. It said "we found 2 more nights" and offered to tell Sam and Nia.

*Problems:* "Add" first invites duplicates. The warning scolds. A checklist is homework. "We found" and telling friends feel like the data farm.

**R2:**
- "Add 'Theo'" moved last, but stayed full size.
- One question replaced the checklist, but still with three buttons ("Yes, link all 3 · Choose · No").

**R3 (final):**
- "Add 'Theo' as just a name" is a small, quiet last row. Your own Theo is a normal result under "From your nights", and "Recent" is renamed to say where he comes from.
- Linking is one card with two buttons, Link and Someone else, naming the nights so you can tell. Undo follows.
- Joined is the same two-button card. It names the night he joined from and asks one question.
- "Ask Sam" is a text link under Theo, not a button.

## Rebuild

`src/nop.py <outdir>` renders every frame (Playwright and Chromium). `src/sheets.sh`, run from `screens/`, rebuilds the sheets.
