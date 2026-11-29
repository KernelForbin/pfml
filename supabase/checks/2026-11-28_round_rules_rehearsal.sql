-- A rehearsal of each round's own rules, run by the real database and then
-- undone: nothing it does is kept. Run it in the Supabase SQL Editor after
-- supabase/migrations/2026-11-28_round_rules.sql (README, Each round's own
-- rules). It always ends in an error, on purpose, because an error rolls
-- everything back:
--
--   "Rehearsal passed: 12 checks held. Nothing was kept."  every rule held
--   "Rehearsal FAILED: ..."                               says which didn't
--
-- It plays the admin, signed in as them and as the 'authenticated' role, as
-- the site would, through one made-up season (season99) whose rounds open
-- in ten days, so every one of them is still ahead. It reads the rounds as
-- the database itself, since members read them only through
-- site_rounds_list(). All of it is rolled back.

do $$
declare
  a uuid; ca text;
  cb text;
  cc text;
  r1 uuid; r2 uuid; r3 uuid; r4 uuid; r5 uuid; r6 uuid;
  x public.site_rounds%rowtype;
  y public.site_rounds%rowtype;
  msg text;
  checks int := 0;
begin
  select user_id, competitor_id into a, ca from public.members where role = 'admin' order by created_at limit 1;
  select competitor_id into cb from public.members where role = 'member' order by created_at, user_id limit 1;
  select competitor_id into cc from public.members where role = 'member' order by created_at, user_id offset 1 limit 1;
  if a is null or cc is null then raise exception 'Rehearsal FAILED: it needs the admin and two other members'; end if;

  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', a, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';

  -- The season: 19 points, at most 5 on one, no downvotes, one song, every
  -- service, warn about repeats, 2 days to submit and 5 to vote. Round 2
  -- and Round 3 set some of their own.
  perform public.create_site_season(jsonb_build_object('key', 'season99', 'name', 'Rehearsal Own Rules', 'timing', 'steady',
    'point_budget', 19, 'max_per_track', 5, 'downvotes', 0, 'max_down_per_track', 0, 'songs_per_round', 1,
    'services', jsonb_build_array('spotify', 'youtube', 'soundcloud'), 'repeat_rule', 'warn',
    'submit_days', 2, 'vote_days', 5, 'first_playlist_at', now() + interval '10 days',
    'players', jsonb_build_array(ca, cb, cc),
    'rounds', jsonb_build_array(
      jsonb_build_object('name', 'O1'),
      jsonb_build_object('name', 'O2', 'rules', jsonb_build_object('point_budget', 10, 'max_per_track', 4, 'downvotes', 3,
        'max_down_per_track', 2, 'services', jsonb_build_array('youtube'), 'submit_days', 3)),
      jsonb_build_object('name', 'O3', 'rules', jsonb_build_object('repeat_rule', 'block_song', 'songs_per_round', 2, 'vote_days', 1)))));
  execute 'reset role';
  select id into r1 from public.site_rounds where season_key = 'season99' and name = 'O1';
  select id into r2 from public.site_rounds where season_key = 'season99' and name = 'O2';
  select id into r3 from public.site_rounds where season_key = 'season99' and name = 'O3';

  -- 1. A round without rules of its own has the season's.
  select * into x from public.site_rounds where id = r1;
  if (x.point_budget, x.max_per_track, x.downvotes, x.max_down_per_track, x.songs_per_round, x.services, x.repeat_rule)
     is distinct from (19::smallint, 5::smallint, 0::smallint, 0::smallint, 1::smallint, '{spotify,youtube,soundcloud}'::text[], 'warn')
     or x.submit_days is not null or x.vote_days is not null then
    raise exception 'Rehearsal FAILED: a round without its own rules didn''t take the season''s';
  end if;
  checks := checks + 1;

  -- 2. A round set up with its own keeps them, and the season's for the rest.
  select * into x from public.site_rounds where id = r2;
  if (x.point_budget, x.max_per_track, x.downvotes, x.max_down_per_track, x.songs_per_round, x.services, x.repeat_rule, x.submit_days)
     is distinct from (10::smallint, 4::smallint, 3::smallint, 2::smallint, 1::smallint, '{youtube}'::text[], 'warn', 3::smallint) then
    raise exception 'Rehearsal FAILED: Round 2 didn''t keep its own rules';
  end if;
  select * into y from public.site_rounds where id = r3;
  if (y.repeat_rule, y.songs_per_round, y.vote_days, y.point_budget) is distinct from ('block_song', 2::smallint, 1::smallint, 19::smallint) then
    raise exception 'Rehearsal FAILED: Round 3 didn''t keep its own rules';
  end if;
  checks := checks + 1;

  -- 3. The rounds are laid out with their own days: Round 2 takes 3 to
  --    submit, Round 3 one to vote.
  select * into x from public.site_rounds where id = r1;
  select * into y from public.site_rounds where id = r2;
  if y.opens_at <> x.voting_closes_at or y.closes_at <> public.site_add_days(y.opens_at, 3)
     or y.voting_closes_at <> public.site_add_days(y.closes_at, 5) then
    raise exception 'Rehearsal FAILED: Round 2 wasn''t laid out with its own days to submit';
  end if;
  select * into x from public.site_rounds where id = r3;
  if x.opens_at <> y.voting_closes_at or x.voting_closes_at <> public.site_add_days(x.closes_at, 1) then
    raise exception 'Rehearsal FAILED: Round 3 wasn''t laid out with its own day to vote';
  end if;
  checks := checks + 1;

  -- 4. The setup refuses a round's days out of range.
  execute 'set local role authenticated';
  begin
    perform public.create_site_season(jsonb_build_object('key', 'season98', 'name', 'Rehearsal Bad Days',
      'first_playlist_at', now() + interval '10 days', 'players', jsonb_build_array(ca, cb),
      'rounds', jsonb_build_array(jsonb_build_object('name', 'B1', 'rules', jsonb_build_object('submit_days', 20)))));
    raise exception 'Rehearsal FAILED: a round with 20 days to submit was set up';
  exception when others then
    get stacked diagnostics msg = message_text;
    if msg not like 'A round takes 1 to 14 days%' then raise exception 'Rehearsal FAILED: bad days: %', msg; end if;
  end;
  checks := checks + 1;

  -- 5. A commissioner gives Round 1 its own downvotes after the setup, in
  --    its editor (a change to the round itself, as the page sends it).
  execute 'set local role authenticated';
  update public.site_rounds set downvotes = 4, max_down_per_track = 4 where id = r1;
  execute 'reset role';
  if (select downvotes from public.site_rounds where id = r1) <> 4 then
    raise exception 'Rehearsal FAILED: the round''s own downvotes didn''t save';
  end if;
  checks := checks + 1;

  -- The season changes nearly everything.
  execute 'set local role authenticated';
  perform public.update_site_season('season99', jsonb_build_object('point_budget', 25, 'max_per_track', 8, 'downvotes', 2,
    'max_down_per_track', 1, 'services', jsonb_build_array('spotify', 'soundcloud'), 'repeat_rule', 'off',
    'songs_per_round', 3, 'nonvoters_keep_points', true));
  execute 'reset role';

  -- 6. Round 1 follows everything it hadn't set, and keeps its downvotes.
  select * into x from public.site_rounds where id = r1;
  if (x.point_budget, x.max_per_track, x.nonvoters_keep_points, x.songs_per_round, x.services, x.repeat_rule)
     is distinct from (25::smallint, 8::smallint, true, 3::smallint, '{spotify,soundcloud}'::text[], 'off') then
    raise exception 'Rehearsal FAILED: Round 1 didn''t follow the season''s change';
  end if;
  if (x.downvotes, x.max_down_per_track) is distinct from (4::smallint, 4::smallint) then
    raise exception 'Rehearsal FAILED: Round 1 lost its own downvotes to the season''s';
  end if;
  checks := checks + 1;

  -- 7. Round 2 keeps its points, downvotes and services, and follows the
  --    repeat rule, songs and penalty it never set.
  select * into x from public.site_rounds where id = r2;
  if (x.point_budget, x.max_per_track, x.downvotes, x.max_down_per_track, x.services)
     is distinct from (10::smallint, 4::smallint, 3::smallint, 2::smallint, '{youtube}'::text[]) then
    raise exception 'Rehearsal FAILED: Round 2 lost its own rules to the season''s';
  end if;
  if (x.repeat_rule, x.songs_per_round, x.nonvoters_keep_points) is distinct from ('off', 3::smallint, true) then
    raise exception 'Rehearsal FAILED: Round 2 didn''t follow what it never set';
  end if;
  checks := checks + 1;

  -- 8. Round 3 keeps its repeat rule and songs, and follows the points.
  select * into x from public.site_rounds where id = r3;
  if (x.repeat_rule, x.songs_per_round, x.point_budget, x.max_per_track, x.downvotes)
     is distinct from ('block_song', 2::smallint, 25::smallint, 8::smallint, 2::smallint) then
    raise exception 'Rehearsal FAILED: Round 3 didn''t keep its own and follow the rest';
  end if;
  checks := checks + 1;

  -- 9. A round added at the end with its own points and days: its most on
  --    one song is held to its points, and it takes its own days.
  execute 'set local role authenticated';
  r4 := public.add_site_season_round('season99', 'O4', '', jsonb_build_object('point_budget', 6, 'submit_days', 4));
  execute 'reset role';
  select * into x from public.site_rounds where id = r4;
  select * into y from public.site_rounds where id = r3;
  if (x.point_budget, x.max_per_track, x.submit_days, x.downvotes) is distinct from (6::smallint, 6::smallint, 4::smallint, 2::smallint)
     or x.opens_at <> y.voting_closes_at or x.closes_at <> public.site_add_days(x.opens_at, 4) then
    raise exception 'Rehearsal FAILED: a round added with its own points and days didn''t keep them';
  end if;
  checks := checks + 1;

  -- 10. Called as before, with no rules, a round added takes the season's.
  execute 'set local role authenticated';
  r5 := public.add_site_season_round('season99', 'O5', '');
  execute 'reset role';
  select * into x from public.site_rounds where id = r5;
  if (x.point_budget, x.max_per_track, x.downvotes, x.repeat_rule) is distinct from (25::smallint, 8::smallint, 2::smallint, 'off')
     or x.submit_days is not null then
    raise exception 'Rehearsal FAILED: a round added without rules didn''t take the season''s';
  end if;
  execute 'set local role authenticated';
  begin
    perform public.add_site_season_round('season99', 'O6', '', jsonb_build_object('vote_days', 0));
    raise exception 'Rehearsal FAILED: a round with 0 days to vote was added';
  exception when others then
    get stacked diagnostics msg = message_text;
    if msg not like 'A round takes 1 to 14 days%' then raise exception 'Rehearsal FAILED: bad days: %', msg; end if;
  end;
  execute 'reset role';
  checks := checks + 1;

  -- 11. A round with fewer points of its own, following the season's most
  --     on one song, is held to its points when the season's goes up.
  execute 'set local role authenticated';
  r6 := public.add_site_season_round('season99', 'O6', '', jsonb_build_object('point_budget', 10));
  perform public.update_site_season('season99', jsonb_build_object('max_per_track', 12));
  execute 'reset role';
  select * into x from public.site_rounds where id = r6;
  if (x.point_budget, x.max_per_track) is distinct from (10::smallint, 10::smallint) then
    raise exception 'Rehearsal FAILED: a round''s most on one song went past its points (% of %)', x.max_per_track, x.point_budget;
  end if;
  if (select max_per_track from public.site_rounds where id = r5) <> 12 then
    raise exception 'Rehearsal FAILED: a round on the season''s most on one song didn''t follow it';
  end if;
  checks := checks + 1;

  -- 12. Turning the season's downvotes off reaches the rounds following
  --     them, and not Round 2's own.
  execute 'set local role authenticated';
  perform public.update_site_season('season99', jsonb_build_object('downvotes', 0, 'max_down_per_track', 0));
  execute 'reset role';
  if (select downvotes from public.site_rounds where id = r5) <> 0
     or (select (downvotes, max_down_per_track) from public.site_rounds where id = r2) is distinct from (3::smallint, 2::smallint) then
    raise exception 'Rehearsal FAILED: turning the season''s downvotes off didn''t reach the right rounds';
  end if;
  checks := checks + 1;

  raise exception 'Rehearsal passed: % checks held. Nothing was kept.', checks;
end $$;
