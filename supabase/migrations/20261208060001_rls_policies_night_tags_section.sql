-- APPLIED to uuvmkntzriiwnrqbjdtg on 2026-12-08.
-- Section 9 of 20261208050000_rls_policies.sql, re-run after night_tags exists.
-- (Re-running the whole RLS file would also drop 20261208050100's stops policies.)
do $$
declare
  v_shape_ok boolean;
begin
  if to_regclass('public.night_tags') is null then
    raise notice 'public.night_tags does not exist; skipping its policy.';
    return;
  end if;
  select count(*) filter (where c.column_name in ('night_id', 'tagged_user_id', 'tagged_by')) = 3
  into v_shape_ok
  from information_schema.columns c
  where c.table_schema = 'public' and c.table_name = 'night_tags';
  if not coalesce(v_shape_ok, false) then
    raise warning 'public.night_tags lacks night_id, tagged_user_id or tagged_by; no tag policy created';
    return;
  end if;
  execute 'alter table public.night_tags enable row level security';
  execute 'drop policy if exists night_tags_insert_owner on public.night_tags';
  execute $p$
    create policy night_tags_insert_owner on public.night_tags
      for insert to authenticated
      with check (
        tagged_by = (select auth.uid())
        and exists (select 1 from public.nights n
                    where n.id = night_tags.night_id and n.user_id = (select auth.uid()))
      )
  $p$;
  execute 'grant insert on public.night_tags to authenticated';
end $$;

notify pgrst, 'reload schema';
