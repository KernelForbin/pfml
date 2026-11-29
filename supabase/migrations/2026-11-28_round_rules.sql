-- Each round's own rules (2026-11-28; README, Each round's own rules): a
-- round starts from its season's settings (songs, points, most on one song,
-- the penalty, downvotes, services, the repeat rule, days), and whatever a
-- commissioner sets differently is that round's own. A change to the
-- season reaches only the rounds still on the season's setting, so a round
-- set to 3 downvotes keeps them when the season's change. A new round, in
-- the setup or added at the end, can carry its own from the start.
-- Run once in the SQL Editor. Nothing else changes: the rounds keep the
-- rules they have.

-- A season's change, as before, reaching only the rounds that still match
-- what the season was. A round's most on one song is held to its points,
-- and its most downvotes on one song to its downvotes.
create or replace function public.update_site_season(p_key text, p jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  o public.site_seasons%rowtype;
  s public.site_seasons%rowtype;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can change a season.';
  end if;
  select * into o from public.site_seasons where key = p_key for update;
  update public.site_seasons set
    name = btrim(coalesce(p->>'name', name)),
    description = btrim(coalesce(p->>'description', description)),
    point_budget = coalesce((p->>'point_budget')::smallint, point_budget),
    max_per_track = coalesce((p->>'max_per_track')::smallint, max_per_track),
    nonvoters_keep_points = coalesce((p->>'nonvoters_keep_points')::boolean, nonvoters_keep_points),
    timing = coalesce(p->>'timing', timing),
    submit_days = coalesce((p->>'submit_days')::smallint, submit_days),
    vote_days = coalesce((p->>'vote_days')::smallint, vote_days),
    songs_per_round = coalesce((p->>'songs_per_round')::smallint, songs_per_round),
    downvotes = coalesce((p->>'downvotes')::smallint, downvotes),
    max_down_per_track = coalesce((p->>'max_down_per_track')::smallint, max_down_per_track),
    services = coalesce((select array_agg(x) from jsonb_array_elements_text(p->'services') x), services),
    repeat_rule = coalesce(p->>'repeat_rule', repeat_rule)
   where key = p_key
  returning * into s;
  if not found then
    raise exception 'That season doesn''t exist.';
  end if;
  update public.site_rounds r set
    point_budget = n.budget,
    max_per_track = least(case when r.max_per_track = o.max_per_track then s.max_per_track else r.max_per_track end, n.budget),
    nonvoters_keep_points = case when r.nonvoters_keep_points = o.nonvoters_keep_points
                                 then s.nonvoters_keep_points else r.nonvoters_keep_points end,
    downvotes = n.down,
    max_down_per_track = least(case when r.max_down_per_track = o.max_down_per_track
                                    then s.max_down_per_track else r.max_down_per_track end, n.down),
    services = case when r.services @> o.services and r.services <@ o.services then s.services else r.services end,
    repeat_rule = case when r.repeat_rule = o.repeat_rule then s.repeat_rule else r.repeat_rule end
    from (select x.id,
                 case when x.point_budget = o.point_budget then s.point_budget else x.point_budget end as budget,
                 case when x.downvotes = o.downvotes then s.downvotes else x.downvotes end as down
            from public.site_rounds x where x.season_key = p_key) n
   where n.id = r.id and r.season_key = p_key and r.closed_at is null and now() < r.closes_at;
  update public.site_rounds set songs_per_round = s.songs_per_round
   where season_key = p_key and now() < opens_at and songs_per_round = o.songs_per_round;
  perform public.site_season_reschedule(p_key);
end;
$$;

-- Adds a round at the end of a season, as before, now with any rules of
-- its own (p_rules: the same keys as a season's, and its days; whatever's
-- left out is the season's).
drop function if exists public.add_site_season_round(text, text, text);
create or replace function public.add_site_season_round(p_key text, p_name text, p_prompt text, p_rules jsonb default '{}'::jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  s public.site_seasons%rowtype;
  last_vote timestamptz;
  opens timestamptz;
  closes timestamptz;
  sd smallint := (p_rules->>'submit_days')::smallint;
  vd smallint := (p_rules->>'vote_days')::smallint;
  budget smallint;
  down smallint;
  rid uuid;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can add a round.';
  end if;
  select * into s from public.site_seasons where key = p_key;
  if not found then
    raise exception 'That season doesn''t exist.';
  end if;
  if btrim(coalesce(p_name, '')) = '' then
    raise exception 'Give the round a name.';
  end if;
  if (select count(*) from public.site_rounds where season_key = p_key) >= 40 then
    raise exception 'A season can have at most 40 rounds.';
  end if;
  if (sd is not null and sd not between 1 and 14) or (vd is not null and vd not between 1 and 14) then
    raise exception 'A round takes 1 to 14 days to submit and 1 to 14 to vote.';
  end if;
  budget := coalesce((p_rules->>'point_budget')::smallint, s.point_budget);
  down := coalesce((p_rules->>'downvotes')::smallint, s.downvotes);
  select max(voting_closes_at) into last_vote from public.site_rounds where season_key = p_key;
  opens := greatest(now(), coalesce(last_vote, now()));
  closes := public.site_add_days(opens, coalesce(sd, s.submit_days));
  insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                  point_budget, max_per_track, nonvoters_keep_points,
                                  songs_per_round, downvotes, max_down_per_track, services, repeat_rule,
                                  submit_days, vote_days)
  values (p_key, btrim(coalesce(p_name, '')), btrim(coalesce(p_prompt, '')), opens, closes, true,
          public.site_add_days(closes, coalesce(vd, s.vote_days)),
          budget, least(coalesce((p_rules->>'max_per_track')::smallint, s.max_per_track), budget),
          coalesce((p_rules->>'nonvoters_keep_points')::boolean, s.nonvoters_keep_points),
          coalesce((p_rules->>'songs_per_round')::smallint, s.songs_per_round), down,
          least(coalesce((p_rules->>'max_down_per_track')::smallint, s.max_down_per_track), down),
          coalesce((select array_agg(x) from jsonb_array_elements_text(p_rules->'services') x), s.services),
          coalesce(p_rules->>'repeat_rule', s.repeat_rule), sd, vd)
  returning id into rid;
  return rid;
end;
$$;

-- Sets up a season, as before, and now each round may carry its own rules
-- and days ("rules", the same keys as add_site_season_round's). The rounds
-- are laid out with their own days, as site_season_reschedule lays them out.
create or replace function public.create_site_season(p jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  k text := p->>'key';
  s public.site_seasons%rowtype;
  first_close timestamptz;
  item jsonb;
  own jsonb;
  opens timestamptz;
  closes timestamptz;
  prev_vote timestamptz;
  sd smallint;
  vd smallint;
  budget smallint;
  down smallint;
  rid uuid;
  n int := 0;
begin
  if not public.is_commissioner() then
    raise exception 'Only the admin or a commissioner can set up a season.';
  end if;
  if k is null or k !~ '^season[0-9]+$' or substring(k from 7)::int < 4 then
    raise exception 'A season set up on the site is Season 4 or later.';
  end if;
  if exists (select 1 from public.site_seasons x where x.key = k)
     or exists (select 1 from public.site_rounds x where x.season_key = k) then
    raise exception 'That season already exists.';
  end if;
  if jsonb_typeof(p->'rounds') is distinct from 'array' or jsonb_array_length(p->'rounds') not between 1 and 40 then
    raise exception 'A season needs between 1 and 40 rounds.';
  end if;
  if jsonb_typeof(p->'players') is distinct from 'array'
     or exists (select 1 from jsonb_array_elements(p->'players') e
                 where not (jsonb_typeof(e) = 'string'
                            or (jsonb_typeof(e) = 'object' and coalesce(e->>'id', '') <> ''
                                and coalesce(e->>'role', 'dj') in ('dj', 'spectator')))) then
    raise exception 'The players don''t add up. Reload the page and try again.';
  end if;
  if (select count(distinct coalesce(e->>'id', e #>> '{}')) from jsonb_array_elements(p->'players') e
       where jsonb_typeof(e) = 'string' or coalesce(e->>'role', 'dj') = 'dj') < 2 then
    raise exception 'A season needs at least 2 DJs.';
  end if;
  if btrim(coalesce(p->>'name', '')) = '' then
    raise exception 'Give the season a name.';
  end if;
  if exists (select 1 from jsonb_array_elements(p->'rounds') e where btrim(coalesce(e->>'name', '')) = '') then
    raise exception 'Every round needs a name.';
  end if;
  if exists (select 1 from jsonb_array_elements(p->'rounds') e
              where (e->'rules'->>'submit_days')::smallint not between 1 and 14
                 or (e->'rules'->>'vote_days')::smallint not between 1 and 14) then
    raise exception 'A round takes 1 to 14 days to submit and 1 to 14 to vote.';
  end if;
  first_close := (p->>'first_playlist_at')::timestamptz;
  if first_close is null or first_close <= now() then
    raise exception 'The first playlist has to be in the future.';
  end if;

  insert into public.site_seasons (key, name, description, point_budget, max_per_track, nonvoters_keep_points,
                                   timing, submit_days, vote_days, songs_per_round, downvotes, max_down_per_track,
                                   services, repeat_rule)
  values (k, btrim(coalesce(p->>'name', '')), btrim(coalesce(p->>'description', '')),
          coalesce((p->>'point_budget')::smallint, 19), coalesce((p->>'max_per_track')::smallint, 5),
          coalesce((p->>'nonvoters_keep_points')::boolean, false), coalesce(p->>'timing', 'steady'),
          coalesce((p->>'submit_days')::smallint, 2), coalesce((p->>'vote_days')::smallint, 5),
          coalesce((p->>'songs_per_round')::smallint, 1), coalesce((p->>'downvotes')::smallint, 0),
          coalesce((p->>'max_down_per_track')::smallint, 0),
          coalesce((select array_agg(x) from jsonb_array_elements_text(p->'services') x), '{spotify,youtube,soundcloud}'),
          coalesce(p->>'repeat_rule', 'warn'))
  returning * into s;
  insert into public.site_season_players (season_key, competitor_id, role)
  select distinct on (x.id) k, x.id, x.role
    from (select coalesce(e->>'id', e #>> '{}') as id,
                 case when jsonb_typeof(e) = 'object' then coalesce(e->>'role', 'dj') else 'dj' end as role
            from jsonb_array_elements(p->'players') e) x;

  for item in select e from jsonb_array_elements(p->'rounds') e loop
    n := n + 1;
    own := coalesce(item->'rules', '{}'::jsonb);
    sd := (own->>'submit_days')::smallint;
    vd := (own->>'vote_days')::smallint;
    if n = 1 then
      closes := first_close;
      opens := greatest(now(), public.site_add_days(closes, -coalesce(sd, s.submit_days)));
    else
      opens := prev_vote;
      closes := public.site_add_days(opens, coalesce(sd, s.submit_days));
    end if;
    prev_vote := public.site_add_days(closes, coalesce(vd, s.vote_days));
    budget := coalesce((own->>'point_budget')::smallint, s.point_budget);
    down := coalesce((own->>'downvotes')::smallint, s.downvotes);
    insert into public.site_rounds (season_key, name, prompt, opens_at, closes_at, votes_on_site, voting_closes_at,
                                    point_budget, max_per_track, nonvoters_keep_points,
                                    songs_per_round, downvotes, max_down_per_track, services, repeat_rule,
                                    hide_prompt, hide_prompter, submit_days, vote_days)
    values (k, btrim(coalesce(item->>'name', '')), btrim(coalesce(item->>'prompt', '')), opens, closes, true, prev_vote,
            budget, least(coalesce((own->>'max_per_track')::smallint, s.max_per_track), budget),
            coalesce((own->>'nonvoters_keep_points')::boolean, s.nonvoters_keep_points),
            coalesce((own->>'songs_per_round')::smallint, s.songs_per_round), down,
            least(coalesce((own->>'max_down_per_track')::smallint, s.max_down_per_track), down),
            coalesce((select array_agg(x) from jsonb_array_elements_text(own->'services') x), s.services),
            coalesce(own->>'repeat_rule', s.repeat_rule),
            coalesce((item->>'hide_prompt')::boolean, false), coalesce((item->>'hide_prompter')::boolean, false), sd, vd)
    returning id into rid;
    perform public.site_round_people_apply(rid, item->'roles', item->'prompters');
  end loop;
  return k;
end;
$$;

revoke all on function public.add_site_season_round(text, text, text, jsonb) from public, anon;
grant execute on function public.add_site_season_round(text, text, text, jsonb) to authenticated;
