-- A rehearsal of Secret Santa's database side, run by the real database and
-- then undone: nothing it does is kept, and nobody is told anything. Run it
-- in the Supabase SQL Editor after
-- supabase/migrations/2026-11-28_secret_santa.sql and what followed it, the
-- newest being 2026-11-30_secret_santa_wipe_by_draw.sql (README, Secret
-- Santa). It always ends in an error, on purpose, because an error rolls
-- everything back:
--
--   "Rehearsal passed: 16 checks held. Nothing was kept."  every rule held
--   "Rehearsal FAILED: ..."                               says which didn't
--
-- It plays the admin (A) and the first four members who are neither admin
-- nor commissioner (B, C, D and E): as the 'authenticated' role, signed in
-- as them, as the pages would; and as 'service_role', as the santa Edge
-- Function would with the secret key. The boxes are made-up stand-ins: the
-- real ones are sealed by the function, with a key this database never has.
-- It never shows an email address, even when a check fails.

do $$
declare
  a uuid; ca text;
  b uuid; cb text;
  c uuid; cc text;
  d uuid; cd text;
  e uuid; ce text;
  fake constant text := 'QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFB';
  pairs jsonb;
  n int;
  r record;
  checks int := 0;
  em_a text;   -- compared, never shown
  em_b text;
