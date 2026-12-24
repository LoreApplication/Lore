# Lore support FAQ (draft)

**Draft for review.** Written for the support page (https://loreapplication.github.io/Lore/). It starts from the Consultant's FAQ (Lore Launch Package, file 06). Every answer and every path was checked against the code on `main` (Dec 9), which resolves the Consultant's `[PRODUCT CHECK]` notes. Paths were read from the code, not tapped through in a running build.

**Recheck after the ranking rework:** answers 5 to 7 describe today's ranking flow (a stop and its rank will save together after the rework).

---

### 1. What is Lore?
Lore is where you log your nights out, stop by stop, rank them against each other, and see where the people you follow have been.

### 2. How do I join?
Anyone can join; you don't need an invite. Open Lore and tap **Sign up**. You'll pick a username (it can't be changed later) and, if you like, add your phone number so friends who have it can find you. If a friend sent you an invite link, open it on your iPhone with Lore installed before you sign up, and you'll follow them from the start.

### 3. My friend's invite didn't connect us. What now?
You don't need a code to join, and there's no box to type one in. If you signed up without their invite link, find them in **Find Friends** and tap **Follow**.

### 4. Can a night have more than one stop?
Yes. Add every place you went (dinner, drinks, a show, the late-night slice), and set the times. Each stop can have up to 6 photos.

### 5. How does ranking work?
No star ratings. For each stop you tap **Loved it**, **Good** or **Meh**. If two of tonight's spots tie, they face off first. Then Lore asks "Which was better?" once for each spot, against one of your other spots, and each one climbs into your list. The night's verdict (**Great night**, **Good night** or **Meh**) is filled in from your spots, and you can change it with a tap; a few face-offs then place the night exactly among your nights. The spots take 10 taps at most; when that isn't enough to be sure, Lore estimates the spot ("~#4") and sharpens it as you log more. **Skip** passes on one comparison, **Too tough** puts them side by side, and **Undo** takes back your last pick. Once you've ranked 10 nights, scores out of 10 appear.

### 6. What happens with my first night?
It goes straight onto your list. There's nothing to compare it with yet. Scores stay hidden until you've ranked 10 nights; until then you'll see where each night ranks.

### 7. Can I change a ranking?
Yes. On Profile, open your nights, press and hold a night, and choose **Re-rank**. Or choose **Edit** there and tap **Re-rank night**. Stops can be re-ranked from the same Edit screen.

### 8. How do I find friends?
On the Feed, tap **Find Friends**. Search by username, or tap **Sync contacts** to see which of your contacts are already on Lore (numbers are checked on Lore's server and not kept). Tap **Follow**. If their account is private, it says **Requested** until they accept.

### 9. How do I tag someone?
After you log a night, tap the faces on "Who was there?" or search for someone. Later, tap **Anyone else?** on the night. You can also tag one friend on each stop with **Tag a friend here**. You can tag people you follow, people you've been out with and contacts who are on Lore. If they follow you back and have notifications on, they'll get a notification. To take someone off, open the same screen, tap their face and save.

### 10. Who can see my nights?
People who follow you and people tagged on the night. If you share a night's link, anyone who has it can see a short version of the night (its title, date, stops and who was there). A night set to Only me is shown only to you. Anyone signed in to Lore can see your name, @username, photo, bio and taste tags.

### 11. Can I make my account private?
Yes. Go to **Profile → gear (Settings) → Private account**, or use the Private account switch on your Profile. When it's on, new followers need your OK, and you'll see their requests under **Profile → Follow requests**. People who already follow you still can. Turning it off accepts everyone who's waiting.

### 12. Can I share a night with someone who doesn't have Lore?
Yes, as a picture. Tap **Share** on a night (press and hold it in your nights list, or **Share this night** on the night itself), pick a layout and photos, then send the card anywhere or tap **Save Image**. It's an image, so anyone you send it to can see it and pass it on. You can also share a night's link with **Share link** on your night. The link opens a web page with a short version of the night: its title and date, its stops with their times, and who was there. Private accounts are never named, a friend's home shows only as "A private place", and rankings and photos aren't included. Nights set to Only me don't get a link. If your account is private, a link you share still opens that page, but people in the app have to follow you to see the night there.

### 13. How do I block someone?
Tap **•••** on one of their nights in your Feed, or next to their name in Find Friends, then **Block @name**. You'll stop seeing each other's nights, tags, likes and comments, and neither of you can follow or tag the other. They aren't told. To unblock: **Profile → gear (Settings) → Blocked people → Unblock**. Unblocking doesn't follow anyone again.

### 14. How do I report someone or something?
Tap **•••** on a night in your Feed (**Report night**) or next to a person in Find Friends (**Report account**). Pick a reason, add a note if you want, and tap **Send report**. Only the Lore team sees reports, and the person isn't told. We review every report within 24 hours. To report a comment, email us; there's no in-app button for comments yet.

### 15. How do I delete my account?
Go to **Profile → gear (Settings) → Delete account** (the last row, under Log out). Tap **Continue →**, type your username, then **Delete my account**. If you sign in with Apple, Apple asks you to confirm. It's permanent and happens right away: your nights, stops, rankings, photos, share cards, follows, tags, saved places and profile are removed. See the [Privacy Policy](https://loreapplication.github.io/Lore/privacy.html) for what's kept (for example, reports, and backups until they age out).

### 16. Can I delete a single night?
Not yet. You can edit a night from your nights list (press and hold → **Edit**). Email us if you need one removed.

### 17. What notifications does Lore send?
Only two kinds: when someone you follow logs a night, and when someone you follow tags you in one. Turn them on from the card in your Feed or in **Settings → Notifications**, and off in the iPhone Settings app.

### 18. I forgot my password.
On the login screen, tap **Forgot password?**, enter your email and tap **Send reset link**. Open the link on your iPhone to choose a new password.

### 19. Do I have to share my location?
No. Lore works with location off. If you allow it, Lore can notice a place you spent a while and, the next time you open the app, ask whether you want to log that night. The place it noticed is kept on your phone. To name it, Apple's map service looks it up, and Lore checks where it was (rounded to about 11 m) against the places people on Lore and your friends have logged right there, without saving it.

### Still stuck?
Email nbutler070@gmail.com, or use **Settings → Send feedback** in the app.

---

## Notes for whoever publishes this

- **Needs a decision before publishing:**
  - 9 and 16 say "email us" for tag removal and night deletion. That's a promise of manual work. Both are built, and start working when `20261215171341_leave_delete_night.sql` is applied. Then:
    - In 9, replace the last sentence with: "To take yourself off a friend's night, tap **•••** on it in your Feed, then **Leave this night**. They can't tag you on it again unless you rejoin: tap **Undo** right after, or **Rejoin** on the night later if you can still see it. Your likes and comments stay, and so does your name if your friend typed it."
    - In 16, say: "Yes. Open the night and tap **Delete night**. It's permanent. Friends who ranked it keep their own night."
    - On the published privacy page, under your choices, change "Edit your nights" to "Edit or delete your nights". [privacy-policy.md](privacy-policy.md) already says it.
  - 14 says comments can't be reported in the app; see "Decide: reporting gaps" in [app-store.md](app-store.md).
- **The live support page** (gh-pages `index.html`) gives the delete path as "open Profile and tap Delete account under Log out". Use 15's path instead.
- **Answer 17** depends on the push triggers being live (`docs/push-notifications.md`, Status).
- The Consultant's answers that were wrong:
  - private profiles were described as "connect" / "Add friend"; Lore uses Follow / Requested;
  - sharing was described as "using its web link"; it's an image;
  - block was described as "Open their profile"; there's no menu on profile pages;
  - the delete path was given as "Settings > Account > Delete Account"; Delete account is the last row of Settings, not under Account.
