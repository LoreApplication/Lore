# Forwarding a confirmation to Lore: a design note

**Not built. No SQL, no Edge Function, no address.** This note is what "forward the confirmation to
Lore" would need if it were ever built, written down so the decision can be made by reading. It belongs
with the drafts in this folder and, like them, nothing runs it (`docs/universe/reservations.md`,
section 16).

## What exists today

With `LaunchFlags.reservationImport` on (it is off in every build), a confirmation gets into Lore two
ways, and both stay on the phone:

- **Share.** Select the mail's text, or share the page, to Lore from the share sheet.
- **Paste.** Copy the mail and paste it into "Add a reservation".

"Forward" in this phase means only that a forwarded mail's text still reads: the "Forwarded message"
lines, the `>` quote marks and the "Fwd:" prefixes come off before the parsers look, and the fixtures
have mail forwarded from Apple Mail and from Gmail for all four sites. Nothing is sent anywhere.

## Why anyone would want more

Apple Mail shares a selection, not a whole mail. On a phone, forwarding a mail to an address is the
gesture people already know, and it works from any mail app and from a laptop. It is also the only way
a confirmation could arrive without the person opening Lore first.

## What it would need

1. **An address per person.** Something like `tables-k3v9q2…@in.<lore's domain>`, with a random part
   that is the only key. Not one shared address that trusts the `From:` line: that line is easy to
   fake, people have several addresses, and a shared address would have to store a mail before it
   knew whose it was. The person sees their address in "Your tables", can copy it, and can replace
   it, which stops the old one at once.
2. **A company that receives mail.** An inbound mail service that turns each mail into a signed
   webhook call. That is a new company handling people's data, so it goes on the privacy policy's
   list, and its own retention has to be set to keep nothing once the call is made.
3. **An Edge Function** (`reservation-inbound`, not written) that checks the webhook's signature,
   finds the person from the address, and refuses anything over a size cap, anything past a per
   address hourly cap, and every attachment unread. It never opens a link in the mail (decision D7).
4. **The same parsers, on the server.** Today they are Swift, in LoreCore, and run on the phone. An
   Edge Function runs TypeScript. So this means a second copy of four parsers, held to the first by
   the fixtures: the synthetic mails under `Packages/LoreCore/Tests/LoreCoreTests/Resources/Reservations/`
   would be read by both test suites, and a mail one copy reads and the other doesn't is a failing
   test. That is real upkeep every time a site changes its mail.
5. **Somewhere for what was read to wait.** Nothing becomes a reservation without the person's own
   tap on the review page, forwarded or not. So what the function read waits as "one to look at" in
   "Your tables" until the person keeps it or lets it go, and is deleted either way, or after a few
   days if they do neither. No push says it arrived (decisions D1 and D5).
6. **A fifth flag**, off by default, and the server store that every other part of this feature is
   also waiting for (`README.md`, "What has to be true").

## The question that decides the design

A confirmation mail holds exactly what decision D3 says never reaches Lore's server: the confirmation
number, the manage link (which can cancel a real booking) and the name on the booking. Forwarding the
mail sends all three to a server by definition. There are two honest ways to build it:

| | A. Read it and drop the private part | B. Hold the mail for the phone |
| --- | --- | --- |
| What the server does | Parses in memory. Keeps the venue, time, party size and site. Never writes the number, the link, the name or the mail itself to a table or a log. | Keeps the mail's text, encrypted, until the person's phone collects it. The phone parses it with the parsers it already has. |
| Decision D3 | Stands as written, with one added sentence: "a forwarded mail passes through in memory and is not kept". | Has to change: the number and the link would rest on the server, briefly. |
| What the booker gets | The table, without "Manage on Resy" and without the number. Pasting the same mail later adds them, on the phone. | Everything, as if it had been pasted. |
| Upkeep | Two copies of the parsers. | One copy. |

**Recommended, if it is ever built: A.** It keeps the promise that matters (a link that can cancel
someone's table is never on Lore's server) and costs a second set of parsers. B is less code and a
weaker promise.

## Privacy questions to answer first

- **New data type.** The content of a mail, even held only in memory, is "Emails or Text Messages" on
  the App Store privacy label. That is a heavier label than anything Lore has today. The policy and
  the label change in the same PR as the feature, and the PR says **New data type**.
- **Other people in the mail.** A confirmation can name someone else (the name on the booking) and a
  forwarded mail carries whatever the person typed above it. Design A keeps none of it.
- **The wrong mail.** People will forward things that are not confirmations. The function answers a
  mail it can't read by keeping nothing at all, and the app says so plainly the next time it opens
  and offers paste instead. It never keeps a mail to be looked at by a person.
- **Money.** A Tock mail has totals. Lore keeps "Prepaid" as a fact and nothing else (decision D8).
  The server copy of the Tock parser has to hold the same line.
- **Logs.** The function logs that a mail arrived and whether it read, never a character of it. The
  mail service's own logs are set the same way.
- **Leaving.** Deleting an account stops the address at once. Replacing the address does too.
- **Abuse.** The address is a secret in a link-like string, so it will leak sometimes. The caps, the
  review page and "keep nothing on a mail that doesn't read" are what limit the harm: the worst a
  stranger with the address can do is put one more thing to look at in someone's list.

## What it would not change

- Friends on a plan see the table, and never the number, the link or the name on the booking.
- A reminder is still asked for by the person, one per table, inside one push a day.
- Lore still opens no link, signs in to no site and books nothing.

## Before anyone builds it

1. Ben and Noah decide whether a heavier App Store label is worth one fewer tap.
2. Decision D3 gets its added sentence (A) or is rewritten (B).
3. The mail service is chosen and named in the privacy policy.
4. The server store exists: until a reservation can live on the server at all, there is nowhere for
   a forwarded one to go.
