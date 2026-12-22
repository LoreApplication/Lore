-- DRAFT, not applied. Moderation queue: open reports, oldest first, with their age, so
-- the Terms' 24-hour review promise can be kept from the Supabase SQL editor.
-- Lives in lore_private (not exposed through the API); no app role can read it.

create or replace view lore_private.open_reports
with (security_invoker = true)
as
select r.id,
       r.created_at,
       now() - r.created_at as age,
       r.target_type,
       r.reason,
       r.note,
       reporter.username as reporter,
       target.username as target_user,
       r.target_night_id,
       r.target_comment_id,
       r.snapshot
from public.reports r
left join public.users reporter on reporter.id = r.reporter_id
left join public.users target on target.id = r.target_user_id
where r.status = 'open'
order by r.created_at;

revoke all on lore_private.open_reports from public, anon, authenticated;

-- Daily check:   select * from lore_private.open_reports;
-- Close one:     update public.reports
--                set status = 'reviewed', reviewed_at = now(), review_note = '...'
--                where id = '...';
