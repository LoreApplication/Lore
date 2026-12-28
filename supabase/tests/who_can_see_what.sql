-- supabase/tests/who_can_see_what.sql
--
-- pgTAP tests for who can see what, across every migration: the rules the app puts into words
-- (WhoCanSee.swift in LoreCore, docs/who-can-see-what.md). If one of these changes, so do the words.
-- No migration of its own. Never live: a local stack or a branch DB, as postgres
-- (`supabase test db`). One transaction, undone by the final ROLLBACK.
--
-- People: pg_temp.u(n) = 00000000-0000-4000-a000-000000d4XXXX.
--   1 Ava   public account                    5 Max   private account, tagged by 1 and by 6
--   2 Sam   follows Ava                       6 Kit   private account, follows Max and Jo
--   3 Jo    tagged by 1 and by 6, follows nobody    7 Lee   follows Kit
--   4 Zed   on Lore, no connection
-- Nights: 1 Ava's, with Jo and Max. 2 Ava's, Only me, with Jo. 3 Kit's, with Jo and Max.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(39);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d4' || lpad(n::text, 4, '0'))::uuid;
$$;
create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000d4' || lpad(n::text, 4, '0'))::uuid;
$$;

-- One value, asked as this person (null: nobody signed in). 'ERROR <code>' when refused.
create function pg_temp.ask(p_caller integer, p_sql text) returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_caller is null then null else pg_temp.u(p_caller) end,
                                                        'role', case when p_caller is null then 'anon' else 'authenticated' end))::text, true);
  begin
    execute format('set local role %I', case when p_caller is null then 'anon' else 'authenticated' end);
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

