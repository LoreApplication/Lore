# Supabase security advisor warnings (Dec 9, 2026)

**Status: not applied.** The fix is `supabase/migrations/20261209160000_security_advisor_fixes.sql`. Ben or Noah applies it by hand in the Supabase SQL editor. One warning needs a dashboard switch instead of SQL.

| Warning | What happens |
|---|---|
| (a) `public_profiles` is a SECURITY DEFINER view | Fixed: the view now runs as the caller |
| (b) SECURITY DEFINER functions anon can run | Two revoked from anon, two kept on purpose |
| (c) `invites` has RLS on and no policies | Kept as it is, on purpose |
| (d) Leaked-password protection is off | Dashboard switch |

## (a) public_profiles

**Before:** the view ran as its owner (`security_invoker = false`). It needed that because RLS on `users` shows a signed-in person only their own row, and the view has to show everyone's name and photo for search, the feed, tags, the leaderboard and the Blocked people list.

**Now:**
- The view runs as the caller (`security_invoker = true`, `security_barrier = true`).
- The one read that has to get past RLS moved into `lore_private.public_profile_rows()`, a SECURITY DEFINER function:
  - It returns only `id`, `username`, `display_name` and `avatar_url`.
  - Its `search_path` is `''`, and every name in it is schema-qualified.
  - Only `authenticated` and `service_role` can run it.
  - It lives in `lore_private`, which the API does not expose, so nobody can call it as an RPC. The only way to reach it is through the view.
  - Because the view now runs as the caller, `authenticated` needs USAGE on `lore_private`. `20261208091000_report_block.sql` grants it, and the migration's self-test checks it.

**What stays the same:**
- Signed-in users get the same rows and columns.
- anon still can't read the view.
- The app's queries don't change. Every one is a plain filter on those four columns (`id=in.(…)`, `username=ilike.*…*`, `id=neq.…`, `limit`), and none embeds the view.

**What to know:**
- **Speed.** The function returns every account, and the filter is applied afterwards, so each query reads the whole `users` table. With today's handful of accounts that costs nothing. Revisit it at many thousands of accounts, for example with an RPC that takes the ids or the search text.
- **Adding a column** means changing both the function and the view. Don't add `phone`, `invite_code`, `bio`, `taste_tags` or `is_private`: every signed-in user would see them for every account.
- **Draft PR #71** (`claude/public-profiles-hide-blocked`, not applied) recreates the view as a definer view with a blocked-account filter. Two problems:
  - Applied after this file, it brings the advisor warning back.
  - Its file name, `20261209080000_public_profiles_hide_blocked.sql`, uses the same timestamp as `20261209080000_live_security_fixes.sql`.

  Rebase #71 onto this file: put its `not exists (… public.blocks …)` filter inside `lore_private.public_profile_rows()`, and give the file a new timestamp.

  This file stops before changing anything in two cases, so a filter is never silently dropped:
  - #71's view is already live.
  - `public_profile_rows()` has gained a `where` clause since this file was written (for example, after that rebase, if this file is run again).

## (b) SECURITY DEFINER functions anon can run

These are worked out from every GRANT and REVOKE in `supabase/migrations/`. Most functions already revoke `public, anon`.

| Function | anon before | anon after | Why |
|---|---|---|---|
| `code_is_valid(text)` | yes | **yes** | Sign-up checks the invite code before an account exists. Returns true or false only. Codes are 20 random characters (about 100 bits). |
| `username_is_available(text)` | yes | **yes** | Sign-up checks the username before an account exists. Returns true or false only. |
| `friend_profiles_can_view(uuid)` | yes | no | A helper for the private-account policies. The signed-out app never needs it. |
| `friend_profiles_can_view_night(uuid)` | yes | no | Same. |

`docs/db-review-2026-12-09.md` says anon could run only the first two. That review came before `20261208120000_friend_profiles.sql` was applied, and that file granted the two helpers to anon.

**Why removing the two helpers from anon is safe:**
- Their policies on `nights`, `stops` and `night_photos` never run for anon. anon has no privileges on those tables, so it's refused before any policy runs.
- On `storage.objects`, the policy `lore_private_accounts_hide_night_photos` is RESTRICTIVE for anon on the whole table. Postgres checks EXECUTE on every function in a policy when the query starts, so:
  - **Any** Storage call made with only the anon key that goes through RLS (list, sign, info, authenticated download), in **any** bucket, now gets "permission denied for function friend_profiles_can_view" instead of rows.
  - Public bucket links (`/object/public/…`), which the app uses for avatars and cards, are served without RLS, so they don't change.
  - The signed-out screens make no Storage calls, so the app is unaffected.

**search_path:** every SECURITY DEFINER function in the repo already pins it. Most use `pg_catalog, public`, `compare_night` uses `public, pg_temp`, and the new function uses `''`. Nothing needed changing. The migration's checklist lists any live function that doesn't pin it.

**`lore_private` must stay off** Project Settings > Data API > Exposed schemas (older dashboards: Settings > API). `block_between`, `night_blocked_for` and now `public_profile_rows` depend on that.

**Expected leftover:** the advisor may also list SECURITY DEFINER functions that **authenticated** can run, such as `can_see_night`, `night_tags_caller_*`, `request_follow` and `compare_night`. That's by design. They're policy helpers, or RPCs that act only for `auth.uid()`. Moving the policy helpers into `lore_private` would be a separate change.

## (c) invites: RLS on, no policies

This is intentional default-deny, as `docs/handoff-rls.md` and `docs/security-rls.md` planned:
- The app never reads or writes `invites` directly.
- Three SECURITY DEFINER functions use it as the table owner: `redeem_invite` writes the row, `users_require_invite` checks it, and `delete_my_account` removes it.
- `anon` and `authenticated` have no table privileges on it either.

No policy is added. If a feature ever needs the app to read invites, it should add a policy scoped to `auth.uid()`, plus a grant, in its own migration. The checklist flags any *other* table with RLS on and no policies.

## (d) Leaked-password protection

This is a setting, not SQL. In the Supabase dashboard: Authentication > Sign In / Providers > Email > turn on **Prevent use of leaked passwords**. On newer dashboards the switch may be under Authentication > Attack Protection.

Supabase offers this on the Pro plan and up. On the Free plan the switch is locked and the warning stays until the plan changes. The plan and the menu location come from memory and weren't checked against the dashboard.

After that, a sign-up or password change that uses a password from a known breach is refused with `weak_password` (HTTP 422).

**App follow-up (not in this PR):** current Supabase Auth puts the error text in `msg`. The app's `SBErrorBody` (`LoreApp/SupabaseAPI.swift`) reads only `message`, `error` and `error_description`, so the person will probably see "Something went wrong." instead of "choose a different password". A small Swift change fixes that: decode `msg` too, or map `error_code == "weak_password"` to a plain message. This wasn't tested against the live server.

## Re-running older files

- `20261208050000_rls_policies.sql` recreates `public_profiles` as a definer view.
- `20261208120000_friend_profiles.sql` grants the two helpers to anon again.

If either one is ever run again, run `20261209160000_security_advisor_fixes.sql` straight after it.
