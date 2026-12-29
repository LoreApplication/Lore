# Invite loop: fresh-phone test (Noah and Ben)

One run takes about 15 minutes. It checks the whole loop with real phones, a real text and the
live server: Noah tags a friend who isn't on Lore, the friend gets a text, installs Lore, signs
up, and gets the night. The simulator version is `InvitedFriendJourneyTests` (docs/sim-testing.md).

**Phone A** is Noah's: Lore installed and signed in.
**Phone B** is Ben's: it plays the friend, so Lore must be deleted from it and it signs up as a
new account.

## Before you start

- The build on both phones has #308 (invite loop) in it. The invite page needs #309 or #320
  (passes the claim token on) and #283 (App Store button). Sign-up has
  no invite code box to paste a link into, so without the claim token the night can't be claimed.
- A new email address for B's test account (for example `ben+invite1@…`).
- On A, a contact card for phone B's owner, with phone B's real number. Below it's Ben.
- That number must not be on any Lore profile (the optional phone at sign-up), or Lore tags that
  account instead of inviting. The app can't take a number off a profile, so if Ben gave his
  number when he signed up, use a phone whose number was never put into Lore as phone B (or ask
  Claude to check the number first).

## Phone A (Noah)

1. **Install the test build** from TestFlight (TestFlight → Lore → Install) or from Xcode.
   Open Lore. *Check:* it opens on your feed, signed in.
2. **Phone B: delete Lore** (press and hold the icon → Remove App → Delete App).
   *Check:* no Lore icon on B.
3. On A, tap **+** and log a night called **WV Holiday Bar Crawl**. Pick **Dante**, **Bar
   Pisellino** and **Employees Only** from the search, so they're on the map. Leave it public.
4. **Rank it**, then tap **Who was there?** on the page after it. *Check:* "Who was there?" opens.
5. Tap **Search for someone**, type Ben's name and tap him under **Your contacts**. *Check:* he appears at the top with a clock
   (not on Lore yet). If he's tagged as on Lore, his number is on a profile: see "Before you
   start".
6. Tap **Save**. *Check:* "Send the night to Ben" shows, with his number under his name.
7. Tap **Send the night to Ben**. Messages opens with his number. *Check the text before
   sending:* "Noah added you to WV Holiday Bar Crawl" (with the photo count if there are any), "Dante →
   Bar Pisellino → Employees Only", "Your spot is saved", and a link that has `code=` and `t=` in it. Tap send.

## Phone B (Ben, the friend)

8. Open the text. *Check:* it arrived, with the link. (A plain "You're invited to Lore" link
   preview is expected for now.)
9. **Tap the link.** *Check:* the invite page shows the night: its name, "Noah added you to
   this night", the date and the stops. There's no "address is invalid" error.
10. Tap **Download on the App Store** (or **Copy invite and get Lore**). *Check:* the App Store
    opens on Lore. If Lore isn't on the App Store yet, or the button does nothing, install from
    TestFlight or Xcode instead, and write down that you did.
11. Install Lore. **Don't open it from the App Store.** Go back to Safari and tap **Open in
    Lore**, then **Open**. *Check:* Lore opens on **Sign up** and the button says "Sign up and
    get the night". There's no invite code box: the link's code goes with the sign-up.
12. **Fallback**, only if Lore opened on Log in or the button just says "Sign up": go back to the
    text, tap the link again and open it in Lore. *Check:* the button says "Sign up and get the
    night". If it still doesn't, write that down: signing up still works without the link, but
    Noah isn't credited and the night isn't claimed.
13. Fill in the new email, a username and a password. Tap **Sign up**.
14. Answer the **18+** question (Apple's age sheet, or Lore's "I'm 18 or older").
    *Check:* the account is made, with no error.
15. **The claim.** *Check:* within about 10 seconds, before any other question, you see "You were
    added to WV Holiday Bar Crawl" (or a "Noah added you to a night" card). If nothing shows, write that down and go on.
16. **Add yours.** Tap **Add yours** on the card. With only an OK alert: tap OK, open the
    Feed, find the night and tap **+ Add to my night** (or "You were there. Rank it too →").
    Rank it. *Check:* the ranking works and ends on the reveal.
17. Go to **Profile**. *Check:* WV Holiday Bar Crawl is in your nights, and Noah's night is in
    your Feed.
18. Tap the link in the text once more and open it in Lore. *Check:* nothing breaks: no
    second "added" message and no second copy of the night.

## Phone A (Noah) again

19. Close Lore fully (swipe it away) and open it again. *Check:* write down any "joined" or
    "Is this the Ben…?" card in the Feed. If it offers **Link**, tap it.
20. Go to **Profile → Your people**. *Check:* Ben's new account (his username) is there.
21. Open the night. *Check:* Ben's @username is on it. (The "with" line still saying "Ben" is
    fine.)
22. ••• → **Edit details**. *Check:* Ben is no longer under "Not on Lore yet".

## Clean up

23. On B: Profile → Settings → **Delete account**, so the next run starts fresh. On A, delete
    the test night if you don't want to keep it.

## What to send Claude if a step fails

The step number and the phone (A or B), the build (TestFlight build number, or the branch and
commit from Xcode), the time it happened, a screenshot or screen recording of that step, and
the text message exactly as it arrived (it's a test link, so it's fine to share). Say whether
Lore was opened from Safari, from the App Store or from the home screen. Never send a password.
