-- 20261211210000_want_to_do_dedupe.sql
--
-- Want to Try: a saved night is matched by its night id, not by its title.
-- BB-31.
--
-- NOT APPLIED. Ben applies by hand in the Supabase SQL editor, as postgres,
-- after his OK. Nothing in the app or CI runs this file.
--
-- Why: one row is one saved place (source_night_id null, place_name is the
-- venue) or one saved whole night (source_night_id set, place_name is the night
-- title). want_to_do_open_name_key made every open row unique by name, so
-- saving two different friends' nights both titled "Date night" was refused,
-- and a place and a night that shared a name could not both be on the list.
--
-- What changes from 20261208040000_want_to_do.sql, which is the live definition
-- as of Dec 11 (checked with pg_indexes):
--     CREATE UNIQUE INDEX want_to_do_open_name_key ON public.want_to_do
--       USING btree (user_id, lower(btrim(regexp_replace(place_name, '\s+', ' ', 'g'))))
--       WHERE (done_at IS NULL)
--   * want_to_do_open_name_key keeps its name and key but covers place rows
--     only: WHERE done_at IS NULL AND source_night_id IS NULL.
--   * New want_to_do_open_source_night_key: at most one open row per
--     (user_id, source_night_id) for rows that have a source_night_id.
-- Done rows stay outside both indexes, so anything that was done can be
-- wanted again. Nothing else changes: table, columns, RLS, grants.
--
-- Existing data: the narrower name index can't be violated by rows the old one
-- allowed. The new night index can be: the old app only matched by name, so a
-- night saved, renamed by its owner, and saved again gives two open rows with
-- one source_night_id. Step 2 counts those and stops with an exception that
-- says how many; it never deletes or edits a row. Live had 0 such groups on
-- Dec 11 (0 rows in want_to_do at all).
--
-- Safe with any app build. Builds before BB-31 check by name before inserting,
-- which is stricter than these indexes, so they never hit them. The BB-31 build
-- checks by night id for nights and by name for places; against the old index
-- it reports "already on your list under that name" instead of returning the
-- wrong row.
--
-- One transaction: if the guard, the duplicate check, an index or the self-test
-- fails, nothing changes. Safe to re-run: the indexes are dropped (if there) and
-- made again inside the same transaction.
--
-- Tests: supabase/tests/want_to_do_dedupe.sql, pgTAP. Run it with pg_prove or
-- psql on a local stack or a branch DB, never live.

begin;

-- 0. Guard ------------------------------------------------------------------------
do $$
begin
  if to_regclass('public.want_to_do') is null then
    raise exception 'public.want_to_do is missing. Apply 20261208040000_want_to_do.sql first. Nothing was changed.';
  end if;
  if (select count(*) from information_schema.columns
      where table_schema = 'public' and table_name = 'want_to_do'
        and column_name in ('user_id', 'place_name', 'source_night_id', 'done_at')) <> 4 then
    raise exception 'public.want_to_do is missing user_id, place_name, source_night_id or done_at. Nothing was changed.';
  end if;
end $$;

-- No insert or update may slip in between the duplicate check and the new
-- indexes. The table is small; this is held only until commit.
lock table public.want_to_do in access exclusive mode;


-- 1. Duplicates the new indexes would reject ----------------------------------------
-- Counts only. No row contents are read into the message.
do $$
declare
  v_night_groups int;
  v_night_rows   int;
  v_place_groups int;