-- "1 1 1": how many of a night, its stops and its photos this person can read.
create function pg_temp.sees(p_caller integer, p_night integer) returns text language sql as $$
  select pg_temp.ask(p_caller, format(
    'select (select count(*) from public.nights where id = %1$L) || '' '' ||
            (select count(*) from public.stops where night_id = %1$L) || '' '' ||
            (select count(*) from public.night_photos where night_id = %1$L)', pg_temp.n(p_night)));
$$;
-- "3,5": who this person can see was there, by number.
create function pg_temp.there(p_caller integer, p_night integer) returns text language sql as $$
  select pg_temp.ask(p_caller, format(
    'select coalesce(string_agg(right(t.tagged_user_id::text, 4)::int::text, '','' order by t.tagged_user_id), '''')
     from public.night_tags t where t.night_id = %L', pg_temp.n(p_night)));
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'wcs-' || n || '@test.local' from generate_series(1, 7) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'WCS-TEST' from auth.users u where u.email like 'wcs-%@test.local';
insert into public.users (id, username, display_name, bio)
select pg_temp.u(n), 'test_wcs_' || n, (array['Ava','Sam','Jo','Zed','Max','Kit','Lee'])[n], 'Bio ' || n
from generate_series(1, 7) n;

select is(pg_temp.ask(4, 'select is_private::text from public.users where id = auth.uid()'), 'false',
          'a new account is one anyone can follow');

insert into public.follows (follower_id, following_id) values
  (pg_temp.u(2), pg_temp.u(1)), (pg_temp.u(6), pg_temp.u(5)), (pg_temp.u(6), pg_temp.u(3)), (pg_temp.u(7), pg_temp.u(6));
update public.users set is_private = true where id in (pg_temp.u(5), pg_temp.u(6));

insert into public.nights (id, user_id, title, person, date, visibility, rank_index, bucket) values
  (pg_temp.n(1), pg_temp.u(1), 'WV Holiday Bar Crawl', '', to_char(current_date - 5, 'YYYY-MM-DD'), 'public', 0, 'loved'),
  (pg_temp.n(2), pg_temp.u(1), 'Dante', '', to_char(current_date - 4, 'YYYY-MM-DD'), 'private', 1, 'loved'),
  (pg_temp.n(3), pg_temp.u(6), 'Smalls', '', to_char(current_date - 3, 'YYYY-MM-DD'), 'public', 0, 'loved');
insert into public.stops (night_id, name, category, sort_order)
select pg_temp.n(n), 'Employees Only', 'bar', 0 from generate_series(1, 3) n;
insert into public.night_photos (night_id, user_id, url)
select n.id, n.user_id, n.user_id || '/' || n.id || '/a.jpg' from public.nights n
where n.id in (pg_temp.n(1), pg_temp.n(2), pg_temp.n(3));

-- Anyone can add anyone to their own night: the server asks for no follow between them.
select is(pg_temp.ask(1, format('with t as (insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
          (%1$L, %3$L, %5$L), (%1$L, %4$L, %5$L), (%2$L, %3$L, %5$L) returning 1) select count(*)::text from t',
          pg_temp.n(1), pg_temp.n(2), pg_temp.u(3), pg_temp.u(5), pg_temp.u(1))), '3', 'Ava adds Jo and Max, who don''t follow her');
select is(pg_temp.ask(6, format('with t as (insert into public.night_tags (night_id, tagged_user_id, tagged_by) values
          (%1$L, %2$L, %4$L), (%1$L, %3$L, %4$L) returning 1) select count(*)::text from t',
          pg_temp.n(3), pg_temp.u(3), pg_temp.u(5), pg_temp.u(6))), '2', 'Kit adds Jo and Max');
select matches(pg_temp.ask(4, format('with t as (insert into public.night_tags (night_id, tagged_user_id, tagged_by)
          values (%L, %L, %L) returning 1) select count(*)::text from t', pg_temp.n(1), pg_temp.u(4), pg_temp.u(4))), '^ERROR',
          'nobody puts themselves on someone''s night');

-- A night on an account anyone can follow: followers and the people on it.
select is(pg_temp.sees(2, 1), '1 1 1', 'a follower sees the night, its stops and photos');
select is(pg_temp.sees(3, 1), '1 1 1', 'so does someone on it who doesn''t follow');
select is(pg_temp.sees(4, 1), '0 0 0', 'someone who does neither doesn''t');
select is(pg_temp.sees(null, 1), 'ERROR 42501', 'anyone signed out is refused');
select is(pg_temp.ask(2, format('select rank_index::text || bucket from public.nights where id = %L', pg_temp.n(1))), '0loved',
          'its rank comes with it: scores are worked out from these');

-- Only me: nobody else.
select is(pg_temp.sees(1, 2), '1 1 1', 'Only me: its owner sees it');
select is(pg_temp.sees(2, 2), '0 0 0', 'Only me: not a follower');
select is(pg_temp.sees(3, 2), '0 0 0', 'Only me: not someone on it');
select is(pg_temp.there(3, 2), '', 'Only me: nor that they are on it');
select is(pg_temp.ask(4, format('select public.public_night(%L)::text', pg_temp.n(2))), null, 'Only me: no link opens it');
select is(pg_temp.ask(1, format('select public.night_share_token(%L, ''link'')', pg_temp.n(2))), null, 'Only me: no link can be made');

-- A private account's night: its followers. Someone on it only if they follow.
select is(pg_temp.sees(7, 3), '1 1 1', 'private account: a follower sees it');
select is(pg_temp.sees(3, 3), '0 0 0', 'private account: someone on it who doesn''t follow doesn''t');

-- Being on someone's night: their followers see it, private account or not.
select is(pg_temp.there(2, 1), '3,5', 'Ava''s follower sees Jo and Max were there');
select is(pg_temp.ask(2, format('select display_name from public.public_profiles where id = %L', pg_temp.u(5))), 'Max',
          'by name, though Max is private and Sam doesn''t follow him');
select is(pg_temp.there(7, 3), '3,5', 'Kit''s follower sees Jo was there');
select is(pg_temp.there(4, 1), '', 'someone else doesn''t');
select is(pg_temp.there(3, 3), '3', 'Jo can''t open Kit''s night, but can find out they are on it');

-- Told: Activity has it only when you can open the night.
select is(pg_temp.ask(3, format('select count(*)::text from public.my_activity() where kind = ''tag'' and night_id = %L', pg_temp.n(1))), '1',
          'Jo''s Activity says Ava added them');
select is(pg_temp.ask(3, format('select count(*)::text from public.my_activity() where kind = ''tag'' and night_id = %L', pg_temp.n(3))), '0',
          'it says nothing of Kit''s night, which Jo can''t open');

-- Links. A stranger on Lore, then the App Clip (its function asks for whoever holds the link).
select ok(pg_temp.ask(4, format('select public.public_night(%L)::text', pg_temp.n(1))) like '%Employees Only%', 'a night''s id opens its public version');
select ok(pg_temp.ask(4, format('select public.public_night(%L)::text', pg_temp.n(1))) like '%test_wcs_3%', 'which names Jo');
select ok(pg_temp.ask(4, format('select public.public_night(%L)::text', pg_temp.n(1))) not like '%Max%', 'and only counts Max, who is private');
select is(pg_temp.ask(4, format('select public.public_night(%L)::text', pg_temp.n(3))), null, 'a private account''s night has none');
create temp table links on commit drop as
  select 1 as n, pg_temp.ask(1, format('select public.night_share_token(%L, ''link'')', pg_temp.n(1))) as t
  union all select 3, pg_temp.ask(6, format('select public.night_share_token(%L, ''link'')', pg_temp.n(3)));
select ok(public.clip_night(pg_temp.n(1), (select t from links where n = 1))::text like '%"Jo"%',
          'the App Clip: anyone holding the link sees the night, and Jo');
select ok(public.clip_night(pg_temp.n(1), (select t from links where n = 1))::text not like '%Max%', 'never Max');
select ok(public.clip_night(pg_temp.n(3), (select t from links where n = 3))::text like '%Employees Only%',
          'a private account''s own link opens its night too');
select is(public.clip_night(pg_temp.n(1))::text, null, 'no link, nothing');

-- Your profile: name, photo and bio for anyone on Lore, private or not. Your nights and people aren't.
select is(pg_temp.ask(4, format('select display_name || '' '' || bio from public.friend_profile(%L)', pg_temp.u(5))), 'Max Bio 5',
          'a stranger sees a private account''s name and bio');
select is(pg_temp.ask(4, format('select jsonb_array_length(public.profile_people(%L) -> ''members'')::text', pg_temp.u(1))), '0',
          'who Ava goes out with isn''t shown to someone who can''t open her nights');

-- Taking yourself off, even a night you can't open.
select is(pg_temp.ask(3, format('select public.leave_night(%L)::text', pg_temp.n(3))), '', 'Jo leaves Kit''s night');
select is(pg_temp.there(7, 3), '5', 'and Kit''s followers no longer see Jo was there');
select is(pg_temp.ask(6, format('with t as (insert into public.night_tags (night_id, tagged_user_id, tagged_by)
          values (%L, %L, %L) returning 1) select count(*)::text from t', pg_temp.n(3), pg_temp.u(3), pg_temp.u(6))), '0',
          'nor can Kit put Jo back');

-- Going private: who follows you stays, and an invite link still lets someone in.
update public.users set is_private = true where id = pg_temp.u(1);
select is(pg_temp.sees(2, 1), '1 1 1', 'once Ava is private, the people who follow her still see her nights');
select is(pg_temp.sees(3, 1), '0 0 0', 'and Jo, who doesn''t, no longer does');

select * from finish();
rollback;
