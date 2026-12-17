-- release_device_token: lets a phone remove its own push-token row when nobody is signed in.
--
-- NOT APPLIED. Draft for Ben's side to review, run the DB tests on and apply (#298-10). Nothing in
-- the app or CI applies it. Safe to re-run.
--
-- Why: log out deletes this phone's device_tokens row with the session it is ending. If the app is
-- killed (or offline) before that lands, the row stays and the old account keeps getting pushes on
-- this phone. The app notes the token and account in a record (no credential), and at the next
-- launch, with nobody signed in, it has no session to delete with. Row level security only lets
-- the owner delete, so this function does the one delete the app needs, by the token alone.
--
-- Who can call it: anon and authenticated. Nothing is returned (no "was it there" answer), and a
-- malformed token does nothing. Deleting a row needs the token itself: 32 to 512 hex characters
-- that only the phone and the table know, and nobody can select another person's rows. The worst
-- anyone holding a token can do is stop pushes to that device, which is what log out is for.
-- It writes nothing, and it can't touch any other table or column.

begin;

create or replace function public.release_device_token(p_token text)
returns void
language plpgsql
volatile
security definer
set search_path = pg_catalog, public
as $$
begin
  -- Same shape the table allows (device_tokens_token_is_hex): anything else can't be a row.
  if p_token is null or p_token !~ '^[0-9a-f]+$' or length(p_token) not between 32 and 512 then
    return;
  end if;
  delete from public.device_tokens where token = p_token;
end;
$$;

comment on function public.release_device_token(text) is
  'Deletes the device_tokens row for this exact token. For a log out that was cut short: no session needed. Returns nothing.';

revoke execute on function public.release_device_token(text) from public;
grant execute on function public.release_device_token(text) to anon, authenticated, service_role;

notify pgrst, 'reload schema';

commit;