begin
  select count(*), coalesce(sum(n), 0)
    into v_night_groups, v_night_rows
  from (
    select count(*) as n
    from public.want_to_do
    where done_at is null and source_night_id is not null
    group by user_id, source_night_id
    having count(*) > 1
  ) d;

  -- Can only be non-zero if want_to_do_open_name_key was missing.
  select count(*)
    into v_place_groups
  from (
    select 1
    from public.want_to_do
    where done_at is null and source_night_id is null
    group by user_id, lower(btrim(regexp_replace(place_name, '\s+', ' ', 'g')))
    having count(*) > 1
  ) d;

  if v_night_groups > 0 then
    raise exception 'want_to_do has % group(s) (% open rows) with the same user_id and source_night_id. Mark all but one row in each group done (or delete them) and run this file again. Nothing was changed.',
      v_night_groups, v_night_rows
      using hint = 'select user_id, source_night_id, count(*) from public.want_to_do where done_at is null and source_night_id is not null group by 1, 2 having count(*) > 1;';
  end if;
  if v_place_groups > 0 then
    raise exception 'want_to_do has % group(s) of open place rows with the same user_id and name. Mark all but one row in each group done (or delete them) and run this file again. Nothing was changed.',
      v_place_groups;
  end if;
end $$;


-- 2. Place rows: unique by name ------------------------------------------------------
-- Same key the app uses (normalizedPlaceName): whitespace collapsed, trimmed,
-- lowercased.
drop index if exists public.want_to_do_open_name_key;
create unique index want_to_do_open_name_key
  on public.want_to_do (user_id, lower(btrim(regexp_replace(place_name, '\s+', ' ', 'g'))))
  where done_at is null and source_night_id is null;


-- 3. Night rows: unique by night ------------------------------------------------------
drop index if exists public.want_to_do_open_source_night_key;
create unique index want_to_do_open_source_night_key
  on public.want_to_do (user_id, source_night_id)
  where done_at is null and source_night_id is not null;


-- 4. Self-test (writes nothing; a failure undoes the whole file) ----------------------
do $$
declare
  v_name  oid := to_regclass('public.want_to_do_open_name_key')::oid;
  v_night oid := to_regclass('public.want_to_do_open_source_night_key')::oid;
  v_pred  text;
  v_def   text;
begin
  if v_name is null or v_night is null then
    raise exception 'Self-test: want_to_do_open_name_key or want_to_do_open_source_night_key is missing';
  end if;
  if not (select i.indisunique and i.indisvalid and i.indrelid = 'public.want_to_do'::regclass
          from pg_index i where i.indexrelid = v_name)
     or not (select i.indisunique and i.indisvalid and i.indrelid = 'public.want_to_do'::regclass
             from pg_index i where i.indexrelid = v_night) then
    raise exception 'Self-test: both indexes should be valid unique indexes on public.want_to_do';
  end if;

  select lower(pg_get_expr(i.indpred, i.indrelid)), lower(pg_get_indexdef(i.indexrelid))
    into v_pred, v_def
  from pg_index i where i.indexrelid = v_name;
  if v_pred !~ 'done_at is null' or v_pred !~ 'source_night_id is null' or v_pred ~ 'is not null' then
    raise exception 'Self-test: want_to_do_open_name_key should cover open place rows only, got WHERE %', v_pred;
  end if;
  if v_def !~ 'regexp_replace\(place_name' or v_def !~ '\(user_id, lower\(btrim' then
    raise exception 'Self-test: want_to_do_open_name_key should key on (user_id, normalized place_name), got %', v_def;
  end if;

  select lower(pg_get_expr(i.indpred, i.indrelid)), lower(pg_get_indexdef(i.indexrelid))
    into v_pred, v_def
  from pg_index i where i.indexrelid = v_night;
  if v_pred !~ 'done_at is null' or v_pred !~ 'source_night_id is not null' then
    raise exception 'Self-test: want_to_do_open_source_night_key should cover open night rows only, got WHERE %', v_pred;
  end if;
  if v_def !~ '\(user_id, source_night_id\)' then
    raise exception 'Self-test: want_to_do_open_source_night_key should key on (user_id, source_night_id), got %', v_def;
  end if;

  -- No other unique index on the table besides the primary key and these two.
  if exists (select 1 from pg_index i
             where i.indrelid = 'public.want_to_do'::regclass and i.indisunique
               and not i.indisprimary and i.indexrelid not in (v_name, v_night)) then
    raise exception 'Self-test: want_to_do has an unexpected unique index';
  end if;
end $$;

-- The app reads 23505 conflicts through PostgREST; reload its schema cache now.
notify pgrst, 'reload schema';

commit;
