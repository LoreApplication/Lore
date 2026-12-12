# Engagement hints, trends and Stayed in: ON HOLD

**Do not apply or merge.** This branch is on hold until Noah and Ben decide on the product. The app audit recommends cutting these features for now. There is no PR for it.

What's here (written, tested locally, never applied):
- `supabase/migrations/20261212200100_engagement_hints_stay_in.sql` adds:
  - feed hints (`my_hints`): friends went out last night, anonymous place trends, new neighborhood, friends' favorites, popular;
  - `users.share_in_trends` and `trend_impact`;
  - `nights_in` (Stayed in), `daily_prompts`, `were_you_out_prompt` and `mark_were_you_out_answered`;
  - the hint precompute.
  It **needs `20261212200000_engagement_core.sql` (PR #201) applied first**, and its guard refuses to run without it. The file header documents every rule.
- pgTAP: `supabase/tests/engagement_hints.sql` (33 checks) and `supabase/tests/nights_in_were_you_out.sql` (26 checks). All pass on a local Postgres 16 schema copy with #201's migration applied first.
- `EngagementHints.swift.txt`: draft LoreCore models and copy helpers (FeedHint, WereYouOutPrompt, NightIn, trend impact line). It is not compiled or tested, and the SupabaseAPI wrappers (`fetchMyHints`, `fetchWereYouOutPrompt`, `answerWereYouOut`, `saveNightIn`, `setShareInTrends`, `fetchTrendImpact`) were not written. Both are kept as `.txt` so nothing on this branch builds into the app.

If it is picked up again:
1. Rebase on main after #201 merges.
2. Move the Swift file into `Packages/LoreCore/Sources/LoreCore/` and add its tests and the wrappers.
3. Rename the migration to a timestamp after the latest one.

Contract notes: `my_hints(p_tz)` and `were_you_out_prompt(p_tz, p_channel)` take the phone's time zone; the server has none. Columns and kinds use US spelling (`neighborhood`).
