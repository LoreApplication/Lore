-- Changing who was at which place of a night writes a tag for each place. The "tagged you in a night" push
-- goes once for a night and a person, by lore_private.tag_push_log, but people tagged before that table
-- (20261229160000) aren't in it, so the first change to their places could tell them again. This puts them in.
-- Nothing in the app waits for it. Safe to run again.
insert into lore_private.tag_push_log (night_id, user_id, pushed_at)
select t.night_id, t.tagged_user_id, min(t.created_at)
from public.night_tags t
-- One from just now may still have its push to come.
where t.created_at < now() - interval '1 hour'
group by t.night_id, t.tagged_user_id
on conflict (night_id, user_id) do nothing;
