# Lore

**Every night out, ranked.**

Lore turns your nights out into a story you can rank, relive and share.

**Log a night, stop by stop.** Dinner, drinks, a show, the late-night slice: add each place you went and Lore lays it out on a timeline. Search real places from Apple Maps as you type, tag the friends who were there, and add photos to each stop.

**Rank it, two at a time.** Was last night better than your birthday? No star ratings. Lore asks one question: which was better? Every stop and every night starts as Loved it, It was fine or Not great, then you pick between two and your list sorts itself. Once you've ranked 10, real scores unlock.

**Relive the good ones.** Open any night as a full recap, see every night at a favorite spot, search your whole history, and look back with your year in review. If you allow location, Lore can notice where you spent the evening and ask about it the next morning when you open the app.

**Share it.** Turn a night into a torn-paper collage card and send it to the group chat. Follow friends to see their nights in your feed, and like or comment on them. The best recommendations come from people you actually know.

**Your list of places to go.** Save spots to Want to try, and Lore checks them off when you log a night there.

**Private by design.** Anyone can join Lore, no invite code needed. Your nights are shown to people who follow you and people tagged on them. If you share a night's link, anyone who has it can see a short version of the night, unless your account is private. Keep them to friends you choose with a private account: new followers need your OK first. Report or block anyone from the menu on their night, profile or comment, and delete your account anytime in Settings.

_This matches the App Store description in [docs/app-store.md](docs/app-store.md). Change both together._

---

## For developers

An iOS app in SwiftUI, with a Supabase backend (Postgres, Auth, Storage, Edge Functions).

| Path | What's there |
|---|---|
| `LoreApp/` | The SwiftUI app |
| `LoreAppTests/` | App tests (views, models, API decoding), run on an iPhone simulator |
| `Packages/LoreCore/` | Pure logic (ranking, scores, badges, recaps) with its own tests |
| `supabase/` | Migrations, Edge Functions and seed scripts |
| `docs/` | Style guide, App Store notes, privacy policy, runbooks |
| `scripts/` | Helper scripts, including `scripts/test.sh` and the screenshot diff harness (`docs/screenshot-harness.md`) |

**Tests:**

```sh
swift test --package-path Packages/LoreCore   # logic tests, seconds, no simulator
scripts/test.sh                              # LoreCore, then the app tests on a simulator
```

**Shipping a big update?** Give it a one-time "What's new" popup for people who update: see [docs/whats-new.md](docs/whats-new.md). Patches need nothing.

CI runs both on every pull request into `main`. Read [AGENTS.md](AGENTS.md) before opening a PR: its testing rules apply to every change. Database migrations are applied to the live project only with Ben's OK.
