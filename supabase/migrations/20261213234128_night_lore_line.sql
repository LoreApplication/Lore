-- Copied from live migration history (supabase_migrations.schema_migrations) on Dec 15 2026
-- to align the repo with live. Everything below this header is the SQL live recorded for
-- 20261213234128_night_lore_line, unchanged. Already applied on live.

-- The lore line: one optional line about the night ("What's the story?"), written by the
-- night's owner on the log screen or later in Edit night, and shown as an attributed quote
-- on the night card, the night page and the share card:
--   “Insa at midnight was unreal” — Ben · 2:14 AM
--
-- Nights had no free-text field before this (title, person, date, score and the rank
-- columns only), so the line needs a column. Two nullable columns, nothing else:
--   lore_line     the line itself (null = none). The app keeps it to 120 characters as the
--                 phone counts them; the check allows 280 so an emoji the server counts as
--                 several code points never fails a save the app allowed.
--   lore_line_at  when the line was written, for the "· 2:14 AM" in its attribution.
--
-- No new policy: the columns sit on the night row, so they are read exactly where the night
-- is (nights_select_* and private nights, #132) and written only by the owner
-- (nights_update_own). Table-level SELECT/INSERT/UPDATE on nights already covers new
-- columns; the column grants below only keep the line writable if those are ever narrowed.
--
-- Written as a PR only. Ben's side applies it. Until it is applied, the app reads no lines
-- and a line that someone types doesn't save (Edit night says so).

alter table public.nights add column if not exists lore_line text null;
alter table public.nights add column if not exists lore_line_at timestamptz null;

do $$
begin
  if not exists (select 1 from pg_constraint k
                 where k.conrelid = 'public.nights'::regclass
                   and k.conname = 'nights_lore_line_length') then
    alter table public.nights
      add constraint nights_lore_line_length
      check (lore_line is null or char_length(lore_line) between 1 and 280);
  end if;
end $$;

comment on column public.nights.lore_line is
  'The night''s lore line ("What''s the story?"): one optional line by the owner, shown as a quote on the night. The app caps it at 120 characters.';
comment on column public.nights.lore_line_at is
  'When lore_line was written, for its attribution ("Ben · 2:14 AM"). Null when there is no line.';

grant insert (lore_line, lore_line_at), update (lore_line, lore_line_at) on public.nights to authenticated;
