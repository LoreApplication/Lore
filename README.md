# Lore

**Every night out, ranked.**

Lore keeps every night out with friends, and every stop along the way. Log it, rank it, see where it lands.

**Log the night.** Search real places from Apple Maps and add each stop: dinner, drinks, a show, the late-night slice. Lore lays them out on a timeline. Add photos and tag who was there.

**Rank it, don't rate it.** No star ratings. Every night starts as Loved it, It was fine or Not great. Then Lore asks one question: which was better? Pick between two and your list sorts itself. Stops get ranked too. After 10 ranked nights, scores unlock.

**See where it lands.** The reveal shows the night's place in your list, like #4 of your 12 nights, and the night it moved past.

**With friends.** Follow friends to see their nights in your feed, and like or comment on them. Tagged in a friend's night? Rank it too, then compare your ranks.

**Keep the story.** A weekly recap of your nights, new spots and who you were out with. Badges as your nights add up. Turn any night into a torn-paper collage card to share.

**Private by design.** Lore is invite-only: join with a friend's code. Your nights are shown only to your followers and the friends you tag. With a private account, new followers need your OK. Report or block anyone, and delete your account anytime in Settings.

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
| `scripts/` | Helper scripts, including `scripts/test.sh` |

**Tests:**

```sh
swift test --package-path Packages/LoreCore   # logic tests, seconds, no simulator
scripts/test.sh                              # LoreCore, then the app tests on a simulator
```

CI runs both on every pull request into `main`. Read [AGENTS.md](AGENTS.md) before opening a PR: its testing rules apply to every change. Database migrations are applied to the live project only with Ben's OK.
