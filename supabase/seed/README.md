# Perf seed (local / branch database only)

`perf_seed.sql` fills a database with fake data for a performance pass. **Never run it against
the production project.** It is not a migration, nothing runs it automatically, and it has not
been applied anywhere.

## What it creates

| Table | Rows |
| --- | --- |
| auth.users / public.users | 5 (`perf_seed_maya`, `_jordan`, `_sam`, `_priya`, `_leo`) |
| follows | 20 (everyone follows everyone) |
| nights | 261 (`perf_seed_maya` alone has 162) |
| stops | 930 (2-6 per night, all six categories, real NYC venues, neighborhoods, coordinates, 78 after midnight) |
| night_tags | 162 (130 whole-night, 32 on a stop) |
| night_likes / night_comments | 299 / 84 |
| want_to_do | 12 (2 marked done) |

45 of the nights are a tagged friend's own log of the same night (`tagged_from_night_id`), so
compare-with-friends has data. Night dates cover the last ~2 years, counted back from the day you
run the script. `rank_index` runs 0..n-1 per user (0 = best, loved before fine before meh),
`score` follows the `RankingConfig.standard` bands, and `category_rank` runs 0..n-1 per user per
category.

Seed account ids are `f0000000-5eed-4000-8000-00000000000N` (N = 1..5) and their emails are
`perf-seed-N@example.invalid`.

## Safety

* The script stops and changes nothing if `auth.users` holds any account that isn't a seed
  account. Production has real users, so it refuses there. A fresh local stack or branch has none.
  If your local or branch database already has test accounts of your own, run
  `set perf_seed.force = 'on';` first in the same session, or use
  `PGOPTIONS='-c perf_seed.force=on' psql ...`.
* The seed accounts have no usable password: each one is a bcrypt hash of a random string that is
  thrown away.
* The push webhook triggers (`push_nights`, `push_night_tags`) are switched off while the seed
  runs and back on before it commits, so seeding never sends a push.

## Run it

Local stack (`supabase start`; the local Postgres is on port 54322):

```sh
psql 'postgresql://postgres:postgres@127.0.0.1:54322/postgres' \
     -v ON_ERROR_STOP=1 -f supabase/seed/perf_seed.sql
```

Supabase branch: copy the branch's own database connection string from the dashboard (check that
the project ref is the **branch's**, not `uuvmkntzriiwnrqbjdtg`) and run the same `psql` command
against it. You can also paste the file into the SQL editor while the branch is selected.

It is safe to run again. Each run first deletes the rows owned by the five seed ids, then inserts
everything again, with the same ids and values each time.

To sign in to the app as a seed user (local or branch only), set a password first:

```sql
update auth.users
set encrypted_password = extensions.crypt('<a password>', extensions.gen_salt('bf'))
where id = 'f0000000-5eed-4000-8000-000000000001';   -- perf-seed-1@example.invalid
```

To get query plans against the seed data, run `supabase/perf/hot_queries.sql` with
`-v viewer_id=f0000000-5eed-4000-8000-000000000001`.

## Remove it

```sql
delete from auth.users where id::text like 'f0000000-5eed-4000-8000-%';
```

The delete cascades to `public.users`, nights, stops, follows, tags, likes, comments, want-to-try,
invites and identities.
