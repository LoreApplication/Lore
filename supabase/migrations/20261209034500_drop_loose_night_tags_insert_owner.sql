-- night_tags had two permissive INSERT policies. Permissive policies are OR'd, so the looser
-- night_tags_insert_owner (owner check only) let a night's owner attach a stop_id from someone
-- else's night, bypassing night_tags_insert's "stop belongs to this night" check.
-- night_tags_insert already covers the owner check, so the loose copy goes.
drop policy if exists night_tags_insert_owner on public.night_tags;