begin
  select user_id, competitor_id into a, ca from public.members where role = 'admin' order by created_at limit 1;
  select user_id, competitor_id into b, cb from public.members where role = 'member' order by created_at, user_id limit 1;
  select user_id, competitor_id into c, cc from public.members where role = 'member' order by created_at, user_id offset 1 limit 1;
  select user_id, competitor_id into d, cd from public.members where role = 'member' order by created_at, user_id offset 2 limit 1;
  select user_id, competitor_id into e, ce from public.members where role = 'member' order by created_at, user_id offset 3 limit 1;
  if a is null or e is null then raise exception 'Rehearsal FAILED: it needs the admin and four other members'; end if;
  pairs := jsonb_build_array(jsonb_build_object('giver', a, 'box', fake), jsonb_build_object('giver', b, 'box', fake),
                             jsonb_build_object('giver', c, 'box', fake), jsonb_build_object('giver', d, 'box', fake));

  -- 1. Signed in, nobody reads the tables, the admin included, nor calls
  --    what only the function may.
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    perform 1 from public.santa_pairs;
    raise exception 'Rehearsal FAILED: the admin read the pairs';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.santa_draws;
    raise exception 'Rehearsal FAILED: the admin read the draws table';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.member_messages;
    raise exception 'Rehearsal FAILED: the admin read the messages table';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.santa_boxes('x');
    raise exception 'Rehearsal FAILED: the admin called santa_boxes';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.santa_save('x', 'x', true, a, pairs);
    raise exception 'Rehearsal FAILED: the admin saved a draw without the function';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  checks := checks + 1;

  -- 2. As the function: only the admin draws, and needs 3 or more.
  execute 'set local role service_role';
  begin
    perform public.santa_save('rehearsal-dry', 'Rehearsal Dry', true, b, pairs);
    raise exception 'Rehearsal FAILED: a member drew';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'Only the admin can draw.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  begin
    perform public.santa_save('rehearsal-dry', 'Rehearsal Dry', true, a, jsonb_build_array(pairs->0, pairs->1));
    raise exception 'Rehearsal FAILED: a draw of 2';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'A draw needs at least 3 players.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  checks := checks + 1;

  -- 3. A dry run tells only the admin: one inbox note, one push, one email.
  n := public.santa_save('rehearsal-dry', 'Rehearsal Dry', true, a, pairs);
  if n <> 4 then raise exception 'Rehearsal FAILED: the dry run saved % pairs', n; end if;
  execute 'reset role';
  if (select count(*) from public.member_messages where body like 'Names have been drawn for Rehearsal Dry.%') <> 1
     or not exists (select 1 from public.member_messages where user_id = a and body like 'Names have been drawn for Rehearsal Dry.%')
     or (select count(*) from public.site_push_notices where kind = 'santa' and pushed_at is null and body like 'Names have been drawn for Rehearsal Dry.%') <> 1
     or (select count(*) from public.santa_emails('rehearsal-dry')) <> 1 then
    raise exception 'Rehearsal FAILED: the dry run told someone besides the admin';
  end if;
  execute 'set local role service_role';
  checks := checks + 1;

  -- 4. The same draw can't be made twice; a box must look like one.
  begin
    perform public.santa_save('rehearsal-dry', 'Rehearsal Dry', true, a, pairs);
    raise exception 'Rehearsal FAILED: a draw was made twice';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'That draw has been made already.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  begin
    perform public.santa_save('rehearsal-bad', 'Rehearsal Bad', true, a,
      jsonb_build_array(pairs->0, pairs->1, jsonb_build_object('giver', c, 'box', 'Bob <b>')));
    raise exception 'Rehearsal FAILED: a box that isn''t one was kept';
  exception when check_violation then null;
  end;
  checks := checks + 1;

  -- 5. A real draw (A, B, C, D; not E) tells everyone in it, and nobody else.
  n := public.santa_save('rehearsal-real', 'Rehearsal Real', false, a, pairs);
  execute 'reset role';
  if (select count(distinct user_id) from public.member_messages where body like 'Names have been drawn for Rehearsal Real.%') <> 4
     or exists (select 1 from public.member_messages where user_id = e and body like 'Names have been drawn for Rehearsal Real.%')
     or (select count(*) from public.site_push_notices where kind = 'santa' and pushed_at is null and body like 'Names have been drawn for Rehearsal Real.%') <> 4
     or (select count(*) from public.santa_emails('rehearsal-real')) <> (select count(*) from auth.users u where u.id in (a, b, c, d) and u.email is not null) then
    raise exception 'Rehearsal FAILED: the real draw didn''t tell exactly its four';
  end if;
  execute 'set local role service_role';
  checks := checks + 1;

  -- 6. A member's boxes: the real draw's only, never the dry run's. (Only
  --    this rehearsal's draws are counted: the league's own are there too.)
  if (select count(*) from public.santa_box(b) where draw_id like 'rehearsal-%') <> 1
     or (select draw_id from public.santa_box(b) where draw_id like 'rehearsal-%') <> 'rehearsal-real'
     or (select count(*) from public.santa_box(a) where draw_id like 'rehearsal-%') <> 2 then
    raise exception 'Rehearsal FAILED: santa_box handed out the wrong boxes';
  end if;
  execute 'reset role';
  checks := checks + 1;

  -- 7. On the page: B sees the real draw as theirs; E, who isn't in it, sees
  --    nothing yet; neither sees the dry run.
  perform set_config('request.jwt.claim.sub', b::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  if (select count(*) from public.santa_status() where draw_id like 'rehearsal-%') <> 1
     or not (select mine from public.santa_status() where draw_id = 'rehearsal-real') then
    raise exception 'Rehearsal FAILED: B''s status is wrong';
  end if;
  perform set_config('request.jwt.claim.sub', e::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
  if exists (select 1 from public.santa_status() where draw_id like 'rehearsal-%') then
    raise exception 'Rehearsal FAILED: E saw a draw they aren''t in';
  end if;
  checks := checks + 1;

  -- 8. Inbox notes: each member reads only their own.
  if exists (select 1 from public.my_messages() where body like 'Names have been drawn for Rehearsal %') then
    raise exception 'Rehearsal FAILED: E read someone else''s note';
  end if;
  perform set_config('request.jwt.claim.sub', b::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', b, 'role', 'authenticated')::text, true);
  if (select count(*) from public.my_messages() where body like 'Names have been drawn for Rehearsal %') <> 1 then
    raise exception 'Rehearsal FAILED: B''s inbox note is missing, or more than one';
  end if;
  checks := checks + 1;

  -- 9. Only the admin lists, reveals or throws away a draw; the list says
  --    how many, never who.
  if exists (select 1 from public.santa_draws_list()) then
    raise exception 'Rehearsal FAILED: a member listed the draws';
  end if;
  begin
    perform public.santa_reveal('rehearsal-real');
    raise exception 'Rehearsal FAILED: a member revealed a draw';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'Only the admin can reveal a draw.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  begin
    perform public.santa_wipe('rehearsal-real');
    raise exception 'Rehearsal FAILED: a member threw a draw away';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'Only the admin can throw a draw away.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  if (select players from public.santa_draws_list() where id = 'rehearsal-real') <> 4 then
    raise exception 'Rehearsal FAILED: the admin''s list doesn''t count the draw';
  end if;
  execute 'reset role';
  checks := checks + 1;

  -- 10. Taking someone out (C): only for the admin; whoever had C (B, as the
  --     function would say) takes C's giftee, and is told it changed.
  execute 'set local role service_role';
  begin
    perform public.santa_take_out('rehearsal-real', b, c, b, fake);
    raise exception 'Rehearsal FAILED: a member took someone out';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'Only the admin can take someone out of a draw.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  select * into r from public.santa_take_out('rehearsal-real', a, c, b, 'QkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJC');
  execute 'reset role';
  if r.label <> 'Rehearsal Real' or r.dry_run or (r.email is null) <> ((select email from auth.users where id = b) is null)
     or exists (select 1 from public.santa_pairs where draw_id = 'rehearsal-real' and giver = c)
     or (select box from public.santa_pairs where draw_id = 'rehearsal-real' and giver = b) <> 'QkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJC'
     or (select count(*) from public.santa_pairs where draw_id = 'rehearsal-real') <> 3
     or not exists (select 1 from public.member_messages where user_id = b and body like 'There''s been a change to the Secret Santa drawing for Rehearsal Real.%') then
    raise exception 'Rehearsal FAILED: taking C out came out wrong';
  end if;
  checks := checks + 1;

  -- 11. A dry run's take-out tells nobody but its admin.
  execute 'set local role service_role';
  select * into r from public.santa_take_out('rehearsal-dry', a, d, c, fake);
  execute 'reset role';
  if r.email is not null or exists (select 1 from public.member_messages where user_id = c and body like '%Rehearsal Dry.%') then
    raise exception 'Rehearsal FAILED: a dry run''s take-out told a member';
  end if;
  checks := checks + 1;

  -- 12. Emailing again: the addresses of the picked players who give in the
  --     draw (A and B; not C, taken out; not E, never in it), the dry run's
  --     only its admin's, and none for a signed-in caller, the admin
  --     included. Compared, never shown.
  select u.email::text into em_a from auth.users u where u.id = a;
  select u.email::text into em_b from auth.users u where u.id = b;
  execute 'set local role service_role';
  if (select count(*) from public.santa_emails_for('rehearsal-real', array[ca, cb, cc, ce])) <> 2
     or exists (select 1 from public.santa_emails_for('rehearsal-real', array[ca, cb, cc, ce]) x
                 where x.email not in (em_a, em_b)
                    or x.label <> 'Rehearsal Real' or x.dry_run)
     or exists (select 1 from public.santa_emails_for('rehearsal-real', array[cc, ce]))
     or (select count(*) from public.santa_emails_for('rehearsal-dry', array[ca, cb])) <> 1
     or exists (select 1 from public.santa_emails_for('rehearsal-dry', array[ca, cb]) x
                 where x.email <> em_a or not x.dry_run) then
    raise exception 'Rehearsal FAILED: emailing again found the wrong people';
  end if;
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    perform public.santa_emails_for('rehearsal-real', array[ca]);
    raise exception 'Rehearsal FAILED: the admin read addresses without the function';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  checks := checks + 1;

  -- 13. Revealed, a draw shows to every member (E too) for 14 days, and
  --     can't change any more; a dry run's reveal still only to its admin.
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.santa_reveal('rehearsal-real');
  perform public.santa_reveal('rehearsal-dry');
  perform set_config('request.jwt.claim.sub', e::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', e, 'role', 'authenticated')::text, true);
  if not exists (select 1 from public.santa_status() where draw_id = 'rehearsal-real' and revealed_at is not null and not mine)
     or exists (select 1 from public.santa_status() where draw_id = 'rehearsal-dry') then
    raise exception 'Rehearsal FAILED: the reveal showed to the wrong people';
  end if;
  execute 'reset role';
  execute 'set local role service_role';
  begin
    perform public.santa_take_out('rehearsal-real', a, d, a, fake);
    raise exception 'Rehearsal FAILED: a revealed draw changed';
  exception when others then
    if sqlerrm like 'Rehearsal FAILED%' then raise; end if;
    if sqlerrm <> 'That draw has been revealed.' then raise exception 'Rehearsal FAILED: got "%"', sqlerrm; end if;
  end;
  if exists (select 1 from public.santa_emails_for('rehearsal-real', array[ca, cb])) then
    raise exception 'Rehearsal FAILED: a revealed draw still emails';
  end if;
  execute 'reset role';
  checks := checks + 1;

  -- 14. Every note carries its draw, and throwing a draw away takes its
  --     pairs and those notes with it. A note with no draw (one the
  --     migration couldn't place) stays, though it opens like the draw's.
  if (select count(*) from public.member_messages where draw_id = 'rehearsal-dry') <> 1
     or (select count(*) from public.member_messages where draw_id = 'rehearsal-real') <> 5
     or exists (select 1 from public.member_messages where body like '%Rehearsal %' and draw_id is null) then
    raise exception 'Rehearsal FAILED: a note doesn''t carry its draw';
  end if;
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  insert into public.member_messages (user_id, kind, body, link)
  values (a, 'santa', 'Names have been drawn for Rehearsal Dry. A note with no draw.', './#santa');
  execute 'set local role authenticated';
  perform public.santa_wipe('rehearsal-dry');
  execute 'reset role';
  if exists (select 1 from public.santa_pairs where draw_id = 'rehearsal-dry')
     or (select count(*) from public.member_messages where body like '%Rehearsal Dry%') <> 1
     or not exists (select 1 from public.member_messages where body = 'Names have been drawn for Rehearsal Dry. A note with no draw.')
     or not exists (select 1 from public.santa_pairs where draw_id = 'rehearsal-real')
     or (select count(*) from public.member_messages where draw_id = 'rehearsal-real') <> 5 then
    raise exception 'Rehearsal FAILED: throwing the dry run away came out wrong';
  end if;
  checks := checks + 1;

  -- 15. Two draws can share a label: a dry run named as the real draw,
  --     thrown away, takes its own note and leaves every one of the real
  --     draw's (as throwing away a "Round 13" dry run must, after the real
  --     Round 13 draw).
  execute 'set local role service_role';
  n := public.santa_save('rehearsal-twin', 'Rehearsal Real', true, a, pairs);
  execute 'reset role';
  if (select count(*) from public.member_messages where draw_id = 'rehearsal-twin') <> 1
     or (select count(*) from public.member_messages where body like 'Names have been drawn for Rehearsal Real.%') <> 5 then
    raise exception 'Rehearsal FAILED: the second draw of a label didn''t leave its own note';
  end if;
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.santa_wipe('rehearsal-twin');
  execute 'reset role';
  if exists (select 1 from public.santa_pairs where draw_id = 'rehearsal-twin')
     or exists (select 1 from public.santa_draws where id = 'rehearsal-twin')
     or (select count(*) from public.member_messages where draw_id = 'rehearsal-real') <> 5
     or (select count(distinct user_id) from public.member_messages where body like 'Names have been drawn for Rehearsal Real.%') <> 4
     or (select count(*) from public.member_messages where body like 'Names have been drawn for Rehearsal Real.%') <> 4
     or not exists (select 1 from public.member_messages where user_id = b and body like 'There''s been a change to the Secret Santa drawing for Rehearsal Real.%')
     or (select count(*) from public.santa_pairs where draw_id = 'rehearsal-real') <> 3 then
    raise exception 'Rehearsal FAILED: throwing away a draw took another draw''s notes, or left its own';
  end if;
  checks := checks + 1;

  -- 16. A stranger calls nothing.
  execute 'set local role anon';
  begin
    perform public.santa_status();
    raise exception 'Rehearsal FAILED: a stranger asked for a status';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.my_messages();
    raise exception 'Rehearsal FAILED: a stranger read messages';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';
  checks := checks + 1;

  raise exception 'Rehearsal passed: % checks held. Nothing was kept.', checks;
end
$$;
