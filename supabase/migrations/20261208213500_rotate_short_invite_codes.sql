-- APPLIED to uuvmkntzriiwnrqbjdtg on 2026-12-08 (~9:34 PM ET), as a one-off data change.
-- docs/security-rls.md: invite codes made before the RLS migration were a name prefix
-- plus four digits, guessable in minutes. This gives every such user the same kind of
-- code users_require_invite() now issues: 20 characters from a 32-symbol alphabet with
-- no 0/O/1/I (about 100 bits). Codes already shared stop working. Safe to re-run: it
-- only touches codes shorter than 16 characters. The app always fetches the current
-- code from the server (fetchMyInviteCode), so users see the new one right away.
do $$
declare
  r record;
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_bytes bytea; v_code text; v_i int;
begin
  for r in select id from public.users where invite_code is null or length(invite_code) < 16 loop
    loop
      v_bytes := decode(replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''), 'hex');
      v_code := ''; v_i := 0;
      while length(v_code) < 20 loop
        if v_i not in (6, 8, 22, 24) then
          v_code := v_code || substr(v_alphabet, (get_byte(v_bytes, v_i) % 32) + 1, 1);
        end if;
        v_i := v_i + 1;
      end loop;
      exit when not exists (select 1 from public.users u where u.invite_code = v_code);
    end loop;
    update public.users set invite_code = v_code where id = r.id;
  end loop;
end $$;
