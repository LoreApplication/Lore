-- supabase/tests/change_stop_place.sql
--
-- pgTAP tests for supabase/migrations/20261227230000_change_stop_place.sql: the owner changes a saved
-- stop's place. Never live: a local stack or a branch DB, as postgres (`supabase test db`). One
-- transaction, undone by the final ROLLBACK.
--
-- People: M (1) the caller, S (2) and J (3) friends whose stops are linked to M's, X (4) a stranger.
-- M's night n1 has stops 1 (Dante, S and J linked to it, the group named after it), 2 (Smalls, linked
-- in a group of its own name) and 3 (Sam's apartment, private). S's stop 11 and J's stop 12 are Dante;
-- S's 13 is Smalls. A photo and S's tag are on stop 1.

begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;

select plan(30);

create function pg_temp.u(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-a000-000000d9' || lpad(n::text, 4, '0'))::uuid;
$$;
create function pg_temp.n(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-b000-000000d9' || lpad(n::text, 4, '0'))::uuid;
$$;
create function pg_temp.s(n integer) returns uuid language sql immutable as $$
  select ('00000000-0000-4000-c000-000000d9' || lpad(n::text, 4, '0'))::uuid;
$$;

-- One value, asked as this person ('ERROR <code>' when refused).
create function pg_temp.ask(p_caller integer, p_sql text, p_role text default 'authenticated')
returns text language plpgsql as $$
declare
  v_me text := current_user;
  v text;
begin
  perform set_config('request.jwt.claims',
                     json_strip_nulls(json_build_object('sub', case when p_caller is null then null else pg_temp.u(p_caller) end,
                                                        'role', p_role))::text, true);
  begin
    execute format('set local role %I', p_role);
    execute p_sql into v;
  exception when others then
    v := 'ERROR ' || sqlstate;
  end;
  execute format('set local role %I', v_me);
  perform set_config('request.jwt.claims', '', true);
  return v;
end $$;

create function pg_temp.change(p_caller integer, p_stop integer, p_name text, p_subtype text default 'Bar',
                               p_lat double precision default 40.75, p_lng double precision default -73.98,
                               p_category text default 'drinks', p_role text default 'authenticated')
returns text language sql as $$
  select pg_temp.ask(p_caller, format('select public.set_stop_place(%L, %L, %L, %L, %L, %L, %L)::text',
                                      pg_temp.s(p_stop), p_name, p_category, p_subtype, 'New York, NY', p_lat, p_lng), p_role);
$$;

create function pg_temp.place(p_stop integer) returns text language sql as $$
  select concat_ws('|', name, category, subtype, area, latitude, longitude, place_kind)
  from public.stops where id = pg_temp.s(p_stop);
$$;
create function pg_temp.grp(p_stop integer) returns uuid language sql as $$
  select linked_group_id from public.stops where id = pg_temp.s(p_stop);
$$;

insert into auth.users (id, email)
select pg_temp.u(n), 'csp-' || n || '@test.local' from generate_series(1, 4) n;
insert into public.invites (id, inviter_id, invitee_id, code_used)
select gen_random_uuid(), null, u.id, 'CSP-TEST' from auth.users u where u.email like 'csp-%@test.local';
insert into public.users (id, username)
select pg_temp.u(n), 'test_csp_' || n from generate_series(1, 4) n;
insert into public.nights (id, user_id, title, person, date, visibility)
select pg_temp.n(n), pg_temp.u(n), 'Night ' || n, '', to_char(current_date - 5, 'YYYY-MM-DD'), 'public'
from generate_series(1, 3) n;
insert into public.stops (id, night_id, name, category, subtype, area, highlight, sort_order, time_minutes,
                          latitude, longitude, bucket, category_rank, place_kind, linked_group_id)
values (pg_temp.s(1), pg_temp.n(1), 'Dante', 'drinks', 'Bar', 'New York, NY', true, 0, 1260, 40.7288, -74.0018, 'loved', 0, 'venue', pg_temp.s(1)),
       (pg_temp.s(2), pg_temp.n(1), 'Smalls', 'drinks', 'Bar', 'New York, NY', false, 1, 1320, 40.7343, -74.0027, 'fine', 1, 'venue', pg_temp.s(2)),
       (pg_temp.s(3), pg_temp.n(1), 'Sam''s apartment', 'other', 'Someone''s place', null, false, 2, 60, null, null, 'fine', 0, 'private', null),
       (pg_temp.s(11), pg_temp.n(2), 'Dante', 'drinks', 'Bar', 'New York, NY', false, 0, 1260, 40.7288, -74.0018, 'fine', 0, 'venue', pg_temp.s(1)),
       (pg_temp.s(12), pg_temp.n(3), 'Dante', 'drinks', 'Bar', 'New York, NY', false, 0, 1260, 40.7288, -74.0018, 'meh', 0, 'venue', pg_temp.s(1)),
       (pg_temp.s(13), pg_temp.n(2), 'Smalls', 'drinks', 'Bar', 'New York, NY', false, 1, 1320, 40.7343, -74.0027, 'fine', 1, 'venue', pg_temp.s(2));
insert into public.night_tags (night_id, tagged_user_id, tagged_by, stop_id)
values (pg_temp.n(1), pg_temp.u(2), pg_temp.u(1), pg_temp.s(1));
insert into public.night_photos (night_id, user_id, stop_id, url)
values (pg_temp.n(1), pg_temp.u(1), pg_temp.s(1),
        pg_temp.u(1) || '/' || pg_temp.n(1) || '/' || pg_temp.s(1) || '/p1.jpg');

-- Refused, or nothing to do.
select is(pg_temp.ask(1, 'select public.set_stop_place(null, null, null, null, null, null, null)::text'), 'false',
          'no stop: false, which is how the app asks whether this is live');
select is(pg_temp.change(null, 1, 'Mezzrow', p_role => 'anon'), 'ERROR 42501', 'anon can''t');
select is(pg_temp.change(null, 1, 'Mezzrow'), 'ERROR 42501', 'nobody signed in: refused');
select is(pg_temp.change(4, 1, 'Mezzrow'), 'false', 'a stranger can''t change M''s stop');
select is(pg_temp.change(2, 1, 'Mezzrow'), 'false', 'nor can S, tagged at it and linked to it');
select is(pg_temp.change(1, 11, 'Mezzrow'), 'false', 'M can''t change S''s stop');
select is(pg_temp.change(1, 1, '  '), 'ERROR 22023', 'a place needs a name');
select is(pg_temp.change(1, 1, 'Mezzrow', p_lng => null), 'ERROR 22023', 'half a map spot');
select is(pg_temp.place(1), 'Dante|drinks|Bar|New York, NY|40.7288|-74.0018|venue', 'nothing changed so far');

-- The same place again: its links stay.
select is(pg_temp.change(1, 1, 'dante ', p_lat => 40.7289, p_lng => -74.0019), 'true', 'the same place, spelled and pinned a little differently');
select is(pg_temp.grp(1), pg_temp.s(1), 'still linked');

-- Another place.
select is(pg_temp.change(1, 1, 'Via Carota', 'Restaurant', 40.7332, -74.0036, 'dinner'), 'true', 'M changes Dante to Via Carota');
select is(pg_temp.place(1), 'Via Carota|dinner|Restaurant|New York, NY|40.7332|-74.0036|venue', 'the whole place, together');
select is((select concat_ws('|', highlight, sort_order, time_minutes, bucket, category_rank) from public.stops where id = pg_temp.s(1)),
          't|0|1260|loved|0', 'time, order, star, take and rank stay');
select is((select count(*)::int from public.night_photos where stop_id = pg_temp.s(1)), 1, 'its photo stays');
select is((select count(*)::int from public.night_tags where stop_id = pg_temp.s(1)), 1, 'S is still tagged there');
select is(pg_temp.grp(1), null, 'it leaves the group');
select is(pg_temp.place(11), 'Dante|drinks|Bar|New York, NY|40.7288|-74.0018|venue', 'S''s own stop stays Dante');
select is(pg_temp.grp(11), pg_temp.grp(12), 'S and J stay linked to each other');
select ok(pg_temp.grp(11) is not null and pg_temp.grp(11) <> pg_temp.s(1), 'under a name that isn''t M''s stop');
select is(pg_temp.change(1, 1, 'Via Carota', 'Restaurant', 40.7332, -74.0036, 'dinner'), 'true', 'again: no error');

-- To someone's place.
select is(pg_temp.change(1, 2, 'Lee''s place', 'Someone''s place'), 'true', 'M changes Smalls to someone''s place');
select is(pg_temp.place(2), 'Lee''s place|drinks|Someone''s place|New York, NY|private', 'its map spot is cleared, whatever was sent');
select is(pg_temp.grp(2), null, 'and it leaves the group');
select is(pg_temp.ask(4, format('select count(*)::text from public.stops where id = %L', pg_temp.s(2))), '0', 'X can''t read it');
select is(pg_temp.ask(3, format('select count(*)::text from public.stops where id = %L', pg_temp.s(2))), '0', 'nor can J');
select is(pg_temp.ask(1, format('select name from public.stops where id = %L', pg_temp.s(2))), 'Lee''s place', 'M can');

-- And back to a venue.
select is(pg_temp.change(1, 3, 'Mezzrow', p_lat => 40.7345, p_lng => -74.0029), 'true', 'someone''s place to a bar');
select is(pg_temp.place(3), 'Mezzrow|drinks|Bar|New York, NY|40.7345|-74.0029|venue', 'a venue on the map');
select is(pg_temp.change(1, 3, 'Mezzrow', p_lat => null, p_lng => null), 'true', 'a typed name with no spot');

select * from finish();
rollback;
